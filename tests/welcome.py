#!/usr/bin/env python3
"""What Recap shows when the user comes back: waiting, stopped, finished and still working."""
import json, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, until

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LONG = "Codex Blue with a very long name that should still wrap on the Recap page"
SLOW = "this answer must not hold the recap"


def chat(n, name, color, status, task, agent="Codex", folder="/tmp", **extra):
    base = dict(id=str(n), name=name, color=color, agent=agent, status=status, task=task, title="",
                files=[], folder=folder, **{"in": "Ghostdesk"}, matched=True,
                lastTool="Edit" if status in ("failed", "interrupted") else "", new=status == "done")
    return {**base, **extra}


def fake_gdesk(path):
    open(path, "w").write(r'''#!/usr/bin/env python3
import json, os, sys, time
db = json.load(open(os.environ["WELCOME_DB"]))
log = os.environ.get("WELCOME_LOG")
if log:
    open(log, "a").write(" ".join(sys.argv[1:]) + "\n")
cmd, args = sys.argv[1], sys.argv[2:]
if cmd == "who":
    print(json.dumps(db["chats"], indent=1)); raise SystemExit
if cmd == "check":
    # Like the real one: one CHAT, plain text, no --json.
    if len(args) != 1:
        sys.exit("Usage: gdesk check CHAT")
    c = next((x for x in db["chats"] if x["id"] == args[0]), {"id": args[0], "name": "Chat", "status": "missing"})
    print(c.get("name", "Chat") + "  #" + args[0] + "  ·  " + c.get("status", "") + "  ·  Ghostdesk")
    print(c.get("task", ""))
    raise SystemExit
if cmd == "replies":
    ids = [x for a in args if a != "--json" for x in a.split(",")]
    rows = []
    for i in ids:
        c = next((x for x in db["chats"] if x["id"] == i), {"id": i, "name": "Chat", "status": "missing"})
        row = {"id": i, "name": c.get("name", "Chat"), "status": c.get("status", "missing")}
        if i in db.get("slow", []):
            time.sleep(8)
        if c.get("status") == "done":
            row["reply"] = db["replies"].get(i, "")
        else:
            row["error"] = c.get("name", "Chat") + " · " + c.get("status", "") + ". Try gdesk check " + i + "."
        rows.append(row)
    print(json.dumps(rows) if "--json" in args else "\n".join(r.get("reply") or r.get("error") or "" for r in rows))
    raise SystemExit
if cmd == "reply":
    i = args[0].lstrip("#")
    if i in db.get("slow", []):
        time.sleep(8)
    text = db["replies"].get(i)
    if not text:
        sys.exit("No reply yet.")
    print(text); raise SystemExit
if cmd == "read":
    i = args[0].lstrip("#")
    if i in db.get("slow", []):
        time.sleep(8)
    print(db.get("screens", {}).get(i, "")); raise SystemExit
sys.exit("unknown " + cmd)
''')
    os.chmod(path, 0o755)


def plant(home):
    os.makedirs(home + "/modules/recap", exist_ok=True)
    for name in ("run", "panel.html", "away.py"):
        src = os.path.join(ROOT, "modules/recap", name)
        if os.path.exists(src):
            shutil.copy2(src, home + "/modules/recap/" + name)
    fake_gdesk(home + "/gdesk")


def recap(home, db, *flags):
    open(home + "/db.json", "w").write(json.dumps(db))
    env = {**os.environ, "WELCOME_DB": home + "/db.json", "WELCOME_LOG": home + "/calls",
           "GHOSTDESK_HOME": home, "PATH": home + ":" + os.environ.get("PATH", "")}
    if os.path.exists(home + "/calls"):
        os.unlink(home + "/calls")
    start = time.time()
    r = subprocess.run([sys.executable, home + "/modules/recap/run", *flags],
                       env=env, capture_output=True, text=True, timeout=20)
    return r, time.time() - start


