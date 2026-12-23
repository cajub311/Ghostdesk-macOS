#!/usr/bin/env python3
"""Add-ons that print a lot, never end or leave something running, and a box on the screen, must not hold anything up."""
import tempfile, json, os, shlex, shutil, signal, socket, subprocess, sys, time
sys.path.insert(0, os.path.dirname(__file__))
import keep
from keep import Copy, ask, check, done, event, running, status, until, who

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RUN = r"""#!/bin/sh
case $1 in
  lots) exec python3 -c "import sys; sys.stdout.write('x'*300000); sys.stderr.write('y'*300000)" ;;
  error) i=0; while [ $i -lt 3000 ]; do echo "line $i of a long complaint"; i=$((i+1)); done >&2; echo "the real reason" >&2; exit 1 ;;
  small) echo "small problem" >&2; exit 1 ;;
  much) exec head -c 60000000 /dev/zero ;;
  half) printf 'ok \342\202' ;;
  quiet) echo "only a warning" >&2 ;;
  quick) exit 0 ;;
  forever) echo $$ >> "$GHOSTDESK_HOME/forever"; exec sleep 300 ;;
  leaves) (sleep 5; echo late; echo late; echo alive > "$GHOSTDESK_HOME/alive") & echo left ;;
esac
"""
# A pretend Codex with a log
CODEX = "#!/bin/zsh\nexec 3>>$1\nwhile read -r l; do echo \"got:$l\"; done\n"

def tell(**kw):
    """Asks without waiting for the answer, which can take forever."""
    s = socket.socket(socket.AF_UNIX)
    s.connect(keep.HOME + "/gdesk.sock")
    s.sendall(json.dumps(kw).encode() + b"\n")
    return s
def run(how, wait=10):
    """What an add-on printed, or None when it did not finish in time."""
    s = tell(op="test-gdesk", text=f"{NAME} {how}")
    s.settimeout(wait)
    data = b""
    try:
        while chunk := s.recv(65536):
            data += chunk
    except TimeoutError:
        return None
    return json.loads(data)["ok"]
def box(what=""):
    return ask("test-box", text=what)
def handles(c):
    return subprocess.run(["lsof", "-p", str(c.app.pid)], capture_output=True, text=True).stdout.count("\n")

def addons(c, log):
    check("an add-on that prints 300 KB finishes", run("lots") == "x" * 300000)
    check("half a letter at the end does no harm", run("half"), "ok \ufffd")
    check("one that only warns is not a failure", run("quiet"), "")
    before = handles(c)
    check("30 that end at once all finish", [run("quick") for _ in range(30)], [""] * 30)
    check("and leave no files open", handles(c) - before < 6)
    start = time.time()
    check("one that leaves something running still finishes", run("leaves"), "left")
    check("without waiting for what it left", time.time() - start < 4.5)
    check("which is not cut off", bool(until(lambda: os.path.exists(c.home + "/alive"), 9)))
    waiting = [tell(op="test-gdesk", text=f"{NAME} forever") for _ in range(40)]
    pids = lambda: [int(x) for x in open(c.home + "/forever").read().split()] if os.path.exists(c.home + "/forever") else []
    try:
        check("40 that never end are running", bool(until(lambda: len(pids()) == 40, 20)))
        check("and the next one still finishes", run("half"), "ok \ufffd")
    finally:
        for p in pids(): # exact numbers this test started
            if running(p):
                os.kill(p, signal.SIGTERM)
        for s in waiting:
            s.close()
    was = len(log())
    ask("test-gdesk-fails", text=f"{NAME} error")
    said = until(lambda: "reason" in log()[was:] and log()[was:], 10) or ""
    check("a long complaint keeps its last line", "the real reason" in said)
    check("and fits on the screen", said.count("line ") < 15 and "line 2000 " not in said)

    ask("test-gdesk-fails", text=f"{NAME} much")
    check("one that prints without end is stopped before it fills the memory", bool(until(lambda: "printed too much" in log())))

def boxes(c, log):
    i = int(ask("new"))
    path = c.home + "/ai/.codex/sessions/2026/01/01/rollout-2026-01-01T00-00-00-00000000-0000-4000-8000-000000000001.jsonl"
    os.makedirs(os.path.dirname(path))
    with open(path, "w") as f:
        f.write(json.dumps({"type": "session_meta", "payload": {"cwd": c.home}}) + "\n" + event("task_started"))
    ai = int(ask("new", run=shlex.join([c.ai("codex", CODEX), path])))
    check("a pretend AI is working", bool(until(lambda: status(ai) == "working", 15)))
    box("open")
    check("a box is up", bool(until(box)))
    check("the app still answers", bool(who()))
    ask("send", to=str(i), text="echo still$((2+2))")
    check("a chat still works behind it", bool(until(lambda: "still4" in ask("read", to=str(i)))))
    with open(path, "a") as f:
        f.write(event("task_complete"))
    check("an AI that finishes behind it is seen to finish", bool(until(lambda: status(ai) == "done", 9)))
    ask("test-gdesk-fails", text=f"{NAME} small")
    time.sleep(2)
    check("an error waits until the user has answered", "small problem" in log(), False)
    check("the first box is still up", box())
    box("close")
    check("then it shows", bool(until(lambda: "small problem" in log())))
    check("no box is left", bool(until(lambda: not box())))
    for x in (i, ai):
        ask("close", to=str(x))

with Copy(keep=False) as c:
    FOLDER = tempfile.mkdtemp(prefix="freeze300", dir=os.path.join(ROOT, "modules"))
    NAME = os.path.basename(FOLDER)
    with open(FOLDER + "/README.md", "w") as f:
        f.write("Prints a lot for a test.\n")
    with open(FOLDER + "/run", "w") as f:
        f.write(RUN)
    os.chmod(FOLDER + "/run", 0o755)
    try:
        log = lambda: open(c.home + "/log", errors="replace").read()
        boxes(c, log)
        addons(c, log)
    finally:
        shutil.rmtree(FOLDER, ignore_errors=True)
done()
