"""Tests for skills/code-squad/scripts/start.sh, with a fake `orca` and `gh`. Run: python3 -m unittest discover tests"""
import json
import os
import shutil
import subprocess
import tempfile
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
else:
    sys.exit("fake orca: " + " ".join(args))
"""


class Start(unittest.TestCase):
    def setUp(self):
        self.home = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.home)
        self.config = self.home / "config/code-squad"
        self.config.mkdir(parents=True)
        bin_ = self.home / "bin"
        bin_.mkdir()
        for name, text in {"orca": FAKE_ORCA, "gh": '#!/bin/sh\necho "$PR_STATE"\n'}.items():
            (bin_ / name).write_text(text)
            (bin_ / name).chmod(0o755)
        subprocess.run(["git", "init", "-q", str(self.home / "repo")], check=True)
        subprocess.run(["git", "remote", "add", "origin", "https://example.test/me/shop.git"], cwd=self.home / "repo", check=True)
        (self.home / "brief").write_text("Do the thing.\n")
        self.env = {
            "PATH": f"{bin_}:{os.environ['PATH']}", "HOME": str(self.home), "FAKE": str(self.home), "TMPDIR": str(self.home),
            "XDG_CONFIG_HOME": str(self.home / "config"), "XDG_STATE_HOME": str(self.home / "state"), "PR_STATE": "OPEN",
        }

    def start(self, role, *flags, code=0):
        done = subprocess.run(
            [str(SKILL / "scripts/start.sh"), role, "--title", "A title", "--brief", str(self.home / "brief"), *flags],
            cwd=self.home / "repo", env=self.env, capture_output=True, text=True)
        self.assertEqual(done.returncode, code, done.stdout + done.stderr)
        return done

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
        self.assertRegex(refused, r"--to dispatch:d\d+")
        self.start("forge", "--worktree", where, "--replace")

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


if __name__ == "__main__":
    unittest.main()
