"""Search saved AI conversations. No index and nothing written to disk."""
from concurrent.futures import ThreadPoolExecutor
import glob
import json
import os
import re
import sqlite3
import sys
import time
import unicodedata
import urllib.parse

WORD = re.compile(r"\w")
UUID = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
OPENCODE = re.compile(r"^ses_[a-zA-Z0-9_-]{1,100}$")
LOWER = bytes.maketrans(b"ABCDEFGHIJKLMNOPQRSTUVWXYZ", b"abcdefghijklmnopqrstuvwxyz")
AIS = {
    "claude": "Claude", "claude2": "Claude", "codex": "Codex", "codex2": "Codex",
    "grok": "Grok", "cursor": "Cursor", "cursor-agent": "Cursor",
    "agy": "Antigravity", "antigravity": "Antigravity", "opencode": "OpenCode",
}


def logs_home():
    return os.environ.get("GHOSTDESK_LOGS") or os.path.expanduser("~")


def json_inner(text, ascii=False):
    return json.dumps(text, ensure_ascii=ascii)[1:-1]


def needles_for(query):
    forms, seen, out = set(), set(), []
    for text in {query, query.lower(), query.upper(), query.casefold()}:
        forms.update((text, json_inner(text), json_inner(text, True)))
    for text in forms:
        raw = text.encode("utf-8").translate(LOWER)
        if raw and raw not in seen:
            seen.add(raw)
            out.append(raw)
    return out


def might(data, needles, query):
    low = data.translate(LOWER)
    if any(n in low for n in needles):
        return True
    if any(ord(c) > 127 for c in query):
        folded = unicodedata.normalize("NFC", data.decode("utf-8", "ignore")).casefold()
        q = query.casefold()
        return q in folded or json_inner(q) in folded or json_inner(q, True) in folded
    return False


def might_file(path, needles, query):
    overlap = max((len(n) for n in needles), default=1) + 8
    try:
        with open(path, "rb") as f:
            prev = b""
            while chunk := f.read(4_000_000):
                buf = prev + chunk
                if might(buf, needles, query):
                    return True
                prev = buf[-overlap:]
        return False
    except OSError:
        return False


def texts(value, only=None):
    if isinstance(value, str):
        return value
    if not isinstance(value, list):
        return ""
    parts = []
    for item in value:
        if isinstance(item, str):
            parts.append(item)
        elif isinstance(item, dict) and (only is None or item.get("type") in only) and isinstance(item.get("text"), str):
            parts.append(item["text"])
    return "\n".join(parts)


def inside(text, tag):
    start = text.find(f"<{tag}>")
    if start < 0:
        return text
    start += len(tag) + 2
    end = text.find(f"</{tag}>", start)
    return text[start:end if end >= 0 else None]


def spoken(text):
    text = (text or "").strip()
    if not text or text.startswith("<") or text.startswith("# AGENTS.md") or text.startswith("[From "):
        return ""
    return text


def add_lines(out, text, tag=None):
    if tag:
        text = inside(text or "", tag)
    for line in (text or "").splitlines():
        s = line.strip()
        if s and not s.startswith("<") and not s.startswith("# AGENTS.md") and not s.startswith("[From "):
            out.append(line)


def first_request(text, current):
    if current:
        return current
    for line in (text or "").splitlines():
        line = spoken(line)
        if WORD.search(line):
            return line
    return ""


def hint():
    if sys.stderr.isatty():
        print("Searching saved conversations…", file=sys.stderr, flush=True)


def claude_lines(rows):
    lines, request, cwd, helper = [], "", "", False
    for j in rows:
        if j.get("isSidechain") is True:
            return True, cwd, request, lines
        if not cwd:
            cwd = j.get("cwd") or ""
        kind = j.get("type")
        msg = j.get("message") if isinstance(j.get("message"), dict) else {}
        if j.get("isCompactSummary") is True:  # Claude's own notes, which repeat what was said before
            continue
        if kind == "user" and j.get("isMeta") is not True:
            content = msg.get("content")
            if isinstance(content, list) and content and all(
                    isinstance(x, dict) and x.get("type") == "tool_result" for x in content):
                continue
            text = content if isinstance(content, str) else texts(content, {"text"})
            request = first_request(text, request)
            add_lines(lines, text)
        elif kind == "assistant":
            add_lines(lines, texts(msg.get("content"), {"text"}))
        elif isinstance(j.get("lastPrompt"), str):
            request = first_request(j["lastPrompt"], request)
    return helper, cwd, request, lines


