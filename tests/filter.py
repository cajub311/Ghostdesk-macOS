#!/usr/bin/env python3
"""No bytes may start tmux control mode, which this engine can crash in. Every state and byte of the engine's own parser
(src/terminal/parse_table.zig and Parser.zig in Ghostty) is tried against what a kept chat passes on."""
import base64, os, random, sys
sys.path.insert(0, os.path.dirname(__file__))
import keep
from keep import Copy, ask, check, done

C0 = [*range(0x18), 0x19, *range(0x1c, 0x20)]
# From each state: which bytes lead where. A byte that is not listed changes nothing.
TABLE = {
    "escape": [("middle", range(0x20, 0x30)), ("device", [0x50]), ("csi", [0x5b]), ("osc", [0x5d]), ("string", [0x58, 0x5e, 0x5f]),
               ("text", [b for b in range(0x30, 0x7f) if b not in (0x50, 0x5b, 0x5d, 0x58, 0x5e, 0x5f)])],
    "middle": [("text", range(0x30, 0x7f))],
    "csi": [("text", range(0x40, 0x7f))],
    "device": [("middle device", range(0x20, 0x30)), ("ignore", [0x3a]), ("device number", range(0x30, 0x3a)), ("device number", range(0x3b, 0x40)), ("pass", range(0x40, 0x7f))],
    "device number": [("middle device", range(0x20, 0x30)), ("ignore", [0x3a, *range(0x3c, 0x40)]), ("pass", range(0x40, 0x7f))],
    "middle device": [("ignore", range(0x30, 0x40)), ("pass", range(0x40, 0x7f))],
    "osc": [("text", [0x07])], "ignore": [], "pass": [], "string": [],
}
NEXT = {s: {b: to for to, some in rows for b in some} for s, rows in TABLE.items()}
ANYWHERE = {0x18: "text", 0x1a: "text", 0x1b: "escape", 0x90: "device", 0x98: "string", 0x9b: "csi", 0x9c: "text", 0x9d: "osc", 0x9e: "string", 0x9f: "string",
            **{b: "text" for b in [*range(0x80, 0x90), *range(0x91, 0x98), 0x99, 0x9a]}}

def starts_tmux(data):
    """Reads bytes the way the engine does. True if tmux control mode would start."""
    state, numbers, now, digits, extra = "text", [], 0, False, 0
    for b in data:
        if state == "text":
            to = "escape" if b == 0x1b else "text" # high bytes are letters here
        elif state == "osc" and b >= 0x20:
            to = "osc"
        else:
            to = ANYWHERE.get(b) or NEXT[state].get(b, state)
        if to != state and to in ("escape", "device", "csi"):
            numbers, now, digits, extra = [], 0, False, 0
        if state in ("device", "device number") and to == "device number":
            if b == 0x3b:
                numbers, now, digits = numbers + [now], 0, False
            elif b < 0x3a:
                now, digits = min(65535, now * 10 + b - 0x30), True
            else:
                extra += 1
        elif to == "middle device":
            extra += 1
        elif to == "pass" and state != "pass":
            if b == 0x70 and not extra and numbers + [now] * digits == [1000]:
                return True
        state = to
    return False

check("the pretend engine knows the real thing", [starts_tmux(x) for x in (b"\x1bP1000p", b"\x1bP1000q", b"\x1bP1;1000p", b"\x1b]0;\x90" b"1000p", b"\x1b[\x90" b"1000p")],
      [True, False, False, False, True])
rng = random.Random(int(os.environ.get("SEED", 1)))
# One way into each state, then every byte, then the thing that must not get through.
ways = [b"", b"\x1b", b"\x1b ", b"\x1b[", b"\x1b[1", b"\x1b[?", b"\x1b[:", b"\x1bP", b"\x1bP1", b"\x1bP ", b"\x1bP:", b"\x1bPq", b"\x1b]0;x", b"\x1b_G", b"\x1bX", b"\xc3", b"\xe2\x82"]
tries = [w + bytes([b]) + end for w in ways for b in range(256) for end in (b"\x1bP1000p", b"P1000p", b"1000p", b"000p", b"p")]
words = [b"\x1b", b"P", b"1000", b"p", b"\x90", b"0", b"1", b";", b":", b"[", b"]", b"\\", b"\x07", b"\x18", b"\x9c", b"\x9b", b"\x9d", b"\x7f", b" ", b"q", b"\xc3", b"\x80", b"\n", b"?", b"\x1bP1000p", b"\x1bP", b"_"]
tries += [b"".join(rng.choices(words, k=rng.randint(2, 14))) for _ in range(6000)]
tries += [b"\x1bP" + b"0" * n + b"1000p" for n in (1, 199, 200, 201, 5000)]
with Copy(keep=False):
    risky, through, again, changed = 0, [], [], []
    for at in range(0, len(tries), 200):
        some, pieces = tries[at:at + 200], []
        for t in some: # CAN between tries, so each starts from plain text. Cut anywhere, the way output really arrives.
            cut = rng.randint(0, len(t))
            pieces += [t[:cut], t[cut:], b"\x18\x18"]
        now, new = (base64.b64decode(x) for x in ask("test-raw-screen", pieces=[base64.b64encode(p).decode() for p in pieces]))
        if starts_tmux(new):
            again.append(at)
        for t in some:
            got, now = now[:len(t)], now[len(t) + 2:]
            risky += starts_tmux(t)
            if starts_tmux(got):
                through.append(t)
            if len(got) != len(t) or any(x != y and (x, y) != (0x70, 0x7e) for x, y in zip(t, got)):
                changed.append(t)
    check(f"{len(tries)} tries, {risky} of them dangerous: none get through", through[:3], [])
    check("nor into a new window later", again, [])
    check("the only thing ever changed is the p that ends a device string", changed[:3], [])
done()
