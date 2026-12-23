"""Check the Limits add-on with a made-up ghostdesk-limits, so no real account is read.
Also: a chat that hit its usage limit is paused or failed, not done."""
import json, os, shlex, subprocess, sys, tempfile, time
from pathlib import Path
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, event, state, status, until, who, CMD

with tempfile.TemporaryDirectory() as box:
    def limits(script, *args):
        with open(box + "/ghostdesk-limits", "w") as f:
            f.write("#!/bin/sh\n" + script)
        os.chmod(box + "/ghostdesk-limits", 0o755)
        return subprocess.run(["modules/limits/run", *args], capture_output=True, text=True, env={**os.environ, "PATH": box + ":" + os.environ["PATH"]})

    r = json.loads(limits("""cat <<'END'
AI USAGE — 0% = unused, 100% = out
Red (A): 5h: 3% USED (resets 9:20 AM, in 4h)  |  Week — all: 100% USED
    plan: Pro · $20/mo
Blue: Weekly: 4% USED (resets Mon)
Gray: unknown (no live reading)
Most room for a coding job: Blue (4% used) — type: blue
END""", "--data").stdout)
    assert [a["name"] for a in r["ais"]] == ["Blue", "Red (A)"], r
    assert r["ais"][1]["limits"] == [{"what": "Week — all", "used": 100, "when": ""}, {"what": "5h", "used": 3, "when": "resets 9:20 AM, in 4h"}], r
    assert r["best"] == "Most room for a coding job: Blue (4% used)" and "$20" not in json.dumps(r)
    assert "no numbers" in limits("echo broken").stderr
print("ok    Limits reads every AI, puts its fullest limit first and leaves out the plan price")

CLAUDE = f'''#!{sys.executable}
import json, os, sys, time
sid, folder = sys.argv[1], sys.argv[2]
def say(s):
    json.dump(dict(status=s, sessionId=sid), open(folder + "/" + str(os.getpid()) + ".json", "w"))
say("busy")
time.sleep(300)
'''
HOLD = '#!/bin/zsh\nexec 3>>$1\nsleep 99'
GROK = f'''#!{sys.executable}
import json, os, sys, time
sid, root = sys.argv[1], sys.argv[2]
path = root + "/.grok/active_sessions.json"
rows = json.load(open(path)) if os.path.exists(path) else []
rows.append(dict(pid=os.getpid(), session_id=sid))
json.dump(rows, open(path, "w"))
time.sleep(99)
'''
ASKS = '#!/bin/zsh\necho "Run this command?"; echo "❯ 1. Yes"; echo "  2. No"; read x; sleep 99'

def line(**kw):
    return json.dumps(kw) + "\n"
def assistant(text, **more):
    return line(type="assistant", message=dict(content=[dict(type="text", text=text)], model="claude-opus"), **more)
def system(text):
    return line(type="system", content=text)
def window(i):
    return next(w for w in ask("test-state")["windows"] if any(p["id"] == int(i) for p in w["panes"]))
def found_ids():
    ask("test-history", section=0)
    return until(lambda: ask("test-find", query="")["ids"], 4) or []
