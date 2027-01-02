#!/usr/bin/env python3
"""Install the latest merged Unseen on this Mac and restart the installed copy if running."""
import argparse
import ctypes
from datetime import datetime
import fcntl
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = Path("/Applications/Unseen.app")
BACKUPS = Path.home() / "Library/Application Support/Unseen Local Backups"
PLIST = "Contents/Info.plist"
BINARY = "Contents/MacOS/Unseen"


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(*args, cwd=None):
    subprocess.run(args, cwd=cwd, check=True)


def git(*args):
    return subprocess.check_output(["git", "-C", ROOT, *args], text=True).strip()


def snapshot(sha, directory):
    directory.mkdir()
    archive = directory.parent / "source.tar"
    git("archive", "--format=tar", "-o", archive, sha)
    run("tar", "-xf", archive, "-C", directory)
    archive.unlink()


def fingerprint(app):
    """Verify the bundle, then identify its signing certificate, metadata and code."""
    require(app.is_dir() and not app.is_symlink(), f"Expected an installed application at {app}")
    run("codesign", "--verify", "--deep", "--strict", "--all-architectures", app)
    info = (app / PLIST).read_bytes()
    keys = plistlib.loads(info)
    require(keys["CFBundleIdentifier"] == "com.hexyans.unseen" and
            keys["CFBundleExecutable"] == "Unseen", "Unexpected application identity")
    require(keys.get("CFBundleShortVersionString") and keys.get("CFBundleVersion"),
            "Missing version or build number")
    require(os.access(app / BINARY, os.X_OK), "Missing executable")
    with tempfile.TemporaryDirectory() as tmp:
        prefix = Path(tmp) / "cert"
        run("codesign", "-d", f"--extract-certificates={prefix}", app)
        leaf = Path(tmp) / "cert0"
        require(leaf.is_file(), "A certificate-signed installation is required")
        # codesign selects an identity by the SHA-1 fingerprint of the leaf certificate.
        identity = hashlib.sha1(leaf.read_bytes()).hexdigest().upper()
    return identity, info, hashlib.sha256((app / BINARY).read_bytes()).hexdigest()


def build(source, staged, identity):
    resources = source / "Resources"
    run(sys.executable, source / "Scripts/test-offscreen.py", "--release")
    # Build the shipping binary separately so self-test code stays out of the app.
    run("swift", "build", "-c", "release", cwd=source)
    output = subprocess.check_output(["swift", "build", "-c", "release", "--show-bin-path"],
                                     cwd=source, text=True).strip()
    assets = staged / "Contents/Resources"
    assets.mkdir(parents=True)
    (staged / BINARY).parent.mkdir()
    shutil.copy(Path(output) / "Unseen", staged / BINARY)
    shutil.copyfile(resources / "Info.plist", staged / PLIST)
    (staged / "Contents/PkgInfo").write_bytes(b"APPL????")

    icon = staged.parent / "AppIcon.icon"
    (icon / "Assets").mkdir(parents=True)
    shutil.copyfile(resources / "AppIcon.json", icon / "icon.json")
    shutil.copyfile(resources / "AppIcon.svg", icon / "Assets/AppIcon.svg")
    minimum = plistlib.loads((staged / PLIST).read_bytes())["LSMinimumSystemVersion"]
    run("xcrun", "actool", icon, "--platform", "macosx", "--target-device", "mac",
        "--minimum-deployment-target", minimum, "--app-icon", "AppIcon",
        "--output-partial-info-plist", icon.parent / "partial.plist", "--compile", assets)
    require((assets / "Assets.car").stat().st_size > 0, "Missing compiled icon")
    shutil.copyfile(resources / "AppIcon.icns", assets / "AppIcon.icns")
    wallpapers = assets / "PrivacyWallpapers"
    wallpapers.mkdir()
    for name in ("portrait.png", "wide.png", "standard.png"):
        shutil.copyfile(resources / "PrivacyWallpapers" / name, wallpapers / name)
    run("codesign", "--force", "--sign", identity, "--timestamp=none", staged)
    signed = fingerprint(staged)
    require(signed[:2] == (identity, (resources / "Info.plist").read_bytes()),
            "Signing identity or Info.plist changed")
    return signed


def backup(current, backups):
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S-%f")
    with tempfile.TemporaryDirectory(dir=backups) as tmp:
        archive = Path(tmp) / f"Unseen-{stamp}.zip"
        restored = Path(tmp) / "restore"
        run("ditto", "-c", "-k", "--keepParent", current, archive)
        run("ditto", "-x", "-k", archive, restored)
        run("diff", "-qr", current, restored / current.name)
        fingerprint(restored / current.name)
        return archive.rename(backups / archive.name)


