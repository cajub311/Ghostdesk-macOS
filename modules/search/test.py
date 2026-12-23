"""Fast checks using made-up gdesk responses. No app or open chat is needed."""
import contextlib
import io
import json
import os
import shutil
import sqlite3
import tempfile
import time
from pathlib import Path
import runpy
import subprocess
import sys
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


def write_jsonl(path, *rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in rows))


class PastTests(unittest.TestCase):
    def setUp(self):
        self.home = Path(tempfile.mkdtemp(prefix="past-"))
        self.old = os.environ.get("GHOSTDESK_LOGS")
        os.environ["GHOSTDESK_LOGS"] = str(self.home)
        self.cwd = str(self.home / "work")
        Path(self.cwd).mkdir()
        self.ids = {
            "claude": "aaaaaaaa-0000-4000-8000-000000000001",
            "codex": "aaaaaaaa-0000-4000-8000-000000000002",
            "grok": "aaaaaaaa-0000-4000-8000-000000000003",
            "cursor": "aaaaaaaa-0000-4000-8000-000000000004",
            "agy": "aaaaaaaa-0000-4000-8000-000000000005",
            "opencode": "ses_pasttest1",
            "old": "aaaaaaaa-0000-4000-8000-000000000099",
            "tool": "aaaaaaaa-0000-4000-8000-000000000098",
        }
        write_jsonl(self.home / ".claude/projects/demo" / (self.ids["claude"] + ".jsonl"),
                    {"type": "user", "cwd": self.cwd, "message": {"content": 'Please fix the "menu" café'}},
                    {"type": "assistant", "message": {"content": [{"type": "thinking", "thinking": "secret menu"},
                                                                  {"type": "text", "text": "The menu fix is ready."}]}},
                    {"type": "user", "message": {"content": [{"type": "tool_result", "content": "menu fix in tool output"}]}})
        write_jsonl(self.home / ".codex/sessions/2026/01/01" / f"rollout-2026-01-01T00-00-00-{self.ids['codex']}.jsonl",
                    {"type": "session_meta", "payload": {"cwd": self.cwd, "source": "cli"}},
                    {"type": "response_item", "payload": {"type": "message", "role": "developer",
                                                          "content": [{"type": "input_text", "text": "system menu fix"}]}},
                    {"type": "event_msg", "payload": {"type": "user_message", "message": "Codex menu fix please"}},
                    {"type": "event_msg", "payload": {"type": "agent_message", "message": "Codex applied the menu fix."}},
                    {"type": "response_item", "payload": {"type": "function_call_output", "output": "menu fix in a tool"}})
        grok = self.home / ".grok/sessions/%2Ftmp" / self.ids["grok"]
        write_jsonl(grok / "chat_history.jsonl",
                    {"type": "system", "content": "system menu fix"},
                    {"type": "user", "content": "<user_query>Grok menu fix</user_query>"},
                    {"type": "assistant", "content": "Grok finished the menu fix."},
                    {"type": "tool_result", "content": "menu fix tool"})
        (grok / "summary.json").write_text(json.dumps({"info": {"cwd": self.cwd}}))
        write_jsonl(self.home / ".cursor/projects/a/agent-transcripts" / self.ids["cursor"] / (self.ids["cursor"] + ".jsonl"),
                    {"role": "user", "message": {"content": [{"type": "text", "text": "Cursor menu fix"}]}},
                    {"role": "assistant", "message": {"content": [{"type": "text", "text": "Cursor menu fix done."},
                                                                  {"type": "tool_use", "name": "Read", "input": {"path": "menu fix"}}]}})
        (self.home / ".cursor/chats/hash" / self.ids["cursor"]).mkdir(parents=True)
        (self.home / ".cursor/chats/hash" / self.ids["cursor"] / "meta.json").write_text(json.dumps({"cwd": self.cwd}))
        write_jsonl(self.home / ".gemini/antigravity-cli/brain" / self.ids["agy"] / ".system_generated/logs/transcript.jsonl",
                    {"type": "SYSTEM_MESSAGE", "content": "system menu fix"},
                    {"type": "USER_INPUT", "content": "<USER_REQUEST>Agy menu fix</USER_REQUEST>"},
                    {"type": "PLANNER_RESPONSE", "content": "Agy menu fix done."},
                    {"type": "GENERIC", "content": "menu fix tool output"})
        db = self.home / ".local/share/opencode/opencode.db"
        db.parent.mkdir(parents=True)
        now = int(time.time() * 1000)
        con = sqlite3.connect(db)
        con.execute("create table session_v2(id text, title text, directory text, time_updated integer, parent_id text, time_archived integer)")
        con.execute("create table session_message(id text, session_id text, type text, seq integer, data text)")
        con.execute("create table session_part(message_id text, session_id text, ordinal integer, type text, data text)")
        con.execute("insert into session_v2 values(?,?,?,?,null,null)", (self.ids["opencode"], "t", self.cwd, now))
        con.execute("insert into session_message values(?,?,?,?,?)",
                    ("m1", self.ids["opencode"], "user", 1, json.dumps({"text": "OpenCode menu fix"})))
        con.execute("insert into session_message values(?,?,?,?,?)",
                    ("m2", self.ids["opencode"], "assistant", 2, json.dumps({"content": [{"type": "text", "text": "OpenCode menu fix done."}]})))
        con.execute("insert into session_part values(?,?,?,?,?)",
                    ("m2", self.ids["opencode"], 1, "tool", json.dumps({"text": "menu fix tool"})))
        con.commit()
        con.close()
        old = self.home / ".claude/projects/demo" / (self.ids["old"] + ".jsonl")
        write_jsonl(old, {"type": "user", "cwd": self.cwd, "message": {"content": "ancient menu fix"}})
        os.utime(old, (time.time() - 40 * 86400, time.time() - 40 * 86400))
        write_jsonl(self.home / ".claude/projects/demo" / (self.ids["tool"] + ".jsonl"),
                    {"type": "user", "cwd": self.cwd, "message": {"content": "unrelated request"}},
                    {"type": "user", "message": {"content": [{"type": "tool_result", "content": "hidden menu fix"}]}})
        secret = self.home / ".claude/projects/demo/bbbbbbbb-0000-4000-8000-000000000001.jsonl"
        write_jsonl(secret, {"type": "user", "cwd": self.cwd, "message": {"content": "token=abc menu fix\x1b[31m"}})
        escaped = self.home / ".claude/projects/demo/cccccccc-0000-4000-8000-000000000001.jsonl"
        escaped.parent.mkdir(parents=True, exist_ok=True)
        escaped.write_text(json.dumps({"type": "user", "cwd": self.cwd,
                                       "message": {"content": 'quote "menu fix" and café'}}, ensure_ascii=True) + "\n")

    def tearDown(self):
        if self.old is None:
            os.environ.pop("GHOSTDESK_LOGS", None)
        else:
            os.environ["GHOSTDESK_LOGS"] = self.old
        shutil.rmtree(self.home, ignore_errors=True)

    def output(self, *args):
        stream = io.StringIO()
        with contextlib.redirect_stdout(stream):
            module["main"](list(args))
        return stream.getvalue()

    def test_past_finds_each_ai_and_skips_tools(self):
        data = json.loads(self.output("--past", "--json", "menu fix"))
        ids = {hit["id"] for hit in data["matches"]}
        self.assertTrue({self.ids[k] for k in ("claude", "codex", "grok", "cursor", "agy", "opencode")} <= ids)
        self.assertNotIn(self.ids["old"], ids)
        self.assertNotIn(self.ids["tool"], ids)
        text = self.output("--past", "menu fix")
        self.assertIn("gdesk resume " + self.ids["claude"], text)
        self.assertIn(self.cwd, text)
        self.assertNotIn("tool output", text)
        self.assertNotIn("system menu fix", text)
        self.assertNotIn("secret menu", text)

    def test_past_options_escape_and_clean(self):
        only = json.loads(self.output("--past", "--json", "--ai", "codex", "menu fix"))
        self.assertEqual([hit["ai"] for hit in only["matches"]], ["Codex"])
        limited = json.loads(self.output("--past", "--json", "--limit", "1", "menu fix"))
        self.assertEqual(len(limited["matches"]), 1)
        quoted = self.output("--past", 'quote "menu fix"')
        self.assertIn("cccccccc-0000-4000-8000-000000000001", quoted)
        cafe = self.output("--past", "café")
        self.assertIn(self.ids["claude"], cafe)
        cleaned = self.output("--past", "--json", "token=abc")
        self.assertEqual(json.loads(cleaned)["matches"], [])
        self.assertNotIn("\x1b", self.output("--past", "menu fix"))
        days = json.loads(self.output("--past", "--json", "--days", "60", "ancient"))
        self.assertEqual(days["matches"][0]["id"], self.ids["old"])
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            self.output("--past", "--ai", "nope", "menu")

    def test_request_skips_blank_and_wordless_lines(self):
        write_jsonl(self.home / ".claude/projects/demo/dddddddd-0000-4000-8000-000000000001.jsonl",
                    {"type": "user", "cwd": self.cwd, "message": {"content": "\n  \n```\nmenu fix pasted\n```"}})
        data = json.loads(self.output("--past", "--json", "--ai", "claude", "pasted"))
        self.assertEqual(data["matches"][0]["request"], "menu fix pasted")

    def test_escapes_emoji_and_chunk_edges(self):
        base = self.home / ".claude/projects/demo"
        backslash = {"type": "user", "cwd": self.cwd, "message": {"content": "path C:\\menu\\fix done"}}
        write_jsonl(base / "eeeeeeee-0000-4000-8000-000000000001.jsonl", backslash)
        self.assertIn("eeeeeeee-0000-4000-8000-000000000001", self.output("--past", "C:\\menu\\fix"))
        wave = {"type": "user", "cwd": self.cwd, "message": {"content": "wave \U0001F44B menu fix"}}
        write_jsonl(base / "eeeeeeee-0000-4000-8000-000000000002.jsonl", wave)
        self.assertIn("eeeeeeee-0000-4000-8000-000000000002", self.output("--past", "\U0001F44B"))
        self.assertIn("eeeeeeee-0000-4000-8000-000000000002", self.output("--past", "--json", "\U0001F44B menu").replace(" ", ""))
        # Put the emoji's JSON escape across the 4,000,000-byte read boundary.
        def line(pad):
            return json.dumps({"type": "user", "cwd": self.cwd, "message": {"content": "x" * pad + "\U0001F44B edge fix"}}) + "\n"
        offset = line(0).index("\\ud83d")
        edge = base / "eeeeeeee-0000-4000-8000-000000000003.jsonl"
        edge.write_text(line(4_000_000 - 5 - offset) + line(10))
        self.assertIn("eeeeeeee-0000-4000-8000-000000000003", self.output("--past", "\U0001F44B edge"))

    def test_searching_hint_only_on_a_terminal(self):
        past = module["past"]
        class Terminal(io.StringIO):
            def isatty(self):
                return True
        with patch.object(sys, "stderr", Terminal()) as err:
            past.hint()
        self.assertEqual(err.getvalue(), "Searching saved conversations…\n")
        with contextlib.redirect_stderr(io.StringIO()) as quiet:
            past.hint()
        self.assertEqual(quiet.getvalue(), "")
        slow = lambda *args, **kwargs: (time.sleep(1.2), ([], ""))[1]
        with patch.object(past, "find_hits", side_effect=slow), patch.object(sys, "stderr", Terminal()) as err:
            self.output("--past", "menu")
        self.assertIn("Searching saved conversations…", err.getvalue())


if __name__ == "__main__":
    unittest.main()
