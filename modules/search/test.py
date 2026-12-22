"""Fast checks using made-up gdesk responses. No app or open chat is needed."""
import contextlib
import io
import json
from pathlib import Path
import runpy
import subprocess
import unittest
from unittest.mock import patch

module = runpy.run_path(str(Path(__file__).with_name("run")))


def fake_gdesk(command, **kwargs):
    op = command[1:]
    local = {"id": "3", "name": "Codex Blue", "in": "Ghostdesk", "agent": "Codex",
             "status": "done", "title": "Find me", "task": "Review the sample"}
    if op == ["who", "--json"]:
        out = json.dumps([local, {**local, "id": "g7", "name": "Claude Red", "in": "Ghostty", "agent": "Claude"},
                          {**local, "id": "8", "agent": "shell"}, {**local, "id": "9", "task": "Unreachable"}])
    elif op == ["read", "3", "--all"]:
        out = ("old sample\n\x1b[34mCafe\u0301     [test.*]\x1b[0m\nnew sample\nnew sample\n"
               "TOKEN=demo\npassword: demo\nAuthorization: Bearer demo\n")
    elif op == ["read", "g7", "--all"]:
        out = "x" * 300_000 + "Last sample 👋"
    elif op == ["read", "9", "--all"]:
        raise subprocess.TimeoutExpired(command, 1)
    else:
        raise AssertionError(f"Unexpected operation: {op}")
    return subprocess.CompletedProcess(command, 0, out)


@patch("subprocess.run", side_effect=fake_gdesk)
class SearchTests(unittest.TestCase):
    def output(self, *args):
        stream = io.StringIO()
        with contextlib.redirect_stdout(stream):
            module["main"](list(args))
        return stream.getvalue()

    def test_literal_unicode_and_spacing(self, _):
        result = self.output("CAFÉ", "[TEST.*]")
        self.assertIn("Café [test.*]", result)
        self.assertNotIn("\x1b", result)
        self.assertIn("No matches", self.output("[test.+]"))

    def test_filter_order_dedupe_and_limit(self, runner):
        info = json.loads(self.output("--json", "--in", "3", "--limit", "2", "sample"))
        self.assertEqual(info["matches"][0]["lines"], ["Review the sample", "new sample"])
        self.assertNotIn("context", info["matches"][0])
        self.assertEqual(runner.call_count, 2)
        self.assertEqual(self.output("--in", "3", "sample").count("new sample"), 1)

    def test_context_reading_order_and_filters(self, runner):
        result = self.output("--in", "3", "--context", "5", "--limit", "1", "new sample")
        self.assertEqual(result.splitlines()[1:], ["    old sample", "    Café [test.*]", "  > new sample"])
        self.assertEqual(runner.call_count, 2)
        data = self.output("--json", "--in", "3", "--context", "5", "sample")
        self.assertNotIn("demo", data)
        matches = json.loads(data)["matches"][0]
        self.assertEqual(matches["lines"], ["Review the sample", "new sample", "old sample"])
        self.assertEqual(matches["context"][0], {"before": [], "after": []})
        self.assertEqual(matches["context"][1], {"before": ["old sample", "Café [test.*]"], "after": []})
        self.assertEqual(matches["context"][2]["after"][0], "Café [test.*]")

    def test_context_uses_latest_hit_and_caps_neighbors(self, runner):
        def repeated(command, **kwargs):
            if command[1] == "read":
                text = "first\nhit\nignored\nsecond\nhit\n" + "x" * 500 + "\nextra"
                return subprocess.CompletedProcess(command, 0, text)
            return fake_gdesk(command, **kwargs)
        runner.side_effect = repeated
        data = self.output("--json", "--in", "3", "--context", "1", "hit")
        self.assertEqual(json.loads(data)["matches"][0]["context"],
                         [{"before": ["second"], "after": ["x" * 180 + "…"]}])

    def test_context_skips_cut_off_credential(self, runner):
        def long_text(command, **kwargs):
            if command[1] == "read":
                text = "TOKEN=" + "x" * 240_000 + "\nhit"
                return subprocess.CompletedProcess(command, 0, text)
            return fake_gdesk(command, **kwargs)
        runner.side_effect = long_text
        data = self.output("--json", "--in", "3", "--context", "1", "hit")
        self.assertEqual(json.loads(data)["matches"][0]["context"], [{"before": [], "after": []}])
        self.assertEqual(json.loads(self.output("--json", "--in", "3", "xxxxx"))["matches"], [])
        self.assertNotIn("xxxxx", self.output("--data", "--memory-only"))

    def test_partial_chats_and_recent_text(self, _):
        info = json.loads(self.output("--json", "sample"))
        self.assertEqual([c["id"] for c in info["matches"]], ["3", "g7"])
        self.assertEqual(info["partial"], ["g7 (recent text)", "9 (summary only)"])
        self.assertIn("Last sample 👋", info["matches"][1]["lines"][-1])
        self.assertIn("Unreachable", self.output("unreachable"))

    def test_panel_snapshot(self, _):
        data = self.output("--data", "--memory-only")
        self.assertNotIn("demo", data)
        self.assertNotIn("context", json.loads(data)["chats"][0])
        self.assertNotIn("old sample", self.output("--json", "unreachable"))
        self.assertEqual(len(json.loads(data)["chats"]), 3)
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            self.output("--data")  # Old gdesk would save this output to disk.

    def test_empty_query_and_unknown_id(self, _):
        for args in [("  ",), ("--in", "8", "term"), ("--limit", "0", "term"),
                     ("--limit", "21", "term"), ("--context", "-1", "term"), ("--context", "6", "term")]:
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
                self.output(*args)


if __name__ == "__main__":
    unittest.main()
