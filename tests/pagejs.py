#!/usr/bin/env python3
"""Page commands an AI uses: safe js replies, look, click, text in a shadow root, frames, and back."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, until

def page(c, name, body):
    path = c.home + "/" + name
    open(path, "w").write("<!doctype html><meta charset=utf-8>" + body)
    return path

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
    check("the app is still answering", "plain start" in g("page", "text"))

    look = page(c, "look.html", '<title>Look</title><a onclick="document.title=\'hit\'">Bare</a><button>Go</button>')
    g("browse", look)
    seen = g("page", "look")
    check("look lists a link with no href", "Bare" in seen and "Go" in seen)

    svg = page(c, "svg.html", '<title>Svg</title><svg width="80" height="80"><circle cx="40" cy="40" r="30" fill="red" onclick="document.body.append(\' hit\')"></circle></svg>')
    g("browse", svg)
    items = g("page", "look")
    n = next((line.split("]")[0][1:] for line in items.splitlines() if line.startswith("[")), "")
    check("look finds the SVG circle", bool(n), True)
    check("clicking the SVG circle works", "clicked" in g("page", "click", n))
    check("the SVG click ran", bool(until(lambda: "hit" in g("page", "text"))))

    shadow = page(c, "shadow.html", '<title>Shadow</title><p>plain</p><div id="h"></div><script>document.getElementById("h").attachShadow({mode:"open"}).innerHTML="<p>Done</p>"</script>')
    g("browse", shadow)
    check("page text includes an open shadow root", "Done" in g("page", "text"))
    check("page wait finds text in a shadow root", g("page", "wait", "Done", "--timeout", "5"), "found")

    frame = page(c, "frame.html", '<title>Frame</title><p>host</p><iframe src="data:text/html,secret" width="200" height="80"></iframe>')
    g("browse", frame)
    errors = g("page", "errors")
    check("errors say a frame could not be checked", "could not be checked" in errors)
    check("and do not claim there were no errors", "No errors" in errors, False)

    first = page(c, "one.html", "<title>One</title><p>page-one-text</p>")
    second = page(c, "two.html", "<title>Two</title><p>page-two-text</p>")
    g("browse", first)
    g("browse", second)
    check("back waits for the previous page", g("page", "back"), "back")
    after = g("page", "text")
    check("back shows the previous page", "page-one-text" in after and "page-two-text" not in after)
    last = "back"
    for _ in range(20):
        last = g("page", "back")
        if last == "There is no page to go back to.":
            break
    check("back with no history says so", last, "There is no page to go back to.")
done()
