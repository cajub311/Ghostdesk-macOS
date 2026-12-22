"""Run the outside dispatcher with pretend tools only. Use a separate Python process."""
import contextlib
import io
import os
from pathlib import Path
import re
import runpy
import sys
import tempfile
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1] / "modules" / "outside"
SECRET = "dummy-private-value-9287"


class RealToolBlocked(BaseException):
    """A missing mock must fail the test, even inside a CLI's except Exception."""


def offline(event, args):
    if event in {"subprocess.Popen", "os.system", "os.exec", "os.fork", "os.forkpty",
                 "os.posix_spawn", "os.spawn", "os.kill", "os.killpg", "socket.connect",
                 "socket.bind", "socket.sendto", "socket.getaddrinfo"}:
        raise RealToolBlocked(event)


def call(*args, exits=(0,)):
    stream = io.StringIO()
    command = str(ROOT / "run")
    with patch.object(sys, "argv", [command, *args]), patch.object(sys, "path", sys.path[:]), \
            contextlib.redirect_stdout(stream), contextlib.redirect_stderr(stream):
        try:
            runpy.run_path(command, run_name="__main__")
        except SystemExit as result:
            code = result.code
        else:
            code = 0
    text = stream.getvalue()
    assert SECRET not in text, "outside printed private test data"
    assert code in exits and text.strip(), (args[:2], code, text[:180])
    return text


def dispatcher():
    with patch.dict(sys.modules, {f"out_{p}": None for p in ["brave", "app", "godot"]}):
        help_text = call("--help")
        assert all(part in help_text for part in ("brave", "app", "godot"))
        call("../not-a-module", exits=(2,))
        assert "missing" in call("app", "help", exits=(1,))
    print("ok    outside help and bad part work without any optional modules")
    guide = ROOT / "GUIDE.md"
    if guide.is_file():
        assert call("guide").strip() == guide.read_text(encoding="utf-8").strip()
        print("ok    outside guide opens the installed module guide")
    else:
        assert "missing" in call("guide", exits=(1,))


def driver(tmp):
    import cua

    with patch("subprocess.check_output", side_effect=["ASN:0x0-0x3:", "Example", "[ NULL ]\n    pid = 123 !cgsConnection"]):
        assert cua.front()[2] == 123
    print("ok    Cua recognizes the macOS multiline foreground record")
    d = cua.Driver()

    def refused(op, params):
        try:
            d.structured(op, params)
        except cua.Error:
            return
        raise AssertionError("driver accepted an unsafe request")

    target = dict(pid=123, window_id=45)
    foreground = ("app-id", "Finder", 987)
    state = dict(target, elements=[dict(element_token="snap:7")])
    with patch.object(d, "_rpc", return_value={"structuredContent": state}) as rpc, \
            patch.object(cua, "front", return_value=foreground):
        d.structured("get_window_state", target)
        assert rpc.call_args.args[1]["arguments"]["include_screenshot"] is False
        rpc.reset_mock()
        for op, params in [
            ("bring_to_front", target),
            ("click", dict(target, element_token="snap:7", delivery_mode="foreground")),
            ("click", dict(target, element_token="snap:7", window_id=46)),
            ("click", target),
            ("set_value", dict(target, value="test")),
            ("get_window_state", dict(target, pid=-1)),
            ("get_window_state", dict(target, include_screenshot=True)),
        ]:
            refused(op, params)
        rpc.assert_not_called()
        print("ok    Cua rejects foreground actions, untargeted input and screenshots before RPC")
        action = dict(target, element_token="snap:7")
        d.structured("click", action)
        args = rpc.call_args.args[1]["arguments"]
        assert args["target"] == dict(target, kind="window") and args["delivery_mode"] == "background"
        refused("click", action)
        assert rpc.call_count == 1
        print("ok    Cua binds actions to the exact window and uses each control token once")
        d.structured("get_window_state", target)
        with patch.object(cua, "front", return_value=("other", "Calculator", 123)):
            refused("click", action)
        assert rpc.call_count == 2
    with patch.object(d, "_rpc", return_value={"structuredContent": {"windows": []}}), \
            patch.object(cua, "front", side_effect=[foreground] * 3 + [("other", "Calendar", 654)]):
        assert d.structured("list_windows", {}) == {"windows": []}
        refused("list_windows", {})
    print("ok    Cua refuses foreground writes and detects a change of foreground")
    with patch.object(cua, "BINARY", str(tmp / "missing")), \
            patch.object(cua, "front", return_value=foreground), \
            patch("subprocess.Popen", side_effect=FileNotFoundError()) as start:
        call("app", "list", exits=(1,))
        assert start.call_args.args[0][0] == cua.BINARY
    print("ok    missing Cua driver gives a normal command error")


