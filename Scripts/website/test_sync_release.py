"""Check the release page in a temporary site with no network or real packages."""

from contextlib import redirect_stdout
import hashlib
import io
import json
from pathlib import Path
import re
import tempfile
import unittest
from unittest.mock import patch

import sync_release as sync


PAGE = Path(__file__).resolve().parents[2] / "website/download/index.html"
DMG = b"synthetic Unseen package"
SHA256 = hashlib.sha256(DMG).hexdigest()


def release(version):
    name = f"Unseen-{version}.dmg"
    return {
        "tag_name": f"v{version}", "draft": False, "prerelease": False,
        "assets": [{
            "name": name, "state": "uploaded", "size": len(DMG),
            "digest": f"sha256:{SHA256}",
            "browser_download_url": f"{sync.GITHUB}/releases/download/v{version}/{name}",
        }],
    }


class ReleasePageTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.enterContext(redirect_stdout(io.StringIO()))
        self.site = Path(folder.name) / "website"
        self.download = self.site / "download"
        self.download.mkdir(parents=True)
        self.page = self.download / "index.html"
        self.original = PAGE.read_text(encoding="utf-8")
        self.page.write_text(self.original, encoding="utf-8")
        current, = re.findall(rf"版本 ({sync.VERSION}) ", self.original)
        major, minor, number = sync.version_key(current)
        self.next = f"{major}.{minor}.{number + 1}"
        self.newer = f"{major + 1}.0.0"
        self.metadata = release(self.next)
        self.url = self.metadata["assets"][0]["browser_download_url"]
        self.updated = re.sub(r"<code>[0-9a-f]{64}</code>", f"<code>{SHA256}</code>",
                              self.original.replace(current, self.next))
        self.package = DMG
        self.public = self.updated
        self.enterContext(patch.object(sync, "DOWNLOAD", self.download))
        self.fetch = self.enterContext(patch.object(sync, "fetch", side_effect=self.response))

    def response(self, url):
        if url == sync.LATEST:
            return io.BytesIO(json.dumps(self.metadata).encode())
        if url == sync.PUBLIC_PAGE:
            return io.BytesIO(self.public.encode())
        self.assertEqual(url, self.url)
        return io.BytesIO(self.package)

    def test_update_keeps_the_rest_of_the_template_and_repeat_skips_the_package(self):
        sync.sync()
        self.assertEqual(self.page.read_text(), self.updated)
        self.assertEqual(list(self.download.iterdir()), [self.page])
        self.fetch.reset_mock()
        sync.sync()
        self.fetch.assert_called_once_with(sync.LATEST)

    def test_rejects_incomplete_assets_unpublished_versions_and_rollback(self):
        asset, = self.metadata["assets"]
        for data in [
            {"draft": True}, {"prerelease": True}, {"tag_name": "v1.2.3-beta"},
            {"assets": []}, {"assets": [asset, asset]},
            {"assets": [asset | {"digest": None}]},
            {"assets": [asset | {"size": 0}]},
            {"assets": [asset | {"state": "open"}]},
            {"assets": [asset | {"browser_download_url": sync.GITHUB + "/other"}]},
            release("0.0.0"),
        ]:
            with self.subTest(data=data):
                self.metadata = release(self.next) | data
                self.fetch.reset_mock()
                with self.assertRaises(ValueError):
                    sync.sync()
                self.assertEqual(self.page.read_text(), self.original)
                self.fetch.assert_called_once_with(sync.LATEST)

    def test_template_drift_never_leaves_a_partially_updated_release(self):
        for text in (self.original.replace("<code>", "<pre>"), self.original * 2,
                     self.original.replace("/archive/refs/tags/", "/archive/")):
            with self.subTest():
                self.page.write_text(text)
                self.fetch.reset_mock()
                with self.assertRaises(ValueError):
                    sync.sync()
                self.fetch.assert_called_once_with(sync.LATEST)
                self.assertEqual(self.page.read_text(), text)

    def test_checksum_mismatch_keeps_both_page_and_mirrors(self):
        old = self.download / "Unseen-0.0.1.dmg"
        old.write_bytes(b"old")
        self.package = b"incomplete"
        with self.assertRaises(ValueError):
            sync.sync(prune=True)
        self.assertEqual(self.page.read_text(), self.original)
        self.assertEqual(old.read_bytes(), b"old")

    def test_does_not_overwrite_a_page_edited_during_download(self):
        def edit(url):
            if url == self.url:
                self.page.write_text("edited")
            return self.response(url)

        self.fetch.side_effect = edit
        with self.assertRaises(RuntimeError):
            sync.sync()
        self.assertEqual(self.page.read_text(), "edited")

    def test_replace_failure_leaves_no_temporary_files(self):
        with patch.object(sync.os, "replace", side_effect=OSError("failed")):
            with self.assertRaises(OSError):
                sync.sync()
        self.assertEqual(self.page.read_text(), self.original)
        self.assertEqual(list(self.download.iterdir()), [self.page])

    def test_refuses_a_symlinked_page_before_fetching(self):
        target = self.page.rename(self.site / "original.html")
        self.page.symlink_to(target)
        with self.assertRaises(ValueError):
            sync.sync(prune=True)
        self.fetch.assert_not_called()
        self.assertEqual(target.read_text(), self.original)

    def test_refuses_symlinked_directories(self):
        for folder in (self.download, self.site):
            with self.subTest(folder=folder.name):
                target = folder.rename(folder.with_suffix(".original"))
                folder.symlink_to(target, target_is_directory=True)
                with self.assertRaises(ValueError):
                    sync.sync(prune=True)
                self.fetch.assert_not_called()
                folder.unlink()
                target.rename(folder)
                self.assertEqual(self.page.read_text(), self.original)

    def test_prune_requires_matching_public_page_and_removes_only_older_regular_files(self):
        old = self.download / "Unseen-0.0.1.dmg"
        old.write_bytes(b"old")
        current = self.download / f"Unseen-{self.next}.dmg"
        current.touch()
        newer = self.download / f"Unseen-{self.newer}.dmg"
        newer.touch()
        link = self.download / "Unseen-0.0.2.dmg"
        link.symlink_to(current)
        directory = self.download / "Unseen-0.0.3.dmg"
        directory.mkdir()
        other = self.download / "Other-0.0.1.dmg"
        other.touch()

        sync.sync()
        self.assertTrue(old.exists())
        self.public = self.original
        with self.assertRaises(RuntimeError):
            sync.sync(prune=True)
        self.assertTrue(old.exists())
        self.public = self.updated
        sync.sync(prune=True)
        self.assertFalse(old.exists())
        self.assertEqual(set(self.download.iterdir()), {self.page, current, newer, link, directory, other})


if __name__ == "__main__":
    unittest.main()
