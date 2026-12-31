#!/usr/bin/env python3
"""Check when the converter writes the village Prefabs, and what it writes."""
import contextlib
import hashlib
import io
import json
from pathlib import Path
import tempfile
import unittest

import prefab_from_manifest
import prepare
import validate

# The sha256 of each file that the converter writes. They cover the ids too.
GENERATED = {
    'house_a.json': '75b84ee0fd37dd5efa36a86b189bb6aca298dab33d188617e8ca1195dad7a47a',
    'house_b.json': '44e6cf93d8f1b4305117eb27554bc98bef76a6829a894692c8a83eba2a1583f3',
    'house_c.json': '13165c4c92b32b81550ea5ee0d391837272f4d081917570af885bf3fbdfbdc99',
    'house_d.json': 'e5e0e762d46426294587990aa5a96ec7dcdb30a36085961451a9fbd2ea826564',
    'village.json': 'c49fbe54aa7d821ba23d0c2e06408a396dad818a591a645968fa99c0b7541b27',
    'village_static.json': '439ff932098360a2ec8db817c845682b6dae7c9ddb5a57e83a96c0553b8af36d',
}


class WritePrefabs(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.addCleanup(setattr, prepare, 'PREFAB_DIR', prepare.PREFAB_DIR)
        prepare.PREFAB_DIR = Path(directory.name) / 'prefabs'
        self.run_converter()

    def run_converter(self, *arguments):
        with contextlib.redirect_stdout(io.StringIO()):
            prefab_from_manifest.main(arguments)

    def files(self):
        return {path.name: path.read_text(encoding='utf-8') for path in prepare.PREFAB_DIR.glob('*.json')}

    def test_a_run_keeps_the_added_deleted_and_moved_nodes_of_an_author(self):
        edit_as_an_author()
        before = self.files()
        self.run_converter()
        self.assertEqual(self.files(), before)

    def test_a_run_writes_only_the_missing_files(self):
        self.assertEqual(digests(self.files()), GENERATED)
        edit_as_an_author()
        before = self.files()
        (prepare.PREFAB_DIR / 'house_b.json').unlink()
        self.run_converter()
        after = self.files()
        self.assertEqual(digests({'house_b.json': after.pop('house_b.json')}), {'house_b.json': GENERATED['house_b.json']})
        before.pop('house_b.json')
        self.assertEqual(after, before)

    def test_a_reset_writes_the_generated_files_with_their_ids(self):
        edit_as_an_author()
        barn = self.files()['barn.json']
        self.run_converter('--reset-prefabs')
        after = self.files()
        self.assertEqual(after.pop('barn.json'), barn)
        self.assertEqual(digests(after), GENERATED)

    def test_the_help_says_that_a_reset_loses_the_edits(self):
        for converter in (prefab_from_manifest, prepare):
            output = io.StringIO()
            with contextlib.redirect_stdout(output), self.assertRaises(SystemExit):
                converter.main(['--help'])
            self.assertRegex(' '.join(output.getvalue().split()), r'--reset-prefabs .*loses every edit')

    def test_the_validator_accepts_the_nodes_of_an_author(self):
        edit_as_an_author()
        validate.check_prefabs(prepare.PREFAB_DIR, manifest()['assets'])

    def test_the_validator_refuses_a_mesh_that_is_not_prepared(self):
        village = read_nodes('village.json')
        village[-1]['children'].append({'id': '00000000000000aa', 'name': 'Boat', 'draw': {'mesh': 'mesh/Boat'}})
        write_nodes('village.json', village)
        with self.assertRaisesRegex(AssertionError, 'village.json: Boat draws mesh/Boat'):
            validate.check_prefabs(prepare.PREFAB_DIR, manifest()['assets'])

    def test_house_a_holds_its_lanterns_lamps_and_ivy(self):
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
        wrong = [row['name'] for row in manifest()['placements'] if row['group'] != prepare.building_of(row['name'])]
        self.assertEqual(wrong, [])


def manifest():
    return json.loads((prepare.OUT / 'source/manifest.json').read_text())


def digests(files):
    return {name: hashlib.sha256(text.encode()).hexdigest() for name, text in files.items()}


def edit_as_an_author():
    """Add a barrel and a Barn, delete a lamp, move a crate and HouseA, and add a file."""
    static = read_nodes('village_static.json')
    static.append({'id': '00000000000000aa', 'name': 'Barrel 9', 'pos': [1, 0, 2], 'draw': {'mesh': 'mesh/Barrel'}})
    next(node for node in static if node['name'] == 'Props/Crate_Wooden2')['pos'] = [4, 0, 4]
    write_nodes('village_static.json', static)
    write_nodes('house_a.json', [node for node in read_nodes('house_a.json') if node['name'] != 'Lamp 1'])
    village = read_nodes('village.json')
    next(node for node in village if node['name'] == 'HouseA').update(name='Inn', pos=[-0.5, 0, 1e-05])
    barn = [{'id': '00000000000000bb', 'name': 'prefab/barn', 'prefab': 'prefab/barn'}]
    village.append({'id': '00000000000000cc', 'name': 'Barn', 'group': {}, 'children': barn})
    write_nodes('village.json', village)
    write_nodes('barn.json', [])


def nodes_by_name(file):
    return {node['name']: node for node in read_nodes(file)}


def read_nodes(file):
    return json.loads((prepare.PREFAB_DIR / file).read_text(encoding='utf-8'))['nodes']


def write_nodes(file, nodes):
    (prepare.PREFAB_DIR / file).write_text(json.dumps({'rocco_prefab': 1, 'nodes': nodes}), encoding='utf-8')


if __name__ == '__main__':
    unittest.main()