def app():
    import out_app

    window = dict(app_name="Calculator", pid=123, window_id=45, title="Calculator")
    button = dict(element_index=7, element_token="snap:7", role="AXButton", label="9", actions=["AXPress"])
    search = dict(element_index=8, element_token="snap:8", role="AXSearchField", value="")
    state = dict(pid=123, window_id=45, elements=[button])
    actions = []

    def answer(op, params):
        if op == "list_windows":
            return {"windows": [window]}
        actions.append(op)
        assert params["pid"] == 123 and params["window_id"] == 45
        if op == "get_window_state":
            return state
        if op == "set_value":
            assert params["element_token"] == search["element_token"] and search["value"] == ""
            search["value"] = params["value"]
            return {"effect": "unverifiable"}
        assert op == "click" and params["element_token"] == "snap:7"
        return {"effect": "unverifiable"}

    with patch.object(out_app, "Driver") as factory:
        factory.return_value.__enter__.return_value.structured.side_effect = answer
        call("app", "look", "bad:id", exits=(1, 2))
        for name in ("Terminal", "Ghostty", "Ghostdesk", "Claude", "ChatGPT", "Cursor",
                     "Antigravity", "Orca", "Google Chrome"):
            window["app_name"] = name
            call("app", "look", "123:45", exits=(1,))
        assert not actions
        print("ok    blocked terminals, chats and browsers never reach window inspection")
        window["app_name"] = "Calculator"
        state["elements"] = [dict(role="AXSecureTextField", value=SECRET)]
        call("app", "look", "123:45", exits=(1,))
        state["elements"] = [button]
        ref = re.search(r"7-[a-f0-9]{10}", call("app", "look", "123:45")).group()
        button["label"] = "1"
        call("app", "press", "123:45", ref, exits=(1,))
        assert "click" not in actions
        button["label"] = "9"
        assert "not checked" in call("app", "press", "123:45", ref)
        assert actions.count("click") == 1
        print("ok    app hides sensitive fields and refuses a changed button reference")
        window.update(app_name="Finder", title="Downloads")
        state["elements"] = [search]
        ref = re.search(r"8-[a-f0-9]{10}", call("app", "look", "123:45")).group()
        call("app", "set", "123:45", ref, "file\nname", exits=(2,))
        search["value"] = SECRET
        call("app", "set", "123:45", ref, "example", exits=(1,))
        assert "set_value" not in actions and ref not in call("app", "look", "123:45")
        search.update(value="", element_token="updated:8")
        assert "verified" in call("app", "set", "123:45", ref, "example")
        assert search["value"] == "example" and actions[-2:] == ["set_value", "get_window_state"]
        print("ok    app fills only an empty search field and verifies it without pressing Return")


