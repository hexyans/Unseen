#!/usr/bin/env python3
"""Exercise local installation in temporary directories without macOS tools."""
from contextlib import redirect_stdout
from importlib.util import module_from_spec, spec_from_file_location
from io import StringIO
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.dont_write_bytecode = True
spec = spec_from_file_location("install_local", Path(__file__).with_name("install-local.py"))
install = module_from_spec(spec)
spec.loader.exec_module(install)


def fingerprint(app):
    return (app / "version").read_text()


def swap(current, staged):
    previous = current.rename(current.with_name("previous.app"))
    staged.rename(current)
    previous.rename(staged)


class InstallTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.current = self.root / "Unseen.app"
        self.staged = self.root / "staged.app"
        self.backups = self.root / "backups"
        for app, version in ((self.current, "old"), (self.staged, "new")):
            app.mkdir()
            (app / "version").write_text(version)
        self.swap = Mock(side_effect=swap)
        self.backup = Mock(side_effect=lambda app, root: shutil.copytree(app, root / "saved.app"))
        mocks = patch.multiple(install, fingerprint=fingerprint, swap=self.swap, backup=self.backup)
        mocks.start()
        self.addCleanup(mocks.stop)

    def assert_preserves_current(self, check_tip=lambda: None, *, swapped=False):
        with redirect_stdout(StringIO()), self.assertRaises(RuntimeError):
            install.deploy(self.current, self.staged, self.backups, "new", check_tip)
        self.assertEqual(self.swap.called, swapped)
        self.assertEqual(fingerprint(self.current), "old")

    def test_success_keeps_original_backup(self):
        with redirect_stdout(StringIO()):
            install.deploy(self.current, self.staged, self.backups, "new", lambda: None)
        self.assertEqual(fingerprint(self.current), "new")
        self.assertEqual(fingerprint(self.backups / "saved.app"), "old")

    def test_failed_backup_prevents_swap(self):
        self.backup.side_effect = RuntimeError("backup failed")
        self.assert_preserves_current()

    def test_changed_staged_build_prevents_swap(self):
        (self.staged / "version").write_text("unexpected")
        self.assert_preserves_current()

    def test_main_advanced_before_swap(self):
        self.assert_preserves_current(Mock(side_effect=RuntimeError("main advanced")))

    def test_main_advanced_after_swap(self):
        def check_tip():
            if fingerprint(self.current) == "new":
                raise RuntimeError("main advanced")

        self.assert_preserves_current(check_tip, swapped=True)

    def test_failed_installed_verification_rolls_back(self):
        def verify(app):
            value = fingerprint(app)
            return "unexpected" if app == self.current and value == "new" else value

        with patch.object(install, "fingerprint", verify):
            self.assert_preserves_current(swapped=True)

    def test_snapshot_uses_requested_commit_and_excludes_local_edits(self):
        repo = self.root / "repo"
        repo.mkdir()
        snapshot = self.root / "snapshot"

        def git(*args):
            return subprocess.check_output(["git", *args], cwd=repo, text=True).strip()

        env = dict(PATH=os.environ["PATH"], HOME=str(self.root), GIT_ALLOW_PROTOCOL="file",
                   GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
        with patch.dict(os.environ, env, clear=True), patch.object(install, "ROOT", repo):
            git("init", "-q")
            git("config", "user.name", "Install Test")
            git("config", "user.email", "install@example.invalid")
            (repo / "source").write_text("merged")
            git("add", "source")
            git("commit", "-qm", "merged")
            sha = git("rev-parse", "HEAD")
            (repo / "source").write_text("later")
            git("commit", "-qam", "later")
            (repo / "source").write_text("dirty")
            (repo / "untracked").touch()
            install.snapshot(sha, snapshot)
        self.assertEqual((snapshot / "source").read_text(), "merged")
        self.assertFalse((snapshot / "untracked").exists())


if __name__ == "__main__":
    unittest.main()
