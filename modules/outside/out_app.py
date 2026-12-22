"""Inspect a native window and operate a few of its controls in the background."""
import hashlib
import json
import re
import sys
from cua import Driver, Error

USAGE = """gdesk outside app list                     supported open Mac windows
gdesk outside app look PID:WINDOW          show available controls and references
gdesk outside app press PID:WINDOW REF     navigation, playback or Calculator button
gdesk outside app set PID:WINDOW REF TEXT  fill an empty search field without Return
Use the exact numbers from list and the reference from look. No chat or browser windows."""

# Only known native apps. An unknown app might be a terminal or host a web chat.
APPS = {"Calculator", "Finder", "Preview", "TextEdit", "Dictionary", "QuickTime Player",
        "Books", "Music", "Photos", "Font Book", "Stickies", "Chess", "Podcasts"}
PRIVATE = re.compile(r"password|secure|passcode|credit card|card number|verification code|"
                     r"api[ _-]?key|private key|token|secret|cookie|sign[ -]?in|log[ -]?in|"
                     r"credential|\.env\b|auth\b|keychain|terminal|ghostty|ghostdesk|"
                     r"\b(chat|chatgpt|claude|codex|cursor|antigravity|brave|chrome|safari|firefox)\b", re.I)
BUTTONS = {"back", "forward", "previous", "next", "next page", "previous page", "zoom in", "zoom out",
           "actual size", "zoom to fit", "sidebar", "show sidebar", "hide sidebar", "thumbnails",
           "show thumbnails", "find next", "find previous", "play", "pause", "play/pause",
           "rewind", "fast forward", "next track", "previous track"}
CALC = {"add", "subtract", "multiply", "divide", "equals", "percent", "clear", "all clear",
        "decimal", "decimal point", "toggle sign", "change sign", "plus", "minus", "times",
        "plus or minus", "ac", "c", "±", "+", "-", "−", "×", "÷", "=", "%", ".", *"0123456789"}


class Refused(Exception):
    pass


def windows(d):
    for w in d.structured("list_windows", {})["windows"]:
        name = w.get("app_name", w.get("app"))
        title = w.get("title") or w.get("window_title") or ""
        if name not in APPS or w.get("layer", 0) != 0 or PRIVATE.search(title):
            continue
        if all(type(w.get(k)) is int and w[k] > 0 for k in ("pid", "window_id")):
            yield f"{w['pid']}:{w['window_id']}", name, w


def inspect(d, key):
    hits = [(n, w) for k, n, w in windows(d) if k == key]
    if len(hits) != 1:
        raise Refused("No supported window with that exact ID. Run gdesk outside app list.")
    name, window = hits[0]
    target = {k: window[k] for k in ("pid", "window_id")}
    state = d.structured("get_window_state", dict(target, include_screenshot=False, tree_format="elements"))
    listed = window.get("title") or window.get("window_title") or ""
    title = state.get("window_title") or state.get("title") or listed
    if (any(state.get(k) != v for k, v in target.items()) or state.get("app_name", state.get("app", name)) != name
            or (listed and title != listed) or PRIVATE.search(title)
            or state.get("degraded") or state.get("truncated")):
        raise Refused("Window changed or unreadable. Run gdesk outside app list again.")
    controls = {}
    for e in state["elements"]:
        role = e.get("role", "")
        label = (e.get("label") or e.get("description") or "").strip()
        # Ignore filenames and ordinary labels. They are neither controls nor output.
        if role in ("AXStaticText", "AXImage", "AXRow") and not e.get("is_password"):
            continue
        if (e.get("is_password") or e.get("in_web_content") or role in ("AXWebArea", "AXSheet", "AXDialog")
                or any(PRIVATE.search(e.get(k) or "") for k in ("role", "subrole", "label", "description", "placeholder"))):
            raise Refused("This window contains a private, web or dialog control. Choose another window.")
        i, token = e.get("element_index"), e.get("element_token")
        if type(i) is not int or i < 0 or not token or e.get("enabled") is False:
            continue
        if role == "AXButton" and "AXPress" in (e.get("actions") or []) and (
                label.lower() in BUTTONS or (name == "Calculator" and label.lower() in CALC)):
            op = "press"
        elif role == "AXSearchField" or (role == "AXTextField" and e.get("subrole") == "AXSearchField"):
            op, label = "set", "Search"
        else:
            continue
        # Tokens are short-lived. Bind a reference to the same control across fresh snapshots.
        identity = [key, name, title, i, role, label, e.get("parent_index"), e.get("frame")]
        digest = hashlib.sha256(json.dumps(identity, sort_keys=True).encode()).hexdigest()[:10]
        controls[f"{i}-{digest}"] = (op, label, e)
    return name, target, controls


def work(d, args):
    op = args[0]
    if op == "list":
        rows = [f"{key}  {name}" for key, name, _ in windows(d)]
        print("\n".join(rows) or "No supported Mac windows found.")
        return
    key = args[1]
    name, target, controls = inspect(d, key)
    if op == "look":
        print(name, key)
        rows = [f"{ref}  {action}  {label}" for ref, (action, label, e) in controls.items()
                if action != "set" or e.get("value") == ""]
        print("\n".join(rows) or "No supported buttons or empty search fields in this window.")
        return
    ref = args[2]
    if ref not in controls or controls[ref][0] != op:
        raise Refused("Control changed or unavailable. Run gdesk outside app look again.")
    e = controls[ref][2]
    params = dict(target, element_token=e["element_token"])
    if op == "set":
        if e.get("value") != "":
            raise Refused("Search field is occupied or unreadable. Choose an empty field.")
        params["value"] = args[3]
    result = d.structured("click" if op == "press" else "set_value", params)
    if result.get("effect") in ("refused", "not_applied", "suspected_noop"):
        raise Refused("The app did not confirm the action. Check the window before trying again.")
    if op == "set":
        try:
            _, _, after = inspect(d, key)
        except (Refused, Error):
            print("Search sent. Result not checked. Inspect the app before repeating.")
            return
        if ref in after and after[ref][2].get("value") == args[3]:
            print("Search field verified.")
            return
    print("Action sent. Result not checked. Inspect the app before repeating.")


def main(args):
    if (not args or len(args) != {"list": 1, "look": 2, "press": 3, "set": 4}.get(args[0])
            or len(args) >= 2 and not re.fullmatch(r"[1-9][0-9]*:[1-9][0-9]*", args[1])
            or len(args) >= 3 and not re.fullmatch(r"[0-9]+-[a-f0-9]{10}", args[2])
            or len(args) == 4 and (not args[3].strip() or len(args[3]) > 256 or not args[3].isprintable()
                                   or PRIVATE.search(args[3]))):
        print("Use gdesk outside app help for the exact window, reference and plain text format.", file=sys.stderr)
        return 2
    try:
        with Driver() as d:
            work(d, args)
        return 0
    except Refused as exc:
        print(exc, file=sys.stderr)
    except Error as exc:
        print(exc, file=sys.stderr)  # Driver.Error contains a plain message without raw app data.
    except (OSError, TypeError, ValueError, KeyError, AttributeError):
        print("Cua could not confirm this window or action. Check the app before trying again.", file=sys.stderr)
    return 1
