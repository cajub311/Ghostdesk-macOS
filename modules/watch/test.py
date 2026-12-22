"""Simulated gdesk who snapshots. No app, chat access or real sleeps."""
import contextlib
import io
import json
from pathlib import Path
import runpy
import subprocess
import unittest
from unittest.mock import patch

main = runpy.run_path(str(Path(__file__).with_name("run")))["main"]
ONE = dict(id="3", agent="Codex", status="working", task="sample", files=[])
TWO = dict(ONE, id="g42", agent="Cursor")


class WatchTests(unittest.TestCase):
    def setUp(self):
        self.elapsed = 0
        self.rows = [[ONE, TWO]]
        self.calls = []

        def lookup(cmd, **kw):
            self.assertEqual(cmd[1:], ["who", "--json"])
            self.calls.append(kw["timeout"])
            rows = self.rows.pop(0)
            if isinstance(rows, Exception):
                raise rows
            return subprocess.CompletedProcess(cmd, 0, json.dumps(rows))

        for target, effect in [("subprocess.run", lookup), ("time.monotonic", lambda: self.elapsed),
                               ("time.sleep", lambda wait: setattr(self, "elapsed", self.elapsed + wait))]:
            stub = patch(target, side_effect=effect)
            stub.start()
            self.addCleanup(stub.stop)

    def result(self, *args):
        with contextlib.redirect_stdout(io.StringIO()) as output:
            main(list(args))
        return output.getvalue()

    def test_batch_and_deduplicate(self):
        self.rows.append([dict(ONE, task="edited", files=["project/test"]), dict(TWO, status="done")])
        self.assertEqual(json.loads(self.result("g42", "3", "g42", "--json")), [
            dict(id="g42", status="done", changed=["status"]),
            dict(id="3", status="working", changed=["task", "files"])])
        self.assertEqual((self.elapsed, len(self.calls)), (3, 2))

    def test_recent_files_only_and_no_path_disclosure(self):
        self.rows += [[dict(ONE, title="new title")], [dict(ONE, files=["private"])]]
        self.assertEqual(self.result("3"), "#3  working  ·  changed files\n")
        self.assertEqual(self.elapsed, 6)

    def test_already_ready(self):
        self.assertEqual(self.result("3", "--until", "done", "--until", "working"), "#3  working\n")
        self.assertEqual((self.elapsed, len(self.calls)), (0, 1))

    def test_until_ignores_nonmatches(self):
        self.rows += [[dict(ONE, task="updated")], [dict(ONE, status="needs you")]]
        self.assertIn("#3  needs you", self.result("3", "--until", "needs you", "--interval", "2"))
        self.assertEqual(self.elapsed, 4)

    def test_deadline_ignores_unselected_chats(self):
        self.rows += [[ONE, dict(TWO, status="done")]]
        with self.assertRaisesRegex(SystemExit, "No match"):
            self.result("3", "--timeout", "5")
        self.assertEqual((self.calls, self.elapsed), ([5, 2], 5))

    def test_missing_shell_and_failed_lookup(self):
        for response, message in [([], "#3"), ([dict(ONE, agent="shell")], "#3"),
                                  ([{"id": "3"}], "details"), (subprocess.TimeoutExpired([], 2), "timed out")]:
            self.rows = [[ONE], response]
            with self.assertRaisesRegex(SystemExit, message):
                self.result("3")

    def test_bad_input_no_requests(self):
        for args in [(), ("blue",), ("3;command",), ("3", "--until", "oops"),
                     ("3", "--timeout", "inf"), ("3", "--interval", "0"), ("3", "--timeout", "3601")]:
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
                self.result(*args)
        self.assertFalse(self.calls)


if __name__ == "__main__":
    unittest.main()
