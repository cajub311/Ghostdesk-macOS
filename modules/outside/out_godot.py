"""gdesk outside godot: inspect, check, and run Godot 4 projects in the background."""
from __future__ import annotations

import fcntl
import os
import re
import shutil
import subprocess
import time
from pathlib import Path

USAGE = """gdesk outside godot: work with Godot 4 projects in the background (headless).
  gdesk outside godot projects                     list Godot projects found in ~/Projects (read-only)
  gdesk outside godot info DIR                     show project name, main scene, renderer, autoloads, inputs, scenes and scripts
  gdesk outside godot tree DIR [SCENE] [--frames N]
                                                   boot headlessly and print the live node tree (default: main scene, 2 frames)
  gdesk outside godot check DIR [--frames N]       check project scripts and boot headlessly, skipping add-ons
  gdesk outside godot run DIR [--frames N] [--scene SCENE]
                                                   run headlessly for N frames (default 30) and show output + file:line errors
  gdesk outside godot status                       check Godot version and any running Godot processes
"""

HEAVY_LOCK = "/tmp/gdesk-outside-heavy.lock"
INSPECT_SCRIPT = Path(__file__).resolve().parent / "godot" / "inspect_tree.gd"
IGNORE_DIRS = {".godot", ".git", "node_modules", "addons"}
IGNORE_ERR_SUBSTR = ("rid_allocate", "DisplayServerHeadless")


def _find_godot() -> str | None:
    for cand in (
        shutil.which("godot"),
        os.path.expanduser("~/bin/godot"),
        "/Applications/Godot.app/Contents/MacOS/Godot",
    ):
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    return None


def _resolve_project(raw: str) -> tuple[Path | None, str | None]:
    p = Path(os.path.expanduser(raw)).resolve()
    if p.is_file() and p.name == "project.godot":
        p = p.parent
    if not p.is_dir():
        return None, f"Folder not found: {raw}. Pass the path to a folder containing project.godot."
    if not (p / "project.godot").is_file():
        return None, f"No project.godot in {p}. Pass the root folder of a Godot project."
    return p, None


def _scene(proj: Path, raw: str) -> str:
    if not raw:
        return ""
    path = Path(raw.removeprefix("res://"))
    target = (proj / path).resolve()
    if (path.is_absolute() or not target.is_relative_to(proj) or not target.is_file()
            or target.suffix.lower() not in (".tscn", ".scn")):
        raise ValueError("Choose a .tscn or .scn scene inside this project.")
    return "res://" + target.relative_to(proj).as_posix()


def _run_godot(cmd: list[str], timeout: int = 60) -> subprocess.CompletedProcess[str]:
    # Time out the actual child. Timing out a lockf wrapper can leave a game running.
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, errors="replace",
                                timeout=timeout, stdin=subprocess.DEVNULL)
        # A game can print terminal controls. Keep the output plain when replaying it.
        for stream in ("stdout", "stderr"):
            raw = getattr(result, stream)
            setattr(result, stream, "".join(c for c in raw if c.isprintable() or c in "\t\n"))
        return result
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(cmd, 124, "", f"Timed out after {timeout}s.")


def _parse_project_godot(proj: Path) -> dict[str, object]:
    data: dict[str, object] = {
        "name": "",
        "main_scene": "",
        "features": "",
        "renderer": "",
        "macos_driver": "",
        "autoloads": {},
        "inputs": [],
    }
    section = ""
    autoloads: dict[str, str] = {}
    inputs: list[str] = []
    for line in (proj / "project.godot").read_text(encoding="utf-8", errors="replace").splitlines():
        s = line.strip()
        if not s or s.startswith(";"):
            continue
        if s.startswith("[") and s.endswith("]"):
            section = s[1:-1].strip()
            continue
        if "=" not in s:
            continue
        k, v = [part.strip() for part in s.split("=", 1)]
        v_clean = v.strip('"')
        if section == "application":
            if k == "config/name":
                data["name"] = v_clean
            elif k == "run/main_scene":
                data["main_scene"] = v_clean
            elif k == "config/features":
                data["features"] = v
        elif section == "rendering":
            if k == "renderer/rendering_method":
                data["renderer"] = v_clean
            elif k == "rendering_device/driver.macos":
                data["macos_driver"] = v_clean
        elif section == "autoload":
            autoloads[k] = v_clean.lstrip("*")
        elif section == "input":
            inputs.append(k)
    data["autoloads"] = autoloads
    data["inputs"] = inputs
    return data


