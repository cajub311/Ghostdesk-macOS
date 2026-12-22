"""Drive browsers from two shells in the hidden test app, then join their windows."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
import json
import os
from pathlib import Path
import shlex
import subprocess
import time

home = Path(os.environ["GHOSTDESK_HOME"])
assert home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()
folder = home / "browsers"
folder.mkdir()
client = str(Path("gdesk").resolve())


def g(*args):
    return subprocess.check_output([client, *args], text=True, timeout=15).strip()


def run(pane, **req):
    # Use the shell in the pane so the server must identify the real caller.
    output = folder / str(time.time_ns())
    cmd = shlex.join(["env", "GHOSTDESK_HOME=" + str(home), client, "raw", json.dumps(req)])
    g("type", pane, cmd + " >" + str(output) + " 2>&1")
    end = time.monotonic() + 10
    while time.monotonic() < end:
        if output.exists() and output.read_text().endswith("\n"):
            return output.read_text().strip()
        time.sleep(.1)
    raise RuntimeError(("No reply", pane, req))


def browse(pane, name):
    page = folder / (name + ".html")
    page.write_text("<title>" + name + "</title><p>" + name + "</p>")
    return json.loads(run(pane, op="browse", text=str(page)))["id"]


def check(label, passed):
    assert passed, label
    print("ok   ", label)


def shortcut(pane):
    # Only the hidden copy receives this synthetic key.
    g("raw", json.dumps(dict(op="test-front", to=int(pane))))
    g("raw", json.dumps(dict(op="test-key", to=int(pane), plain="b", text="b",
                             code=11, mods=(1 << 18) | (1 << 20))))


def browsers():
    return {v["id"] for v in json.loads(g("raw", '{"op":"views"}')) if v["kind"] == "browser"}


class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(b"<title>Local storage check</title>")

    def log_message(self, *args):
        pass


def storage(a, b):
    with ThreadingHTTPServer(("127.0.0.1", 0), Site) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        url = "http://127.0.0.1:%s/" % server.server_port
        try:
            for pane in (a, b):
                json.loads(run(pane, op="browse", text=url))
                js = "return !document.cookie && !localStorage.getItem('marker')"
                check("Same site starts clean in chat " + pane, run(pane, op="page", text="js", js=js) == "true")
                write = f"document.cookie='marker={pane}; path=/'; localStorage.setItem('marker','{pane}'); return true"
                assert run(pane, op="page", text="js", js=write) == "true"
            for pane in (a, b):
                json.loads(run(pane, op="browse", text=url + "again"))
                read = f"return document.cookie==='marker={pane}' && localStorage.getItem('marker')==='{pane}'"
                check("Only this chat's test markers survive navigation", run(pane, op="page", text="js", js=read) == "true")
        finally:
            server.shutdown()


def independent_shell():
    # A new login session without a Ghostdesk pane must not inherit this
    # script's implicit browser. The new command must still see its own page.
    test = folder / "outside.html"
    test.write_text("<title>Outside</title>")
    cmd = [client, "raw", json.dumps(dict(op="browse", text=str(test)))]
    first = json.loads(subprocess.check_output(cmd, text=True, start_new_session=True))["id"]
    try:
        other = subprocess.run([client, "page", "text"], capture_output=True,
                               text=True, start_new_session=True, timeout=15)
        check("Anonymous terminal sessions stay separate", other.returncode and "No browser open" in other.stderr)
        check("Explicit ID selects the requested browser", "Outside" in g("page", "text", "--in", first))
    finally:
        g("close", first)


independent_shell()
a, b = g("new"), g("new")
opened = [a, b]
try:
    time.sleep(1)
    left = browse(a, "Sunrise")
    opened.append(left)
    check("A new chat cannot accidentally read an existing page", "No browser open" in run(b, op="page", text="text"))
    before = browsers()
    shortcut(b)
    new = browsers() - before
    opened.extend(new)
    check("Browser shortcut opens a separate pane for a new chat", len(new) == 1)
    right = browse(b, "Moonrise")
    check("CLI reuses the browser opened by the shortcut", right in new)
    shortcut(a)
    check("Shortcut reuses a browser opened by the CLI", browsers() == before | new)

    check("Two chats have different browsers", left != right and "Sunrise" in run(a, op="page", text="text"))
    g("join", left, b)
    g("join", a, b)
    check("Joined chats keep their own pages", "Moonrise" in run(b, op="page", text="text"))
    check("Navigation reuses only the caller's browser", browse(b, "Starlight") == right and "Sunrise" in run(a, op="page", text="text"))
    storage(a, b)
    g("close", right)
    opened.remove(right)
    check("Closing a browser does not redirect commands to another chat", "No browser open" in run(b, op="page", text="text"))
finally:
    for pane in reversed(opened):
        g("close", pane)
