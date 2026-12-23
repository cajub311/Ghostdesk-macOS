"""Check recent shared edits without inspecting a live chat or Git checkout."""
import contextlib
import io
import json
import runpy
import sys
from unittest.mock import patch, Mock

def chat(n, folder, files):
    return dict(id=str(n), name="Codex Blue", agent="Codex", status="working",
                task="edit", folder=folder, files=files, **{"in": "Ghostdesk"})

def recap(chats, *flags):
    out = io.StringIO()
    def fake(cmd, **kwargs):
        if cmd[0] == "git":
            assert "--attention" not in flags
            return Mock(returncode=0, stdout=" M src/a\n")
        if cmd[1:] == ["who", "--json"]:
            return Mock(returncode=0, stdout=json.dumps(chats))
        if len(cmd) > 1 and cmd[1] in ("check", "read", "reply", "replies"):
            return Mock(returncode=1, stdout="", stderr="")
        assert cmd[1:] == ["who", "--json"]
        return Mock(returncode=0, stdout=json.dumps(chats))

    with patch("subprocess.run", side_effect=fake), patch.object(sys, "argv", ["recap", *flags]), \
         contextlib.redirect_stdout(out):
        runpy.run_path("modules/recap/run")
    return out.getvalue()


chats = [chat(1, "/work", ["src/a", "src/a", "src/b"]),
         chat(2, "/work/src", ["/work/src/a", "./a"]), chat(3, "/other", ["src/b", "src/a"])]
panel = json.loads(recap(chats, "--data"))
assert panel["shared"] == [{"path":"/work/src/a", "who":["Codex Blue #1", "Codex Blue #2"]}]
print("ok    Recap distinguishes duplicate labels, repeated paths and separate worktrees")
assert panel["chats"] == json.loads(recap(chats, "--json"))["chats"]
assert panel["chats"][0]["unsaved"] == 1
print("ok    Recap JSON matches panel data")

assert "No chats reported" in recap(chats, "--attention")
chats.extend([dict(chat(4, "/work", ["src/a"]), status="failed", task="line\n\x1b[31mred"),
              dict(chat(5, "/work", ["src/b"]), status="interrupted"),
              dict(chat("g6", "/work", []), status="needs you"),
              dict(chat(7, "/work", []), status="done", matched=False),
              dict(chat(8, "/work", []), status="needs you", agent="shell")])
attention = json.loads(recap(chats, "--attention", "--json"))
assert [c["id"] for c in attention["chats"]] == ["g6", "4", "5"]
assert attention["shared"] == [] and all(c["unsaved"] is None for c in attention["chats"])
lines = recap(chats, "--attention").splitlines()
assert len(lines) == 3 and "gdesk check g6" in lines[0] and "\x1b" not in lines[1]
print("ok    Recap attention skips Git, shells and working chats, and lists questions before errors")
assert "done (estimated)" in recap(chats)
print("ok    Recap labels apparent completion without a matched log")
