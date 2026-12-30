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
        return {path.name: path.read_text(encoding='utf-8') for path in prepare.PREFAB_DIR.glob('*.json')}

    def test_house_a_holds_its_lanterns_lamps_and_ivy(self):
        self.write()
        house = nodes_by_name('house_a.json')
        fittings = {name: [round(value, 3) for value in node['pos']] for name, node in house.items() if not name.startswith(('HouseA/', 'Collider'))}
        self.assertEqual(fittings, {
            'Lantern_Wall2': [-4.28, 2.35, 2.05],
            'Lantern_Wall3': [-4.28, 2.35, -0.05],
            'Prop_Vine62': [-4.28, 5.6, 2.9],
            'Prop_Vine22': [-4.28, 2.9, -1.6],
            'Lamp 1': [-3.28, 3.1, 2.05],
            'Lamp 2': [-3.28, 3.1, -0.05],
        })
        for name in ('Lamp 1', 'Lamp 2'):
            self.assertEqual(house[name]['light'], {'point': {'color': [2.2, 0.8648709, 0.2343863], 'range': 6.0}})
        static = nodes_by_name('village_static.json')
        self.assertFalse(fittings.keys() & static.keys())
        beside = {'Props/Barrel2', 'Props/Barrel3', 'Props/Crate_Wooden2', 'Props/Crate_Wooden3', 'Lantern_Wall4', 'Lantern_Wall6'}
        self.assertLessEqual(beside, static.keys())

    def test_the_manifest_gives_each_placement_the_group_of_its_path(self):
        wrong = [row['name'] for row in self.manifest['placements'] if row['group'] != prepare.building_of(row['name'])]
        self.assertEqual(wrong, [])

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

    def test_a_renamed_house_keeps_its_id_name_and_placement(self):
        village = prepare.PREFAB_DIR / 'village.json'
        text = village.read_text()
        for field in ('pos', 'rot', 'scale'):
            text = drop_field(text, 'HouseA', field)
        group = '"name": "HouseA", "properties": [{"name": "group", "i64": 10}], "group": {}'
        self.assertEqual(text.count(group), 1)
        village.write_text(text.replace(group, '"name": "Inn", ' + SAVED))
        before = self.files()
        digests = self.write()
        self.assertEqual(self.files(), before)
        self.assertEqual(digests, self.manifest['prefab_sha256'])
        validate.check_prefabs(self.manifest, prepare.PREFAB_DIR)

    def test_a_house_keeps_any_name_that_the_editor_writes(self):
        village = prepare.PREFAB_DIR / 'village.json'
        text = village.read_text()
        for name in (r'The \"Old\" Inn \\ Bar', 'Gasthaus Zur Mühle 宿', 'HouseB', 'prefab/village_static'):
            with self.subTest(name):
                village.write_text(text.replace('"name": "HouseA"', f'"name": "{name}"'), encoding='utf-8')
                before = self.files()
                self.assertEqual(self.write(), self.manifest['prefab_sha256'])
                self.assertEqual(self.files(), before)
                validate.check_prefabs(self.manifest, prepare.PREFAB_DIR)

    def test_a_group_that_the_source_scene_does_not_have_stops_the_write(self):
        village = prepare.PREFAB_DIR / 'village.json'
        text = village.read_text()
        last = '\n]}\n'
        self.assertTrue(text.endswith(last))
        for properties in ('', '"properties": [{"name": "group", "i64": 50}], ', '"properties": [{"name": "group", "i64": 10}], '):
            added = ',\n  {"id": "00000000000000aa", "name": "Barn", ' + properties + '"group": {}, "children": []}'
            village.write_text(text[:-len(last)] + added + last)
            before = self.files()
            with self.assertRaisesRegex(SystemExit, 'Barn'):
                self.write()
            self.assertEqual(self.files(), before)

    def test_an_edited_draw_goes_back_to_its_source_placement(self):
        before = self.files()
        village = prepare.PREFAB_DIR / 'village.json'
        village.write_text(before['village.json'].replace('"pos": [-11.5, 0.0, -5.0]', '"pos": [1, 2, 3]', 1))
        self.assertNotEqual(self.files(), before)
        with self.assertRaises(AssertionError):
            validate.check_prefabs(self.manifest, prepare.PREFAB_DIR)
        self.write()
        self.assertEqual(self.files(), before)


def nodes_by_name(file):
    return {node['name']: node for node in json.loads((prepare.PREFAB_DIR / file).read_text(encoding='utf-8'))['nodes']}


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
