"""Made-up projects in a temp folder of their own, with a pretend app. No real project or open app is looked at."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import unittest

RUN = Path(__file__).with_name("run")


class Copies(unittest.TestCase):
    def setUp(self):
        self.top = Path(os.path.realpath(tempfile.mkdtemp(prefix="gdesk-copies.", dir="/tmp")))
        self.addCleanup(shutil.rmtree, self.top)
        # HOME holds the installed app and git's settings, GHOSTDESK_HOME the open app.
        self.env = {**{k: v for k, v in os.environ.items() if not k.startswith("GIT_")},
                    "HOME": str(self.top), "GHOSTDESK_HOME": str(self.top)}
        (self.top / ".gitconfig").write_text("[user]\nname = t\nemail = t@t\n[init]\ndefaultBranch = main\n")
        self.main = self.top / "proj"
        self.main.mkdir()
        self.git(self.main, "init", "-q")
        (self.main / ".gitignore").write_text(".build/\n")
        self.commit(self.main, "a")

    def git(self, folder, *args):
        return subprocess.run(["git", "-C", str(folder), *args], env=self.env, check=True, capture_output=True, text=True).stdout.strip()

    def commit(self, folder, name, text="x\n"):
        (folder / name).write_text(text)
        self.git(folder, "add", ".")
        self.git(folder, "commit", "-qm", name)
        return self.git(folder, "rev-parse", "HEAD")

    def copy(self, name, *how):
        self.git(self.main, "worktree", "add", "-q", *(how or ("-b", name)), str(self.top / name))
        return self.top / name

    def run_it(self, *args, cwd=None):
        return subprocess.run([sys.executable, str(RUN), *map(str, args)], env=self.env, cwd=cwd or self.main, capture_output=True, text=True)

    def look(self, *args, **kw):
        r = self.run_it("--json", *args, **kw)
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)
        return d, {row["name"]: row for row in d["copies"] + d["branches"]}

    def install(self, project, **more):
        path = self.top / "Applications/Ghostdesk.app/Contents/Info.plist"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(plistlib.dumps({"GhostdeskProject": str(project), **more}))

    def open_app(self, answer):
        """A pretend open app that says one thing to everyone."""
        path = self.top / "gdesk.sock"
        path.unlink(missing_ok=True)
        s = socket.socket(socket.AF_UNIX)
        s.bind(str(path))
        s.listen()
        self.addCleanup(s.close)

        def serve():
            while True:
                try:
                    c, _ = s.accept()
                except OSError:
                    return
                with c:
                    self.asked = json.loads(c.makefile().readline())["op"]
                    c.sendall(json.dumps(answer).encode() + b"\n")
        threading.Thread(target=serve, daemon=True).start()

    def test_merged_branch_with_local_edits_has_work_left(self):
        done, edited = self.copy("done"), self.copy("edited")
        for folder in (done, edited):
            self.commit(folder, folder.name)
            self.git(self.main, "merge", "-q", "--no-edit", folder.name)
        (edited / "a").write_text("changed\n")
        (edited / "new").mkdir()
        (edited / "new/1").touch()
        (edited / "new/2 with space").touch()
        d, rows = self.look()
        self.assertEqual((rows["edited"]["ahead"], rows["edited"]["edits"], rows["edited"]["left"]), (0, 3, True))
        self.assertEqual((rows["done"]["ahead"], rows["done"]["edits"], rows["done"]["left"]), (0, 0, False))
        self.assertEqual(d["copies"][0]["name"], "edited")
        left, nothing = self.run_it().stdout.split("Nothing left")
        self.assertRegex(left, r"Work left\n  edited .*all commits in +3 local edits")
        self.assertIn("done", nothing)

    def test_commits_not_in_and_maybe_in(self):
        new, picked, det = self.copy("new"), self.copy("picked"), self.copy("det", "--detach")
        self.commit(new, "n")
        pick = self.commit(picked, "p")
        self.commit(picked, "q")
        self.commit(self.main, "other")
        self.git(self.main, "cherry-pick", pick)
        self.commit(det, "d")
        _, rows = self.look()
        self.assertEqual((rows["new"]["ahead"], rows["new"]["maybe"], rows["new"]["left"]), (1, 0, True))
        self.assertEqual((rows["picked"]["ahead"], rows["picked"]["maybe"], rows["picked"]["left"]), (2, 1, True))
        self.assertEqual((rows["det"]["branch"], rows["det"]["ahead"]), (None, 1))
        text = self.run_it().stdout
        self.assertIn("2 commits not in, 1 of them maybe already in", text)
        self.assertRegex(text, r"det +no branch +1 commit not in ")

    def test_lead(self):
        side = self.copy("side")
        tip = self.commit(side, "s")
        main = self.git(self.main, "rev-parse", "HEAD")
        d, rows = self.look(cwd=side)
        self.assertEqual((d["lead"], d["project"]), ({"branch": "main", "commit": main, "asked": None}, "proj"))
        self.assertIn(f"compared with main, commit {main}", self.run_it().stdout)
        d, rows = self.look("--into", "side", self.main)
        self.assertEqual((d["lead"]["branch"], d["lead"]["commit"], rows["side"]["ahead"]), ("side", tip, 0))
        self.git(self.main, "tag", "side", main)  # a tag must not stand in for the branch
        self.git(self.main, "tag", "main", tip)
        self.assertEqual(self.look("--into", "side")[0]["lead"]["commit"], tip)
        self.assertEqual(self.look()[0]["lead"], {"branch": "main", "commit": main, "asked": None})
        self.assertIn("No branch or commit called nope", self.run_it("--into", "nope").stderr)
        self.assertIn("is not a git project", self.run_it(self.top).stderr)

    def test_branch_without_a_folder(self):
        self.git(self.main, "branch", "old")
        folder = self.copy("loose")
        self.commit(folder, "l")
        self.git(self.main, "worktree", "remove", str(folder))
        (self.main / ".git/refs/heads/lost").write_text("1" * 40 + "\n")  # its commit is gone
        d, rows = self.look()
        self.assertEqual([(r["name"], r["ahead"], r["folder"]) for r in d["branches"]], [("loose", 1, None), ("lost", None, None)])
        self.assertRegex(self.run_it().stdout, r"Branches with no folder\n  loose .*1 commit not in")

    def test_missing_and_broken_folders(self):
        gone, broken, inside = self.copy("gone"), self.copy("broken"), self.main / ".build/inside"
        self.commit(gone, "g")
        shutil.rmtree(gone)
        (broken / ".git").unlink()
        self.git(self.main, "worktree", "add", "-q", "-b", "inside", str(inside))
        (inside / ".git").unlink()  # git would now answer for the project around it
        shutil.rmtree(self.copy("swapped"))
        self.git(self.top, "init", "-q", "swapped")
        (self.main / ".git/worktrees" / self.copy("bad").name / "HEAD").write_text("junk\n")
        self.copy("fine")
        _, rows = self.look()
        self.assertEqual((rows["gone"]["problem"], rows["gone"]["ahead"]), ("folder is missing", 1))
        for name in ("broken", "inside", "swapped", "bad"):
            self.assertEqual((rows[name]["problem"], rows[name]["edits"], rows[name]["left"]), ("git can't read this folder", None, True), name)
        self.assertEqual((rows["fine"]["problem"], rows["fine"]["left"]), (None, False))
        self.assertIn("folder is missing", self.run_it().stdout)

    def test_a_pass_counts_for_one_commit(self):
        old = self.git(self.main, "rev-parse", "HEAD")
        ran, other = self.copy("ran"), self.copy("other")
        (ran / ".build").mkdir()
        (ran / ".build/passed").write_text(f"{old} 7 0\n{old} 9 0\nnot a pass\n{old[:7]} 5 0\n")
        _, rows = self.look()
        self.assertEqual(rows["ran"]["tested"], [{"checks": 9, "keep": False, "in": "ran"}])
        self.assertIn("tested: 9 checks in ran", self.run_it().stdout)  # same commit, other copy: says where
        (ran / "a").write_text("edited\n")
        self.assertIn("tested: 9 checks, not the edits", self.run_it().stdout)
        self.commit(ran, "later")
        self.commit(other, "o")
        _, rows = self.look()
        self.assertEqual((rows["ran"]["tested"], rows["other"]["tested"]), ([], []))
        self.assertRegex(self.run_it().stdout, r"\n  ran .*tested: unknown")

    def test_installed_and_running(self):
        first = self.git(self.main, "rev-parse", "HEAD")
        side = self.copy("side")
        second = self.commit(side, "s")
        d, _ = self.look()
        self.assertEqual((d["installed"], d["running"]), (None, None))  # no app at all
        # Built before there were stamps, and too old to know the question.
        self.install(side)
        self.open_app({"error": "Unknown command"})
        d, _ = self.look()
        self.assertEqual((d["installed"]["commit"], d["running"]["commit"], self.asked), (None, None, "about"))
        self.assertRegex(self.run_it().stdout, r"Installed +unknown\. .*\nRunning +unknown\. The open app is too old to say\.")
        # The open app is older than the installed one.
        self.install(side, GhostdeskCommit=second, GhostdeskEdits=2)
        self.open_app({"ok": {"commit": first, "edits": 0, "project": str(self.main), "pid": 42}})
        d, _ = self.look()
        self.assertEqual((d["installed"]["commit"], d["installed"]["edits"]), (second, 2))
        self.assertEqual((d["running"]["commit"], d["running"]["edits"], d["running"]["pid"]), (first, 0, 42))
        text = self.run_it().stdout
        self.assertIn(f"Installed  {second[:7]} with 2 local edits. Same commit as side", text)
        self.assertIn(f"Running    {first[:7]} with no local edits. Same commit as proj  (process 42)", text)
        # Neither belongs to some other project.
        self.git(self.top, "init", "-q", "else")
        self.commit(self.top / "else", "e")
        d, _ = self.look(self.top / "else")
        self.assertEqual((d["installed"], d["running"]), (None, None))

    def test_changes_nothing(self):
        edited = self.copy("edited")
        self.commit(edited, "e")
        (edited / "new").touch()
        for folder in (self.main, edited):
            os.utime(folder / "a", (1, 1))  # git would like to note this in its index

        def state():
            files = [p for folder in (self.main, edited) for p in folder.rglob("*") if p.is_file()]
            return {str(p): (p.read_bytes(), p.stat().st_mtime_ns) for p in files}
        before = state()
        self.look()
        self.run_it("--into", "edited")
        self.assertEqual(state(), before)
        self.git(self.main, "status")  # and this test would have noticed
        self.assertNotEqual(state(), before)


if __name__ == "__main__":
    unittest.main()
