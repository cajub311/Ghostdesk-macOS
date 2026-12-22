"""A short-lived, background-only Cua Driver session. The callers choose and check the app."""
import json
import os
import re
import select
import subprocess
import time

BINARY = "/Applications/CuaDriver.app/Contents/MacOS/cua-driver"
TIMEOUT = 12
MAX_REPLY = 4 * 1024 * 1024


class Error(RuntimeError):
    """Plain messages only. A raw driver error can include private window text."""


def front():
    """Opaque identity, including the process so two instances can't compare equal."""
    def read(*args):
        try:
            text = subprocess.check_output(
                ["/usr/bin/lsappinfo", *args], timeout=2, stderr=subprocess.DEVNULL, text=True
            ).strip()
        except (OSError, subprocess.SubprocessError, UnicodeError):
            text = ""
        if not text:
            raise Error("Couldn't check the front app, so stop and look again.")
        return text

    asn = read("front")
    name = read("info", "-only", "name", asn)
    details = read("info", "-only", "pid", asn)
    # Some macOS releases print the PID in a multiline record with flags after it.
    pid = re.search(r'(?im)^\s*"?pid"?\s*=\s*"?([1-9][0-9]*)"?(?=\s|$)', details)
    if not pid:
        pid = re.fullmatch(r'([1-9][0-9]*)', details)
    if not pid:
        raise Error("Couldn't identify the front app, so stop and look again.")
    return asn, name, int(pid[1])


def _arguments(tool, args):
    allowed = {
        "list_windows": {"app", "pid"},
        "get_window_state": {"pid", "window_id", "tree_format", "include_screenshot",
                             "max_elements", "max_depth", "query"},
        "click": {"pid", "window_id", "element_token", "delivery_mode"},
        "set_value": {"pid", "window_id", "element_token", "value", "delivery_mode"},
    }
    if tool not in allowed or not isinstance(args, dict) or args.keys() - allowed[tool]:
        raise Error("Use only a background window read or an action on a named control.")
    a = args.copy()
    if tool != "list_windows" or "pid" in a:
        for k in (("pid",) if tool == "list_windows" else ("pid", "window_id")):
            if type(a.get(k)) is not int or a[k] <= 0:
                raise Error("List the windows again and choose an exact target.")
    if tool == "get_window_state":
        if a.get("include_screenshot", False) is not False:
            raise Error("Use a text-only window read.")
        a["include_screenshot"] = False
    if tool in ("click", "set_value"):
        if a.pop("delivery_mode", "background") != "background":
            raise Error("Use background delivery only.")
        token = a.get("element_token")
        if not isinstance(token, str) or not token.strip():
            raise Error("Look again and choose a control from that window.")
        if tool == "click":
            return {"target": {"kind": "window", "pid": a["pid"], "window_id": a["window_id"]},
                    "element_token": token, "delivery_mode": "background"}
        # set_value is an accessibility write to an element, with no delivery-mode option.
        if not isinstance(a.get("value"), str):
            raise Error("Give the field a text value.")
    return a


