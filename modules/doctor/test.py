"""Offline checks. Neither gdesk nor an AI command is executed."""
import contextlib
import io
import json
from pathlib import Path
import runpy
import subprocess
import unittest
from unittest.mock import patch

doctor = runpy.run_path(str(Path(__file__).with_name("run")))


class DoctorTests(unittest.TestCase):
    def report(self, rows, *args, error=None, code=0):
        output = io.StringIO()
        payload = rows if isinstance(rows, bytes) else json.dumps(rows).encode()
        result = subprocess.CompletedProcess([], code, payload, b"PRIVATE")
        with patch("subprocess.run", return_value=result, side_effect=error) as run, \
             patch("shutil.which", side_effect=lambda cmd: None if cmd == "agy" else "/PRIVATE/tool"), \
             contextlib.redirect_stdout(output):
            status = doctor["main"](list(args))
        self.assertEqual(run.call_count, 1)
        self.assertEqual(run.call_args.args[0], [str(doctor["GDESK"]), "who", "--json"])
        self.assertNotIn("PRIVATE", output.getvalue())
        return status, json.loads(output.getvalue()) if "--json" in args else output.getvalue()

    def test_matching_and_privacy(self):
        row = dict(agent="Cursor", id="1", name="PRIVATE", task="PRIVATE", folder="/PRIVATE", matched=True)
        rows = [row, dict(row, id="g2", matched=False), dict(row, id="3", agent="OpenCode"),
                dict(row, id="4", agent="shell")]
        status, data = self.report(rows, "--json")
        self.assertEqual(status, 0)
        self.assertEqual(data["connection"], "connected")
        self.assertEqual(data["commands"], dict(claude=True, codex=True, grok=True, agy=False,
                                                opencode=True, **{"cursor-agent": True}))
        self.assertEqual(data["chats"], [
            dict(id="1", agent="Cursor", matched=True, sharedFolder=True),
            dict(id="g2", agent="Cursor", matched=False, sharedFolder=True),
            dict(id="3", agent="OpenCode", matched=True, sharedFolder=False)])
        plain = self.report(rows)[1]
        self.assertIn("#g2 Cursor · session unmatched", plain)
        self.assertIn("Same-folder", plain)

    def test_older_app_and_empty(self):
        rows = [dict(id="1", agent="OpenCode"), dict(id="2", agent="OpenCode", matched="PRIVATE")]
        data = self.report(rows, "--json")[1]
        self.assertTrue(all(c["matched"] is None and not c["sharedFolder"] for c in data["chats"]))
        self.assertIn("No open chats", self.report([])[1])

    def test_connection_failures(self):
        for error, code, state in [(FileNotFoundError("PRIVATE"), 0, "cli-error"),
                                   (subprocess.TimeoutExpired("PRIVATE", 15), 0, "timeout"),
                                   (None, 1, "unreachable")]:
            status, data = self.report(b"PRIVATE", "--json", error=error, code=code)
            self.assertEqual((status, data["connection"], data["chats"]), (1, state, []))
            self.assertIn("commands", data)

    def test_bad_reply(self):
        for rows in (b"PRIVATE", {}, [None], [{"agent": "Cursor", "id": "1\nPRIVATE"}]):
            status, data = self.report(rows, "--json")
            self.assertEqual((status, data["connection"]), (1, "invalid-reply"))


if __name__ == "__main__":
    unittest.main()
