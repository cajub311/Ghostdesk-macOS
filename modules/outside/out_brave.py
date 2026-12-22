"""Brave tab IDs come from Brave. Cua sees a different, native window ID."""
import json
import re
import subprocess
import sys
import time
from urllib.parse import unquote, urlsplit

from cua import Driver, Error, front

USAGE = """
gdesk outside brave tabs            List normal tabs by ID and host. * means selected.
gdesk outside brave look TAB        Read selected page labels in the background.
gdesk outside brave go TAB URL      Navigate a selected tab, including a blank one, to HTTP or HTTPS.
"""

# Ask for no permissions, never activate or start Brave. The permission check runs
# in the same osascript process as the Apple events. Data arrives on stdin.
_SCRIPT = r"""
ObjC.import('AppKit')
ObjC.import('CoreGraphics')
ObjC.import('CoreServices')
function run() {
  const raw = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile
  const q = JSON.parse(ObjC.unwrap($.NSString.alloc.initWithDataEncoding(raw, $.NSUTF8StringEncoding)))
  const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier('com.brave.Browser')
  if (apps.count !== 1) return 'missing'
  const pid = apps.objectAtIndex(0).processIdentifier
  ObjC.bindFunction('AEDeterminePermissionToAutomateTarget', ['int',['void *','unsigned int','unsigned int','bool']])
  const target = $.NSAppleEventDescriptor.descriptorWithProcessIdentifier(pid)
  if ($.AEDeterminePermissionToAutomateTarget(target.aeDesc, 0x2a2a2a2a, 0x2a2a2a2a, false) !== 0) return 'denied'
  const app = Application(pid)
  if (!app.running()) return 'missing'
  if (q.tab) {
    const t = q.tab
    if (pid !== t.pid || app.frontmost()) return 'changed'
    const w = app.windows.byId(t.wid)
    if (w.mode() !== 'normal' || String(w.activeTab.id()) !== t.id) return 'changed'
    const tab = w.tabs.byId(t.id)
    if (String(tab.id()) !== t.id || tab.url() !== t.url) return 'changed'
    tab.url = q.url
    return 'sent'
  }
  // Reject ambiguous geometry, including two windows stacked exactly together.
  const windows = ObjC.castRefToObject($.CGWindowListCopyWindowInfo(0, 0))
  const native = [], tabs = []
  for (let i = 0; i < windows.count; i++) {
    const w = windows.objectAtIndex(i)
    const get = k => ObjC.deepUnwrap(w.objectForKey(k))
    if (get('kCGWindowOwnerPID') === pid && get('kCGWindowLayer') === 0)
      native.push({id:get('kCGWindowNumber'), b:get('kCGWindowBounds')})
  }
  for (const w of app.windows()) {
    if (w.mode() !== 'normal') continue
    const b = w.bounds(), active = String(w.activeTab.id()), wid = String(w.id())
    const match = native.filter(n => n.b.X === b.x && n.b.Y === b.y && n.b.Width === b.width && n.b.Height === b.height)
    const window = match.length === 1 ? match[0].id : null
    for (const t of w.tabs()) {
      const id = String(t.id())
      tabs.push({pid,wid,window,id,normal:true,active:active === id,url:t.url()})
    }
  }
  return JSON.stringify(tabs)
}
"""


def _osa(**request):
    before = front()
    try:
        result = subprocess.run(["/usr/bin/osascript", "-l", "JavaScript", "-e", _SCRIPT],
                                input=json.dumps(request), text=True, capture_output=True, timeout=12)
    finally:
        if front() != before:
            raise Error("The front app changed. Stop and check the page.")
    output = result.stdout.strip()
    if output == "missing":
        raise Error("No single running Brave was found. Use gdesk browse instead.")
    if output == "denied":
        raise Error("Brave automation is unavailable. Use gdesk browse instead.")
    if output == "changed":
        raise Error("Brave is in front or the tab changed. Check brave tabs.")
    if result.returncode:
        raise Error("Could not verify Brave in the background. Use gdesk browse instead.")
    return output


def _tabs():
    return json.loads(_osa())


def _navigate(tab, url):
    if _osa(tab=tab, url=url) != "sent":
        raise Error("Navigation was not verified. Check brave tabs.")


_PRIVATE = re.compile(r"password|passcode|secret|token|auth|log[-_ ]?in|sign[-_ ]?in|banking|payment|checkout|"
                      r"wallet|otp\b|api[-_ ]?key|passkey|account|credential|cookie|private key|keychain|"
                      r"chatgpt|claude|gemini|grok|cursor|antigravity|[a-z0-9_-]{32,}", re.I)