def _list_project_files(proj: Path) -> tuple[list[str], list[str], list[str]]:
    scenes: list[str] = []
    scripts: list[str] = []
    resources: list[str] = []
    for root, dirs, files in os.walk(proj):
        dirs[:] = sorted(d for d in dirs if d not in IGNORE_DIRS and not d.startswith("."))
        for fname in sorted(files):
            rel = Path(root, fname).relative_to(proj).as_posix()
            if fname.endswith((".tscn", ".scn")):
                scenes.append("res://" + rel)
            elif fname.endswith(".gd"):
                scripts.append("res://" + rel)
            elif fname.endswith((".tres", ".res", ".gdshader")):
                resources.append("res://" + rel)
    return scenes, scripts, resources


def _parse_errors(text: str) -> list[str]:
    lines = text.splitlines()
    found: list[str] = []
    seen: set[str] = set()

    def add(item: str) -> None:
        item = item.strip()
        if item and item not in seen:
            seen.add(item)
            found.append(item)

    i = 0
    while i < len(lines):
        line = lines[i]
        if any(s in line for s in IGNORE_ERR_SUBSTR):
            i += 1
            continue
        # Pattern 1: "res://foo.gd:12 - Parse Error: ..." or "SCRIPT ERROR: ..." followed by "at: func (res://foo.gd:12)"
        m_inline = re.search(r"(res://[^\s:()]+):(\d+)\s*[-:]\s*(.+)", line)
        if m_inline and ("Error" in line or "ERROR" in line or "Assertion" in line):
            add(f"{m_inline.group(1)}:{m_inline.group(2)}: {m_inline.group(3).strip()}")
            i += 1
            continue
        if re.search(r"(SCRIPT ERROR:|Parse Error:|ERROR:|Assertion failed)", line):
            msg = re.sub(r"^\s*(SCRIPT ERROR:|ERROR:)\s*", "", line).strip()
            loc = ""
            if i + 1 < len(lines):
                m_at = re.search(r"at:\s*[^(]*\(([^()]+:\d+)\)", lines[i + 1])
                if m_at:
                    loc = m_at.group(1)
                    i += 1
            if loc.startswith("modules/gdscript/") and 'with error "Parse error"' in msg:
                i += 1
                continue
            if loc:
                add(f"{loc}: {msg}")
            else:
                add(msg)
        i += 1
    return found


def _parse_flag_int(args: list[str], flag: str, default: int, lo: int, hi: int) -> tuple[int, list[str], str | None]:
    rest: list[str] = []
    val = default
    i = 0
    while i < len(args):
        if args[i] == flag:
            if i + 1 >= len(args):
                return default, [], f"Missing number after {flag}. Example: {flag} {default}"
            try:
                val = int(args[i + 1])
            except ValueError:
                return default, [], f"Expected a whole number after {flag}, got '{args[i + 1]}'."
            if val < lo or val > hi:
                return default, [], f"{flag} must be between {lo} and {hi}."
            i += 2
            continue
        rest.append(args[i])
        i += 1
    return val, rest, None


def _parse_flag_str(args: list[str], flag: str) -> tuple[str, list[str], str | None]:
    rest: list[str] = []
    val = ""
    i = 0
    while i < len(args):
        if args[i] == flag:
            if i + 1 >= len(args):
                return "", [], f"Missing value after {flag}."
            val = args[i + 1]
            i += 2
            continue
        rest.append(args[i])
        i += 1
    return val, rest, None


def _cmd_status() -> int:
    godot = _find_godot()
    if not godot:
        print("Godot: not found (expected ~/bin/godot or /Applications/Godot.app).")
        return 1
    ver = subprocess.run([godot, "--version"], capture_output=True, text=True, timeout=5)
    print(f"Godot: {ver.stdout.strip() or 'unknown'} ({godot})")
    ps = subprocess.run(["ps", "-axo", "pid=,comm="], capture_output=True, text=True, timeout=5)
    procs = [ln.strip() for ln in ps.stdout.splitlines() if "Godot" in ln]
    if procs:
        print(f"Running processes ({len(procs)}):")
        for ln in procs[:10]:
            print(f"  {ln[:500]}")
    else:
        print("Running processes: none")
    return 0


def _cmd_projects() -> int:
    base = Path.home() / "Projects"
    if not base.is_dir():
        print("No ~/Projects folder found.")
        return 1
    found: list[tuple[str, Path]] = []
    for root, dirs, files in os.walk(base):
        depth = len(Path(root).relative_to(base).parts)
        if depth > 3:
            dirs[:] = []
            continue
        dirs[:] = sorted(d for d in dirs if d not in IGNORE_DIRS and not d.startswith("."))
        if "project.godot" in files:
            p = Path(root)
            meta = _parse_project_godot(p)
            found.append((str(meta["name"] or p.name), p))
            dirs[:] = []
    if not found:
        print("No Godot projects found under ~/Projects.")
        return 0
    print(f"Godot projects in ~/Projects ({len(found)}):")
    for name, p in found[:30]:
        print(f"  {name}  {p}")
    return 0


