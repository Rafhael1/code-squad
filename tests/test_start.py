"""Tests for start.sh and send.sh, with fake `orca`, `claude`, `codex` and `gh`. Run: python3 -m unittest discover tests"""
import json
import os
import shutil
import signal
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

SKILL = Path(__file__).resolve().parent.parent / "skills/code-squad"

FAKE_ORCA = r"""#!/usr/bin/env python3
import json, os, subprocess, sys
from pathlib import Path
home, args = Path(os.environ["FAKE"]), sys.argv[1:]
def flag(name): return args[args.index(name) + 1]
with open(home / "calls", "a") as f: f.write(json.dumps(args) + "\n")
if args[:2] == ["orchestration", "worker-list"]:
    print(json.dumps({"result": {"scope": {"source": "bound", "run": "run_1"}}}))
elif args[:2] == ["worktree", "create"]:
    path = home / "worktrees" / flag("--name")
    subprocess.run(["git", "init", "-q", str(path)], check=True)
    print(json.dumps({"result": {"worktree": {"path": str(path)}}}))
elif args[:2] == ["orchestration", "worker-start"]:
    (home / "spec").write_text(Path(flag("--spec-file")).read_text())
    where = flag("--worktree")
    path = where[5:] if where.startswith("path:") else str(home / "repo")
    n = len((home / "calls").read_text().splitlines())
    print(json.dumps({"result": {"runId": "run_1", "workspace": "id::" + path, "dispatchId": f"d{n}"}}))
elif args[:2] == ["orchestration", "send"]:
    print("{}")
else:
    sys.exit("fake orca: " + " ".join(args))
"""

# Stands in for both CLIs. While the file "hold" exists it keeps running.
FAKE_AGENT = r"""#!/usr/bin/env python3
import json, os, sys, time
from pathlib import Path
home, args, me = Path(os.environ["FAKE"]), sys.argv[1:], Path(sys.argv[0]).name
with open(home / "calls", "a") as f:
    f.write(json.dumps({"agent": me, "args": args, "cwd": os.getcwd(), "prompt": sys.stdin.read()}) + "\n")
while (home / "hold").exists(): time.sleep(0.05)
if (home / "fail").exists(): sys.exit("out of quota")
if me == "claude":
    print(json.dumps({"result": "All done.", "is_error": False, "permission_denials": [{"tool_name": "Bash", "tool_input": {"command": "rm x"}}]}))
else:
    print(json.dumps({"type": "thread.started", "thread_id": "thread-1"}))
    Path(args[args.index("-o") + 1]).write_text("Codex done.")
"""


class Case(unittest.TestCase):
    ENV = {}

    def setUp(self):
        self.home = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.home)
        self.config = self.home / "config/code-squad"
        self.config.mkdir(parents=True)
        bin_ = self.home / "bin"
        bin_.mkdir()
        for name, text in {"orca": FAKE_ORCA, "claude": FAKE_AGENT, "codex": FAKE_AGENT, "gh": '#!/bin/sh\necho "$PR_STATE"\n'}.items():
            (bin_ / name).write_text(text)
            (bin_ / name).chmod(0o755)
        subprocess.run(["git", "init", "-q", str(self.home / "repo")], check=True)
        subprocess.run(["git", "remote", "add", "origin", "https://example.test/me/shop.git"], cwd=self.home / "repo", check=True)
        (self.home / "brief").write_text("Do the thing.\n")
        self.env = {
            "PATH": f"{bin_}:{os.environ['PATH']}", "HOME": str(self.home), "FAKE": str(self.home), "TMPDIR": str(self.home),
            "XDG_CONFIG_HOME": str(self.home / "config"), "XDG_STATE_HOME": str(self.home / "state"), "PR_STATE": "OPEN", **self.ENV,
        }

    def start(self, role, *flags, code=0):
        done = subprocess.run(
            [str(SKILL / "scripts/start.sh"), role, "--title", "A title", "--brief", str(self.home / "brief"), *flags],
            cwd=self.home / "repo", env=self.env, capture_output=True, text=True)
        self.assertEqual(done.returncode, code, done.stdout + done.stderr)
        return done

    def send(self, role, code=0):
        done = subprocess.run(
            [str(SKILL / "scripts/send.sh"), role, "--title", "Fixes", "--brief", str(self.home / "brief")],
            cwd=self.home / "repo", env=self.env, capture_output=True, text=True)
        self.assertEqual(done.returncode, code, done.stdout + done.stderr)
        return done

    def calls(self):
        return [json.loads(line) for line in (self.home / "calls").read_text().splitlines()]