def page(home, data):
    folder = home + "/page"
    os.makedirs(folder, exist_ok=True)
    shutil.copy2(home + "/modules/recap/panel.html", folder + "/index.html")
    open(folder + "/data.js", "w").write("window.DATA = " + json.dumps(data) + "; window.ERROR = '';\n")
    script = r'''
const fs = require("fs");
const html = fs.readFileSync(process.argv[1] + "/index.html", "utf8");
const data = fs.readFileSync(process.argv[1] + "/data.js", "utf8");
class N {
  constructor(tag) { this.tag = tag; this.children = []; this.className = ""; this._text = ""; }
  set textContent(v) { this._text = String(v); this.children = []; }
  get textContent() { return this._text + this.children.map(c => c.textContent).join(""); }
  append(c) { this.children.push(c); }
  set innerHTML(v) { throw new Error("innerHTML"); }
}
const nodes = { out: new N("div") };
global.document = { getElementById: id => nodes[id] || (nodes[id] = new N("div")), createElement: t => new N(t) };
global.window = global;
eval(data);
const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(m => m[1]);
for (const s of scripts) eval(s);
function dump(n, indent="") {
  const cls = n.className ? " class=\"" + n.className + "\"" : "";
  if (!n.children.length) return indent + "<" + n.tag + cls + ">" + n._text.replace(/</g, "&lt;").replace(/>/g, "&gt;") + "</" + n.tag + ">";
  return indent + "<" + n.tag + cls + ">" + (n._text || "") + "\n" + n.children.map(c => dump(c, indent + "  ")).join("\n") + "\n" + indent + "</" + n.tag + ">";
}
process.stdout.write(dump(nodes.out));
'''
    r = subprocess.run(["node", "-e", script, folder], capture_output=True, text=True, timeout=10)
    return r.stdout + r.stderr


