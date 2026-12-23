"""Press Ghostdesk's own Mark shortcut and inspect the resulting crop, without sending to a chat."""
import base64
import http.server
import json
import tempfile
import threading
from pathlib import Path

from keep import HOME, CMD, CTRL, ask, check, done, state, until

home = Path(HOME)
if (home.resolve().parent != Path("/tmp").resolve() or not home.name.startswith("gdesk.")
        or not (home / "gdesk.sock").is_socket() or "windows" not in ask("test-state")):
    raise SystemExit("Run inside check.sh's hidden test copy.")

folder = Path(tempfile.mkdtemp(dir=home, prefix="ink-"))
fixture = folder / "article.html"
fixture.write_text("""<!doctype html><title>Mark</title><style>
  body { margin: 0; background: white }
  input, div { position: absolute; left: 100px; width: 100px; height: 20px;
               appearance: none; padding: 0; border: 0; margin: 0 }
  input { top: 150px; background: lime }
  a { position: absolute; top: 185px; left: 70px; width: 160px; text-align: center;
      font: 16px/30px sans-serif }
  div { top: 230px; background: cyan }
</style>
<input type="password" value="PRIVATE">
<a id="headline" href="?key=PRIVATE">A summer night</a>
<div></div>
<iframe style="position:absolute;top:320px" sandbox srcdoc="<button>Video</button>"></iframe>
<script>window.intercepts = 0; window.addEventListener("keydown", e => {
  if (e.ctrlKey && e.metaKey) { window.intercepts++; e.preventDefault(); e.stopImmediatePropagation() }
}, true)</script>""")


def ink(js):
    return ask("test-ink", to=browser, text=js)


def toggle(pane, target):
    ask("test-front", to=pane)
    ask("test-key", to=pane, text="m", code=46, mods=CTRL | CMD)
    check("Ctrl+Cmd+M from " + state(pane)["kind"] + " switches to " + target,
          until(lambda: ink("return globalThis.gdeskInk?.('state')") == target))


