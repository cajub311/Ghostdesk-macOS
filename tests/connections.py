"""Disposable Hub folder, fake GitHub and the hidden WebKit panel. No real network requests."""
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
from unittest.mock import patch

project = Path(__file__).resolve().parents[1]
gdesk = project / "gdesk"


def check(label, value):
    assert value, label
    print("ok   ", label)


def g(*args, fail=False):
    r = subprocess.run([gdesk, *args], cwd=root, env=env, capture_output=True, text=True, timeout=25)
    assert (r.returncode != 0) == fail, (args, r.stderr)
    return (r.stderr if fail else r.stdout).strip()


def fake(name, body):
    path = root / "bin" / name
    path.write_text("#!/bin/sh\n" + body)
    path.chmod(0o700)


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "bin").mkdir()
    env = dict(os.environ, HOME=tmp, PATH=str(root / "bin") + os.pathsep + os.environ["PATH"])
    env.pop("GDESK_CONNECTION_REPORT", None)
    marker = root / "github-requests"
    fake("git", 'echo git@github.com:demo/repo.git')
    fake("gh", """echo call >> github-requests
[ "$1" = api ] && [ "$3" = github.com ] && [ "$5" = GET ] || exit 1
case "$6" in
 user) echo "discard-this-private-reply";;
 repos/demo/repo/issues*) echo '[{"number":3,"title":"Hello <img src=x>","kind":"PR"}]';;
 repos/demo/repo/actions*) echo '[{"id":8,"name":"Build","status":"completed","conclusion":"success"}]';;
 repos/demo/partial/issues*) echo '[]';;
 *) echo "discard-this-error" >&2; exit 1;;
esac
""")
    data = json.loads(g("connections", "--json"))
    check("no Hub is OK and local checks make no GitHub requests",
          data["guides"] == 0 and data["github"] == "local only" and not marker.exists())
    hub = root / ".ghostdesk"
    guides = hub / "skills"
    guide = guides / "draw/SKILL.md"
    guide.parent.mkdir(parents=True)
    guide.write_text("# Drawing")
    (guides / "draw.md").symlink_to(guide)
    (guides / "INDEX.md").write_text("ignored")
    discovery = hub / "knowledge/discovery"
    discovery.mkdir(parents=True)
    catalog = discovery / "catalog.json"
    catalog.write_text("bad json")
    check("damaged catalog cannot hide live guides", json.loads(g("connections", "--json"))["guides"] == 1)
    catalog.write_text(json.dumps(dict(generated_at="2020-03-01T12:00:00Z", items=[
        dict(kind="mcp", name="render", availability="enabled", invoke="secret-invoke"),
        dict(kind="plugin", name="draw", availability="disabled", source="private-path"),
        dict(kind="mcp", name="invalid;skip"), {}, None])))
    (discovery / "services.json").write_text(json.dumps(dict(services=[dict(label="test.gdesk-fixture", stdout="private-path")])))
    text = g("connections", "check", "--json")
    data = json.loads(text)
    check("status distinguishes verified GitHub, stale inventory and installed plugins",
          data["github"] == "verified" and data["repo"] == "demo/repo" and data["attention"]
          and [c["state"] for c in data["connectors"]] == ["enabled", "disabled"]
          and not any(s in text for s in ["discard-this", "private-path", "secret-invoke"]))
    result = json.loads(g("connections", "github", "--json"))
    check("GitHub GETs use origin and preserve partial results",
          result["items"][0]["kind"] == "PR" and result["runs"][0]["id"] == 8
          and json.loads(g("connections", "github", "demo/partial", "--json"))["runs"] is None)
    check("watch can follow one GitHub project",
          json.loads(g("connections", "watch", "--github", "demo/repo", "--json", "--seconds", "1")) == result)
    check("GitHub reports access failure without copying diagnostics",
          "Could not read" in g("connections", "github", "demo/unknown", fail=True))
    calls = marker.read_text()
    for repo in ["foo/..", "../bar", "x/y;bad", "x/y?token=bad", "x/y/z", "https://example.org"]:
        g("connections", "github", repo, fail=True)
    g("connections", "watch", "--github", "foo/..", fail=True)
    g("connections", "watch", "--github", "demo/repo", "--online", fail=True)
    check("invalid GitHub projects cannot make requests", marker.read_text() == calls)
    g("connections", "watch", "--seconds", "0", fail=True)
    g("connections", "watch", "--interval", "2", fail=True)
    g("connections", "--data", fail=True)
    mod = runpy.run_path(str(project / "modules/connections/run"))
    with patch.dict(mod["origin"].__globals__, call=lambda cmd: "https://secret@github.com/demo/repo.git"):
        check("origin with credentials is never printed", mod["origin"]() == "")
    with patch.dict(mod["live_services"].__globals__, DISCOVERY=discovery,
                    call=lambda cmd: "- 1 test.gdesk-fixture\n23 0 unrelated"):
        check("monitor filters unknown services and flags last exit", mod["live_services"]() ==
              [{"name": "test.gdesk-fixture", "state": "last exit 1"}])
    manifests = root / "modules/test"
    manifests.mkdir(parents=True)
    (manifests / "connection.json").write_text('{"cli":"hub-example","label":"Example"}')
    with patch.dict(mod["clients"].__globals__, ROOT=root), patch.object(shutil, "which", lambda s: s == "hub-example"):
        check("a new add-on can declare a command without invoking it",
              mod["clients"]() == [dict(name="Example", cli="hub-example")])

    if os.environ.get("GHOSTDESK_HOME"):
        home = Path(os.environ["GHOSTDESK_HOME"])
        assert home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()
        pane = g("panel", "connections")
        def page():
            return g("page", "text", "--in", pane)
        try:
            check("Connections panel opens offline", "access unchecked" in page() and marker.read_text() == calls)
            check("explicit check refreshes the same panel", g("connections", "check", "--panel") == pane and "Access verified" in page())
            print("Connections preview", g("page", "shot", "--in", pane), flush=True)
            check("watch reuses the intended panel", g("connections", "watch", "--panel", "--seconds", "1") == pane)
            check("GitHub rows stay plain text", g("connections", "github", "--panel") == pane and "Hello <img src=x>" in page()
                  and g("page", "js", "return document.images.length", "--in", pane) == "0")
            def draft(group):
                return g("page", "js", f"""document.querySelectorAll('nav button')[{group}].click();
                    document.querySelector('.row button').click();
                    const text = document.querySelector('textarea').value;
                    document.querySelector('#copy').click();
                    const note = document.querySelector('#note').textContent;
                    document.querySelector('#close').click();
                    return text + note;""", "--in", pane)
            pr = draft(0)
            check("GitHub drafts use links without importing titles or posting",
                  "github.com/demo/repo/pull/3" in pr and "Hello" not in pr and "⌘C" in pr
                  and "github.com/demo/repo/actions/runs/8" in draft(1))
            check("panel refresh respects the original number", g("panel", "connections", "--refresh", pane) == pane)
            check("connector requests identify the selected tool", "render mcp" in draft(1))
            check("no connector report on disk", not (home / "addons/connections/data.js").exists())
        finally:
            g("close", pane)
        check("a closed monitor stays closed", "no longer open" in g("panel", "connections", "--refresh", pane, fail=True))