def swap(current, staged):
    # Darwin RENAME_SWAP keeps both bundles intact. Never remove the live app first.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    if rename(os.fsencode(current), os.fsencode(staged), 0x00000002) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error))


def deploy(current, staged, backups, previous, expected, check_tip):
    candidate = staged.lstat()
    require(fingerprint(current) == previous, "Installed application changed during build")
    require(fingerprint(staged) == expected, "Staged application changed")
    archive = backup(current, backups)
    print(f"Verified backup: {archive}", flush=True)
    check_tip()
    require(fingerprint(current) == previous, "Installed application changed")
    swap(current, staged)
    try:
        require(fingerprint(staged) == previous, "Original app changed during swap")
        check_tip()
        require(os.path.samestat(candidate, current.lstat()) and fingerprint(current) == expected,
                "Installed build differs from staged build")
    except BaseException:
        # Never undo an installation made outside this user's lock.
        require(os.path.samestat(candidate, current.lstat()),
                f"Another application is now installed; not rolling back. Backup: {archive}")
        swap(current, staged)
        require(os.path.samestat(candidate, staged.lstat()),
                f"Concurrent replacement during rollback. Check {staged} and {archive}")
        require(fingerprint(current) == previous, f"Restore from {archive}")
        raise


class RestartError(RuntimeError):
    """Installation succeeded, but the previous process could not be restarted."""


def install(merged, *, restart=True):
    require(sys.platform == "darwin" and not os.environ.get("CI"), "Local macOS only")
    require(re.fullmatch(r"[0-9a-f]{40}", merged), "Pass the full merged commit SHA")
    require(re.fullmatch(r"(https://github\.com/|git@github\.com:|ssh://git@github\.com/)"
                         r"hexyans/unseen(\.git)?", git("remote", "get-url", "origin").lower()),
            "Unexpected origin")
    BACKUPS.mkdir(parents=True, exist_ok=True)
    with (BACKUPS / ".install.lock").open("a") as lock, tempfile.TemporaryDirectory() as tmp:
        fcntl.flock(lock, fcntl.LOCK_EX)
        git("fetch", "--no-tags", "origin", "refs/heads/main:refs/remotes/origin/main")
        sha = git("rev-parse", "refs/remotes/origin/main")
        git("merge-base", "--is-ancestor", merged, sha)

        def check_tip():
            remote = git("ls-remote", "--exit-code", "origin", "refs/heads/main").split()[0]
            require(remote == sha, "main advanced, retry with the latest main")

        source = Path(tmp) / "source"
        snapshot(sha, source)
        helper = Path(tmp) / "restart-local"
        if restart:
            run("xcrun", "swiftc", source / "Scripts/restart-local.swift", "-o", helper)
        previous = fingerprint(APP)
        print(f"Building main {sha}", flush=True)
        # Keep any displaced bundle available for recovery if an exchange is interrupted.
        stage = Path(tempfile.mkdtemp(prefix=".stage-", dir=BACKUPS))
        staged = stage / APP.name
        try:
            expected = build(source, staged, previous[0])
            os.chown(staged, -1, APP.stat().st_gid)
            instance = None
            if restart:
                instance = subprocess.check_output([helper, "identify", APP], text=True, timeout=10).strip()
            deploy(APP, staged, BACKUPS, previous, expected, check_tip)
        except BaseException:
            print(f"Inspect staging directory: {stage}", file=sys.stderr)
            raise
        info = plistlib.loads(expected[1])
        print(f"Installed {sha} at {APP}, {info['CFBundleShortVersionString']} "
              f"({info['CFBundleVersion']}), executable SHA-256 {expected[2]}", flush=True)
        # Never roll back a verified installation because a process declined to quit.
        try:
            if not restart:
                print("Skipped restart (--no-restart). The new build takes effect on the next launch.")
            elif instance:
                subprocess.run([helper, "restart", APP, instance], check=True, timeout=45)
            else:
                print("Unseen was not running. Kept it closed.")
        except (OSError, subprocess.SubprocessError) as error:
            raise RestartError(f"Installed {sha}, restart failed: {error}") from error
        finally:
            try:
                shutil.rmtree(stage)
            except OSError as error:
                print(f"Staging cleanup failed at {stage}: {error}", file=sys.stderr)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("merged", help="full SHA of the merge commit on main")
    parser.add_argument("--no-restart", dest="restart", action="store_false",
                        help="leave any running copy untouched until the next launch")
    args = parser.parse_args(argv)
    install(args.merged, restart=args.restart)


if __name__ == "__main__":
    try:
        main()
    except RestartError as error:
        sys.exit(str(error))
    except (OSError, RuntimeError, subprocess.SubprocessError) as error:
        sys.exit(f"Installation failed: {error}")
