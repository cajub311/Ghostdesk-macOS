#!/usr/bin/env python3
"""The shortcut list: holding ⌃⌘, Help, and gdesk keys. Pretend hands do the holding, so no real key is watched or pressed."""
import os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import CMD, CTRL, Copy, ask, check, done, until

BOTH, FN = CTRL | CMD, 1 << 23

def keys(do="", mods=0, **how):
    return ask("test-keys", text=do, mods=mods, **how)
def hold(wait=1.0, **how):
    """Press ⌃⌘ and keep them down."""
    keys("flags", BOTH, **how)
    time.sleep(wait)
    return keys(mods=BOTH, **how)["open"]
def gone(**how):
    """Closed by itself, with nothing heard here."""
    return bool(until(lambda: not keys(**how)["open"], 1.5))
def typing():
    return [p["id"] for w in ask("test-state")["windows"] for p in w["panes"] if p["typing"]]
def inside(f, s):
    return f[2] > 200 and f[3] > 120 and f[0] >= s[0] and f[1] >= s[1] and f[0] + f[2] <= s[0] + s[2] and f[1] + f[3] <= s[1] + s[3]

with Copy(keep=False) as c:
    chat = int(ask("new"))
    ask("test-front", to=chat)

    # What is on the list
    listed = c.gdesk("keys")
    lines = [l for l in listed.splitlines() if l]
    check("gdesk keys prints the shortcuts", all(l in lines for l in ("⌃⌘A  Ask Several AIs…", "⌘N  New Window", "⇧⌘T  Reopen Last Closed Chat", "⌃⌘F  Find a Chat…")))
    check("the browser drawing shortcut is listed", any(l.startswith("⌃⌘M  ") and "Browser Drawing Tools" in l for l in lines))
    check("and the one that works from any app", any(l.startswith("⌃⌥G  ") for l in lines))
    check("grouped by menu, the chat ones first", [l for l in lines if "  " not in l], ["Chat", "Edit", "Show", "Window", "Ghostdesk"])
    check("Hide and Services are left out", "Hide G" in listed or "Services" in listed, False)
    check("what a chat ignores says so", [l for l in lines if "not in a chat" in l], [f"{k} (not in a chat)" for k in ("⌘Z  Undo", "⇧⌘Z  Redo", "⌘X  Cut")])
    check("keys macOS adds to the menus by itself stay out", "open" in keys("mac") and c.gdesk("keys"), listed)

    # Holding ⌃⌘
    def early():
        """Whether it shows after 0.4 s. None when this Mac was too busy to look before the 0.8 s it waits."""
        t = time.time()
        shows = hold(0.4)
        if time.time() - t < 0.75: return shows
        keys("flags"); time.sleep(1)
    check("not at once", next((e for e in (early() for _ in range(8)) if e is not None), "never looked in time"), False)
    check("holding ⌃⌘ shows the list", hold())
    now = keys(mods=BOTH)
    check("the same list", now["text"].splitlines(), lines)
    check("it never takes the keyboard", [now["key"], chat in typing()], [False, True])
    ask("send", to=str(chat), text="echo still$((1+1))")
    check("the chat still gets what the user types", bool(until(lambda: "still2" in ask("read", to=str(chat)))))
    keys("flags")
    check("letting go hides it", keys()["open"], False)
    hold()
    pressed = keys("key", BOTH, key="a")
    check("a shortcut hides it and still works", [pressed["open"], pressed["passed"]], [False, True])
    keys("flags", BOTH)
    keys("key", BOTH, key="f")
    time.sleep(1)
    check("no list after a quick shortcut, even with ⌃⌘ still down", keys(mods=BOTH)["open"], False)
    keys("flags", BOTH)
    keys("click", BOTH, button=1)
    time.sleep(1)
    check("no list after a ⌃⌘ click", keys(mods=BOTH)["open"], False)
    keys("flags", BOTH)
    check("nor during a drag", hold(button=1), False)
    keys("flags", BOTH, keys=5)
    keys(mods=BOTH, keys=6)
    time.sleep(1)
    check("nor after a shortcut another app took", keys(mods=BOTH, keys=6)["open"], False)
    check("nor with another app or a question in front", hold(away=1), False)

    # It can't get stuck: these changes are never heard here
    hold()
    check("let go in Spotlight or behind the lock screen: gone", gone())
    hold()
    check("another app comes to the front: gone", gone(mods=BOTH, away=1))
    hold()
    check("a key another app took: gone", gone(mods=BOTH, keys=1))
    hold()
    check("a menu opens: gone", keys("menu", BOTH)["open"], False)

    # From Help
    check("Help shows the same list", keys("help")["text"].splitlines(), lines)
    time.sleep(0.5)
    check("and it stays with nothing held", [keys("flags", CMD)["open"], keys("flags")["open"]], [True, True])
    shut = keys("key", code=53, key="\x1b")
    check("Escape closes only the list, and never stops the AI", [shut["open"], shut["passed"]], [False, False])
    check("the next Escape is the chat's", keys("key", code=53, key="\x1b")["passed"])
    keys("help")
    shut = keys("key", CMD, key="w")
    check("⌘W closes only the list, never the chat", [shut["open"], shut["passed"]], [False, False])
    check("the next ⌘W is the chat's", keys("key", CMD, key="w")["passed"])
    keys("help")
    check("a click closes it", keys("click")["open"], False)
    keys("help")
    typed = keys("key", key="x")
    check("typing closes it and goes to the chat", [typed["open"], typed["passed"]], [False, True])

    # Reading it
    look = keys("help")
    check("text is 15 points or more", look["smallest"] >= 15)
    check("nothing is cut off", look["cut"], [])
    check("it is on the screen", inside(look["frame"], look["screen"]))
    check("VoiceOver says the keys in words", "Control Command A, Ask Several AIs…" in look["said"])
    for name, w, h in (("a 13-inch Mac", 1470, 870), ("an older 13-inch", 1440, 800), ("one set to larger text", 1024, 580)):
        fit = keys("fit", w=w, h=h)
        check(f"it fits {name}", fit["w"] <= w and fit["h"] <= h and fit["size"] >= 15 and fit["columns"] >= 2)
    if "--shot" in sys.argv:
        import shutil
        keys("help")
        shutil.copy(keys("shot"), sys.argv[-1])
    ask("close", to=str(chat))
done()
