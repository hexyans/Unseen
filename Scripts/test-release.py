#!/usr/bin/env python3
"""Exercise the real release script in disposable directories without signing or mounting."""
import filecmp
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.dist = self.root / "dist"
        self.dist.mkdir()
        self.app = self.dist / "Unseen.app"
        self.app.mkdir()
        (self.app / "old").write_bytes(b"original")
        scripts = self.root / "Scripts"
        scripts.mkdir()
        self.script = scripts / "release.sh"
        shutil.copyfile(ROOT / "Scripts/release.sh", self.script)
        shutil.copytree(ROOT / "Resources", self.root / "Resources")
        self.plist = self.root / "Resources/Info.plist"
        self.original = self.plist.read_bytes()
        info = plistlib.loads(self.original)
        self.version = info["CFBundleShortVersionString"]
        self.build = int(info["CFBundleVersion"])
        major, minor, patch = self.version.split(".")
        self.next = f"{major}.{minor}.{int(patch) + 1}"
        self.dmg = self.dist / f"Unseen-{self.next}.dmg"
        self.bin = self.root / "bin"
        self.bin.mkdir()

        def stub(name, body):
            tool = self.bin / name
            tool.write_text("#!/bin/bash\nset -eu\n" + body + "\n")
            tool.chmod(0o755)

        stub("swift", """
            if [[ ${FAIL_AT:-} == build ]]; then exit 7; fi
            if [[ "$*" == *--show-bin-path* ]]; then echo "$PWD/bin"; fi
        """)
        stub("Unseen", "exit 1")
        stub("lipo", "echo 'arm64 x86_64'")
        stub("codesign", """
            if [[ ${FAIL_AT:-} == verify-local && ${!#} == "$PWD/dist/Unseen.app" ]]; then exit 1; fi
            if [[ ${FAIL_AT:-} == concurrent-plist && ${!#} == "$PWD/dist/Unseen.app" ]]; then
                echo '<!-- edited during build -->' >> "$PWD/Resources/Info.plist"
            fi
        """)
        stub("mv", """
            if [[ ${FAIL_AT:-} == publish-plist && ${!#} == "$PWD/Resources/Info.plist" ]]; then exit 1; fi
            exec /bin/mv "$@"
        """)
        stub("xcrun", """
            while [[ $1 != --compile ]]; do shift; done
            echo 'assets' > "$2/Assets.car"
        """)
        stub("hdiutil", """
            case "$1" in
                create)
                    if [[ -n ${LATE_DMG:-} ]]; then echo concurrent > "$LATE_DMG"; fi
                    echo 'new dmg' > "${!#}"
                    while [[ $1 != -srcfolder ]]; do shift; done
                    echo "$2" > "$PWD/bin/stage"
                    if [[ ${FAIL_AT:-} == create ]]; then exit 2; fi ;;
                verify) [[ ${FAIL_AT:-} != verify ]] ;;
                attach)
                    if [[ ${FAIL_AT:-} == mounted-version || ${FAIL_AT:-} == mounted-wallpaper ]]; then
                        cp -R "$(cat "$PWD/bin/stage")/Unseen.app" "${!#}/Unseen.app"
                        if [[ $FAIL_AT == mounted-version ]]; then
                            echo stale >> "${!#}/Unseen.app/Contents/Info.plist"
                        else
                            echo stale >> "${!#}/Unseen.app/Contents/Resources/PrivacyWallpapers/wide.png"
                        fi
                    else
                        ln -s "$(cat "$PWD/bin/stage")/Unseen.app" "${!#}/Unseen.app"
                    fi
                    if [[ ${FAIL_AT:-} != applications-link ]]; then ln -s /Applications "${!#}/Applications"; fi ;;
                detach)
                    if [[ -L "$2/Applications" ]]; then unlink "$2/Applications"; fi
                    if [[ -L "$2/Unseen.app" ]]; then
                        unlink "$2/Unseen.app"
                    else
                        mv "$2/Unseen.app" "$PWD/bin/inspected.app"
                    fi ;;
                *) exit 3 ;;
            esac
        """)
        stub("diskutil", "echo '<plist version=\"1.0\"><dict><key>VolumeName</key><string>Unseen</string></dict></plist>'")

    def release(self, *arguments, **settings):
        env = dict(PATH=f"{self.bin}:/usr/bin:/bin:/usr/sbin:/sbin", CODESIGN_IDENTITY="-", **settings)
        return subprocess.run(["/bin/bash", self.script, *arguments], cwd=self.root, env=env,
                              text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=20)

    def assert_originals(self):
        self.assertEqual(self.original, self.plist.read_bytes())
        self.assertEqual((self.app / "old").read_bytes(), b"original")
        self.assertEqual(list(self.dist.glob(".release*")), [])

    def test_collision_preserves_existing_image(self):
        self.dmg.write_bytes(b"published")
        result = self.release()
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.dmg.read_bytes(), b"published")
        self.assert_originals()

    def test_concurrent_artifacts_and_lock_are_preserved(self):
        lock = self.dist / ".release-lock"
        lock.mkdir()
        self.assertNotEqual(self.release().returncode, 0)
        lock.rmdir()
        result = self.release(LATE_DMG=str(self.dmg))
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.dmg.read_bytes(), b"concurrent\n")
        self.assert_originals()

    def test_failure_rolls_back_only_this_release(self):
        for failure in ("build", "create", "verify", "verify-local", "publish-plist"):
            with self.subTest(failure=failure):
                result = self.release(FAIL_AT=failure)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assert_originals()
                self.assertFalse(self.dmg.exists())

    def test_rejects_incomplete_or_wrong_mounted_contents(self):
        for failure in ("mounted-version", "mounted-wallpaper", "applications-link"):
            with self.subTest(failure=failure):
                result = self.release(FAIL_AT=failure)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assert_originals()
                self.assertFalse(self.dmg.exists())

    def test_preserves_a_concurrent_plist_edit(self):
        result = self.release(FAIL_AT="concurrent-plist")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.original + b"<!-- edited during build -->\n", self.plist.read_bytes())
        self.assertEqual((self.app / "old").read_bytes(), b"original")
        self.assertFalse(self.dmg.exists())
        self.assertEqual(list(self.dist.glob(".release*")), [])

    def test_plan_and_reject_invalid_versions(self):
        for version in (self.version, "0.0.0", "v1.0", "1.2.3-invalid"):
            result = self.release("--dry-run", VERSION=version)
            self.assertNotEqual(result.returncode, 0, result.stdout)
        result = self.release("--dry-run", VERSION="99.0.0")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn(f"99.0.0 ({self.build + 1})", result.stdout)
        self.assertFalse((self.dist / "Unseen-99.0.0.dmg").exists())
        self.assert_originals()

    def test_retention_always_keeps_new_image(self):
        old = self.dist / "Unseen-0.0.1.dmg"
        old.write_bytes(b"old")
        os.utime(old, (2_000_000_000, 2_000_000_000))
        unrelated = self.dist / "Unseen-custom.dmg"
        unrelated.write_bytes(b"other")
        result = self.release(KEEP_DMGS="1")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.dmg.read_bytes(), b"new dmg\n")
        self.assertEqual(unrelated.read_bytes(), b"other")
        self.assertFalse(old.exists())

    def test_success_updates_only_version_fields_and_retains_packages(self):
        previous = self.dist / "Unseen-0.0.1.dmg"
        previous.write_bytes(b"previous")
        result = self.release(KEEP_DMGS="0")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(previous.read_bytes(), b"previous")
        self.assertEqual(self.dmg.read_bytes(), b"new dmg\n")
        expected = plistlib.loads(self.original)
        expected.update(CFBundleShortVersionString=self.next, CFBundleVersion=str(self.build + 1))
        self.assertEqual(plistlib.loads(self.plist.read_bytes()), expected)
        self.assertEqual((self.app / "Contents/Info.plist").read_bytes(), self.plist.read_bytes())
        for name in ("portrait", "wide", "standard"):
            wallpaper = Path("Resources/PrivacyWallpapers") / f"{name}.png"
            self.assertTrue(filecmp.cmp(self.app / "Contents" / wallpaper, ROOT / wallpaper, shallow=False))
        self.assertEqual(list(self.dist.glob(".release*")), [])


if __name__ == "__main__":
    unittest.main()
