"""Check right-hand browser and canvas panes using two shells in check.sh's hidden copy."""
import json
import os
from pathlib import Path
import shlex
import tempfile
import time

from keep import ask, check, done, until

home = Path(os.environ["GHOSTDESK_HOME"])
client = Path(__file__).resolve().parents[1] / "gdesk"
if (home.resolve().parent != Path("/tmp").resolve() or not home.name.startswith("gdesk.")
        or not (home / "gdesk.sock").is_socket() or "windows" not in ask("test-state")):
    raise SystemExit("Run inside check.sh's hidden test copy.")
folder = Path(tempfile.mkdtemp(dir=home, prefix="side-"))


def windows():
    return ask("test-state")["windows"]


def run(chat, op, **args):
    # Use the actual shell. Commands run by a shared AI server can ignore DESK_PANE.
    output = folder / str(time.time_ns())
    cmd = shlex.join(["env", "GHOSTDESK_HOME=" + str(home), str(client), "raw",
                      json.dumps(dict(op=op, **args))])
    line = f'{{ echo "$DESK_PANE"; {cmd}; }} >{shlex.quote(str(output))} 2>&1'
    assert ask("send", to=str(chat), text=line) == "sent"
    assert until(lambda: output.exists() and output.read_text().count("\n") >= 2, 15), (chat, op)
    source, response = output.read_text().split("\n", 1)
    assert source == str(chat), (source, chat)
    return json.loads(response)


def browse(chat, label):
    page = folder / (label + ".html")
    page.write_text(f"<title>{label}</title><p>{label}</p>")
    return int(run(chat, "browse", text=str(page))["id"])


def beside(chat, first, second=None):
    expected = {chat, first} if second is None else {chat, first, second}
    for window in windows():
        panes = {p["id"]: p for p in window["panes"]}
        if chat not in panes:
            continue
        if set(panes) != expected or not all(p["shown"] for p in panes.values()):
            return False
        if not window["key"] or window["focused"] != chat or not panes[chat]["typing"]:
            return False
        x, y, w, h = panes[chat]["box"]
        a, b, width, height = panes[first]["box"]
        if not (x + w <= a and w > width > 0 and height > 0 and b + height == y + h):
            return False
        if not second:
            return b == y
        # test-state uses Mac screen coordinates, where y increases upwards.
        c, d, width2, height2 = panes[second]["box"]
        return a == c and width == width2 and d == y and height2 > 0 and d + height2 <= b
    return False


before = windows()
initial = {p["id"] for w in before for p in w["panes"]}
try:
    a, b = int(ask("new")), int(ask("new"))
    assert until(lambda: str(ask("read", to=str(a))).rstrip().endswith(("%", "$", "#")))
    ask("test-front", to=a)
    browser = browse(a, "Sunrise")
    check("browser opens to the right and leaves typing in the chat", until(lambda: beside(a, browser)))
    board = int(run(a, "canvas"))
    check("canvas fits below the browser", until(lambda: beside(a, browser, board)))

    ask("test-front", to=b)
    other_board = int(run(b, "canvas"))
    check("another chat opens its own canvas view", other_board != board and until(lambda: beside(b, other_board)))
    other_browser = browse(b, "Moonrise")
    check("browser fits below that chat's canvas", other_browser != browser and until(lambda: beside(b, other_board, other_browser)))
    check("background chat reuses its own previews", browse(a, "Daylight") == browser and int(run(a, "canvas")) == board)
    check("the other chat keeps its page and keyboard", "Moonrise" in run(b, "page", text="text")
          and beside(b, other_board, other_browser))
finally:
    # Leave any panes from earlier checks alone, even if a command reused one by mistake.
    for pane in sorted({p["id"] for w in windows() for p in w["panes"]} - initial, reverse=True):
        ask("close", to=str(pane))
    for w in before:
        if w["key"]:
            ask("test-front", to=w["focused"])
done()
