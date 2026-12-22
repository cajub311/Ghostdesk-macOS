#!/usr/bin/env python3
"""The shortcut list the user or an AI sees: the panel, Help, and gdesk keys."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, until

def typing():
    return [p["id"] for w in ask("test-state")["windows"] for p in w["panes"] if p["typing"]]

def fits(info, screen=None):
    x, y, w, h = info["frame"]
    sx, sy, sw, sh = screen or info["screen"]
    return w > 200 and h > 120 and x >= sx - 1 and y >= sy - 1 and x + w <= sx + sw + 1 and y + h <= sy + sh + 1

with Copy(keep=False) as c:
    chat = int(ask("new"))
    ask("test-front", to=chat)
    listed = c.gdesk("keys")
    check("gdesk keys prints the shortcuts", "⌃⌘A" in listed and "Ask Several" in listed and "⌘N" in listed)
    check("the browser drawing shortcut is listed", "⌃⌘M" in listed and "Browser Drawing Tools" in listed)
    check("keys are shown the Mac way", "Ctrl" not in listed and "Cmd" not in listed)
    check("Hide and Services are left out", "Hide" not in listed and "Services" not in listed)
    check("shortcuts are grouped by menu", "Chat" in listed and "Show" in listed)
    shown = ask("test-keys")
    check("the panel shows the same list", isinstance(shown, dict) and shown.get("open") and all(
        line.strip() in shown.get("text", "") for line in listed.splitlines() if line.strip()))
    check("the panel never takes the keyboard", shown.get("key") is False and chat in typing())
    check("the panel uses columns and fits the screen", shown.get("columns", 0) >= 2 and fits(shown))
    check("it also fits a 14-inch MacBook", shown["frame"][2] <= 1470 and shown["frame"][3] <= 890)
    ask("send", to=str(chat), text="echo still$((1+1))")
    check("the chat still gets what the user types", bool(until(lambda: "still2" in ask("read", to=str(chat)))))
    help_ = ask("test-keys", text="help")
    check("Help shows the same panel", help_.get("open") and "⌃⌘A" in help_.get("text", "") and help_.get("key") is False)
    hidden = ask("test-keys", text="hide")
    check("the panel can go away", hidden.get("open") is False)
    ask("test-keys")
    check("gdesk keys still matches after a look", "⌃⌘F" in c.gdesk("keys") and "Find a Chat" in ask("test-keys")["text"])
    ask("close", to=str(chat))
done()