class InOrca(Case):
    ENV = {"ORCA_SESSION": "1"}

    def worker(self):
        """Flags of the last worker-start."""
        args = [json.loads(line) for line in (self.home / "calls").read_text().splitlines()][-1]
        self.assertEqual(args[:2], ["orchestration", "worker-start"])
        return {a: b for a, b in zip(args, args[1:]) if a.startswith("--")}

    def first_engineer(self, *flags):
        self.start("forge", "--name", "work", *flags)
        return "path:" + str(self.home / "worktrees/work")

    # Defaults

    def test_every_role_has_a_default_and_instructions(self):
        rows = [l.split() for l in (SKILL / "roles.conf").read_text().splitlines() if l and l[0] != "#"]
        self.assertEqual({r[0] for r in rows}, {p.stem for p in (SKILL / "roles").glob("[!_]*.md")})
        self.assertEqual({r[2] for r in rows}, {"claude"})

    def test_first_engineer_gets_a_worktree_the_role_and_the_brief(self):
        where = self.first_engineer()
        worker = self.worker()
        self.assertEqual((worker["--worktree"], worker["--agent"], worker["--effort"]), (where, "claude", "medium"))
        spec = (self.home / "spec").read_text()
        for text in ("# Role: Forge", "# Squad rules", "Do the thing."):
            self.assertIn(text, spec)

    def test_small_uses_the_cheaper_model(self):
        self.first_engineer("--small")
        self.assertEqual(self.worker()["--model"], "claude-sonnet-5-6")
        self.assertIn("no small model", self.start("breaker", "--small", code=2).stderr)

    def test_bad_input_is_refused(self):
        self.start("nobody", code=2)
        (self.home / "brief").write_text("")
        self.start("forge", "--name", "work", code=2)

    def test_a_missing_tool_is_named(self):
        self.env["ORCA_CLI_COMMAND"] = "no-such-orca"
        self.assertIn("no-such-orca", self.start("forge", code=4).stderr)

    # Limits

    def test_a_second_worktree_is_refused_while_the_pr_is_open(self):
        where = self.first_engineer()
        self.assertIn("one request is one PR", self.start("prism", "--name", "other", code=3).stderr)
        self.start("prism", "--worktree", where)

    def test_new_pr_allows_a_second_worktree(self):
        self.first_engineer()
        self.start("prism", "--name", "other", "--new-pr")

    def test_a_role_has_one_session(self):
        where = self.first_engineer()
        refused = self.start("forge", "--worktree", where, code=3).stderr
        self.assertIn("send.sh forge", refused)
        self.start("forge", "--worktree", where, "--replace")

    def test_send_goes_to_the_session_of_the_role(self):
        self.first_engineer()
        self.send("forge")
        args = self.calls()[-1]
        self.assertEqual(args[:2], ["orchestration", "send"])
        self.assertRegex(args[args.index("--to") + 1], r"^dispatch:d\d+$")
        self.assertIn("no prism", self.send("prism", code=3).stderr)

    def test_a_fifth_role_is_refused(self):
        where = self.first_engineer()
        for role in ("prism", "breaker", "atlas"):
            self.start(role, "--worktree", where)
        self.assertIn("already has its 4 roles", self.start("design-critic", "--worktree", where, code=3).stderr)
        self.start("design-critic", "--worktree", where, "--extra-worker")

    def test_a_merged_pr_ends_the_request(self):
        self.first_engineer()
        self.env["PR_STATE"] = "MERGED"
        self.start("forge", "--name", "next")

    # Personal settings

    def test_a_personal_role_line_replaces_only_that_role(self):
        (self.config / "roles.conf").write_text("security-reviewer current antigravity some-model high\n")
        where = self.first_engineer()
        self.assertEqual(self.worker()["--agent"], "claude")
        self.start("security-reviewer", "--worktree", where)
        worker = self.worker()
        self.assertEqual((worker["--agent"], worker["--model"]), ("antigravity", "some-model"))

    def test_a_broken_personal_role_line_is_refused(self):
        for text in ("forge new-child claude\n", "forge new-child claude m high -\n" * 2):
            (self.config / "roles.conf").write_text(text)
            self.assertIn("needs one line for forge", self.start("forge", "--name", "work", code=2).stderr)

    def test_worker_settings_merge_and_stay_out_of_git(self):
        (self.config / "worker-settings.json").write_text('{"enabledPlugins": {"big@store": false}}')
        tree = Path(self.first_engineer()[5:])
        settings = json.loads((tree / ".claude/settings.local.json").read_text())
        self.assertEqual(settings, {"disableClaudeAiConnectors": True, "enabledPlugins": {"big@store": False}})
        self.assertEqual(subprocess.check_output(["git", "status", "--short"], cwd=tree), b"")

    def test_connectors_flag_leaves_settings_alone(self):
        self.start("forge", "--name", "work", "--connectors")
        self.assertEqual(self.worker()["--worktree"], "new-child")

    def test_breaker_gets_the_personal_kit_of_the_repo(self):
        self.start("breaker")
        self.assertNotIn("Test kit", (self.home / "spec").read_text())
        (self.config / "kits/shop").mkdir(parents=True)
        (self.config / "kits/shop/README.md").write_text("kit")
        self.start("breaker", "--replace")
        self.assertIn(str(self.config / "kits/shop"), (self.home / "spec").read_text())


