from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import rollout_play


class RolloutPlayTest(unittest.TestCase):
    def test_promotes_only_the_named_draft(self):
        track = {'releases': [
            {'name': '2.0.10', 'status': 'completed', 'versionCodes': ['1']},
            {'name': '2.0.11', 'status': 'draft', 'versionCodes': ['2'], 'releaseNotes': []},
        ]}
        body = rollout_play.promote(track, '2.0.11')
        self.assertEqual(body['releases'], [{'name': '2.0.11', 'status': 'completed', 'versionCodes': ['2'], 'releaseNotes': []}])

    def test_refuses_other_draft(self):
        with self.assertRaisesRegex(RuntimeError, 'Expected one production draft named 2.0.11'):
            rollout_play.promote({'releases': [{'name': '2.0.12', 'status': 'draft'}]}, '2.0.11')


if __name__ == '__main__':
    unittest.main()
