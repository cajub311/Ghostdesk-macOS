#!/usr/bin/env python3
"""Chats outlive the app: a hidden copy of its own is started, stopped and started again. Also holds the test helpers."""
import shlex
import json, os, shutil, signal, socket, subprocess, sys, tempfile, time

CTRL, CMD = 1 << 18, 1 << 20
HOME = os.environ.get("GHOSTDESK_HOME", "")
APP = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "dist/Ghostdesk.app/Contents/MacOS/Ghostdesk")
bad = 0

def ask(op, **kw):
    s = socket.socket(socket.AF_UNIX)
    s.settimeout(20)
    s.connect(HOME + "/gdesk.sock")
    s.sendall(json.dumps({"op": op, **kw}).encode() + b"\n")
    data = b""
    while chunk := s.recv(65536):
        data += chunk
    r = json.loads(data)
    return r.get("ok", r)

def check(name, got, want=True):
    global bad
    bad |= got != want
    print(f"ok    {name}" if got == want else f"FAIL  {name}: got {str(got)[-300:]!r}, wanted {want!r}")

def until(f, seconds=6):
    end = time.time() + seconds
    while time.time() < end:
        if v := f():
            return v
        time.sleep(0.1)
    return f()

# One line of a pretend Codex log, and what Ghostdesk says about a chat
def event(kind, **more):
    return json.dumps({"type": "event_msg", "payload": {"type": kind, **more}}) + "\n"
def who():
    return {c["id"]: c for c in ask("who") if c["in"] == "Ghostdesk"}
def status(i):
    return who().get(str(i), {}).get("status")
def state(i):
    return next(p for w in ask("test-state")["windows"] for p in w["panes"] if p["id"] == i)

def done():
    sys.exit(bad)

