import importlib.util
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPTS))
spec = importlib.util.spec_from_file_location('submit_app_store', SCRIPTS / 'submit_app_store.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def fake_api(versions, sent):
    def request(_token, method, url, data=None):
        if '/builds/build?include=' in url:
            return {'included': [{'type': 'preReleaseVersions', 'attributes': {'version': '2.0.11'}}]}
        if '/apps/app/appStoreVersions?filter' in url:
            return {'data': versions}
        if '/appStoreVersionLocalizations?' in url:
            return {'data': [{'id': 'de', 'attributes': {'locale': 'de-DE'}},
                             {'id': 'it', 'attributes': {'locale': 'it'}}]}
        if '/appScreenshotSets?' in url:
            return {'included': [{'type': 'appScreenshots', 'id': 'image'}]}
        if url.endswith('/relationships/build'):
            return {}
        if url.endswith('/build'):
            return {'data': {'id': 'build', 'attributes': {'processingState': 'VALID'}}}
        if url.endswith('/appStoreReviewDetail'):
            return {'data': {'id': 'contact'}}
        if '/reviewSubmissions?' in url:
            return {'data': []}
        if '/items?' in url:
            return {'data': []}
        if url.endswith('/appStoreVersions/new'):
            return {'data': {'attributes': {'appStoreState': 'WAITING_FOR_REVIEW'}}}
        raise AssertionError(url)

    def send(_token, method, path, data):
        sent.append((method, path, data))
        if path == 'appStoreVersions':
            return {'id': 'new', 'attributes': {'versionString': '2.0.11', 'appStoreState': 'PREPARE_FOR_SUBMISSION'}}
        if path == 'reviewSubmissions':
            return {'id': 'review', 'attributes': {'state': 'READY_FOR_REVIEW'}}
        return {'attributes': {'state': 'WAITING_FOR_REVIEW'}}

    return request, send


class SubmitAppStoreTest(unittest.TestCase):
    def run_submit(self, versions):
        sent = []
        request, send = fake_api(versions, sent)
        with patch.object(module.asc, 'resolve_app', return_value='app'), \
                patch.object(module.asc, 'await_build', return_value='build'), \
                patch.object(module.asc, 'request', side_effect=request), \
                patch.object(module, 'send', side_effect=send), \
                patch.object(module, 'whats_new', side_effect=lambda v, l: f'{v} {l}'):
            module.submit('token', '2.0.11', '123')
        return sent

    def test_creates_version_sets_notes_and_submits(self):
        sent = self.run_submit([{'id': 'old', 'attributes': {'versionString': '1.3.2', 'appStoreState': 'READY_FOR_SALE'}}])
        paths = [p for _, p, _ in sent]
        self.assertEqual(paths[0], 'appStoreVersions')
        notes = {p: d['attributes']['whatsNew'] for _, p, d in sent if p.startswith('appStoreVersionLocalizations/')}
        self.assertEqual(notes, {'appStoreVersionLocalizations/de': '2.0.11 de-DE',
                                 'appStoreVersionLocalizations/it': '2.0.11 it'})
        self.assertEqual(sent[-1][2]['attributes'], {'submitted': True})

    def test_refuses_when_another_version_is_in_review(self):
        with self.assertRaisesRegex(RuntimeError, 'being prepared or reviewed'):
            self.run_submit([{'id': 'x', 'attributes': {'versionString': '1.4.3', 'appStoreState': 'IN_REVIEW'}}])

    def test_notes_fall_back_to_english(self):
        self.assertTrue(module.whats_new('2.0.11', 'xx-XX').startswith('Bluetooth'))


if __name__ == '__main__':
    unittest.main()
