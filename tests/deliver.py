#!/usr/bin/env python3
"""Messages into a chat must not land on a half-typed line, and must not answer a question that came up."""
import os, sys, threading, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, status, until, CTRL
SHIFT = 1 << 17

# Ghostty is covered by reading the code. A test copy must not control the real Ghostty app.
src = open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Sources/Ghostdesk/Server.swift")).read()
ghost = src[src.find("} else if let g = c.ghosttyId"):src.find("That chat is in")]
check("Ghostty paste and Return are not one script", "delay \\(pause)" not in ghost and 'send key \\"enter\\"' in ghost)
check("Ghostty looks again before Return", ghost.find("input text") < ghost.find("late?(") < ghost.find("send key"))

READS = '#!/bin/zsh\ntrap "" INT\nwhile read -r l; do print -r -- "got:$l"; done'
TURN = '#!/bin/zsh\necho hello; sleep 99'
ASKS = '''#!/bin/zsh
echo "Run it? (y/n)"; read -k1 x; clear; echo ANSWERED; cat'''
BUSY = f'''#!{sys.executable}
import os, sys, time, tty, select
tty.setraw(0); asked = False; n = 0
while True:
    if not asked and os.path.exists(sys.argv[1]):
        asked = True
        os.write(1, "\\r\\nRun rm -rf build?\\r\\n❯ 1. Yes\\r\\n  2. No\\r\\n".encode())
    if select.select([0], [], [], .02)[0] and b"\\r" in os.read(0, 65536):
        os.write(1, b"\\r\\nPICKED YES\\r\\n" if asked else b"\\r\\nqueued\\r\\n"); time.sleep(99)
    n += 1
    if not asked and n % 25 == 0: os.write(1, b".")
'''
PART = f'''#!{sys.executable}
import os, tty
tty.setraw(0); os.write(1, b"ready\\r\\n"); got = b""
while b"\\r" not in got:
    got += os.read(0, 65536)
    end = got.split(b"\\r")[0][-170:] # drawn row by row, as the real ones do
    os.write(1, b"\\x1b[2J\\x1b[H" + b"\\r\\n".join(b"> " + end[i:i + 50] for i in range(0, len(end), 50)))
os.write(1, b"\\r\\nTAKEN\\r\\n"); os.read(0, 9)
'''
KEYS = {ch: code for code, ch in (
    (0, "a"), (11, "b"), (8, "c"), (2, "d"), (14, "e"), (3, "f"), (5, "g"), (4, "h"), (34, "i"),
    (38, "j"), (40, "k"), (37, "l"), (46, "m"), (45, "n"), (31, "o"), (35, "p"), (12, "q"), (15, "r"),
    (1, "s"), (17, "t"), (32, "u"), (9, "v"), (13, "w"), (7, "x"), (16, "y"), (6, "z"), (49, " "))}


def read(i):
    return ask("read", to=str(i))
def key(i, code, chars, mods=0, plain=None):
    ask("test-key", to=i, code=code, text=chars, mods=mods, plain=chars if plain is None else plain)
def typed(i, text):
    ask("test-front", to=i)
    box = next(p["box"] for w in ask("test-state")["windows"] for p in w["panes"] if p["id"] == i)
    x, y = box[0] + box[2] / 2, box[1] + box[3] / 2
    ask("test-mouse", to=i, text="down", x=x, y=y)
    ask("test-mouse", to=i, text="up", x=x, y=y)
    for ch in text:
        key(i, KEYS[ch], ch)
        time.sleep(0.02)