def run(c, *args, timeout=20):
    return subprocess.run([os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk", *map(str, args)],
                          env=c.env, capture_output=True, text=True, timeout=timeout)

with Copy(keep=False) as c:
    sessions = c.home + "/ai/.claude/sessions"
    projects = c.home + "/ai/.claude/projects/limits"
    os.makedirs(sessions); os.makedirs(projects)
    claude = c.ai("claude", CLAUDE)
    n = 0
    def start_claude(*rows, idle=True):
        global n
        n += 1
        sid = f"accc0000-0000-4000-8000-{n:012d}"
        log = f"{projects}/{sid}.jsonl"
        open(log, "w").write(line(type="user", cwd=c.home, message=dict(content=f"Job {n}")) + assistant("the real answer") + "".join(rows))
        i = int(ask("new", run=f"{claude} {sid} {sessions}"))
        until(lambda: ask("find", to=str(i)).get("matched"), 12)
        if idle:
            for f in os.listdir(sessions):
                p = sessions + "/" + f
                try:
                    j = json.load(open(p))
                except (OSError, ValueError):
                    continue
                if j.get("sessionId") == sid:
                    j["status"] = "idle"
                    json.dump(j, open(p, "w"))
        return i, log, sid

    paused, paused_log, _ = start_claude(system("Usage limit reached · set to continue automatically at 9:50am"))
    ask("name", to=str(paused), text="PausedOne")
    check("a usage limit is paused, not done", bool(until(lambda: status(paused) == "paused", 10)))
    check("the title shows when it continues", "paused until 9:50am" in window(paused)["title"])
    check("paused is not marked new", state(paused)["unseen"], False)
    check("gdesk check shows the reason", "9:50am" in c.gdesk("check", paused) or "automatically" in c.gdesk("check", paused))
    waited = run(c, "wait", paused, 4)
    check("wait does not take paused for done", waited.returncode != 0 and waited.stdout.strip() != "done")
    check("wait says paused on stderr", "paused until 9:50am" in waited.stderr)
    ask("test-key", to=paused, text="w", code=13, mods=CMD); time.sleep(0.4)
    check("closing a paused chat asks first", str(paused) in who())

    goal, _, _ = start_claude(system("Goal paused · usage limit reached"))
    check("a paused goal is paused too", bool(until(lambda: status(goal) == "paused", 10)))

    rate, rate_log, _ = start_claude(assistant("You've hit your limit", error="rate_limit", isApiErrorMessage=True))
    ask("name", to=str(rate), text="RateOne")
    check("a rate limit with no pause after it is failed", bool(until(lambda: status(rate) == "failed", 10)))
    said = c.gdesk("reply", rate)
    check("the error is not the last answer", said != "You've hit your limit" and "You've hit your limit" not in said)
    with open(rate_log, "a") as f:
        f.write(assistant("back, good answer"))
    check("a good answer drops the old rate-limit error", bool(until(lambda: status(rate) == "done", 10)) and "hit your limit" not in c.gdesk("check", rate))

    quoted, _, _ = start_claude(assistant("Usage limit reached · set to continue automatically at 9:50am"))
    check("an answer that quotes the pause line does not pause the chat", bool(until(lambda: status(quoted) == "done", 10)))

    kept, kept_log, _ = start_claude(assistant("You've hit your limit", error="rate_limit", isApiErrorMessage=True),
                                     system("Usage limit reached · set to continue automatically at 9:50am"))
    until(lambda: status(kept) == "paused", 10)
    with open(kept_log, "a") as f:
        f.write(system("Usage limit reset"))
    until(lambda: status(kept) == "done", 10)
    check("an API error never becomes the last answer", c.gdesk("reply", kept), "the real answer")

    both, _, _ = start_claude(assistant("You've hit your limit", error="rate_limit", isApiErrorMessage=True),
                              system("Usage limit reached · set to continue automatically at 9:50am"))
    check("a rate limit then a pause is paused", bool(until(lambda: status(both) == "paused", 10)))

    stopped, _, _ = start_claude(system("Automatic continue stopped"))
    check("stopped automatic continue is failed", bool(until(lambda: status(stopped) == "failed", 10)))

    reset, reset_log, _ = start_claude(system("Usage limit reached · set to continue automatically at 9:50am"))
    until(lambda: status(reset) == "paused", 10)
    with open(reset_log, "a") as f:
        f.write(system("Usage limit reset") + assistant("back to work"))
    check("a reset goes back to done", bool(until(lambda: status(reset) == "done", 10)))
    check("the real answer is still there", c.gdesk("reply", reset), "back to work")

    logs = c.home + "/ai/.codex/sessions/2026/01/01"
    os.makedirs(logs, exist_ok=True)
    does = c.ai("codex", HOLD)
    def start_codex(k, *events):
        log = f"{logs}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{k:012d}.jsonl"
        open(log, "w").write(event("task_started") + "".join(events))
        return int(ask("new", run=f"{does} {log}")), log
    limited, limited_log = start_codex(1, event("task_complete", error=dict(type="usage_limit_exceeded", message="try again at 4:11 PM")))
    check("a Codex usage limit is failed", bool(until(lambda: status(limited) == "failed", 10)))
    check("Codex check shows when to try again", "try again at 4:11 PM" in c.gdesk("check", limited))
    with open(limited_log, "a") as f:
        f.write(event("task_started"))
    check("a new Codex turn drops the old usage-limit error", bool(until(lambda: status(limited) == "working", 10)) and "try again" not in c.gdesk("check", limited))
    finished, _ = start_codex(2, event("task_complete"))
    ask("name", to=str(finished), text="DoneOne")
    check("a normal Codex finish is still done", bool(until(lambda: status(finished) == "done", 10)))

    grok_root = c.home + "/ai"
    os.makedirs(grok_root + "/.grok/sessions/g1/sid-limit", exist_ok=True)
    open(grok_root + "/.grok/sessions/g1/sid-limit/chat_history.jsonl", "w").write(line(type="user", content="limit job"))
    open(grok_root + "/.grok/sessions/g1/sid-limit/events.jsonl", "w").write(line(type="turn_started") + line(type="turn_ended", outcome="error"))
    grok = int(ask("new", run=f"{c.ai('grok', GROK)} sid-limit {grok_root}"))
    check("a Grok error end is failed", bool(until(lambda: status(grok) == "failed", 12)))
    open(grok_root + "/.grok/sessions/g1/sid-limit/events.jsonl", "a").write(line(type="turn_started"))
    check("a new Grok turn drops the old error", bool(until(lambda: status(grok) == "working", 12)))

    asks = int(ask("new", run=c.ai("agy", ASKS)))
    until(lambda: status(asks) == "needs you", 12)
    # Several sessions share a display name. Use the exact rows shown in Find.
    ids = found_ids()
    expected = [str(stopped), str(paused), str(finished)]
    check("Find puts paused after failed and before finished",
          [i for i in ids if i in expected], expected)

    # Only the requesting chat needs to handle a command. It can issue exactly
    # one close request against the disposable session in this test.
    tool = Path(__file__).resolve().parents[1] / "gdesk"
    out = Path(c.home) / "said"
    does = c.ai("codex", f'''#!/bin/zsh
exec 3>>"$1"
read -r action
[[ $action == check-close ]] || exit 1
GHOSTDESK_HOME={shlex.quote(c.home)} {shlex.quote(str(tool))} close {paused} > {shlex.quote(str(out))} 2>&1
sleep 99
''')
    boss, _ = start_codex(3, event("task_started"))
    check("the requesting AI is active", bool(until(lambda: status(boss) == "working", 10)))
    ask("send", to=str(boss), text="check-close")
    reply = until(lambda: out.exists() and out.read_text(), 12) or ""
    check("an AI can't close a paused chat it did not open",
          ("still working" in reply or "paused" in reply) and status(paused) == "paused")

    watched = run(c, "watch", paused, "--until", "done", "--timeout", "5")
    check("watch --until done does not stop at paused", watched.returncode != 0 and "done" not in watched.stdout)

    with open(paused_log, "a") as f:
        f.write(line(type="user", cwd=c.home, message=dict(content="keep going")))
    check("the user writing again ends the pause", bool(until(lambda: status(paused) != "paused", 10)))

    for i in list(who()):
        if who()[i]["agent"] != "shell":
            ask("close", to=i)
done()
