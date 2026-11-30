#!/usr/bin/env python3
# Stays Python: library for an excepted importer (scripts/README.md).
"""The helpers that the Python checks import, until they port to Roc. The
Bridge check is `roc scripts/tools.roc bridge-check`, and Roc code uses
scripts/lib/Checks.roc.
"""

import subprocess


def target_value(key):
    lines = subprocess.run(["roc", "scripts/build.roc", "target"], check=True, capture_output=True, text=True).stdout
    for line in lines.splitlines():
        if line.startswith(key + "="):
            return line[len(key) + 1 :]
    raise RuntimeError(f"roc scripts/build.roc target printed no {key}")


def binary_suffix():
    return target_value("suffix")


# Add these to every odin build of an executable.
def odin_link_flags():
    linker = target_value("odin_linker")
    return ["-linker:" + linker] if linker else []


def check(condition, message):
    if not condition:
        raise AssertionError(message)
    print(f"PASS: {message}")
