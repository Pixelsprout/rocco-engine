#!/usr/bin/env python3
# Stays Python: library for an excepted importer (scripts/README.md).
"""The helpers that the Python checks import, until they port to Roc. The
Bridge check is `roc scripts/tools.roc bridge-check`, and Roc code uses
scripts/lib/Checks.roc.
"""

import math
import os
import shlex
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bridge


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


# The pixel of a world point in a screenshot, from the Scene's camera, as
# engine/frame_render.odin projects it. y counts down from the top.
def project(camera, point, size):
    def sub(a, b):
        return [a[k] - b[k] for k in "xyz"]

    def dot(a, b):
        return sum(x * y for x, y in zip(a, b))

    def cross(a, b):
        return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]

    def unit(a):
        length = math.sqrt(dot(a, a))
        return [x / length for x in a]

    forward = unit(sub(camera["target"], camera["eye"]))
    side = unit(cross(forward, [camera["up"][k] for k in "xyz"]))
    up = cross(side, forward)
    rel = sub(point, camera["eye"])
    depth = dot(rel, forward)
    tan_half = math.tan(camera["fov_y"] / 2)
    ndc_x = dot(rel, side) / (depth * tan_half * size[0] / size[1])
    ndc_y = dot(rel, up) / (depth * tan_half)
    return int((ndc_x + 1) / 2 * size[0]), int((1 - ndc_y) / 2 * size[1])


def run_game(game, drive, out, tmp, suffix):
    folder = os.path.join("examples", game)
    name = os.path.basename(game)
    command = shlex.split(os.environ.get("RUN_PREFIX", "")) + [os.path.abspath(os.path.join(folder, name + suffix))]
    port = bridge.free_port()
    env = dict(os.environ, ROCCO_BRIDGE=str(port))
    log_path = os.path.join(tmp, name + ".log")
    print(f"== bridge check: {game} on port {port}")
    with open(log_path, "w") as log:
        process = subprocess.Popen(command, cwd=folder, env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            with bridge.Bridge.connect(port, wait=120, process=process) as b:
                drive(b, out)
            code = process.wait(timeout=60)
            check(code == 0, f"the game exited with code {code}")
        except BaseException:
            if process.poll() is None:
                process.kill()
                process.wait()
            log.flush()
            with open(log_path, errors="replace") as f:
                print(f.read()[-4000:], file=sys.stderr)
            raise
