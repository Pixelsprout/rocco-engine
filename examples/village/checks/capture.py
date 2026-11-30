"""The launch helpers that scene_effects.py still imports."""
import os
from pathlib import Path
import socket
import shlex
import subprocess
import sys
ROOT = Path(__file__).resolve().parents[3]
GAME = ROOT / 'examples/village'

STEP_CHUNK = 24


def advance(bridge, steps, held=()):
    while steps:
        chunk = min(steps, STEP_CHUNK)
        bridge.step(chunk, held=held)
        steps -= chunk


def launch(out, arguments=(), seed=0, run_prefix=None):
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    env = dict(os.environ, ROCCO_BRIDGE=str(port), ROCCO_SEED=str(seed), ROCCO_EXIT_AFTER_FRAMES='20000')
    if os.environ.get('ROCCO_RENDER_DIAGNOSTICS') == '1':
        env['ROCCO_RENDER_DIAGNOSTICS_PATH'] = str(out / 'renderer.jsonl')
    suffix = '.exe' if os.name == 'nt' else '_linux.bin' if sys.platform.startswith('linux') else '.bin'
    log = (out / 'host.log').open('w')
    prefix = os.environ.get('RUN_PREFIX', '') if run_prefix is None else run_prefix
    command = shlex.split(prefix) + [str(GAME / f'village{suffix}'), *arguments]
    proc = subprocess.Popen(command, cwd=GAME, env=env, stdout=log, stderr=subprocess.STDOUT)
    return (proc, port, log)
