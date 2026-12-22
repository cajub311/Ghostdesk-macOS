"""Offline checks with synthetic gdesk who responses."""
from contextlib import redirect_stdout, redirect_stderr
import io
import json
from pathlib import Path
import runpy
import subprocess
import unittest
from unittest.mock import patch

main = runpy.run_path(str(Path(__file__).with_name("run")))["main"]


def chat(cid, folder, files, agent="Codex", color="Blue", me=False):
    return dict(id=cid, name=f"{agent} {color}", agent=agent, color=color, me=me,
                folder=folder, files=files, status="working", task="private", **{"in": "Ghostdesk"})


CHATS = [
    chat("2", "/project", ["src/a", "./src/a", "src/b", "docs/Cafe\u0301.md"], me=True),
    chat("g8", "/project/src", ["a", "/project/src/a"], "Cursor", "Pink"),
    chat("20", "/other", ["src/a", "src/b"]),
    chat("4", "/project", ["src/b"], "shell"),
    chat("5", "", ["src/b"]),
    chat("6", "", ["src/b"]),
]


def invoke(*args, chats=CHATS):
    out = io.StringIO()
    with patch("subprocess.run") as run, redirect_stdout(out):
        run.return_value.stdout = json.dumps(chats)
        main(list(args))
        run.assert_called_once()
        cmd = run.call_args.args[0]
        assert Path(cmd[0]).name == "gdesk" and cmd[1:] == ["who", "--json"]
    return out.getvalue()


def rows(*args, **kw):
    return json.loads(invoke("--json", *args, **kw))


class Files(unittest.TestCase):
    def test_overlap(self):
        results = rows("--shared")
        self.assertEqual([r["path"] for r in results], ["/project/src/a"])
        self.assertEqual([c["id"] for c in results[0]["chats"]], ["2", "g8"])
        self.assertTrue(results[0]["shared"])
        self.assertEqual(rows()[0], results[0])
        self.assertNotIn("private", invoke("--json"))

    def test_unknown_folder(self):
        hits = rows("src/b")
        self.assertEqual([r["path"] for r in hits if r["absolute"]], ["/other/src/b", "/project/src/b"])
        self.assertEqual(len([r for r in hits if not r["absolute"]]), 2)
        self.assertIn("folder unknown", invoke("--in", "5"))

    def test_filters_keep_collaborators(self):
        for label in ("me", "2", "#g8", "pink", "cursor Pink"):
            self.assertEqual(rows("PROJ", "--in", label, "src/A"), rows("--shared"))
        self.assertEqual(rows("--in", "20", "--shared"), [])
        self.assertEqual(len(rows("CAFÉ")), 1)
        self.assertEqual(rows("*.swift"), [])

    def test_exact_target(self):
        for label in ("blue", "", "4", "9999", "g"):
            with self.assertRaisesRegex(SystemExit, "chat number"):
                invoke("--in", label)

    def test_safe_output(self):
        bad = chat("3", "/project", ["a\n\x1b[0m\u202e"], "OpenCode", "Blue\r")
        text = invoke(chats=[bad])
        self.assertEqual(len(text.splitlines()), 2)
        self.assertNotRegex(text, "[\x1b\r\u202e]")
        self.assertEqual(rows(chats=[bad])[0]["path"], "/project/" + bad["files"][0])

    def test_home_paths_and_no_chats(self):
        with patch.dict("os.environ", HOME="/mock"):
            self.assertEqual(rows("~/foo", chats=[chat("3", "/", ["~/foo"])])[0]["path"], "/mock/foo")
        self.assertEqual(rows(chats=[]), [])

    def test_errors(self):
        with patch("subprocess.run", side_effect=subprocess.TimeoutExpired("who", 10)):
            with self.assertRaisesRegex(SystemExit, "gdesk who"):
                main([])
        with self.assertRaisesRegex(SystemExit, "gdesk who"):
            invoke(chats=[{}])
        with patch("subprocess.run") as run, redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            main(["--shar"])
        run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
