"""Exercise page wait only inside check.sh's private test app."""
import json
import os
from pathlib import Path
import subprocess

home = Path(os.environ["GHOSTDESK_HOME"])
assert home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()


def g(*args, fail=False):
    r = subprocess.run(["./gdesk", *args], text=True, capture_output=True, timeout=8)
    assert bool(r.returncode) == fail, args
    return (r.stderr if fail else r.stdout).strip()


def check(label, condition):
    assert condition, label
    print("ok   ", label)


tabs = []
try:
    for i, html in enumerate((
        "<title>Private title</title><body>Pending<script>setTimeout(() => "
        "document.body.innerText = 'Café\\n完成', 800)</script>",
        "<p>Other page</p>",
    )):
        path = home / f"wait{i}.html"
        with path.open("x", encoding="utf-8") as f:
            f.write('<!doctype html><meta charset="utf-8">' + html)
        tabs.append(json.loads(g("raw", json.dumps(dict(op="browse", text=str(path), fresh=True))))["id"])
    check("wait targets the selected page and folds Unicode and whitespace",
          g("page", "wait", "CAFE\u0301  完成", "--in", tabs[0], "--timeout", "5") == "found")
    check("wait defaults to this caller's latest browser", g("page", "wait", "Other page", "--timeout", "2") == "found")
    error = g("page", "wait", "Private title", "--in", tabs[0], "--timeout", ".5", fail=True)
    check("wait ignores the title and keeps text out of errors", error == "Timed out waiting for page text.")
    check("wait rejects invalid timeout", "--timeout" in g("page", "wait", "Other", "--timeout", "nan", fail=True))
    check("empty target never falls back to another page", "--in" in g("page", "wait", "Other", "--in", "", fail=True))
finally:
    for pane in reversed(tabs):
        g("close", pane)
