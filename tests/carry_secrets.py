#!/usr/bin/env python3
"""Carry's secret filter, tested alone: made-up keys must be hidden, ordinary words must stay. No app needed."""
import importlib.machinery, importlib.util, os, sys

CARRY = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "modules/carry/run")
MARK = "[line removed: may hold a key]"

loader = importlib.machinery.SourceFileLoader("carry_run", CARRY)
spec = importlib.util.spec_from_loader("carry_run", loader)
carry = importlib.util.module_from_spec(spec)
loader.exec_module(carry)
carry.SENSITIVE = carry.secrets_re()

# Construct clearly synthetic samples so repository and CI logs contain no key material.
MUST_HIDE = [
    "password: test-only",
    "Authorization: Basic " + "A" * 12,
    "Bearer eyJhbGciOi.x.y",
    "sk-ant-api03-" + "a" * 24,
    "ghp_" + "b" * 36,
    "github_pat_" + "c" * 24 + "_" + "d" * 58,
    "eyJ" + "e" * 16 + "." + "f" * 16 + "." + "g" * 16,
    "https://user:pass@example.com/",
    "export OPENAI_API_KEY=sk-proj-" + "h" * 30,
    "aws_secret_access_key=" + "fixture-" * 5,
    "AKIA" + "X" * 16,
    "AIza" + "y" * 35,
    "xoxb-" + "0" * 12 + "-example",
    "client_secret=test-only",
]

MUST_KEEP = [
    "Reset the token count and check the password policy.",
    "The token expires after an hour.",
    "I changed the secret sauce recipe.",
    "Use the ghp_ prefix for GitHub tokens.",
    "See https://example.com/docs for details.",
    "Email me at name@example.org about the menu.",
]

KEY_BLOCK = "\n".join([
    "Before the key.",
    "-----BEGIN " + "OPENSSH PRIVATE KEY-----",
    "first synthetic line",
    "second synthetic line",
    "-----END " + "OPENSSH PRIVATE KEY-----",
    "After the key.",
])

bad = 0


def check(name, got, want):
    global bad
    ok = got == want
    bad |= not ok
    print(f"ok    {name}" if ok else f"FAIL  {name}: got {got!r}, wanted {want!r}")


for index, text in enumerate(MUST_HIDE):
    check(f"hides synthetic example {index}", carry.hide(text), MARK)

for text in MUST_KEEP:
    check(f"keeps {text[:40]}", carry.hide(text), text)

lines = carry.hide(KEY_BLOCK).split("\n")
check("key block: surrounding lines kept", [lines[0], lines[-1]], ["Before the key.", "After the key."])
check("key block: body lines gone", any("synthetic line" in line for line in lines), False)
check("key block: marked as removed", MARK in lines, True)

sys.exit(1 if bad else 0)