with Copy(keep=False) as c:
    chat = int(ask("new", run=c.ai("codex", READS)))
    check("the chat is ready", bool(until(lambda: status(chat), 12)))
    typed(chat, "hello")
    said = c.gdesk("tell", chat, "from another chat")
    check("tell waits while the user has something half typed", "half typed" in said and "from another chat" not in read(chat))
    key(chat, 36, "\r")
    check("their own line still goes", bool(until(lambda: "got:hello" in read(chat))))
    check("then tell can send", c.gdesk("tell", chat, "now it can").startswith("sent"))
    check("the message arrived", bool(until(lambda: "now it can" in read(chat))))
    check("a gdesk message is not a draft", c.gdesk("tell", chat, "second").startswith("sent"))

    typed(chat, "wait")
    key(chat, 8, "\x03", CTRL, "c")
    check("ctrl+c clears the draft", c.gdesk("tell", chat, "after ctrl-c").startswith("sent"))
    typed(chat, "gone")
    key(chat, 32, "\x15", CTRL, "u")
    check("ctrl+u clears the draft", c.gdesk("tell", chat, "after ctrl-u").startswith("sent"))
    typed(chat, "esc")
    key(chat, 53, "\x1b")
    check("one escape can leave the line there", "half typed" in c.gdesk("tell", chat, "too early"))
    key(chat, 53, "\x1b")
    key(chat, 53, "\x1b")
    check("two escapes clear the draft", c.gdesk("tell", chat, "after escape").startswith("sent"))
    ask("test-front", to=chat)
    key(chat, 126, "\uf700"); key(chat, 116, "\uf72c"); key(chat, 48, "\t"); key(chat, 31, "\x0f", CTRL, "o")
    check("arrows, page up, tab and ctrl+o are not a draft", c.gdesk("tell", chat, "after arrows").startswith("sent"))
    typed(chat, "line")
    key(chat, 36, "\r", SHIFT)
    check("shift+return keeps the draft", "half typed" in c.gdesk("tell", chat, "too early"))
    key(chat, 8, "\x03", CTRL, "c")
    typed(chat, "two words")
    key(chat, 13, "\x17", CTRL, "w")
    check("one word less is still a draft", "half typed" in c.gdesk("tell", chat, "too early"))
    key(chat, 13, "\x17", CTRL, "w")
    check("ctrl+w can empty it", c.gdesk("tell", chat, "after ctrl-w").startswith("sent"))
    typed(chat, "xy")
    key(chat, 51, "\x7f")
    key(chat, 51, "\x7f")
    check("an emptied line is not a draft", c.gdesk("tell", chat, "after delete").startswith("sent"))

    typed(chat, "old")
    ask("test-draft", to=chat, x=601)
    check("a draft older than 10 minutes no longer counts", c.gdesk("tell", chat, "after timeout").startswith("sent"))

    turn = int(ask("new", run=c.ai("agy", TURN)))
    check("a chat without a log goes quiet", bool(until(lambda: status(turn) == "done", 15)))
    typed(turn, "soon")
    check("their typing makes the screen move", bool(until(lambda: status(turn) == "working", 8)))
    check("and their half line is still safe", "half typed" in c.gdesk("tell", turn, "too early") and "too early" not in read(turn))

    idle = int(ask("new", run=c.ai("aider", READS)))
    until(lambda: status(idle), 8)
    check("a question-looking message still sends", c.gdesk("tell", idle, "add a (y/n) prompt").startswith("sent"))
    check("and it is on the screen", bool(until(lambda: "(y/n)" in read(idle))))

    asks = int(ask("new", run=c.ai("opencode", ASKS)))
    check("a chat that asks something", bool(until(lambda: status(asks) == "needs you", 12)))
    typed(asks, "y")
    check("a key that answers a question is not a draft", bool(until(lambda: "ANSWERED" in read(asks))) and
          bool(until(lambda: status(asks) != "needs you", 12)) and c.gdesk("tell", asks, "after the answer").startswith("sent"))

    goose = c.ai("goose", BUSY)
    late = int(ask("new", run=f"{goose} {c.home}/flag"))
    until(lambda: status(late) == "working", 12)
    long = ("Please look at this log. " * 1200) + " add a (y/n) prompt"
    said, t = [], threading.Thread(target=lambda: said.append(c.gdesk("tell", late, long)))
    t.start(); time.sleep(0.9); open(c.home + "/flag", "w").close(); t.join()
    check("a (y/n) message still stops at a question that just came up",
          (said[0] if "Return was not pressed" not in said[0] else "stopped", "PICKED YES" in read(late)), ("stopped", False))

    # A long message shows only in part. Its own words must not look like a question from the AI.
    shows = int(ask("new", run=c.ai("qwen", PART)))
    until(lambda: "ready" in read(shows) and status(shows), 12)
    check("a long (y/n) message that shows only in part still sends", c.gdesk("tell", shows, long), "sent to Qwen")
    check("and its Return went in", bool(until(lambda: "TAKEN" in read(shows), 8)))
done()