def codex_lines(rows):
    lines, request, cwd = [], "", ""
    for j in rows:
        payload = j.get("payload") if isinstance(j.get("payload"), dict) else {}
        if j.get("type") == "session_meta":
            source = payload.get("source")
            if (isinstance(source, dict) and source.get("subagent") is not None) or payload.get("parent_thread_id"):
                return True, cwd, request, lines
            cwd = payload.get("cwd") or cwd
        role, kind = payload.get("role"), payload.get("type")
        text = ""
        user = False
        if kind == "user_message":
            text, user = payload.get("message") or "", True
        elif kind == "agent_message":
            text = payload.get("message") or ""
        elif kind == "message" and role == "user":
            text, user = texts(payload.get("content"), {"input_text", "text"}), True
        elif kind == "message" and role == "assistant":
            text = texts(payload.get("content"), {"output_text", "text"})
        if not text:
            continue
        tag = "user_query" if "<user_query>" in text else None
        visible = inside(text, "user_query") if tag else text
        if user:
            request = first_request(visible, request)
        add_lines(lines, visible)
    return False, cwd, request, lines


def grok_lines(rows):
    lines, request = [], ""
    for j in rows:
        if j.get("type") == "user" and j.get("synthetic_reason") is None:
            text = texts(j.get("content"), {"text"})
            visible = inside(text, "user_query")
            request = first_request(visible, request)
            add_lines(lines, visible)
        elif j.get("type") == "assistant":
            add_lines(lines, texts(j.get("content"), {"text"}))
    return False, "", request, lines


def cursor_lines(rows):
    lines, request = [], ""
    for j in rows:
        msg = j.get("message") if isinstance(j.get("message"), dict) else {}
        content = msg.get("content")
        if j.get("role") == "user":
            text = content if isinstance(content, str) else texts(content, {"text"})
            visible = inside(text or "", "user_query")
            request = first_request(visible, request)
            add_lines(lines, visible)
        elif j.get("role") == "assistant":
            add_lines(lines, content if isinstance(content, str) else texts(content, {"text"}))
    return False, "", request, lines


def agy_lines(rows):
    lines, request = [], ""
    for j in rows:
        kind, text = j.get("type"), j.get("content") if isinstance(j.get("content"), str) else ""
        if kind == "USER_INPUT":
            visible = inside(text, "USER_REQUEST")
            request = first_request(visible, request)
            add_lines(lines, visible)
        elif kind == "PLANNER_RESPONSE":
            add_lines(lines, text)
    return False, "", request, lines


PARSERS = {"Claude": claude_lines, "Codex": codex_lines, "Grok": grok_lines,
           "Cursor": cursor_lines, "Antigravity": agy_lines}
KEEP = {
    "Claude": (b'"user"', b'"assistant"', b"lastPrompt", b"isSidechain", b'"cwd"'),
    "Codex": (b"session_meta", b"user_message", b"agent_message", b'"user"', b'"assistant"'),
    "Grok": (b'"user"', b'"assistant"'),
    "Cursor": (b'"user"', b'"assistant"'),
    "Antigravity": (b"USER_INPUT", b"PLANNER_RESPONSE"),
}


def load_jsonl(path, ai):
    rows, keep = [], KEEP[ai]
    try:
        with open(path, "rb") as f:
            for line in f:
                if not line.strip() or not any(mark in line for mark in keep):
                    continue
                try:
                    j = json.loads(line)
                except ValueError:
                    continue
                if isinstance(j, dict):
                    rows.append(j)
    except OSError:
        return []
    return rows


def grok_meta(path):
    folder = os.path.dirname(path)
    try:
        with open(folder + "/summary.json", encoding="utf-8") as f:
            info = json.loads(f.read())
    except (OSError, ValueError):
        info = {}
    if not isinstance(info, dict):
        return False, ""
    cwd = ""
    if isinstance(info.get("info"), dict):
        cwd = info["info"].get("cwd") or ""
    if not cwd:
        cwd = urllib.parse.unquote(os.path.basename(os.path.dirname(folder)))
    return info.get("session_kind") == "subagent", cwd


def cursor_cwd(home, ident):
    for meta in glob.glob(os.path.join(home, ".cursor", "chats", "*", ident, "meta.json")):
        try:
            with open(meta, encoding="utf-8") as f:
                j = json.loads(f.read())
        except (OSError, ValueError):
            continue
        if isinstance(j, dict) and isinstance(j.get("cwd"), str):
            return j["cwd"]
    return ""