class Driver:
    def __init__(self):
        self.proc = None
        self.seq = 0
        self.buffer = bytearray()
        self.controls = set()

    def __enter__(self):
        before = front()
        try:
            self.proc = subprocess.Popen([BINARY, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.DEVNULL, bufsize=0)
        except OSError:
            raise Error("Cua Driver isn't available, so use the app's own command line.") from None
        try:
            os.set_blocking(self.proc.stdin.fileno(), False)
            self._rpc("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                     "clientInfo": {"name": "gdesk-outside", "version": "1"}})
            self._rpc("notifications/initialized", {}, notify=True)
            if front() != before:
                raise Error("The front app changed, so stop and check the window.")
            return self
        except BaseException:
            self.close()
            raise

    def __exit__(self, *exc):
        self.close()

    def close(self):
        if self.proc is None:
            return
        p, self.proc = self.proc, None
        self.controls.clear()
        self.buffer.clear()
        p.stdin.close()
        p.stdout.close()
        try:
            p.wait(timeout=0.5)
        except subprocess.TimeoutExpired:
            p.kill()  # Only our own stdio child, never the desktop daemon.
            p.wait()

    def _rpc(self, method, params, notify=False):
        if self.proc is None:
            raise Error("Start a fresh driver session.")
        request = {"jsonrpc": "2.0", "method": method, "params": params}
        if not notify:
            self.seq += 1
            request["id"] = self.seq
        end = time.monotonic() + TIMEOUT
        reading, writing = self.proc.stdout, self.proc.stdin
        try:
            out = memoryview((json.dumps(request) + "\n").encode())
            while out:
                if time.monotonic() >= end or not select.select([], [writing], [], max(0, end - time.monotonic()))[1]:
                    break
                out = out[os.write(writing.fileno(), out[:4096]):]
            if not out and notify:
                return
            while not out and time.monotonic() < end:
                pos = self.buffer.find(b"\n")
                if (pos if pos >= 0 else len(self.buffer)) > MAX_REPLY:
                    raise Error("The window read was too large, so narrow the search.")
                if pos < 0:
                    if not select.select([reading], [], [], max(0, end - time.monotonic()))[0]:
                        break
                    chunk = os.read(reading.fileno(), 65536)
                    if not chunk:
                        raise Error("Cua Driver stopped responding, so check the window before retrying.")
                    self.buffer.extend(chunk)
                    continue
                reply = json.loads(self.buffer[:pos])
                del self.buffer[:pos + 1]
                if not isinstance(reply, dict) or reply.get("id") != self.seq:
                    continue  # Notifications have no id.
                result = reply.get("result")
                if "error" in reply or not isinstance(result, dict) or result.get("isError"):
                    raise Error("Cua Driver couldn't complete the request, so check the window before retrying.")
                return result
        except (OSError, ValueError, RecursionError):
            raise Error("Cua Driver didn't return a usable reply, so check the window before retrying.") from None
        raise Error("Cua Driver timed out, so check the window before retrying.")

    def _tool(self, tool, args):
        params = _arguments(tool, args)
        target = (args.get("pid"), args.get("window_id"))
        if tool in ("click", "set_value") and (*target, args["element_token"]) not in self.controls:
            raise Error("That control is stale, so look at the window again.")
        if tool != "list_windows":
            self.controls.clear()
        before = front()
        if tool in ("click", "set_value") and before[2] == target[0]:
            raise Error("That app is in front, so wait until it is in the background.")
        try:
            result = self._rpc("tools/call", {"name": tool, "arguments": params})
        finally:
            if front() != before:
                raise Error("The front app changed, so stop and check the window.")
        data = result.get("structuredContent")
        if tool != "list_windows" and isinstance(data, dict):
            for key, expected in zip(("pid", "window_id"), target):
                if key in data or tool == "get_window_state":
                    if type(data.get(key)) is not int or data[key] != expected:
                        raise Error("The window changed, so list the windows again.")
        if tool == "get_window_state" and isinstance(data, dict) and not data.get("degraded") and not data.get("truncated"):
            rows = data.get("elements")
            if isinstance(rows, list):
                self.controls = {(*target, row["element_token"]) for row in rows
                                 if isinstance(row, dict) and isinstance(row.get("element_token"), str)}
        return result

    def structured(self, tool, args):
        data = self._tool(tool, args).get("structuredContent")
        if not isinstance(data, dict):
            raise Error("Cua Driver didn't return structured data, so check the window.")
        return data

    def call(self, tool, args):
        content = self._tool(tool, args).get("content")
        if not isinstance(content, list):
            raise Error("Cua Driver didn't return text, so check the window.")
        return "\n".join(c["text"] for c in content if isinstance(c, dict)
                         and c.get("type") == "text" and isinstance(c.get("text"), str))
