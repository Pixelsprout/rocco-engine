"""Check that only a clean CI artifact can claim the published provenance gate."""
import importlib.util
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

FIXTURE = Path(__file__).resolve().parent


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class ProvenanceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # proof.py imports bridge; it must get the fixture's copy, not scripts/bridge.py.
        standalone_bridge = load('authoring_bridge', FIXTURE / 'bridge.py')
        with patch.dict(sys.modules, {'bridge': standalone_bridge}):
            cls.proof = load('authoring_proof', FIXTURE / 'proof.py')

    def setUp(self):
        self.candidate = dict(repository='owner/repo', run_id='42', commit='abcdef')
        self.provenance = dict(artifact_id='7', artifact_sha256='a' * 64,
                              artifact_url='https://github.com/owner/repo/actions/runs/42/artifacts/7')
        self.environment = dict(GITHUB_ACTIONS='true', GITHUB_RUN_ID='42', GITHUB_REPOSITORY='owner/repo',
                                CANDIDATE_COMMIT='abcdef')

    def test_local_sdk_with_artifact_fields_cannot_claim_the_published_gate(self):
        with patch.dict(os.environ, {}, clear=True):
            self.assertFalse(self.proof.published_provenance(self.candidate, self.provenance))

    def test_matching_clean_ci_artifact_provenance_can_claim_publication(self):
        with patch.dict(os.environ, self.environment, clear=True):
            self.assertTrue(self.proof.published_provenance(self.candidate, self.provenance))

    def test_missing_digest_or_different_run_rejects_publication(self):
        with patch.dict(os.environ, self.environment, clear=True):
            with self.assertRaisesRegex(AssertionError, 'SHA-256'):
                self.proof.published_provenance(self.candidate, {**self.provenance, 'artifact_sha256': None})
            with self.assertRaisesRegex(AssertionError, 'clean CI proof job'):
                self.proof.published_provenance({**self.candidate, 'commit': 'different'}, self.provenance)


if __name__ == '__main__':
    unittest.main()
