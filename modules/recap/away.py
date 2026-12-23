"""What happened while the user was away: waiting, stopped, finished, still working."""
import json, os, re, subprocess, time
from concurrent.futures import ThreadPoolExecutor, wait

GDESK = os.path.join(os.path.dirname(os.path.realpath(__file__)), "../../gdesk")
BUDGET = 4.4
EACH = 1.3
GROUPS = (("waiting", "Waiting on you"), ("stopped", "Stopped early"),
          ("finished", "Finished"), ("working", "Still working"))
HELP = "To open a chat: press ⌘Y, or Find (⌃⌘F) then its number, or gdesk show and the number."
NONE = "Nothing new while you were away."
IDS = re.compile(r"g?[1-9][0-9]{0,11}\Z")


def ask(args, timeout):
    try:
        return subprocess.run([GDESK, *args], capture_output=True, text=True, timeout=max(0.05, timeout),
                              stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        return None


def plain(text):
    text = "" if text is None else str(text)
    text = "".join(ch if ch.isprintable() or ch in "\n\t" else " " for ch in text)
    text = re.sub(r"```+", "", text)
    text = re.sub(r"`+", "", text)
    text = re.sub(r"!\[([^\]]*)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"\[([^\]]+)\]\([^)]*\)", r"\1", text)
    text = re.sub(r"(?m)^\s{0,3}#{1,6}\s*", "", text)
    text = re.sub(r"(?m)^\s*>\s?", "", text)
    text = re.sub(r"(?m)^\s*[-*+]\s+", "", text)
    text = re.sub(r"[*_~]+", "", text)
    return " ".join(text.split())


def sentences(text, n=2, limit=360):
    text = plain(text)
    if not text:
        return ""
    bits = [b.strip() for b in re.findall(r".+?(?:[.!?](?=\s|$)|$)", text) if b.strip()]
    out = []
    for bit in bits:
        out.append(bit)
        if len(out) >= n:
            break
        if len(" ".join(out)) >= limit and re.search(r"[.!?]$", bit):
            break
    said = " ".join(out) if out else text
    if len(said) > limit and not re.search(r"[.!?]$", said):
        cut = said[:limit].rsplit(" ", 1)[0]
        said = cut or said[:limit]
    return said


def from_screen(screen):
    lines = [plain(ln) for ln in (screen or "").splitlines()]
    lines = [ln for ln in lines if ln][-22:]
    asked = [ln for ln in lines if "?" in ln]
    if asked:
        return sentences(asked[-1], 2)
    return sentences(" ".join(lines[-3:]), 2) if lines else ""


def question(chat, end):
    got = ask(["read", str(chat["id"])], min(EACH, end - time.monotonic()))
    if got and got.returncode == 0:
        text = from_screen(got.stdout)
        if text:
            return text
    return sentences(chat.get("task") or chat.get("title") or "It is waiting for you.", 2)


def clock(until):
    if until is None or until == "":
        return ""
    if isinstance(until, (int, float)):
        return time.strftime("%-I:%M%p", time.localtime(until)).lower()
    said = str(until).strip()
    try:
        return time.strftime("%-I:%M%p", time.localtime(float(said))).lower()
    except ValueError:
        pass
    for fmt in ("%Y-%m-%dT%H:%M:%S", "%Y-%m-%d %H:%M:%S", "%H:%M", "%I:%M%p", "%I:%M %p"):
        try:
            return time.strftime("%-I:%M%p", time.strptime(said.replace("Z", ""), fmt)).lower()
        except ValueError:
            continue
    return said


def why(chat):
    reason = plain(chat.get("reason") or "")
    if reason:
        return sentences(reason, 2)
    tool = plain(chat.get("lastTool") or "")
    return ("Its last step was " + tool + ".") if tool else ""


def paused(chat):
    when = clock(chat.get("until"))
    if when:
        return "Paused until " + when + ", then it goes on by itself."
    return sentences(chat.get("task") or "It does not say what it is doing.", 2)


def row(chat, text):
    return {"id": str(chat["id"]), "name": plain(chat.get("name") or "Chat"), "color": plain(chat.get("color") or ""),
            "status": chat.get("status") or "", "text": text or ""}


def replies(ids, end):
    got = {}
    for i in range(0, len(ids), 24):
        chunk = ids[i:i + 24]
        r = ask(["replies", *chunk, "--json"], end - time.monotonic())
        if not r or r.returncode or not r.stdout.strip():
            continue
        try:
            rows = json.loads(r.stdout)
        except ValueError:
            continue
        if not isinstance(rows, list):
            continue
        for item in rows:
            if isinstance(item, dict) and item.get("reply"):
                got[str(item.get("id"))] = sentences(item["reply"], 2)
    return got


def collect(chats):
    end = time.monotonic() + BUDGET
    groups = {key: [] for key, _ in GROUPS}
    waiting, finished, ready = [], [], []
    for chat in chats:
        status = chat.get("status") or "open"
        if status == "needs you":
            waiting.append(chat)
        elif status in ("failed", "interrupted"):
            ready.append(("stopped", chat, why(chat)))
        elif status == "done" and chat.get("new") is True:
            finished.append(chat)
        elif status == "paused":
            ready.append(("working", chat, paused(chat)))
        elif status == "working":
            ready.append(("working", chat, sentences(chat.get("task") or "It does not say what it is doing.", 2)))
    ids = [str(c["id"]) for c in finished if IDS.fullmatch(str(c["id"]))]
    pool = ThreadPoolExecutor(max_workers=4)
    batch = pool.submit(replies, ids, end) if ids else None
    jobs = {pool.submit(question, chat, end): chat for chat in waiting}
    done, _ = wait(list(jobs) + ([batch] if batch else []), timeout=max(0.05, end - time.monotonic()))
    answers = {}
    if batch and batch in done:
        try:
            answers = batch.result() or {}
        except Exception:
            answers = {}
    for fut, chat in jobs.items():
        text = ""
        if fut in done:
            try:
                text = fut.result()
            except Exception:
                text = ""
        if not text:
            text = sentences(chat.get("task") or "", 2)
        groups["waiting"].append(row(chat, text))
    for chat in finished:
        groups["finished"].append(row(chat, answers.get(str(chat["id"]), "")))
    for kind, chat, text in ready:
        groups[kind].append(row(chat, text))
    pool.shutdown(wait=False, cancel_futures=True)
    for key, _ in GROUPS:
        groups[key].sort(key=lambda r: (len(r["id"]), r["id"]))
    return groups


def empty(groups):
    return not any(groups.get(key) for key, _ in GROUPS)


def show(groups):
    print(HELP)
    print()
    if empty(groups):
        print(NONE)
        print()
        return
    for key, title in GROUPS:
        rows = groups.get(key) or []
        if not rows:
            continue
        print(title)
        for item in rows:
            bits = [item["name"]]
            if item["color"]:
                bits.append(item["color"])
            bits.append("#" + item["id"])
            print("  " + " · ".join(bits))
            if item["text"]:
                print("    " + item["text"])
        print()
