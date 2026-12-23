#!/usr/bin/env python3
"""Carry's rules, tested alone with a fake gdesk: which chats may be carried, the new AI opens beside the old one, and the user's extra words stay whole."""
import importlib.machinery, importlib.util, json, os, sys

CARRY = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "modules/carry/run")
loader = importlib.machinery.SourceFileLoader("carry_run", CARRY)
spec = importlib.util.spec_from_loader("carry_run", loader)
carry = importlib.util.module_from_spec(spec)
loader.exec_module(carry)

bad = 0


def check(name, got, want):
    global bad
    ok = got == want
    bad |= not ok
    print(f"ok    {name}" if ok else f"FAIL  {name}: got {got!r}, wanted {want!r}")


class Fake:
    """Stands in for gdesk: answers find and story, and records each new-chat call."""
    def __init__(self, status):
        self.status, self.news = status, []

    def __call__(self, *args):
        if args[0] == "raw":
            op = json.loads(args[1])["op"]
            if op == "find":
                return json.dumps({"id": 3, "name": "old", "agent": "claude", "status": self.status,
                                   "in": "Ghostdesk", "folder": "/tmp/job"})
            return json.dumps({"requests": ["Fix the menu"], "answers": ["Done."], "files": [], "status": self.status})
        self.news.append(args)
        return "7"


def run_main(status, words):
    fake = Fake(status)
    carry.gdesk = fake
    carry.main(["3", "codex", *words])
    return fake.news


# Problem 2: every status except "working" may be carried, including a future "paused".
for status in ("done", "failed", "interrupted", "needs you", "paused"):
    news = run_main(status, ["hi"])
    check(f"status {status} is carried", len(news), 1)
try:
    run_main("working", ["hi"])
    check("status working is refused", False, True)
except SystemExit:
    check("status working is refused", True, True)

# Problem 1: the new AI is started by `gdesk new`, beside chat 3, in the same folder.
news = run_main("done", ["please", "finish"])
check("new is called as gdesk new", news[0][:2], ("new", "codex"))
check("new opens beside chat 3", news[0][-2:], ("--beside", "3"))
check("new keeps the folder", news[0][news[0].index("--cwd") + 1], "/tmp/job")
check("handover is the job text", news[0][2].startswith("carry-"), True)

# Problem 5: a handover that is too long is cut in the background only; the extra words are last and whole.
big = ["x" * 3000 + " " + str(i) for i in range(60)]
story = {"requests": big, "answers": big, "files": [f"/p/{i}/" + "y" * 200 for i in range(40)], "status": "done", "folder": "/f", "session": "s"}
extra = "ALSO CHECK THE SIDEBAR. " + "z" * 300 + " END-OF-WORDS"
text = carry.handover(story, extra)
check("handover within 24000 characters", len(text) <= carry.LIMIT, True)
check("extra words are the last thing", text.endswith(extra), True)
check("extra words are not cut", extra in text, True)
check("background is marked as cut", carry.CUT in text, True)

sys.exit(1 if bad else 0)
