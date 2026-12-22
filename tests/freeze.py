#!/usr/bin/env python3
"""An add-on that prints a lot must finish, and the app must still answer."""
import os, shutil, sys, tempfile
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, until, who

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def make():
    open(FOLDER + "/README.md", "w").write("Prints a lot for a test.\n")
    open(FOLDER + "/run", "w").write("#!/usr/bin/env python3\nimport sys\nsys.stdout.write('x'*300000)\nsys.stderr.write('y'*300000)\n")
    os.chmod(FOLDER + "/run", 0o755)

with Copy(keep=False) as c:
    FOLDER = tempfile.mkdtemp(prefix="freeze300", dir=os.path.join(ROOT, "modules"))
    NAME = os.path.basename(FOLDER)
    try:
        make()
        said = ask("test-gdesk", text=NAME)
        check("an add-on that prints 300 KB finishes", isinstance(said, str) and said == "x" * 300000)
        check("the app still answers", bool(who()))
        i = int(ask("new"))
        ask("send", to=str(i), text="echo still$((2+2))")
        check("a chat still works after that", bool(until(lambda: "still4" in ask("read", to=str(i)))))
        ask("close", to=str(i))
    finally:
        shutil.rmtree(FOLDER, ignore_errors=True)
done()
