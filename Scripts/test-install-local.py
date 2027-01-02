#!/usr/bin/env python3
"""Exercise local installation in temporary directories without macOS tools."""
from contextlib import redirect_stderr, redirect_stdout
import filecmp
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
            install.deploy(self.current, self.staged, self.backups, "old", "new", check_tip)
        self.assertEqual(self.swap.called, swapped)
        self.assertEqual(fingerprint(self.current), "old")

    def test_build_includes_privacy_wallpapers_before_signing(self):
        (self.root / "Unseen").touch()
        source = Path(__file__).resolve().parents[1]
        assets = self.staged / "Contents/Resources"
        signed_files = []
        commands = []

        def simulate(*args, cwd=None):
            commands.append((args, cwd))
            if args[0] == "xcrun":
                (assets / "Assets.car").write_bytes(b"icon")
            if args[0] == "codesign":
                signed_files.extend((assets / "PrivacyWallpapers").glob("*.png"))

        signed = ("identity", (source / "Resources/Info.plist").read_bytes(), "digest")
        with patch.object(install, "run", simulate), patch.object(install, "fingerprint", return_value=signed), \
                patch.object(subprocess, "check_output", return_value=str(self.root)):
            self.assertEqual(install.build(source, self.staged, "identity"), signed)
        self.assertIn((("swift", "build", "-c", "release"), source), commands)
        self.assertCountEqual([file.name for file in signed_files], ["portrait.png", "wide.png", "standard.png"])
        for file in signed_files:
            self.assertTrue(filecmp.cmp(file, source / "Resources/PrivacyWallpapers" / file.name, shallow=False))

    def test_success_keeps_original_backup(self):
        with redirect_stdout(StringIO()):
            install.deploy(self.current, self.staged, self.backups, "old", "new", lambda: None)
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

    def test_changed_installation_during_build_stops_before_backup(self):
        (self.current / "version").write_text("other")
        with self.assertRaises(RuntimeError):
            install.deploy(self.current, self.staged, self.backups, "old", "new", lambda: None)
        self.backup.assert_not_called()
        self.swap.assert_not_called()

    def check_concurrent_install(self, remote_error):
        def check_tip():
            if fingerprint(self.current) == "new":
                self.current.rename(self.root / "replaced")
                self.current.mkdir()
                (self.current / "version").write_text("other")
                if remote_error:
                    raise RuntimeError("main advanced")

        with redirect_stdout(StringIO()), self.assertRaises(RuntimeError):
            install.deploy(self.current, self.staged, self.backups, "old", "new", check_tip)
        self.assertEqual(fingerprint(self.current), "other")
        self.assertEqual(self.swap.call_count, 1)

    def test_rollback_does_not_replace_another_installation(self):
        self.check_concurrent_install(remote_error=True)

    def test_successful_remote_check_does_not_hide_another_installation(self):
        self.check_concurrent_install(remote_error=False)

    def test_failed_installed_verification_rolls_back(self):
        def verify(app):
            value = fingerprint(app)
            return "unexpected" if app == self.current and value == "new" else value

        with patch.object(install, "fingerprint", verify):
            self.assert_preserves_current(swapped=True)

    def simulate_install(self, instance="123:456", *, fail_deploy=False, fail_restart=False, options=()):
        sha = "a" * 40
        source = Path(__file__).resolve().parents[1]
        signed = ("identity", (source / "Resources/Info.plist").read_bytes(), "digest")
        self.events = []
        self.output = StringIO()
        self.run_command = Mock()

        def simulate_git(*args):
            if args[0] == "remote":
                return "https://github.com/hexyans/Unseen.git"
            return sha

        def simulate_deploy(*args):
            self.events.append("deploy")
            if fail_deploy:
                raise RuntimeError("verification failed")

        def identify(args, **kwargs):
            self.assertEqual(list(args[1:]), ["identify", self.current])
            self.events.append("identify")
            return instance + "\n"

        def simulate_restart(args, **kwargs):
            self.assertEqual(list(args[1:]), ["restart", self.current, instance])
            self.assertTrue(kwargs["check"])
            self.assertGreater(kwargs["timeout"], 0)
            self.events.append("restart")
            if fail_restart:
                raise subprocess.CalledProcessError(1, args)

        with patch.multiple(install, APP=self.current, BACKUPS=self.backups, git=simulate_git,
                            snapshot=Mock(), run=self.run_command, build=Mock(return_value=signed), deploy=simulate_deploy), \
                patch.object(sys, "platform", "darwin"), patch.dict(os.environ, CI=""), \
                patch.object(os, "chown"), patch.object(subprocess, "check_output", identify), \
                patch.object(subprocess, "run", simulate_restart), redirect_stdout(self.output):
            install.main([sha, *options])

    def test_installed_copy_restarts_only_after_verified_deploy(self):
        self.simulate_install()
        self.assertEqual(self.events, ["identify", "deploy", "restart"])

    def test_no_restart_skips_process_handling_but_still_installs(self):
        self.simulate_install(options=["--no-restart"])
        self.assertEqual(self.events, ["deploy"])
        self.run_command.assert_not_called()
        self.assertIn("Installed ", self.output.getvalue())
        self.assertIn("--no-restart", self.output.getvalue())
        self.assertNotIn("was not running", self.output.getvalue())
        self.assertFalse(list(self.backups.glob(".stage-*")))

    def test_no_restart_propagates_install_failure(self):
        with self.assertRaisesRegex(RuntimeError, "verification failed"), redirect_stderr(StringIO()):
            self.simulate_install(options=["--no-restart"], fail_deploy=True)
        self.assertEqual(self.events, ["deploy"])
        self.assertNotIn("Installed ", self.output.getvalue())

    def test_partial_restart_flag_does_not_start_installation(self):
        with patch.object(install, "install") as deploy, redirect_stderr(StringIO()):
            with self.assertRaises(SystemExit) as error:
                install.main(["a" * 40, "--no-rest"])
        self.assertEqual(error.exception.code, 2)
        deploy.assert_not_called()

    def test_closed_app_stays_closed(self):
        self.simulate_install(instance="")
        self.assertEqual(self.events, ["identify", "deploy"])

    def test_install_failure_never_restarts(self):
        with self.assertRaisesRegex(RuntimeError, "verification failed"):
            self.simulate_install(fail_deploy=True)
        self.assertEqual(self.events, ["identify", "deploy"])

    def test_restart_failure_preserves_successful_install(self):
        with self.assertRaises(install.RestartError):
            self.simulate_install(fail_restart=True)
        self.assertIn("Installed ", self.output.getvalue())
        self.assertEqual(self.events, ["identify", "deploy", "restart"])

    def test_cleanup_warning_does_not_mask_restart_failure(self):
        remove = shutil.rmtree

        def fail_stage_cleanup(path, *args, **kwargs):
            if Path(path).parent == self.backups and Path(path).name.startswith(".stage-"):
                raise OSError("cleanup failed")
            remove(path, *args, **kwargs)

        errors = StringIO()
        with patch.object(shutil, "rmtree", fail_stage_cleanup), redirect_stderr(errors):
            with self.assertRaises(install.RestartError):
                self.simulate_install(fail_restart=True)
        self.assertIn("cleanup failed", errors.getvalue())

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
