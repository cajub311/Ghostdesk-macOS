#!/usr/bin/env python3
"""A newer Ghostdesk on disk: the menu says so, gdesk about says so, and restart keeps what a quit would keep."""
import json, os, plistlib, shutil, signal, subprocess, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import APP, Copy, ask, check, done, event, running, status, until, who
import keep

SRC = os.path.dirname(os.path.dirname(os.path.dirname(APP)))
ITEM = "Newer Version Ready: Restart Ghostdesk…"
LOGS = '#!/bin/zsh\nexec 3>>$1\necho working\nsleep 99'


class Held:
    def __init__(self, pid):
        self.pid = pid
    def poll(self):
        return None if running(self.pid) else 0
    def terminate(self):
        if running(self.pid):
            os.kill(self.pid, signal.SIGTERM)
    def wait(self, t):
        until(lambda: not running(self.pid), t)


class Bundle(Copy):
    """A hidden copy started from an app bundle in the test folder, not from dist and never from ~/Applications."""
    def __init__(self, stays=True, space=" home"):
        super().__init__(stays)
        spaced = self.home + space
        os.rename(self.home, spaced)
        self.home = keep.HOME = spaced
        self.env["GHOSTDESK_HOME"] = spaced
        self.env["GHOSTDESK_LOGS"] = spaced + "/ai"
        self.bundle = self.home + "/Ghost desk.app"
        shutil.copytree(SRC, self.bundle, symlinks=True)
        self.exe = self.bundle + "/Contents/MacOS/Ghostdesk"
    def launch(self):
        return subprocess.Popen([self.exe], env=self.env, stdout=open(self.home + "/log", "a"), stderr=subprocess.STDOUT)


def plist():
    with open(BundleCopy.bundle + "/Contents/Info.plist", "rb") as f:
        return plistlib.load(f)

def swap(commit=None, built=None):
    path = BundleCopy.bundle + "/Contents/Info.plist"
    info = plist()
    if commit is not None:
        info["GhostdeskCommit"] = commit
    if built is not None:
        info["GhostdeskBuilt"] = built
    with open(path, "wb") as f:
        plistlib.dump(info, f)
    subprocess.run(["codesign", "--force", "--sign", "-", BundleCopy.bundle], capture_output=True)

def menu():
    return ask("test-newer")

def about():
    try:
        return ask("about")
    except (OSError, ValueError, KeyError, TypeError):
        return None

def follow(c, first):
    """The old copy has quit; wait for the one restart started."""
    until(lambda: c.app.poll() is not None, 12)
    pid = until(lambda: (a := about()) and a.get("pid") not in (None, first) and a["pid"], 15)
    time.sleep(1)
    c.app = Held(pid)
    return pid

def chats_ok(c):
    return sorted(p["id"] for w in ask("test-state")["windows"] for p in w["panes"] if p["kind"] == "chat")

def saved(c):
    try:
        return json.load(open(c.home + "/last-chats.json"))
    except (OSError, ValueError):
        return None


BundleCopy = None

def kept():
    global BundleCopy
    with Bundle() as c:
        BundleCopy = c
        until(lambda: c.info(1))
        ask("send", to="1", text="me=$$; echo held$((40+2)); sleep 80 &")
        until(lambda: "held42" in ask("read", to="1"))
        ask("name", to="1", text="Maps")
        began = plist()
        first = ask("about")["pid"]
        said = menu()
        check("no newer item while the app on disk is this one", ITEM in said["menu"], False)
        check("gdesk about is quiet about a newer one", "newer" in c.gdesk("about").lower(), False)
        swap(commit="0" * 40)
        said = menu()
        check("the menu offers a restart after the commit on disk changes", ITEM in said["menu"])
        check("gdesk about says a newer one is installed", "newer Ghostdesk is installed" in c.gdesk("about"))
        check("restart with chats kept says they keep running", "keep running" in said["ask"][1] and "come back" in said["ask"][1])
        ask("test-newer", text="cancel")
        check("cancel leaves this copy running", running(first) and "held42" in ask("read", to="1"))
        ask("test-newer", text="choose")
        pid = follow(c, first)
        check("restart starts one new copy", pid != first and running(pid) and not running(first))
        check("the chat comes back in place", bool(until(lambda: "held42" in ask("read", to="1"))))
        ask("send", to="1", text="[[ $me == $$ ]] && echo same$((1+1))")
        check("the same shell", bool(until(lambda: "same2" in ask("read", to="1"))))
        check("the name a quit would save is still there", "Maps" in str(who()))
        check("the new copy is the one on disk", ask("about")["commit"], "0" * 40)
        check("the menu is quiet again", ITEM in menu()["menu"], False)
        second = c.launch()
        try:
            check("a second copy still steps aside", until(lambda: second.poll() is not None, 12) and second.returncode, 1)
        finally:
            if second.poll() is None:
                second.kill()
        check("only one copy uses the folder", running(pid))
        now = plist()
        swap(built=(now.get("GhostdeskBuilt") or "then") + "-later")
        check("a new build date is enough", ITEM in menu()["menu"])
        swap(commit=now.get("GhostdeskCommit") or "", built=now.get("GhostdeskBuilt") or "")
        check("putting the stamp back hides it", ITEM in menu()["menu"], False)


def ending():
    global BundleCopy
    with Bundle(stays=False, space="-home") as c:
        BundleCopy = c
        folder = c.home + "/ai/.codex/sessions/2026/01/01"
        os.makedirs(folder, exist_ok=True)
        sid = "01a00000-0000-7000-8000-000000000001"
        log = f"{folder}/rollout-2026-01-01T00-00-00-{sid}.jsonl"
        open(log, "w").write(json.dumps(dict(type="session_meta", payload=dict(id=sid, cwd=c.home))) + "\n" + event("task_started"))
        ai = int(ask("new", run=f"{c.ai('codex', LOGS)} {log}"))
        until(lambda: status(ai) == "working", 12)
        until(lambda: saved(c) == [sid], 12)
        swap(commit="1" * 40)
        said = menu()
        check("without keep, restart says the working chats would end", said["ask"][1], "1 chat is working and would end.")
        check("Cancel is the default", said["buttons"][0], "Cancel")
        first = ask("about")["pid"]
        ask("test-newer", text="choose")
        pid = follow(c, first)
        check("restart without keep still starts one copy", pid != first and running(pid))
        check("the working chat did not stay", str(ai) in who(), False)
        check("Ghostdesk opened a chat again", bool(chats_ok(c)))
        check("last-chats.json still lists the conversation", saved(c), [sid])
        check("Chat Reopen can still find it", sid in c.gdesk("history", "--last"))


kept()
ending()
done()
