#!/usr/bin/env python3
"""Write the village Prefabs from source/manifest.json without the source archive.

The manifest holds the placements, mesh info and colliders that prepare.py read
from world.tscn, so this gives the same Prefabs as a full prepare.py run.
"""
import json

from prepare import OUT, write_prefabs


def main():
    path = OUT / 'source/manifest.json'
    manifest = json.loads(path.read_text())
    manifest.pop('layout_sha256', None)
    manifest['prefab_sha256'] = write_prefabs(manifest['placements'], manifest['mesh_info'], manifest['colliders'])
    path.write_text(json.dumps(manifest, indent=2) + '\n')
    print(f"Wrote {len(manifest['prefab_sha256'])} Prefabs from {len(manifest['placements'])} placements")


if __name__ == '__main__':
    main()