_BLANK = ("brave://newtab/", "chrome://newtab/", "about:blank")


def _host(url):
    try:
        u = urlsplit(url)
        if u.port == 0:  # Accessing .port also checks its syntax and range.
            return None
    except ValueError:
        return None
    if (u.scheme not in ("https", "http") or not u.hostname or u.username is not None
            or not url.isprintable() or re.search(r"[\s\\]", url) or _PRIVATE.search(unquote(url))):
        return None
    return u.hostname


def _selected(tab_id, allow_blank=False):
    rows = [t for t in _tabs() if t.get("normal") and t["id"] == tab_id]
    if len(rows) != 1 or not rows[0]["active"] or not rows[0]["window"]:
        raise Error("No unique selected tab in that window. Check brave tabs.")
    if not _host(rows[0]["url"]) and not (allow_blank and rows[0]["url"] in _BLANK):
        raise Error("That page is restricted. Choose an ordinary web page.")
    return rows[0]


def _labels(state, tab):
    if state.get("pid") != tab["pid"] or state.get("window_id") != tab["window"] or state.get("degraded"):
        raise Error("Brave returned another window. Check brave tabs.")
    elements = state.get("elements") or []
    roots = [x for x in elements if x.get("role") == "AXWebArea"]
    if (len(roots) != 1 or roots[0].get("element_index") is None
            or roots[0].get("url") and roots[0]["url"] != tab["url"]):
        raise Error("Could not identify a single page. Try gdesk browse instead.")
    page = {roots[0]["element_index"]}
    lines = []
    for e in elements + (state.get("observations") or []):
        if e.get("parent_index") not in page:
            continue
        if e.get("is_password") or "AXSecureTextField" in (e.get("role"), e.get("subrole")):
            raise Error("That page has a password field. Choose an ordinary web page.")
        if e.get("element_index") is not None:
            page.add(e["element_index"])
        role = e.get("role")
        if role not in ("AXHeading", "AXLink", "AXButton", "AXStaticText"):
            continue
        text = " ".join((e.get("label") or "").split())
        if text and text.isprintable() and not _PRIVATE.search(text) and not re.search(r"[@=]|://|\d{5}", text):
            lines.append(f"{role[2:]} {text[:120]}")
    if not lines:
        raise Error("No readable page labels. Try gdesk browse instead.")
    return "\n".join(lines[:40])


def main(args):
    try:
        if args == ["tabs"]:
            rows = [t for t in _tabs() if t.get("normal")]
            if not rows:
                print("No normal Brave tabs found.")
            for t in rows:
                label = "(blank)" if t["url"] in _BLANK else _host(t["url"]) or "(restricted)"
                print(t["id"], "*" if t["active"] else "-", label)
            return 0
        if not args or len(args) != {"look": 2, "go": 3}.get(args[0]) or not re.fullmatch(r"[0-9]+", args[1]):
            print(USAGE.strip(), file=sys.stderr)
            return 2
        if args[0] == "go" and not _host(args[2]):
            raise Error("Use an ordinary HTTP or HTTPS page without credentials.")
        tab = _selected(args[1], allow_blank=args[0] == "go")
        if args[0] == "look":
            with Driver() as driver:
                state = driver.structured("get_window_state", {"pid": tab["pid"], "window_id": tab["window"],
                                          "tree_format": "elements", "include_screenshot": False, "max_elements": 800})
            if _selected(args[1]) != tab:
                raise Error("The tab changed while reading it. Check brave tabs.")
            print(_labels(state, tab))
        else:
            _navigate(tab, args[2])
            for _ in range(10):
                now = _selected(args[1], allow_blank=True)
                if any(tab[k] != now[k] for k in ("pid", "wid", "window")):
                    raise Error("The tab moved. Navigation not checked.")
                if now["url"] == args[2] or (now["url"] == args[2] + "/" and not urlsplit(args[2]).path):
                    print(f"Tab {args[1]} shows the requested URL on {_host(args[2])}. Page load not checked.")
                    return 0
                time.sleep(0.15)
            raise Error("Navigation sent but the requested URL was not verified. Check brave tabs.")
        return 0
    except Error as e:
        print(str(e), file=sys.stderr)
    except (ValueError, OSError, subprocess.SubprocessError, TypeError, KeyError, AttributeError):
        print("Could not verify Brave. Use gdesk browse instead.", file=sys.stderr)
    return 1
