"""Check the Limits add-on with a made-up ghostdesk-limits, so no real account is read."""
import json, os, subprocess, tempfile

with tempfile.TemporaryDirectory() as box:
    def limits(script, *args):
        with open(box + "/ghostdesk-limits", "w") as f:
            f.write("#!/bin/sh\n" + script)
        os.chmod(box + "/ghostdesk-limits", 0o755)
        return subprocess.run(["modules/limits/run", *args], capture_output=True, text=True, env={**os.environ, "PATH": box + ":" + os.environ["PATH"]})

    r = json.loads(limits("""cat <<'END'
AI USAGE — 0% = unused, 100% = out
Red (A): 5h: 3% USED (resets 9:20 AM, in 4h)  |  Week — all: 100% USED
    plan: Pro · $20/mo
Blue: Weekly: 4% USED (resets Mon)
Gray: unknown (no live reading)
Most room for a coding job: Blue (4% used) — type: blue
END""", "--data").stdout)
    assert [a["name"] for a in r["ais"]] == ["Blue", "Red (A)"], r
    assert r["ais"][1]["limits"] == [{"what": "Week — all", "used": 100, "when": ""}, {"what": "5h", "used": 3, "when": "resets 9:20 AM, in 4h"}], r
    assert r["best"] == "Most room for a coding job: Blue (4% used)" and "$20" not in json.dumps(r)
    assert "no numbers" in limits("echo broken").stderr
print("ok    Limits reads every AI, puts its fullest limit first and leaves out the plan price")