def brave():
    import out_brave

    tab = dict(id="45", active=True, pid=100, window=22, wid="8", normal=True, url="https://example.org/")
    state = dict(pid=100, window_id=22, elements=[
        dict(role="AXWebArea", element_index=2, depth=4),
        dict(role="AXHeading", label="Demo heading", depth=5, parent_index=2),
        dict(role="AXStaticText", label="password " + SECRET, depth=5, parent_index=2),
        dict(role="AXButton", label=SECRET, depth=1)])
    with patch.object(out_brave, "_tabs") as tabs, patch.object(out_brave, "_navigate") as navigate, \
            patch.object(out_brave, "Driver") as factory, patch.object(out_brave, "front", return_value="same"):
        read = factory.return_value.__enter__.return_value.structured
        read.return_value = state
        dest = "https://example.org/demo"
        for rows in ([dict(tab, active=False)], [dict(tab, normal=False)], [tab, tab], [dict(tab, window=None)]):
            tabs.return_value = rows
            call("brave", "look", "45", exits=(1,))
            call("brave", "go", "45", dest, exits=(1,))
        tabs.return_value = [tab]
        for url in ("file:///tmp/example", "javascript:void(0)", "https://user:pass@example.org/"):
            call("brave", "go", "45", url, exits=(1, 2))
        navigate.assert_not_called()
        read.assert_not_called()
        print("ok    Brave refuses inactive, private or ambiguous tabs and unsafe URLs")
        assert "Demo heading" in call("brave", "look", "45")
        op, params = read.call_args.args
        assert op == "get_window_state" and params["pid"] == 100 and params["window_id"] == 22
        tabs.side_effect = lambda: [dict(tab, id="99")] if read.call_count > 1 else [tab]
        result = call("brave", "look", "45", exits=(1,))
        assert "Demo heading" not in result and read.call_count == 2
        print("ok    Brave reports page content only and discards it if the tab changed mid-read")
        tabs.side_effect = lambda: [dict(tab, url=dest, window=23)] if navigate.called else [tab]
        call("brave", "go", "45", dest, exits=(1,))
        navigate.assert_called_once_with(tab, dest)
        navigate.reset_mock()
        tabs.side_effect = lambda: [dict(tab, url=dest)] if navigate.called else [tab]
        assert "example.org" in call("brave", "go", "45", dest)
        navigate.assert_called_once_with(tab, dest)
        print("ok    Brave verifies the original tab and window before reporting navigation")
    with patch("subprocess.run", return_value=Mock(returncode=0, stdout="[]")), \
            patch.object(out_brave, "front", side_effect=["before", "after"]):
        result = call("brave", "tabs", exits=(1,))
        assert "front" in result.lower()
        print("ok    Brave stops if the foreground changes during automation")


def godot(tmp):
    import out_godot

    project = tmp / "test game"
    project.mkdir()
    (project / "project.godot").write_text('[application]\nconfig/name="Tea"\n')
    (project / "Kitchen.tscn").touch()
    outside = tmp / "other.tscn"
    outside.touch()
    (project / "link.tscn").symlink_to(outside)
    assert "Tea" in call("godot", "info", str(project))
    assert "headless" in call("godot", "shot", str(outside), exits=(1,)).lower()
    assert not outside.read_bytes()
    print("ok    Godot reads a project without running it or capturing a window")
    with patch.object(out_godot, "HEAVY_LOCK", str(tmp / "render.lock")), \
            patch.object(out_godot, "_find_godot", return_value="dummy"), patch.object(out_godot, "_run_godot") as launch:
        for cmd in ("tree", "run"):
            for scene in ("../other.tscn", "--editor", "link.tscn", "missing.tscn"):
                call("godot", cmd, str(project), "--scene", scene, exits=(2,))
        launch.assert_not_called()
        print("ok    Godot rejects flags and missing or external scene overrides")
        launch.return_value.stdout = "GDESK_TREE_BEGIN Test\nCup (Node)\nGDESK_TREE_END"
        launch.return_value.stderr = ""
        launch.return_value.returncode = 0
        assert "Cup (Node)" in call("godot", "tree", str(project), "Kitchen.tscn")
        argv = launch.call_args[0][0]
        assert "--headless" in argv and "res://Kitchen.tscn" in argv
        launch.return_value.stderr = "SCRIPT ERROR: Bad input\n at: _ready (res://test scene.gd:7)"
        assert "res://test scene.gd:7" in call("godot", "check", str(project), exits=(1,))
        print("ok    Godot requests headless execution and preserves file and line errors")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run tests without Python optimization.")
    sys.dont_write_bytecode = True
    sys.addaudithook(offline)
    sys.path.insert(0, str(ROOT))
    with tempfile.TemporaryDirectory() as folder, patch.object(tempfile, "tempdir", folder), \
            patch.dict(os.environ, {"HOME": folder, "PATH": folder, "TMPDIR": folder}, clear=True):
        tmp = Path(folder)
        dispatcher()
        driver(tmp)
        app()
        brave()
        godot(tmp)