def agy_meta(home):
    found = {}
    path = os.path.join(home, ".gemini/antigravity-cli/conversation_summaries.db")
    if not os.path.isfile(path):
        return found
    db = None
    try:
        db = sqlite3.connect("file:" + path + "?mode=ro", uri=True)
        for ident, preview, uris, parent in db.execute(
                "select conversation_id, preview, workspace_uris, parent_conversation_id from conversation_summaries"):
            folder = ""
            try:
                for uri in json.loads(uris or "[]"):
                    if isinstance(uri, str) and uri.startswith("file:"):
                        folder = "/" + urllib.parse.unquote(uri[5:]).lstrip("/")
                        break
            except ValueError:
                pass
            found[ident] = {"helper": bool(parent), "cwd": folder, "preview": preview or ""}
    except sqlite3.Error:
        pass
    finally:
        if db:
            db.close()
    return found


def wanted(only):
    if not only:
        return None
    key = only.lower()
    if key in AIS:
        return AIS[key]
    for name in set(AIS.values()):
        if key == name.lower():
            return name
    return False


def collect(home, cutoff, only):
    want = wanted(only)
    if want is False:
        return None
    items = []

    def add_file(ai, ident, path):
        if want and ai != want:
            return
        if not UUID.match(ident):
            return
        try:
            when = os.path.getmtime(path)
        except OSError:
            return
        if when >= cutoff:
            items.append((when, ai, ident, path))

    if not want or want == "Claude":
        for path in glob.glob(os.path.join(home, ".claude*", "projects", "*", "*.jsonl")):
            add_file("Claude", os.path.splitext(os.path.basename(path))[0], path)
    if not want or want == "Codex":
        for path in glob.glob(os.path.join(home, ".codex*", "sessions", "**", "rollout-*.jsonl"), recursive=True):
            add_file("Codex", os.path.splitext(os.path.basename(path))[0][-36:], path)
    if not want or want == "Grok":
        for path in glob.glob(os.path.join(home, ".grok/sessions/*/*/chat_history.jsonl")):
            add_file("Grok", os.path.basename(os.path.dirname(path)), path)
    if not want or want == "Cursor":
        for path in glob.glob(os.path.join(home, ".cursor/projects/*/agent-transcripts/*/*.jsonl")):
            add_file("Cursor", os.path.splitext(os.path.basename(path))[0], path)
    if not want or want == "Antigravity":
        for path in glob.glob(os.path.join(home, ".gemini/antigravity-cli/brain/*/.system_generated/logs/transcript.jsonl")):
            add_file("Antigravity", path.split("/brain/")[1].split("/")[0], path)
    if not want or want == "OpenCode":
        db = os.path.join(home, ".local/share/opencode/opencode.db")
        if os.path.isfile(db):
            con = None
            try:
                con = sqlite3.connect("file:" + db + "?mode=ro", uri=True)
                for ident, updated in con.execute(
                        "select id, time_updated from session_v2 where parent_id is null and time_archived is null"):
                    if not isinstance(ident, str) or not OPENCODE.match(ident):
                        continue
                    try:
                        when = float(updated) / 1000.0
                    except (TypeError, ValueError):
                        continue
                    if when >= cutoff:
                        items.append((when, "OpenCode", ident, "opencode:" + ident))
            except sqlite3.Error:
                pass
            finally:
                if con:
                    con.close()
    items.sort(key=lambda row: row[0], reverse=True)
    seen, unique = set(), []
    for row in items:
        if row[2] in seen:
            continue
        seen.add(row[2])
        unique.append(row)
    return unique


def opencode_raw(home, ident):
    db = os.path.join(home, ".local/share/opencode/opencode.db")
    con = None
    try:
        con = sqlite3.connect("file:" + db + "?mode=ro", uri=True)
        blobs = [r[0] for r in con.execute(
            "select data from session_message where session_id=? and type in ('user','assistant') order by seq", (ident,))]
        blobs += [r[0] for r in con.execute(
            "select data from session_part where session_id=? and type='text' order by ordinal", (ident,))]
    except sqlite3.Error:
        return b""
    finally:
        if con:
            con.close()
    return "\n".join(b for b in blobs if isinstance(b, str)).encode("utf-8", "replace")