def _cmd_info(args: list[str]) -> int:
    if len(args) != 1:
        print("Pass one project folder: gdesk outside godot info DIR")
        return 2
    proj, err = _resolve_project(args[0])
    if err or proj is None:
        print(err)
        return 1
    meta = _parse_project_godot(proj)
    scenes, scripts, resources = _list_project_files(proj)
    print(f"Project: {meta['name'] or proj.name}")
    print(f"Path: {proj}")
    print(f"Main scene: {meta['main_scene'] or '(none set)'}")
    renderer = meta["renderer"] or "(default)"
    driver = f" ({meta['macos_driver']})" if meta["macos_driver"] else ""
    print(f"Renderer: {renderer}{driver}")
    if meta["features"]:
        print(f"Features: {meta['features']}")
    autoloads = meta["autoloads"]
    if isinstance(autoloads, dict) and autoloads:
        print("Autoloads:")
        for k, v in autoloads.items():
            print(f"  {k} = {v}")
    inputs = meta["inputs"]
    if isinstance(inputs, list) and inputs:
        print(f"Inputs ({len(inputs)}): " + ", ".join(inputs[:20]) + (f" (+{len(inputs) - 20} more)" if len(inputs) > 20 else ""))
    print(f"Scenes ({len(scenes)}): " + (", ".join(scenes[:20]) if scenes else "none"))
    if len(scenes) > 20:
        print(f"  ... (+{len(scenes) - 20} more)")
    print(f"Scripts ({len(scripts)}): " + (", ".join(scripts[:20]) if scripts else "none"))
    if len(scripts) > 20:
        print(f"  ... (+{len(scripts) - 20} more)")
    if resources:
        print(f"Resources ({len(resources)}): " + ", ".join(resources[:12]) + (f" (+{len(resources) - 12} more)" if len(resources) > 12 else ""))
    return 0


def _cmd_tree(args: list[str]) -> int:
    frames, rest, err = _parse_flag_int(args, "--frames", 2, 0, 600)
    if err:
        print(err)
        return 2
    depth, rest, err = _parse_flag_int(rest, "--max-depth", 12, 1, 32)
    if err:
        print(err)
        return 2
    scene_flag, rest, err = _parse_flag_str(rest, "--scene")
    if err:
        print(err)
        return 2
    if not rest or len(rest) > 2:
        print("Usage: gdesk outside godot tree DIR [SCENE] [--frames N]")
        return 2
    proj, err = _resolve_project(rest[0])
    if err or proj is None:
        print(err)
        return 1
    if scene_flag and len(rest) == 2:
        raise ValueError("Choose just one scene.")
    scene = _scene(proj, scene_flag or (rest[1] if len(rest) == 2 else ""))
    godot = _find_godot()
    if not godot:
        print("Godot binary not found. Install Godot 4 or link ~/bin/godot.")
        return 1
    if not INSPECT_SCRIPT.is_file():
        print(f"Helper script missing: {INSPECT_SCRIPT}.")
        return 1

    cmd = [
        godot, "--headless", "--audio-driver", "Dummy",
        "--path", str(proj), "--script", str(INSPECT_SCRIPT),
        "--", "--frames", str(frames), "--max-depth", str(depth),
    ]
    if scene:
        cmd += ["--scene", scene]
    res = _run_godot(cmd, timeout=45)
    combined = (res.stdout or "") + "\n" + (res.stderr or "")
    errors = _parse_errors(combined)

    in_tree = False
    tree_lines: list[str] = []
    for ln in (res.stdout or "").splitlines():
        if ln.startswith("GDESK_TREE_BEGIN "):
            in_tree = True
            print(ln.replace("GDESK_TREE_BEGIN ", "Live tree: ", 1))
            continue
        if ln.strip() == "GDESK_TREE_END":
            in_tree = False
            continue
        if in_tree:
            tree_lines.append(ln)
    if tree_lines:
        print("\n".join(line[:500] for line in tree_lines[:400]))
        if len(tree_lines) > 400:
            print(f"... ({len(tree_lines) - 400} more nodes)")
    else:
        gerr = [ln for ln in combined.splitlines() if "GDESK_ERR:" in ln]
        if gerr:
            print(gerr[0].split("GDESK_ERR:", 1)[1].strip())
        elif errors:
            print("Failed to build live tree.")
        else:
            print("Godot exited without printing a scene tree.")
    if errors:
        print(f"Errors ({len(errors)}):")
        for e in errors[:20]:
            print(f"  {e}")
        return 1
    return 0 if (res.returncode == 0 and tree_lines and not in_tree) else 1


