"""What an AI types to draw: gdesk works out the kind from the thing itself."""
import json
import os
from pathlib import Path
import subprocess

home = Path(os.environ["GHOSTDESK_HOME"])
assert home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()
bad = 0


def g(*args, say=None):
    p = subprocess.run(["./gdesk", *args], input=say, text=True, capture_output=True, timeout=30)
    return (p.stdout + p.stderr).strip()


def ok(name, good, got=""):
    global bad
    bad |= not good
    print(f"ok    {name}" if good else f"FAIL  {name}: {got!r}")


def item(i):
    return next((x for x in json.loads(g("canvas", "read")) if x["id"] == i), {})


def drawn(name, kind, *args, say=None, check=lambda i: True):
    r = g("draw", *args, "--id", "t", say=say)
    i = item("t")
    ok(name, r == "t" and i.get("type") == kind and check(i), (r, i))
    g("canvas", "remove", "t")


g("draw", '{"type":"rect","id":"other","x":0,"y":0}')
drawn("Markdown tasks make a shared checklist", "checklist", "-",
      say="# Ship\n- [X] Try it\n- [ ] Test A -> B\n",
      check=lambda i: i["title"] == "Ship" and i["tasks"] == [
          {"text": "Try it", "done": True}, {"text": "Test A -> B", "done": False}])
drawn("mixed text stays intact", "text", "-", say="Ideas\n- [ ] One\nSome notes",
      check=lambda i: "Some notes" in i["text"])
drawn("words with arrows become a flow chart", "diagram", "Ask me -> Check: ok; Check -> Fix -> Check",
      check=lambda i: i["edges"] == [["Ask me", "Check", "ok"], ["Check", "Fix"], ["Fix", "Check"]])
drawn("Mermaid works", "diagram", "-", say="graph LR\nA[Get it] -->|yes| B{Use it}\nB ==> C",
      check=lambda i: [n["label"] for n in i["nodes"]] == ["Get it", "Use it", "C"] and i["edges"][0] == ["A", "B", "yes"])
drawn("piped SVG keeps its shape without a namespace or size", "image", "-", say='<svg viewBox="0 0 400 100"><rect width="9" height="9"/></svg>',
      check=lambda i: (i["w"], i["h"]) == (900, 225))
drawn("piped HTML", "html", "-", say="<h1>hi</h1><script>let a = 1</script>", check=lambda i: i["w"] == 900 and "errors" not in i)
drawn("Markdown table", "table", "-", say="| a | b |\n|---|:-:|\n| 1 | 2 |", check=lambda i: i["rows"] == [["a", "b"], ["1", "2"]])
(home / "t.csv").write_text('a,b\n"x, y",2\n')
drawn("CSV file", "table", str(home / "t.csv"), check=lambda i: i["rows"][1] == ["x, y", "2"])
drawn("plain words", "text", "some plain words", check=lambda i: i["w"] == 700)
drawn("size and place", "html", "-", "--w", "300", "--x", "50", "--y", "900", say="<p>x</p>", check=lambda i: (i["w"], i["x"], i["y"]) == (300, 50, 900))
ok("a missing file is not drawn as words", "No file called nope.png" in g("draw", "nope.png"))
ok("an unfinished arrow is explained", "Can't read this arrow" in g("draw", "a -> "))
for name, code, want in (("a mistake while running", "let a = 1\nnope()", "nope"), ("a typing mistake", "let = = 2", "SyntaxError"),
                         ("a mistake in an animation", "requestAnimationFrame(() => { lost.x = 1 })", "lost")):
    r = g("draw", "-", "--id", "t", "--shot", say=f"<!doctype html><p>x</p><script>{code}</script>")
    ok(f"page error is named: {name}", r.startswith("t\nPage error in t:") and want in r and r.endswith(".png"), r)
g("draw", "-", "--id", "t", say="<p>fixed</p>")
ok("a fixed page has no errors left", "errors" not in item("t"), item("t"))
ok("same name again changes it in place", sum(i["id"] == "t" for i in json.loads(g("canvas", "read"))) == 1)
page = "<style>body{margin:0;background:#00ff00}</style>"
shot = g("draw", "-", "--id", "t", "--w", "100", "--h", "60", "--shot", say=page).splitlines()[-1]
bmp = home / "close.bmp"
subprocess.run(["sips", "-s", "format", "bmp", shot, "--out", str(bmp)], stdout=subprocess.DEVNULL, check=True)
ok("--shot is a close-up", bmp.read_bytes().count(bytes([0, 255, 0])) > 30000)
ok("unknown item in a picture", "No item zz" in g("canvas", "shot", "zz"))
g("canvas", "remove", "t")
ok("remove leaves other work alone", item("other") and not item("t"))
g("canvas", "remove", "other")
raise SystemExit(bad)
