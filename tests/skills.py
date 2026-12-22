"""Offline checks with a disposable home directory. No app or personal guides needed."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def guide(folder, text):
    folder.mkdir(parents=True)
    (folder / "SKILL.md").write_text(text, encoding="utf8")


def skills(*args, reject=False):
    res = subprocess.run(["./gdesk", "skills", *args], capture_output=True, text=True,
                         env=dict(os.environ, HOME=str(root)), timeout=10)
    assert (res.returncode != 0) == reject, (args, res.stderr)
    return res.stdout


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    project = Path(__file__).resolve().parents[1] / "skills"
    bundled = json.loads(skills("--json"))
    assert {"gdesk", "upgrade"} <= {row["name"] for row in bundled}
    assert all(row["sources"] == ["ghostdesk"] for row in bundled)
    assert Path(skills("path", "gdesk").strip()) == project / "gdesk/SKILL.md"

    hub, cursor = root / ".ghostdesk/skills", root / ".cursor/skills"
    guide(hub / "gdesk", "# My own guide")
    (hub / "upgrade").symlink_to(project / "upgrade")
    guide(hub / "desk", "---\ndescription: >\n  Test a browser\n  with café\n---\nDetails")
    guide(cursor / "desk", "---\ndescription: \"Another guide\"\n---\nCursor only")
    guide(root / ".codex/skills/.system/create", "# Create")
    guide(root / ".codex/plugins/cache/local/notes/1.0/skills/sketch", "# Sketch")
    (hub / "legacy.md").write_text("# Standalone")
    (hub / "desk.md").symlink_to(hub / "desk/SKILL.md")
    (hub / "missing.md").symlink_to(hub / "missing/SKILL.md")
    (cursor / "copy").symlink_to(hub / "desk")
    (root / "outside.txt").write_text("unrelated")
    (hub / "wrong.md").symlink_to(root / "outside.txt")
    rows = json.loads(skills("--json"))
    assert len(rows) == len({row["name"] for row in rows}) == len(bundled) + 6
    assert skills("read", "gdesk").strip() == "# My own guide"
    assert skills("read", "ghostdesk:gdesk") == (project / "gdesk/SKILL.md").read_text(encoding="utf8")
    assert next(row["sources"] for row in rows if row["name"] == "upgrade") == ["hub", "ghostdesk"]
    assert skills("path", "ghostdesk:upgrade") == skills("path", "upgrade")
    payload = json.loads(skills("--data", "--memory-only"))
    assert {r["name"] for r in payload["guides"]} == {r["name"] for r in rows}
    assert not payload["tools"] and "preview" not in payload and "Details" not in str(payload)
    assert {row["name"] for row in json.loads(skills("--hub", "--json"))} == {"desk", "gdesk", "upgrade", "legacy"}
    assert json.loads(skills("suggest", "please test a café browser", "--hub", "--json"))[0]["name"] == "desk"
    assert skills("read", "--hub", "desk") == skills("read", "hub:desk")
    print("ok    Filter Guide Library, rank a task, keep guide bodies out of the list")
    assert json.loads(skills("BROWSER", "café", "--json")) == [
        {"name": "desk", "description": "Test a browser with café", "sources": ["hub", "cursor"]}]
    assert "legacy" in skills("standalone")
    assert skills("read", "cursor:desk").endswith("Cursor only")
    assert skills("read", "desk").endswith("Details")
    assert skills("read", "cursor:copy") == skills("read", "desk")
    assert Path(skills("path", "desk").strip()) == (hub / "desk/SKILL.md").resolve()
    for name in ["wrong", "missing", "../../outside.txt", str(root / "outside.txt")]:
        assert not skills("read", name, reject=True)
    assert not skills("read", reject=True)
    print("ok    Local skills, duplicate names, links, search, paths and missing guides")

    old = root / ".claude/plugins/cache/local/notes/z-old"
    new = old.with_name("a-new")
    guide(old / "skills/desk", "# Old version")
    guide(old / "skills/legacy-only", "# Kept from older version")
    guide(new / "skills/desk", "# Updated version")
    guide(new / ".claude/skills/extra", "# Nested inside the plugin")
    guide(new / "skills/bad name", "# Unsupported name")
    guide(root / ".cursor/plugins/cache/local/notes/hash/tasks/group/skills/desk", "# Cursor plugin")
    guide(root / ".cursor/plugins/cache/local/first/hash/skills/draw", "# First provider")
    guide(root / ".cursor/plugins/cache/other/first/hash/skills/draw", "# Second provider")
    (new / "skills/escaped").symlink_to(hub / "desk")
    os.utime(old, (100, 100))
    os.utime(new, (200, 200))
    cached = json.loads(skills("cache", "--json"))
    assert len(cached) == 7 and len({r["name"] for r in cached}) == 7
    assert {r["cache"] for r in cached} == {"Codex cache", "Claude cache", "Cursor cache"}
    assert "[Claude cache]" in skills("updated")
    assert skills("read", "claude.notes:desk").strip() == "# Updated version"
    assert "Details" in skills("read", "desk")
    assert skills("read", "cursor.notes.tasks.group:desk").strip() == "# Cursor plugin"
    assert "older version" in skills("read", "legacy-only")
    assert "Nested" in skills("read", "extra")
    assert not skills("read", "escaped", reject=True)
    print("ok    Plugin caches, nested guides, labels, version selection and source collisions")


    discovery = root / ".ghostdesk/knowledge/discovery/catalog.json"
    discovery.parent.mkdir(parents=True)
    discovery.write_text("not valid JSON")
    assert not json.loads(skills("tools", "--json"))
    assert json.loads(skills("--hub", "--json"))
    tools = [dict(id="command.paint", name="Paint", kind="command", summary="Draw art", availability="installed",
                  invoke="do-not-run", source="private-path")]
    discovery.write_text(json.dumps(dict(generated_at="2026-12-21T20:00", items=[
        *tools, dict(tools[0], id="art;echo"), dict(tools[0], broken_reason="missing"), None,
        dict(tools[0], kind="project"), dict(tools[0], availability="disabled")])))
    assert json.loads(skills("tools", "ART", "--json")) == [
        dict(id="command.paint", name="Paint", description="Draw art", kind="command")]
    assert "2026-12-21" in skills("tools", "paint") and "gdesk skills tools command.paint" in skills("tools")
    print("ok    Toolbox skips missing, broken and invalid entries and excludes launch commands")

    # A disposable stand-in records argv only. No test starts an AI or contacts a real chat.
    fake = root / "copy"
    run = fake / "modules/skills/run"
    run.parent.mkdir(parents=True)
    shutil.copy2("modules/skills/run", run)
    recorder = fake / "gdesk"
    recorder.write_text("#!/usr/bin/env python3\nimport json, sys\nprint(json.dumps(sys.argv[1:]))\n")
    recorder.chmod(0o700)

    def use(*args, failed=False):
        result = subprocess.run([run, "use", *args], text=True, capture_output=True,
                                env=dict(os.environ, HOME=str(root)), timeout=8)
        assert (result.returncode != 0) == failed, args
        if failed:
            assert not result.stdout and "usage" in result.stderr, args
        return result.stdout.strip()

    task = "Test café $(echo text) and --copy safely"
    draft = use("desk", task)
    assert "gdesk skills read hub:desk" in draft and draft.endswith(task)
    assert "Details" not in draft and "read cursor:desk" in use("cursor:desk")
    assert json.loads(use("desk", "--to", "#7", task)) == ["tell", "7", draft]
    for client in ["opencode", "claude", "codex", "grok", "cursor-agent", "agy", "claude2"]:
        assert json.loads(use("desk", task, "--new", client)) == ["new", client, draft]
    for args in [("missing", task), ("desk", "--to", "3"), ("desk", task, "--to", "blue"),
                 ("desk", task, "--new", "evil"), ("desk", "x\ny", "--new", "codex"),
                 ("desk", task, "--to", "3", "--new", "codex")]:
        use(*args, failed=True)
    print("ok    Guide handoffs default to drafts, target only exact numbers or known launchers")


if os.environ.get("GHOSTDESK_HOME"):
    home = Path(os.environ["GHOSTDESK_HOME"])
    assert home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()
    root = home / "guides"
    guide(root / ".ghostdesk/skills/example", "# Browser guide\nExample body <script>window.unwanted=true</script>")
    guide(root / ".ghostdesk/skills/second", "# This <b>stays</b> text")
    guide(root / ".cursor/plugins/cache/sample/tools/1.0/skills/paint", "# Drawing tools")

    def g(*args):
        return subprocess.check_output(["./gdesk", *args], env=dict(os.environ, HOME=str(root)),
                                       timeout=15, text=True).strip()

    path = root / ".ghostdesk/knowledge/discovery/catalog.json"
    path.parent.mkdir(parents=True)
    path.write_text(json.dumps(dict(generated_at="2026-12-21", items=tools)))
    pane = g("panel", "skills")

    def js(code):
        return g("page", "js", code, "--in", pane)

    try:
        assert g("page", "js", "return document.querySelectorAll('li').length", "--in", pane) == str(len(bundled) + 3)
        assert g("page", "js", "return document.querySelectorAll('b').length", "--in", pane) == "0"
        assert "Cursor cache" in g("page", "text", "--in", pane)
        print("Skills preview", g("page", "shot", "--in", pane), flush=True)
        g("page", "look", "--in", pane)
        g("page", "fill", "1", "browser", "--in", pane)
        result = g("page", "text", "--in", pane)
        assert "gdesk skills read hub:example" in result and "stays" not in result, result
        assert "Example body" not in result
        assert js("document.querySelector('#hub').click(); return document.querySelectorAll('li').length") == "1"
        assert js("document.querySelector('li button').click(); return String(document.querySelector('dialog').open)") == "true"
        js("const task = document.querySelector('#task'); task.value='Check my page'; task.dispatchEvent(new Event('input'));")
        draft = js("return document.querySelector('#request').value")
        assert draft == g("skills", "use", "example", "Check my page"), draft
        print("Request preview", g("page", "shot", "--in", pane), flush=True)
        # Synthetic button presses can select text but never touch the system clipboard.
        assert js("document.querySelector('#copy').click(); return document.querySelector('#note').textContent").startswith("Selected.")
        assert js("const r = document.querySelector('#request'); return String(r.selectionEnd - r.selectionStart)") == str(len(draft))
        assert g("panel", "skills") == pane
        assert js("return document.querySelector('#request').value") == draft
        assert g("skills", "show", "second") == pane
        assert js("return document.querySelector('#task').value") == ""
        assert js("return document.querySelector('pre').textContent") == "# This <b>stays</b> text"
        assert g("skills", "show", "example") == pane
        assert "Example body" in js("return document.querySelector('pre').textContent")
        assert js("return typeof window.unwanted") == "undefined"
        assert js("return typeof window.webkit?.messageHandlers?.desk") == "undefined"
        js("document.querySelector('#close').click(); document.querySelector('input').value=''; document.querySelector('#tools').click()")
        assert "gdesk skills tools command.paint" in g("page", "text", "--in", pane)
        assert "do-not-run" not in g("page", "text", "--in", pane)
        print("ok    Guide Library picker, request preview, draft preservation and safe on-demand guide reader")
        assert not (home / "addons/skills/data.js").exists()
        print("ok    Skills panel renders plain text, filters and refreshes without a disk index")
    finally:
        g("close", pane)