class WithoutOrca(Case):
    ENV = {"CLAUDE_CODE_SESSION_ID": "chat-1"}

    def setUp(self):
        super().setUp()
        (self.home / "bin/orca").unlink()
        for name in ("AUTHOR", "COMMITTER"):
            self.env[f"GIT_{name}_NAME"] = self.env[f"GIT_{name}_EMAIL"] = "test"
        subprocess.run(["git", "commit", "-q", "--allow-empty", "-m", "first"], cwd=self.home / "repo", env=self.env, check=True)

    def flags(self, call):
        return {a: b for a, b in zip(call["args"], call["args"][1:]) if a.startswith("-")}

    def first_engineer(self):
        out = self.start("forge", "--name", "work").stdout
        return next(l.split(" ", 1)[1] for l in out.splitlines() if l.startswith("worktree: "))

    def hold(self, role, *flags):
        """Start a role that keeps running, and wait until its agent is up."""
        (self.home / "hold").touch()
        self.addCleanup(lambda: (self.home / "hold").unlink(missing_ok=True))
        before = len(self.calls())
        process = subprocess.Popen(
            [str(SKILL / "scripts/start.sh"), role, "--title", "A title", "--brief", str(self.home / "brief"), *flags],
            cwd=self.home / "repo", env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        for _ in range(200):
            if len(self.calls()) > before:
                return process
            time.sleep(0.05)
        self.fail("the agent did not start")

    def release(self, *processes):
        (self.home / "hold").unlink()
        for process in processes:
            out, err = process.communicate(timeout=20)
            self.assertEqual(process.returncode, 0, out + err)

    def test_first_engineer_runs_in_a_new_worktree_and_reports(self):
        out = self.start("forge", "--name", "work").stdout
        for text in ("All done.", "status: finished", "Bash", "rm x"):
            self.assertIn(text, out)
        call = self.calls()[-1]
        flags = self.flags(call)
        self.assertEqual((flags["--model"], flags["--effort"], flags["--permission-mode"]), ("claude-opus-5-6", "medium", "auto"))
        for text in ("# Role: Forge", "# Squad rules", "# How to report", "Do the thing."):
            self.assertIn(text, call["prompt"])
        tree = Path(call["cwd"])
        self.assertNotEqual(tree, self.home / "repo")
        self.assertEqual(subprocess.check_output(["git", "branch", "--show-current"], cwd=tree, text=True), "work\n")
        self.assertTrue(json.loads((tree / ".claude/settings.local.json").read_text())["disableClaudeAiConnectors"])
        self.assertEqual(subprocess.check_output(["git", "status", "--short"], cwd=tree), b"")

    def test_send_resumes_the_same_session_in_its_worktree(self):
        where = self.first_engineer()
        first = self.calls()[-1]
        self.assertIn("All done.", self.send("forge").stdout)
        second = self.calls()[-1]
        self.assertEqual(self.flags(second)["--resume"], self.flags(first)["--session-id"])
        self.assertEqual("path:" + second["cwd"], where)
        self.assertEqual(self.flags(second)["--model"], "claude-opus-5-6")
        self.assertIn("no prism", self.send("prism", code=3).stderr)

    def test_limits_apply(self):
        where = self.first_engineer()
        self.assertIn("one session", self.start("forge", "--worktree", where, code=3).stderr)
        self.assertIn("one request is one PR", self.start("prism", "--name", "other", code=3).stderr)
        for role in ("prism", "breaker", "design-critic"):
            self.start(role, "--worktree", where)
        self.assertIn("already has its 4 roles", self.start("security-reviewer", "--worktree", where, code=3).stderr)

    def test_reviewers_run_side_by_side_and_engineers_wait(self):
        where = self.first_engineer()
        one = self.hold("breaker", "--worktree", where)
        two = self.hold("security-reviewer", "--worktree", where)
        self.assertIn("breaker", self.start("prism", "--worktree", where, code=3).stderr)
        self.assertIn("still running", self.send("forge", code=3).stderr)
        self.assertIn("still running", self.send("breaker", code=3).stderr)
        self.release(one, two)
        self.send("forge")

    def test_a_reviewer_waits_for_the_engineer(self):
        where = self.first_engineer()
        engineer = self.hold("prism", "--worktree", where)
        self.assertIn("prism", self.start("breaker", "--worktree", where, code=3).stderr)
        self.release(engineer)
        self.start("breaker", "--worktree", where)

    def test_stopping_the_launcher_stops_the_worker(self):
        where = self.first_engineer()
        process = self.hold("prism", "--worktree", where)
        process.send_signal(signal.SIGTERM)
        process.communicate(timeout=20)
        self.assertNotEqual(process.returncode, 0)
        (self.home / "hold").unlink()
        self.send("prism")

    def test_codex_starts_and_resumes(self):
        (self.config / "roles.conf").write_text("breaker current codex some-model high -\n")
        where = self.first_engineer()
        self.assertIn("Codex done.", self.start("breaker", "--worktree", where).stdout)
        self.assertEqual(self.flags(self.calls()[-1])["--effort"], "high")
        git = str(self.home / "repo/.git")
        for folder in (git, git + "/worktrees/work"):  # without both, Codex cannot commit
            self.assertIn(folder, self.calls()[-1]["args"])
        self.send("breaker")
        self.assertEqual(self.calls()[-1]["agent"], "codex")
        self.assertIn("thread-1", self.calls()[-1]["args"])

    def test_other_agents_and_orca_flags_are_refused(self):
        (self.config / "roles.conf").write_text("breaker current antigravity some-model high -\n")
        self.assertIn("antigravity", self.start("breaker", code=4).stderr)
        self.assertIn("--setup", self.start("forge", "--name", "work", "--setup", "run", code=2).stderr)

    def test_a_failed_worker_is_reported(self):
        (self.home / "fail").touch()
        done = self.start("forge", "--name", "work", code=1)
        self.assertIn("out of quota", done.stdout)
        self.assertIn("status: failed", done.stdout)

    def test_print_starts_nothing(self):
        out = self.start("forge", "--name", "work", "--print").stdout
        self.assertIn("Do the thing.", out)
        self.assertFalse((self.home / "calls").exists())
        self.assertFalse((self.home / "state").exists())

    def test_another_chat_is_another_request(self):
        self.first_engineer()
        self.env["CLAUDE_CODE_SESSION_ID"] = "chat-2"
        self.start("forge", "--name", "other")


if __name__ == "__main__":
    unittest.main()
