#!/usr/bin/env python3
"""Page commands an AI uses: safe js replies, look, click, text in a shadow root, frames, and back."""
import ast, http.server, os, sys, threading, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, until

def page(c, name, body):
    path = c.home + "/" + name
    open(path, "w").write("<!doctype html><meta charset=utf-8>" + body)
    return path

slow = [0]
class Site(http.server.BaseHTTPRequestHandler):
    """Small pages. /slow waits first, and /many has 10,000 links."""
    def log_message(self, *a): pass
    def do_GET(self):
        time.sleep(slow[0] if self.path == "/slow" else 0)
        body = "".join(f"<p><a href=/{i}>link {i}</a></p>" for i in range(10000)) if self.path == "/many" else f"body of {self.path}"
        try:
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(f"<!doctype html><title>{self.path}</title><p>{body}</p>".encode())
        except OSError:
            pass # it stopped waiting
site = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
site.daemon_threads = True
threading.Thread(target=site.serve_forever, daemon=True).start()
at = f"127.0.0.1:{site.server_port}"

with Copy(keep=False) as c:
    g = c.gdesk
    start = page(c, "start.html", "<title>Start</title><p>plain start</p>")
    check("a page opens", "Start" in g("browse", start))
    check("a browser pane is open", any(v["kind"] == "browser" for v in ask("views")))

    # JS values JSON cannot hold must come back as text, and the app must stay up.
    check("NaN is readable text", g("page", "js", "return NaN"), "NaN")
    check("Infinity is readable text", g("page", "js", "return Infinity"), "Infinity")
    check("minus Infinity is readable text", g("page", "js", "return -Infinity"), "-Infinity")
    when = g("page", "js", "return new Date('2020-01-02T03:04:05Z')")
    check("a Date is readable text", "2020" in when)
    nested = g("page", "js", "return {n: NaN, i: Infinity, d: new Date('2020-01-02T03:04:05Z')}")
    check("nested NaN, Infinity and a Date stay readable", "NaN" in nested and "Infinity" in nested and "2020" in nested)
    check("a Date keeps its milliseconds", g("page", "js", "return new Date(1577934245678)"), "2020-01-02T03:04:05.678Z")
    check("a broken Date says so", g("page", "js", "return new Date(NaN)"), "Invalid Date")
    # Games and apps keep things that point back at each other. Following them round for ever ended the app.
    check("something inside itself is cut short", ast.literal_eval(g("page", "js", "const a = {n: 1}; a.me = a; return a")), {"me": "[Circular]", "n": 1})
    check("two that hold each other too", "[Circular]" in g("page", "js", "const a = [1], b = [a, a]; a.push(b, b); return a"))
    check("the same list twice is not a loop", g("page", "js", "const a = [1]; return [a, a]"), "[[1], [1]]")
    check("a list that stands for a billion is refused", "too big" in g("page", "js", "let a = [1]; for (let i = 0; i < 30; i++) a = [a, a]; return a"))
    check("very deep lists are cut short", "…" in g("page", "js", "let a = 1; for (let i = 0; i < 20000; i++) a = [a]; return a"))
    check("half an emoji does not spoil an answer", g("page", "js", "return ['a\\ud83d', 'fine']"), "['a\ufffd', 'fine']")
    check("the app is still answering", "plain start" in g("page", "text"))
    check("and never restarted", c.app.poll(), None)

    look = page(c, "look.html", '<title>Look</title><a onclick="document.title=\'hit\'">Bare</a><button>Go</button>')
    g("browse", look)
    seen = g("page", "look")
    check("look lists a link with no href", "Bare" in seen and "Go" in seen)

    cut = page(c, "cut.html", "<title>Cut</title><button>" + "a" * 89 + "\U0001F600 more</button>")
    g("browse", cut)
    check("look works when a long name is cut inside an emoji", "[1] button aaa" in g("page", "look"))

    # The same button can stand for something else by the time an AI clicks its number.
    reuse = page(c, "reuse.html", "<title>Reuse</title><button onclick=\"document.title = 'did ' + textContent\">Keep</button>")
    g("browse", reuse)
    g("page", "look")
    g("page", "js", "document.querySelector('button').textContent = 'Delete'")
    check("a number that now means something else is not clicked", 'was "Keep" and now says "Delete"' in g("page", "click", "1"))
    check("so nothing happened", g("page", "js", "return document.title"), "Reuse")
    check("asking again clicks it", g("page", "click", "1"), "clicked")
    check("and it ran", g("page", "js", "return document.title"), "did Delete")
    g("page", "look")
    g("page", "click", "1")
    g("page", "js", "document.querySelector('button').textContent = 'Pause'")
    check("a button may change after its own click", g("page", "click", "1"), "clicked")

    svg = page(c, "svg.html", '<title>Svg</title><svg width="80" height="80"><circle cx="40" cy="40" r="30" fill="red" onclick="document.body.append(\' hit\')"><title>Red dot</title></circle></svg>')
    g("browse", svg)
    items = g("page", "look")
    n = next((line.split("]")[0][1:] for line in items.splitlines() if line.startswith("[")), "")
    check("look finds the SVG circle", bool(n), True)
    check("and names it", "circle Red dot" in items)
    check("clicking the SVG circle works", "clicked" in g("page", "click", n))
    check("the SVG click ran", bool(until(lambda: "hit" in g("page", "text"))))

    shadow = page(c, "shadow.html", '<title>Shadow</title><p>plain</p><div id="h"></div><script>document.getElementById("h").attachShadow({mode:"open"}).innerHTML="<p>Done</p>"</script>')
    g("browse", shadow)
    check("page text includes an open shadow root", "Done" in g("page", "text"))
    check("page wait finds text in a shadow root", g("page", "wait", "Done", "--timeout", "5"), "found")

    hidden = page(c, "hidden.html", """<title>Hidden</title><div id=a></div><div id=b style="display:none"></div><div id=c><b>in the slot</b></div><div id=d style="display:contents"></div>
        <script>const put = (i, h) => document.getElementById(i).attachShadow({mode: "open"}).innerHTML = h;
        put("a", "<!-- a note --><style>p { color: red }</style><p>shown</p>loose words<p hidden>not yet</p>"); put("b", "<p>closed menu</p>closed words");
        put("c", "<p>around <slot>instead</slot></p><slot name=x>spare</slot>"); put("d", "<p>no box</p>")</script>""")
    g("browse", hidden)
    words = g("page", "text")
    check("words shown in shadow roots are read", [w for w in ("shown", "loose words", "in the slot", "around", "spare", "no box") if w not in words], [])
    check("words the user can't see are not", [w for w in ("a note", "color", "not yet", "closed", "instead") if w in words], [])
    check("so wait does not find them early", g("page", "wait", "not yet", "--timeout", "1"), "Timed out waiting for page text.")

    g("browse", page(c, "outer.html", "<title>Outer</title><iframe srcdoc='<button>Inside</button>'></iframe>"))
    check("look goes into a frame", "Inside" in g("page", "look"))
    g("page", "js", "document.querySelector('iframe').remove()")
    check("a number from a frame that is gone says so", "No item 1 on this page now" in g("page", "click", "1"))

    frame = page(c, "frame.html", '<title>Frame</title><p>host</p><iframe src="data:text/html,secret" width="200" height="80"></iframe>')
    g("browse", frame)
    errors = g("page", "errors")
    check("errors say a frame could not be checked", "could not be checked" in errors)
    check("and do not claim there were no errors", "No errors" in errors, False)

    g("browse", page(c, "unseen.html", '<title>Unseen</title><iframe src="data:text/html,secret" hidden></iframe><iframe hidden srcdoc="<script>console.error(\'inner slip\')</script>"></iframe>'))
    errors = g("page", "errors")
    check("errors in a hidden frame count", "inner slip" in errors)
    check("a hidden frame that could not be checked is named", "could not be checked: data:text/html,secret" in errors)

    first = page(c, "one.html", "<title>One</title><p>page-one-text</p>")
    second = page(c, "two.html", "<title>Two</title><p>page-two-text</p>")
    g("browse", first)
    g("browse", second)
    check("back waits for the previous page and names it", g("page", "back").startswith("back\nNow on: One\nfile://"))
    after = g("page", "text")
    check("back shows the previous page", "page-one-text" in after and "page-two-text" not in after)
    last = "back"
    for _ in range(20):
        last = g("page", "back")
        if last == "There is no page to go back to.":
            break
    check("back with no history says so", last, "There is no page to go back to.")

    g("browse", first)
    g("page", "js", "location.hash = 'part'")
    check("back from a link inside the page", g("page", "back").endswith("one.html"))
    for name in ("slow", "a", "b", "c", "d"): # the last few pages are kept ready, so /slow has to be fetched again
        g("browse", f"{at}/{name}")
    for _ in range(3):
        g("page", "back")
    slow[0] = 2
    began = time.time()
    check("back waits for a slow page", "/slow" in g("page", "back") and time.time() - began > 1.5)
    check("and it is really there", "body of /slow" in g("page", "text"))
    for name in ("a", "b", "c", "d"):
        g("browse", f"{at}/{name}")
    for _ in range(3):
        g("page", "back")
    slow[0] = 14
    late = g("page", "back")
    check("back does not claim a page that never came", "still loading after 10 seconds" in late and late.endswith("/a"))
    slow[0] = 0

    g("browse", at + "/many")
    began = time.time()
    many = g("page", "look")
    check("look stops at 300 of 10,000 links", "[300]" in many and "9700 more" in many)
    check("quickly", time.time() - began < 3)
done()