def opencode_lines(home, ident):
    cwd, request, lines = "", "", []
    db = os.path.join(home, ".local/share/opencode/opencode.db")
    con, parts = None, []
    try:
        con = sqlite3.connect("file:" + db + "?mode=ro", uri=True)
        row = con.execute("select directory from session_v2 where id=?", (ident,)).fetchone()
        cwd = row[0] if row and isinstance(row[0], str) else ""
        for kind, data in con.execute(
                "select type, data from session_message where session_id=? order by seq", (ident,)):
            try:
                j = json.loads(data)
            except (TypeError, ValueError):
                continue
            if not isinstance(j, dict):
                continue
            if kind == "user":
                text = j.get("text") or ""
                request = first_request(text, request)
                add_lines(lines, text)
            elif kind == "assistant":
                add_lines(lines, texts(j.get("content"), {"text"}))
        parts = list(con.execute(
            "select data from session_part where session_id=? and type='text' order by ordinal", (ident,)))
    except sqlite3.Error:
        return cwd, request, lines
    finally:
        if con:
            con.close()
    for (data,) in parts:
        try:
            j = json.loads(data)
        except (TypeError, ValueError):
            continue
        if isinstance(j, dict):
            add_lines(lines, j.get("text") or "")
    seen, unique = set(), []
    for line in lines:
        if line not in seen:
            seen.add(line)
            unique.append(line)
    return cwd, request, unique


def find_hits(query, days, only, limit, clean, deadline):
    home = logs_home()
    items = collect(home, time.time() - days * 86400, only)
    if items is None:
        return None, "Unknown AI. Use claude, codex, grok, cursor, agy or opencode."
    needles = needles_for(query)
    phrase = re.compile(re.escape(query), re.I)
    agy = agy_meta(home)
    hits, leftover = [], []
    workers = min(4, max(1, os.cpu_count() or 1))

    def scan(item):
        when, ai, ident, path = item
        if path.startswith("opencode:"):
            raw = opencode_raw(home, ident)
            return item, might(raw, needles, query)
        return item, might_file(path, needles, query)

    i = 0
    with ThreadPoolExecutor(max_workers=workers) as pool:
        while i < len(items) and len(hits) < limit:
            if time.monotonic() > deadline:
                leftover = items[i:]
                break
            batch = items[i:i + workers]
            i += len(batch)
            timed_out = False
            for item, found in pool.map(scan, batch):
                if timed_out or time.monotonic() > deadline:
                    leftover.append(item)
                    timed_out = True
                    continue
                if not found:
                    continue
                when, ai, ident, path = item
                helper, cwd, request, lines = False, "", "", []
                if ai == "OpenCode":
                    cwd, request, lines = opencode_lines(home, ident)
                else:
                    helper, cwd, request, lines = PARSERS[ai](load_jsonl(path, ai))
                    if ai == "Grok":
                        helper, cwd = grok_meta(path)
                    elif ai == "Cursor":
                        cwd = cursor_cwd(home, ident)
                    elif ai == "Antigravity":
                        meta = agy.get(ident) or {}
                        helper = helper or meta.get("helper")
                        cwd = meta.get("cwd") or cwd
                        request = request or spoken(meta.get("preview") or "")
                if helper:
                    continue
                matched = []
                for line in lines:
                    line = clean(line)
                    if line and phrase.search(line) and line not in matched:
                        matched.append(line[:180] + ("…" if len(line) > 180 else ""))
                    if len(matched) >= 3:
                        break
                if not matched:
                    continue
                folder = cwd if isinstance(cwd, str) and cwd.startswith("/") and "\0" not in cwd else home
                hits.append({
                    "date": time.strftime("%Y-%m-%d %H:%M", time.localtime(when)),
                    "ai": ai, "folder": folder, "request": clean(request)[:180],
                    "lines": matched, "id": ident, "resume": "gdesk resume " + ident,
                })
                if len(hits) >= limit:
                    break
            if timed_out:
                leftover.extend(items[i:])
                break
    note = ""
    if leftover:
        names = ", ".join(sorted({row[1] for row in leftover}))
        note = f"Stopped after 20 seconds. Not searched: {len(leftover)} older conversations ({names})."
    return hits, note


def show(hits, note, as_json):
    if as_json:
        print(json.dumps({"matches": hits, "partial": note}, ensure_ascii=False))
        return
    if not hits:
        print("No matches in saved conversations.")
    for hit in hits:
        print(f"{hit['date']}  {hit['ai']}  {hit['folder']}")
        if hit["request"]:
            print("  " + hit["request"])
        for line in hit["lines"]:
            print("  " + line)
        print("  " + hit["resume"])
        print()
    if note:
        print(note)
