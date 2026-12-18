#!/usr/bin/env python3
"""Exercise the CLI with a local bare origin and an in-memory GitHub service."""
from contextlib import redirect_stdout
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
from io import StringIO
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
loader = SourceFileLoader("agent", str(Path(__file__).with_name("agent").resolve()))
agent = module_from_spec(spec_from_loader(loader.name, loader))
loader.exec_module(agent)
git = agent.git
BRANCH = "codex/issue-41"


class FakeGitHub:
    repo = "test/Unseen"

    def __init__(self, remote):
        self.remote = remote
        self.comments = {"issues/41/comments": [], "issues/42/comments": []}
        self.blockers = []
        self.pull = None
        self.checks = {"Unseen macOS": "SUCCESS", "Agent CLI": "SUCCESS"}

    def head(self, branch=BRANCH):
        return git("-C", self.remote, "rev-parse", "refs/heads/" + branch)

    def api(self, path, payload=None, *, pages=False):
        if path == "issues/41":
            return {"state": "open", "title": "修复选区边缘", "html_url": "#41"}
        if path == "issues/41/dependencies/blocked_by":
            return self.blockers
        if path in self.comments:
            if payload is None:
                return list(self.comments[path])
            comment = dict(payload, author_association="OWNER", html_url=path + "/1")
            self.comments[path].append(comment)
            return comment
        if path.startswith("git/ref/heads/"):
            return {"object": {"sha": self.head(path[len("git/ref/heads/"):])}}
        if path == "git/refs":
            git("-C", self.remote, "update-ref", payload["ref"], payload["sha"], "0" * 40)
            return {"ref": payload["ref"], "object": {"sha": payload["sha"]}}
        if path.startswith("pulls?"):
            if self.pull:
                self.pull["head"]["sha"] = self.head()
                return [self.pull]
            return []
        if path == "pulls" and not self.pull and payload["head"] == BRANCH and payload["base"] == "main":
            self.pull = dict(payload, number=42, html_url="#42",
                             head={"sha": self.head(), "repo": {"full_name": self.repo}})
            return self.pull
        raise AssertionError(path)

    def pr(self, command, number, *args):
        if number == "42" and command == "checks":
            return json.dumps([dict(name=k, state=v) for k, v in self.checks.items()])
        if number == "42" and command == "ready":
            self.pull["draft"] = False
            return "Ready"
        raise AssertionError((command, number, args))


class AgentTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name).resolve()
        env = patch.dict(os.environ, dict(PATH=os.environ["PATH"], HOME=str(root),
                                        GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull,
                                        GIT_ALLOW_PROTOCOL="file", GIT_TERMINAL_PROMPT="0"), clear=True)
        env.start()
        self.addCleanup(env.stop)
        self.addCleanup(os.chdir, Path.cwd())
        self.primary = root / "Unseen"
        self.task = root / "Unseen-issue-41"
        self.note = root / "note.md"
        self.note.write_text("已修复边缘，待复验。", encoding="utf-8")
        self.hub = FakeGitHub(root / "origin.git")
        git("init", "-q", "--bare", "-b", "main", self.hub.remote)
        git("init", "-q", "-b", "main", self.primary)
        os.chdir(self.primary)
        git("config", "user.name", "Agent Test")
        git("config", "user.email", "agent@example.invalid")
        git("commit", "-qm", "base", "--allow-empty")
        git("remote", "add", "origin", self.hub.remote)
        git("push", "-q", "origin", "main")

    def cli(self, command, session="alice", *options):
        argv = ["agent", command, "41", "--session", session, *map(str, options)]
        with patch.object(agent, "GitHub", return_value=self.hub), patch.object(sys, "argv", argv):
            with redirect_stdout(StringIO()):
                agent.main()

    def claim(self):
        self.cli("claim")
        os.chdir(self.task)
        self.assertEqual(git("branch", "--show-current"), BRANCH)

    def handoff(self):
        self.cli("handoff", "alice", "--to", "bob", "--note-file", self.note)

    def commit_fix(self):
        Path("edge").write_text("fix")
        git("add", "edge")
        git("commit", "-qm", "fix")

    def test_claim_sync_handoff_resume_finish(self):
        original = self.hub.head("main")
        (self.primary / "draft").write_text("untouched")
        self.claim()
        self.assertFalse(Path("draft").exists())
        self.commit_fix()
        self.cli("sync", "alice", "--body-file", self.note)
        self.assertEqual(self.hub.head(), git("rev-parse", "HEAD"))
        self.assertTrue(self.hub.pull["draft"])
        self.assertIn("Closes #41", self.hub.pull["body"])
        self.handoff()
        self.assertIn(self.hub.head(), self.hub.comments["issues/42/comments"][0]["body"])
        with self.assertRaisesRegex(SystemExit, "写入者"):
            self.cli("sync")
        os.chdir(self.primary)
        self.cli("resume", "bob")
        os.chdir(self.task)
        self.cli("sync", "bob")
        self.hub.checks["Agent CLI"] = "FAILURE"
        with self.assertRaisesRegex(SystemExit, "CI"):
            self.cli("finish", "bob")
        self.assertTrue(self.hub.pull["draft"])
        self.hub.checks["Agent CLI"] = "SUCCESS"
        self.cli("finish", "bob")
        self.assertFalse(self.hub.pull["draft"])
        self.assertIn("unseen-agent:review", self.hub.comments["issues/41/comments"][-1]["body"])
        self.assertEqual(self.hub.head("main"), original)
        self.assertEqual((self.primary / "draft").read_text(), "untouched")

    def test_blocked_and_duplicate_claim(self):
        self.hub.blockers.append({"state": "open", "html_url": "#40"})
        with self.assertRaisesRegex(SystemExit, "#40"):
            self.cli("claim")
        self.assertFalse(self.task.exists())
        self.hub.blockers[0]["state"] = "closed"
        self.claim()
        with self.assertRaisesRegex(SystemExit, "分派"):
            self.cli("claim", "bob")

    def test_review_checks_both_revisions_and_never_writes(self):
        self.claim()
        self.commit_fix()
        self.cli("sync", "alice", "--body-file", self.note)
        self.hub.pull["base"] = {"sha": self.hub.head("main")}
        task = agent.Task(self.hub, 41)
        with patch.object(self.hub, "pr", side_effect=["note", "diff"]) as pr:
            with redirect_stdout(StringIO()) as output:
                task.context(review=True)
            self.assertEqual([call.args[0] for call in pr.call_args_list], ["view", "diff"])
            self.assertIn(self.hub.head(), output.getvalue())
        before = self.hub.pull
        after = dict(before, base={"sha": "0" * 40})
        with patch.object(task, "pull", side_effect=[before, after]), redirect_stdout(StringIO()):
            with patch.object(self.hub, "pr", return_value="diff"):
                with self.assertRaisesRegex(SystemExit, "审查期间"):
                    task.context(review=True)

    def test_sync_without_changes_and_untrusted_assignment(self):
        self.claim()
        records = self.hub.comments["issues/41/comments"]
        fake = records[0]["body"].replace("alice", "untrusted")
        records.append(dict(body=fake, author_association="NONE"))
        with self.assertRaisesRegex(SystemExit, "独立改动"):
            self.cli("sync", "alice", "--body-file", self.note)
        self.assertIsNone(self.hub.pull)
        with self.assertRaisesRegex(SystemExit, "写入者"):
            self.cli("sync", "untrusted", "--body-file", self.note)

    def test_reuse_custom_worktree_during_blocked_handoff(self):
        path = self.primary.parent / "任务 41"
        self.cli("claim", "alice", "--worktree", path)
        self.cli("resume")
        self.assertEqual(len(self.hub.comments["issues/41/comments"]), 1)
        self.assertFalse(self.task.exists())
        os.chdir(path)
        self.hub.blockers.append({"state": "open", "html_url": "#40"})
        self.commit_fix()
        self.cli("sync", "alice", "--body-file", self.note)
        self.handoff()
        self.cli("resume", "bob")
        with self.assertRaisesRegex(SystemExit, "#40"):
            self.cli("finish", "bob")
        self.assertTrue(self.hub.pull["draft"])

    def test_stale_writer_cannot_push_after_handoff(self):
        self.claim()
        stale = agent.Task(self.hub, 41)
        self.handoff()
        self.commit_fix()
        with self.assertRaisesRegex(SystemExit, "写入者"):
            stale.update(SimpleNamespace(command="sync", session="alice", body_file=self.note))
        self.assertEqual(self.hub.head(), self.hub.head("main"))
        self.assertIsNone(self.hub.pull)

    def test_handoff_requires_clean_checkout_and_matching_sha(self):
        self.claim()
        Path("draft").write_text("unfinished")
        with self.assertRaisesRegex(SystemExit, "未提交"):
            self.handoff()
        git("add", "draft")
        git("commit", "-qm", "local")
        with self.assertRaisesRegex(SystemExit, "远端"):
            self.handoff()
        git("push", "-q", "origin", BRANCH)
        self.handoff()
        with self.assertRaisesRegex(SystemExit, "交接"):
            self.cli("resume", "mallory")
        git("commit", "-qm", "later", "--allow-empty")
        git("push", "-q", "origin", BRANCH)
        with self.assertRaisesRegex(SystemExit, "SHA"):
            self.cli("resume", "bob")


if __name__ == "__main__":
    unittest.main()
