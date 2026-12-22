"""Exercise actual CLI draws and check pixels in a screenshot of a scripted HTML item."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import subprocess

home = Path(os.environ["GHOSTDESK_HOME"])
assert home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()


def g(*args):
    return subprocess.check_output(["./gdesk", *args], text=True, timeout=15).strip()


def draw(n):
    return g("draw", json.dumps(dict(type="rect", label=str(n), h=80, width=30)))


assert "[[x,y],...]" in g("help")
print("ok    Help shows how to give a pen stroke points")
page = home / "paint.html"
page.write_text("""<!doctype html><style>body{margin:0}</style><canvas width=320 height=180></canvas>
<script>
const c=document.querySelector('canvas').getContext('2d')
function frame(t){
 c.fillStyle='#00ff00'; c.fillRect(0,0,320,180)
 c.fillStyle='#0000ff'; c.fillRect((t/10)%270,50,40,40)
 requestAnimationFrame(frame)
}
requestAnimationFrame(frame)
</script>""")
item = g("draw", "--html", str(page), "--w", "320", "--h", "180")
# macOS ships sips. Read the bitmap without requiring a Python image package.
bmp = home / "paint.bmp"
subprocess.run(["sips", "-s", "format", "bmp", g("canvas", "shot"), "--out", str(bmp)],
               stdout=subprocess.DEVNULL, check=True)
assert bmp.read_bytes().count(bytes([0, 255, 0])) > 500, "The animated canvas was blank"
print("ok    Canvas screenshot includes the animated HTML drawing")
g("draw", json.dumps(dict(type="remove", id=item)))
with ThreadPoolExecutor(max_workers=6) as pool:
    ids = set(pool.map(draw, range(6)))
rows = sorted(i["box"][1] for i in json.loads(g("canvas", "read")) if i["id"] in ids)
assert len(rows) == 6 and all(b - a >= 110 for a,b in zip(rows, rows[1:])), rows
print("ok    Six simultaneous draws have separate spaces")
g("draw", json.dumps([dict(type="remove", id=i) for i in ids]))