class Site(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Security-Policy", "default-src 'none'")
        self.end_headers()
        self.wfile.write(b'<!doctype html><title>New site</title><input><p>Try marking this headline</p>')

    def log_message(self, *args):
        pass


def inspect_capture(message):
    assert isinstance(message, str) and "Picture: " in message, message
    data = json.loads(message[message.index("{"):])
    check("mark quotes the article and clean address", data, {
        "address": "https://example.org/news", "id": "headline", "tag": "a",
        "css": "#headline", "text": "A summer night"})
    check("form secrets, credentials, query and fragment stay out", "PRIVATE" not in message and "user:pass" not in message)
    file = Path(message.split("Picture: ", 1)[1].splitlines()[0])
    assert file.resolve().parent == (home / "pictures").resolve()
    check("crop saved privately", file.stat().st_mode & 0o077, 0)
    # Decode the real PNG locally in WebKit. Scale away Retina and probe the password
    # plus its vertical mirror so a flipped mask or a blank screenshot fails.
    png = base64.b64encode(file.read_bytes()).decode()
    pixels = ink(f"const im=new Image(); im.src='data:image/png;base64,{png}';" + """
        await im.decode()
        const ctx = document.createElement('canvas').getContext('2d')
        ctx.drawImage(im, 0, 0, 236, 156)
        const rgb = ctx.getImageData(0, 0, 236, 156).data
        let red = 0
        for(let i=0; i<rgb.length; i+=4)
          if (rgb[i]>190 && rgb[i+1]<110 && rgb[i+2]<145) red++
        const mask = ctx.getImageData(68,28,100,20).data
        const solid = mask[0]<100 && mask.every((v,i) => i%4===3 ? v===255 : Math.abs(v-mask[0])<8)
        const mirror = Array.from(ctx.getImageData(118,118,1,1).data)
        return [im.width, im.height, solid, mirror, red]
    """)
    assert isinstance(pixels, list), pixels
    width, height, solid, mirror, red = pixels
    check("only the padded circle was cropped", abs(width/height - 236/156) < .02)
    check("crop contains red ink", red > 100)
    check("entire password field has an opaque gray mask", solid)
    check("mask is the right way up", mirror[0] < 75 and min(mirror[1:]) > 180)


before = ask("test-state")["windows"]
created = []
try:
    browser = int(ask("browse", text=str(fixture), fresh=True)["id"])
    created.append(browser)
    # Only this disposable document's isolated world ever sees the drawing surface.
    ink("""
        const original = Element.prototype.attachShadow
        Element.prototype.attachShadow = function(options) {
          Element.prototype.attachShadow = original
          return globalThis.testTools = original.call(this, options)
        }
        return true
    """)
    check("a sandboxed player has focus", ink("""
        const frame = document.querySelector('iframe')
        frame.focus()
        return document.activeElement === frame
    """))
    toggle(browser, "circle")
    check("shortcut works over the embedded player", ink("""
        const frame = document.querySelector('iframe').getBoundingClientRect()
        return document.elementFromPoint(frame.x+35,frame.y+5) === testTools.host
    """))
    ink("document.querySelector('input').focus(); return true")
    toggle(browser, "closed")
    toggle(browser, "circle")
    check("a site cannot swallow the shortcut while a form has focus",
          ask("page", text="js", to=str(browser), js="return window.intercepts"), 0)
    check("drawing in the browser selects the article", ink("""
        const svg = testTools.querySelector('svg')
        for(const [type,clientX,clientY] of [['pointerdown',50,140],['pointerup',250,260]])
          svg.dispatchEvent(new PointerEvent(type, {clientX,clientY,pointerId:1,button:0}))
        return gdeskInk('selection')?.targets[0]?.id
    """), "headline")
    check("website cannot read the native tools or invoke Send",
          ask("page", text="js", to=str(browser), js="""
            return !window.gdeskInk && !window.testTools &&
              !window.webkit?.messageHandlers?.desk &&
              document.querySelector('[data-gdesk-ink]')?.shadowRoot === null
          """))
    inspect_capture(ink("capture"))

    chat = int(ask("new"))
    created.append(chat)
    ask("join", to=str(browser), text=str(chat))
    # Bringing a joined window forward leaves the active pane unchanged.
    # Select the chat through its header before sending either shortcut.
    ask("test-front", to=chat)
    x, y, width, height = state(chat)["box"]
    for phase in ("down", "up"):
        ask("test-mouse", to=chat, text=phase, x=x + width / 3, y=y + height - 14)
    check("the chat has the keyboard before marking", until(lambda: state(chat)["typing"]))
    toggle(chat, "closed")
    check("closing the tools keeps the keyboard in the chat", until(lambda: state(chat)["typing"]))
    check("tools really leave the page", ink("return !document.querySelector('[data-gdesk-ink]')"))
    toggle(chat, "circle")
    check("keyboard stays in chat", until(lambda: state(chat)["typing"]))
    check("drawing returns intact", ink("return gdeskInk('selection')?.targets[0]?.id"), "headline")
    ink('document.querySelector("#headline").textContent = "Changed"; return true')
    check("capture refuses a changed article", "error" in ink("capture"))
    next_page = folder / "next.html"
    next_page.write_text("<title>Next</title>")
    check("navigation uses the same pane", int(ask("browse", text=str(next_page))["id"]), browser)
    check("navigation leaves no old marks or toolbar", ink("""
        return !document.querySelector('[data-gdesk-ink]') && !globalThis.gdeskInk?.('read').length
    """))
    toggle(chat, "circle")
    # A different origin with its own CSP should not swallow the keyboard shortcut.
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site) as site:
        threading.Thread(target=site.serve_forever, daemon=True).start()
        try:
            url = "http://127.0.0.1:" + str(site.server_port) + "/news"
            check("move to a different site", int(ask("browse", text=url)["id"]), browser)
            toggle(chat, "circle")
            check("tools work on another origin with page scripts disabled", ink("""
                return document.querySelector('[data-gdesk-ink]')?.getBoundingClientRect().width > 0 &&
                       !gdeskInk('read').length
            """))
            toggle(chat, "closed")
        finally:
            site.shutdown()
finally:
    for pane in created:
        ask("close", to=str(pane))
    for window in before:
        if window["key"]:
            ask("test-front", to=window["focused"])
done()