def _cmd_check(args: list[str]) -> int:
    frames, rest, err = _parse_flag_int(args, "--frames", 15, 1, 600)
    if err:
        print(err)
        return 2
    if len(rest) != 1:
        print("Usage: gdesk outside godot check DIR [--frames N]")
        return 2
    proj, err = _resolve_project(rest[0])
    if err or proj is None:
        print(err)
        return 1
    godot = _find_godot()
    if not godot:
        print("Godot binary not found. Install Godot 4 or link ~/bin/godot.")
        return 1

    _, scripts, _ = _list_project_files(proj)
    all_errors: list[str] = []
    checked_scripts = 0
    for sc in scripts:
        res = _run_godot(
            [godot, "--headless", "--audio-driver", "Dummy", "--path", str(proj), "--check-only", "--script", sc],
            timeout=20,
        )
        checked_scripts += 1
        errs = _parse_errors((res.stdout or "") + "\n" + (res.stderr or ""))
        if errs:
            all_errors.extend(errs)
        elif res.returncode != 0:
            all_errors.append(f"{sc}:1: script check exited with code {res.returncode}")

    boot = _run_godot(
        [godot, "--headless", "--audio-driver", "Dummy", "--path", str(proj), "--quit-after", str(frames)],
        timeout=45,
    )
    boot_errs = _parse_errors((boot.stdout or "") + "\n" + (boot.stderr or ""))
    for e in boot_errs:
        if e not in all_errors:
            all_errors.append(e)

    if all_errors:
        print(f"FAIL: {len(all_errors)} error(s) across {checked_scripts} script(s) + {frames}-frame headless boot:")
        for e in all_errors[:30]:
            print(f"  {e}")
        return 1
    if boot.returncode != 0:
        print(f"FAIL: headless boot exited with code {boot.returncode} (no parsed file:line error).")
        return 1
    print(f"OK: {checked_scripts} script(s) parsed and {frames}-frame headless boot passed with 0 errors.")
    return 0


def _cmd_run(args: list[str]) -> int:
    frames, rest, err = _parse_flag_int(args, "--frames", 30, 1, 1800)
    if err:
        print(err)
        return 2
    scene, rest, err = _parse_flag_str(rest, "--scene")
    if err:
        print(err)
        return 2
    if len(rest) != 1:
        print("Usage: gdesk outside godot run DIR [--frames N] [--scene res://...]")
        return 2
    proj, err = _resolve_project(rest[0])
    if err or proj is None:
        print(err)
        return 1
    godot = _find_godot()
    if not godot:
        print("Godot binary not found. Install Godot 4 or link ~/bin/godot.")
        return 1

    cmd = [godot, "--headless", "--audio-driver", "Dummy", "--path", str(proj), "--quit-after", str(frames)]
    if scene:
        cmd.append(_scene(proj, scene))
    t0 = time.monotonic()
    res = _run_godot(cmd, timeout=60)
    dt = time.monotonic() - t0

    out_lines = [
        ln for ln in (res.stdout or "").splitlines()
        if ln.strip() and not ln.startswith("Godot Engine v")
    ]
    errors = _parse_errors((res.stdout or "") + "\n" + (res.stderr or ""))
    print(f"Headless run: exit={res.returncode} frames={frames} time={dt:.2f}s (background; visual rendering not checked)")
    if out_lines:
        print("Output:")
        for ln in out_lines[:40]:
            print(f"  {ln[:500]}")
        if len(out_lines) > 40:
            print(f"  ... (+{len(out_lines) - 40} more lines)")
    if errors:
        print(f"Errors ({len(errors)}):")
        for e in errors[:25]:
            print(f"  {e}")
        return 1
    return 0 if res.returncode == 0 else 1


def main(args: list[str]) -> int:
    if not args or args[0] in ("help", "-h", "--help"):
        print(USAGE.strip())
        return 0
    sub, rest = args[0], args[1:]
    if sub == "shot":
        print("Headless Godot cannot take a picture. Use godot tree DIR to inspect the scene.")
        return 1
    try:
        if sub == "status" and not rest:
            return _cmd_status()
        if sub == "projects" and not rest:
            return _cmd_projects()
        if sub == "info":
            return _cmd_info(rest)
        tasks = {"tree": _cmd_tree, "check": _cmd_check, "run": _cmd_run}
        if sub in tasks:
            with os.fdopen(os.open(HEAVY_LOCK, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600), "a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return tasks[sub](rest)
    except BlockingIOError:
        print("Another background job is using Godot. Try again when it finishes.")
        return 1
    except ValueError as e:
        print(e)
        return 2
    except (OSError, RuntimeError, subprocess.SubprocessError):
        print("Could not read the project or run Godot. Check the folder and godot status.")
        return 1
    print("Run gdesk outside godot for available commands.")
    return 2