c = Copy(keep=False)
home = c.home
try:
    plant(home)
    work = home + "/work"
    os.makedirs(work, exist_ok=True)
    six = [
        chat(1, "Codex Blue", "Blue", "needs you", "Fix the menu", folder=work),
        chat(2, "Claude Red", "Red", "failed", "Write the tests", folder=work, reason="Ran out of disk space. Retry after it frees up."),
        chat(3, "Grok Green", "Green", "interrupted", "Draw the board", folder=work),
        chat(4, LONG, "Blue", "done", "Ship recap", folder=work),
        chat(5, "Cursor Gold", "Gold", "working", "Still painting", folder=work),
        chat(6, "OpenCode Pink", "Pink", "done", "Tidy logs", folder=work),
        chat(7, "shell", "", "", "x", agent="shell", folder=work),
        chat(9, "Pink Paused", "Violet", "paused", "Wait for the build", folder=work,
             until=time.mktime((2026, 12, 22, 9, 50, 0, 0, 0, -1))),
        chat(10, "Old Finished", "Gray", "done", "Already read", folder=work, new=False),
    ]
    db = {
        "chats": six,
        "replies": {
            "4": "**Done.** The menu is fixed. A third sentence stays hidden. And a fourth.",
            "6": "Logs are tidy. You can close this. Extra.",
            "10": "Old news. Already read.",
        },
        "screens": {"1": "Please look.\nRun this command?\n❯ 1. Yes\n  2. No\n"},
        "slow": [],
    }

    old, _ = recap(home, db)
    check("plain recap stays the old list", "on:    Fix the menu" in old.stdout and "Waiting on you" not in old.stdout)
    js, _ = recap(home, db, "--json")
    data = json.loads(js.stdout)
    check("plain json keeps its keys", set(data) == {"at", "chats", "shared"} and [x["id"] for x in data["chats"]][:1] == ["1"])
    att, _ = recap(home, db, "--attention")
    check("attention still names a check command", "gdesk check 1" in att.stdout and "Waiting on you" not in att.stdout)

    away, took = recap(home, db, "--away")
    text = away.stdout
    check("away recap runs", away.returncode, 0)
    places = [text.find(h) for h in ("Waiting on you", "Stopped early", "Finished", "Still working", "All chats")]
    check("groups in order", places[0] >= 0 and places == sorted(places))
    check("the question itself", "Run this command?" in text)
    check("waiting chat named with color and number", "Codex Blue" in text and "Blue" in text and "#1" in text)
    check("how to get there, once at the top", "⌘Y" in text and "⌃⌘F" in text and "gdesk show" in text
          and text.count("⌘Y") == 1 and text.find("⌘Y") < text.find("Waiting on you"))
    check("waiting shows the question, not the task", "Fix the menu" not in text.split("Stopped early")[0])
    check("stopped early names the chat", "Claude Red" in text and "#2" in text and "Grok Green" in text)
    check("stopped early says why when known", "Ran out of disk space." in text)
    check("stopped early says last step when no reason", "Its last step was Edit." in text and "It stopped during" not in text)
    check("paused chat says when it goes on", "Paused until 9:50am, then it goes on by itself." in text.split("Still working")[1])
    check("finished only lists chats not yet read", "Ship recap" in text and "OpenCode Pink" in text and "Old Finished" not in text.split("All chats")[0])
    check("finished keeps two sentences", "The menu is fixed." in text and "A third sentence stays hidden" not in text)
    check("markdown signs are gone", "**" not in text)
    check("still working says on what", "Still painting" in text)
    check("each chat once in the groups", text.split("All chats")[0].count("#4"), 1)
    check("shells stay out", "OpenCode Pink" in text and "#7" not in text.split("All chats")[0])
    check("all chats stay below", "on:    Still painting" in text.split("All chats")[-1])

    panel, _ = recap(home, db, "--data")
    pdata = json.loads(panel.stdout)
    check("panel data adds away without dropping chats", "away" in pdata and pdata["chats"] == data["chats"])
    html = page(home, pdata)
    open(home + "/six.html", "w").write(html)
    check("panel shows the same groups", all(h in html for h in ("Waiting on you", "Stopped early", "Finished", "Still working", "All chats")))
    check("panel has the how-to once, at the top", html.count("To open a chat") == 1 and html.find("To open a chat") < html.find("Waiting on you"))
    check("panel prints no undefined text", "undefined" not in html)
    check("panel uses the long name", LONG in html)
    check("chat text is not markup", "<b>hack</b>" not in html)

    empty, _ = recap(home, {"chats": [], "replies": {}, "screens": {}}, "--away")
    check("no chats still says so", "No AI chats are open." in empty.stdout)
    open(home + "/none.html", "w").write(page(home, json.loads(recap(home, {"chats": [], "replies": {}, "screens": {}}, "--data")[0].stdout)))

    one = {"chats": [chat(3, "Grok Green", "Green", "done", "Draw", folder=work)], "replies": {"3": "The board is ready. Have a look."}, "screens": {}}
    one_away, _ = recap(home, one, "--away")
    check("one finished chat skips empty groups", "Finished" in one_away.stdout and "Waiting on you" not in one_away.stdout)
    open(home + "/one.html", "w").write(page(home, json.loads(recap(home, one, "--data")[0].stdout)))

    many = []
    replies, screens, slow = {}, {}, ["15"]
    colors = ["Blue", "Red", "Green", "Gold", "Pink"]
    for i in range(1, 16):
        st = ["needs you", "failed", "done", "working"][i % 4]
        if i == 15:
            st = "done"
        many.append(chat(i, f"Chat {colors[i % 5]} {i}", colors[i % 5], st, f"Job {i}", folder=home + "/work"))
        if st == "done":
            replies[str(i)] = f"Finished job {i}. Second sentence. Third stays out."
        if st == "needs you":
            screens[str(i)] = f"Allow job {i}?\n1. Yes\n"
    replies["15"] = SLOW + ". Second sentence. Third stays out."
    many_db = {"chats": many, "replies": replies, "screens": screens, "slow": slow}
    many_away, many_took = recap(home, many_db, "--away")
    check("15 chats stay under 5 seconds", many_took < 5, True)
    many_calls = open(home + "/calls").read().splitlines()
    check("one replies call for all finished chats, no reply per chat", [l.split()[0] for l in many_calls].count("replies") == 1
          and not any(l.startswith("reply ") for l in many_calls), True)
    check("a slow chat still appears", "#15" in many_away.stdout)
    check("the slow answer is left out rather than waited for", SLOW not in many_away.stdout)
    open(home + "/many.html", "w").write(page(home, json.loads(recap(home, {**many_db, "slow": []}, "--data")[0].stdout)))
    check("15 names are on the page", "Chat Blue 15" in open(home + "/many.html").read() or "#15" in open(home + "/many.html").read())

    nasty = {"chats": [chat(8, "<b>hack</b> Blue", "Blue", "done", "x", folder=work)],
             "replies": {"8": "<img src=x onerror=alert(1)> Safe now. Second."}, "screens": {}}
    nasty_html = page(home, json.loads(recap(home, nasty, "--data")[0].stdout))
    check("tags in a chat stay text", "&lt;b&gt;hack&lt;/b&gt;" in nasty_html and "<img" not in nasty_html and "<b>hack" not in nasty_html)

    lines = open(home + "/calls").read().splitlines() if os.path.exists(home + "/calls") else []
    check("the recap asks gdesk for the screen only, never check --json", not any(l.startswith("check") for l in lines), True)
finally:
    if not getattr(sys, "last_exc", None):
        shutil.rmtree(home, ignore_errors=True)
done()
