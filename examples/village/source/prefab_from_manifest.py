#!/usr/bin/env python3
"""Write the missing village Prefabs from source/manifest.json without the source archive.

The manifest holds the placements, mesh info and colliders that prepare.py read
from world.tscn, so this gives the same Prefabs as prepare.py.
"""
import argparse
import json

import prepare


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__)
    prepare.add_reset_flag(parser)
    args = parser.parse_args(arguments)
    manifest = json.loads((prepare.OUT / 'source/manifest.json').read_text())
    prepare.write_prefabs(manifest, args.reset_prefabs)


if __name__ == '__main__':
    main()