def running(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False

class Copy:
    """A hidden Ghostdesk with its own folder. `with Copy() as c:` leaves nothing behind, except the folder when a check failed."""
    def __init__(self, keep=True):
        global HOME
        self.home = HOME = tempfile.mkdtemp(prefix="gdesk.", dir="/tmp")
        out = ("DESK_PANE", "CODEX_THREAD_ID", "OPENCODE_SESSION_ID", "GHOSTDESK_KEEP") # who runs the test is not part of it
        self.env = {**{k: v for k, v in os.environ.items() if k not in out}, "GHOSTDESK_HOME": HOME, "GHOSTDESK_QUIET": "1",
                    "GHOSTDESK_LOGS": HOME + "/ai", **({"GHOSTDESK_KEEP": "1"} if keep else {})}
        os.makedirs(HOME + "/ai/bin")
        self.seen = {}
    def launch(self):
        return subprocess.Popen([APP], env=self.env, stdout=open(self.home + "/log", "a"), stderr=subprocess.STDOUT)
    def start(self):
        if os.path.exists(self.home + "/gdesk.sock"):
            os.unlink(self.home + "/gdesk.sock")
        self.app = self.launch()
        until(lambda: os.path.exists(self.home + "/gdesk.sock"), 15)
        time.sleep(2)
        return self.app
    def stop(self):
        self.app.terminate()
        self.app.wait(10)
    def info(self, i):
        try:
            self.seen[i] = json.load(open(f"{self.home}/keep/{i}.json"))
            return self.seen[i]
        except (OSError, ValueError):
            return None
    def ai(self, name, script):
        """A pretend AI: a script with an AI's name."""
        path = f"{self.home}/ai/bin/{name}"
        with open(path, "w") as f:
            f.write(script)
        os.chmod(path, 0o755)
        return path
    def gdesk(self, *args):
        """What a gdesk command says, good or bad."""
        r = subprocess.run([os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk", *map(str, args)],
                           env=self.env, capture_output=True, text=True, timeout=60)
        return (r.stdout + r.stderr).strip()
    def __enter__(self):
        self.start()
        return self
    def __exit__(self, *problem):
        self.stop()
        for f in os.listdir(self.home + "/keep") if os.path.isdir(self.home + "/keep") else []:
            if f.endswith(".json"):
                self.info(f[:-5])
        for i in self.seen.values(): # exact numbers this copy started
            if running(i["holder"]):
                os.kill(i["holder"], signal.SIGTERM)
        until(lambda: not any(running(i["holder"]) or running(i["shell"]) for i in self.seen.values()))
        if bad or problem[0]:
            print("left for a look:", self.home)
        else:
            time.sleep(0.5) # a shell saves its history last
            shutil.rmtree(self.home, ignore_errors=True)

def main():
    with Copy() as c:
        chats(c)

def chats(c):
    info, holders = c.info, []
    def read(i):
        return ask("read", to=str(i))
    def say(i, line, expect):
        ask("send", to=str(i), text=line)
        return bool(until(lambda: expect in read(i)))
    check("chat runs under a holder", bool(until(lambda: info(1))))
    check("typing works", say(1, "echo in$((40+2)); me=$$", "in42"))
    shell = info(1)["shell"]
    holders.append(info(1)["holder"])
    check("the shell knows its terminal", say(1, "tty", info(1)["tty"]))
    cwd = lambda: next(q["cwd"] for w in ask("test-state")["windows"] for q in w["panes"] if q["id"] == 1)
    ask("send", to="1", text=f"cd {HOME}")
    check("the window still learns the folder", bool(until(lambda: cwd().endswith(os.path.basename(HOME)))))
    os.makedirs(HOME + "/bin", exist_ok=True)
    with open(HOME + "/bin/codex", "w") as f:  # a pretend AI
        f.write(f"#!/bin/zsh\n{shlex.quote(os.path.dirname(APP))}/../../../../gdesk who > {HOME}/mine\nsleep 30\n")
    os.chmod(HOME + "/bin/codex", 0o755)
    ai = int(ask("new", run=HOME + "/bin/codex"))
    mine = lambda: os.path.exists(HOME + "/mine") and "(you)" in open(HOME + "/mine").read()
    check("an AI in a kept chat knows which chat it is", bool(until(mine, 12)))
    until(lambda: info(ai))
    holders.append(info(ai)["holder"])
    ask("close", to=str(ai))
    ask("send", to="1", text=f"(i=0; while :; do i=$((i+1)); echo $i > {HOME}/count; sleep .2; done) &")
    ask("send", to="1", text="printf '\\e_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\\e\\\\'; read -t 1 -k 6 r; echo \"image:${#r}\"")
    check("inline images are off", bool(until(lambda: "image:0" in read(1))))
    passed, again = ask("test-screen", text="a\x1bP1000pb\x1b[6nc\x1b]0;T\x07d")
    check("tmux control mode cannot start", passed, "a\x1bP1000~b\x1b[6nc\x1b]0;T\x07d")
    check("a new window is not asked old questions", "[6n" in again or "P1000" in again, False)
    for sneaky in ("\x1b\x1bP1000p", "\x1b[\x1bP1000p", "\x1b]0;x\x1bP1000p", "\x1bP\x071000p", "\x1bPq#\x1bP01000;1p"):
        check(f"tmux mode cannot sneak in {sneaky!r}", "1000p" in ask("test-screen", text=sneaky)[0] or "1000;1p" in ask("test-screen", text=sneaky)[0], False)
    once = "A\x07B\x1b]52;c;aGk=\x07C\x1b]9;ping\x1b\\D\x1b]777;notify;a;b\x07E\x1bP+q544e\x1b\\F\x1b_Ga=q;xx\x1b\\G\x1b]0;Title\x07"
    passed, again = ask("test-screen", text=once)
    check("the window gets everything the first time", passed, once)
    check("bells, clipboard writes and notices do not happen twice", again, "ABCDEFG\x1b]0;Title\x07")
    # A big paste into a chat that is printing hard must not lock the two ends against each other.
    paste = "".join(f"line {i} " + "x" * 60 + "\n" for i in range(3000))
    ask("send", to="1", text=f"(for i in {{1..4000}}; do echo noise$i-{'y' * 200}; done) & cat > {HOME}/paste; echo pasted$((1+1))")
    time.sleep(0.5)
    ask("send", to="1", text=paste)
    time.sleep(3)
    ask("key", to="1", text="ctrl+d")
    check("a 200 KB paste arrives during heavy output", bool(until(lambda: os.path.exists(HOME + "/paste") and os.path.getsize(HOME + "/paste") >= len(paste), 30)))
    check("and the chat still works", say(1, "echo after$((1+1))", "after2"))
    two = int(ask("new"))
    until(lambda: info(two))
    holders.append(info(two)["holder"])
    ask("name", to=str(two), text="Maps")
    count = lambda: int(open(HOME + "/count").read() or 0)
    c.stop()
    was = until(count)
    time.sleep(1)
    check("work goes on with the app gone", count() > was)
    c.start()
    ids = sorted(p["id"] for w in ask("test-state")["windows"] for p in w["panes"])
    check("both chats come back with their numbers", ids, [1, two])
    check("with what was on screen", bool(until(lambda: "after2" in read(1))))
    check("the same shell", say(1, "[[ $me == $$ ]] && echo same$((1+1))", "same2"))
    check("the name too", "Maps" in json.dumps(ask("who")))
    check("a new chat gets a new number", int(ask("new")) > two)
    three = max(p["id"] for w in ask("test-state")["windows"] for p in w["panes"])
    until(lambda: info(three))
    holders.append(info(three)["holder"])
    ask("close", to="1")
    check("closing a chat ends it", bool(until(lambda: not running(shell) and not info(1))))
    ask("send", to=str(two), text="exit")
    check("exit closes the chat", bool(until(lambda: two not in [p["id"] for w in ask("test-state")["windows"] for p in w["panes"]])))
    ask("close", to=str(three))
    check("no holder left", bool(until(lambda: not any(running(h) for h in holders))))

if __name__ == "__main__":
    main()
    done()
