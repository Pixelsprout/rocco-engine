"""The scene helpers that scene_effects.py and diagnostics.py still import."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'scripts'))
from bridge import scene_emitters


def draws(nodes):
    result = []
    for node in nodes:
        if 'Draw' in node:
            result.append(node['Draw'])
        elif 'Group' in node:
            result.extend(draws(node['Group']['children']))
    return result
