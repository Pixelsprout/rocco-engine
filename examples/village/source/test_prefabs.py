#!/usr/bin/env python3
"""Check that write_prefabs keeps each authored Group placement."""
import json
from pathlib import Path
import shutil
import tempfile
import unittest

import prepare
import validate

SAVED = '"properties": [{"name": "group", "i64": 10}], "pos": [-0.5, 0, 1e-05], "rot": [0, 0.13052619, 0, 0.9914449], "scale": [1.125, 1.125, 1.125], "group": {}'
SOURCE_DIR = prepare.PREFAB_DIR


class WritePrefabs(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        prepare.PREFAB_DIR = Path(directory.name) / 'prefabs'
        self.addCleanup(setattr, prepare, 'PREFAB_DIR', SOURCE_DIR)
        shutil.copytree(SOURCE_DIR, prepare.PREFAB_DIR)
        self.manifest = json.loads((prepare.OUT / 'source/manifest.json').read_text())

    def write(self):
        return prepare.write_prefabs(self.manifest['placements'], self.manifest['mesh_info'], self.manifest['colliders'])

    def files(self):
        return {path.name: path.read_text() for path in prepare.PREFAB_DIR.glob('*.json')}

    def test_an_edited_house_keeps_its_placement(self):
        village = prepare.PREFAB_DIR / 'village.json'
        group = '"properties": [{"name": "group", "i64": 10}], "group": {}'
        text = village.read_text()
        for field in ('pos', 'rot', 'scale'):
            text = drop_field(text, 'HouseA', field)
        self.assertEqual(text.count(group), 1)
        village.write_text(text.replace(group, SAVED))
        before = self.files()
        digests = self.write()
        self.assertEqual(self.files(), before)
        self.assertEqual(digests, self.manifest['prefab_sha256'])
        validate.check_prefabs(self.manifest, prepare.PREFAB_DIR)

    def test_an_edited_draw_goes_back_to_its_source_placement(self):
        before = self.files()
        village = prepare.PREFAB_DIR / 'village.json'
        village.write_text(before['village.json'].replace('"pos": [-11.5, 0.0, -5.0]', '"pos": [1, 2, 3]', 1))
        self.assertNotEqual(self.files(), before)
        with self.assertRaises(AssertionError):
            validate.check_prefabs(self.manifest, prepare.PREFAB_DIR)
        self.write()
        self.assertEqual(self.files(), before)


def drop_field(text, name, field):
    lines = text.splitlines(keepends=True)
    for i, line in enumerate(lines):
        if f'"name": "{name}"' in line:
            start = line.find(f', "{field}": [')
            if start >= 0:
                lines[i] = line[:start] + line[line.index(']', start) + 1:]
    return ''.join(lines)


if __name__ == '__main__':
    unittest.main()
