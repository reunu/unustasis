#!/usr/bin/env python3
"""Create or reuse an iOS App Store version, attach its processed build and submit it for review."""
import argparse
import json
import os
import tempfile
import urllib.parse
from pathlib import Path

import testflight_notes as asc

BUNDLE = 'de.freal.unustasis'
APP = None
NOTES_DIR = Path('distribution/play/metadata/android')
SUBMITTED = ('WAITING_FOR_REVIEW', 'IN_REVIEW', 'PENDING_DEVELOPER_RELEASE', 'PENDING_APPLE_RELEASE', 'READY_FOR_SALE')
EDITABLE = ('PREPARE_FOR_SUBMISSION', 'DEVELOPER_REJECTED', 'REJECTED')


def send(token, method, path, data):
    return asc.request(token, method, f'{asc.API}/{path}', json.dumps({'data': data}).encode())['data']


def whats_new(version, locale):
    path = NOTES_DIR / locale / 'changelogs' / f'{version}.txt'
    if not path.exists():
        path = NOTES_DIR / 'en-US' / 'changelogs' / f'{version}.txt'
    return path.read_text().strip()


def find_or_create_version(token, version):
    versions = asc.request(token, 'GET', f'{asc.API}/apps/{APP}/appStoreVersions?filter[platform]=IOS&limit=50')['data']
    matches = [v for v in versions if v['attributes']['versionString'] == version]
    if len(matches) > 1:
        raise RuntimeError(f'Multiple App Store versions {version}')
    if matches:
        return matches[0]
    pending = [v['attributes']['versionString'] for v in versions if v['attributes']['appStoreState'] in EDITABLE + SUBMITTED[:4]]
    if pending:
        raise RuntimeError(f'Another iOS version is being prepared or reviewed: {pending}')
    return send(token, 'POST', 'appStoreVersions', {
        'type': 'appStoreVersions',
        'attributes': {'platform': 'IOS', 'versionString': version, 'releaseType': 'AFTER_APPROVAL'},
        'relationships': {'app': {'data': {'type': 'apps', 'id': APP}}},
    })


def submit(token, version, build_number):
    global APP
    APP = asc.resolve_app(token, BUNDLE)
    build_id = asc.await_build(token, APP, build_number, timeout=60)
    build_data = asc.request(token, 'GET', f'{asc.API}/builds/{build_id}?include=preReleaseVersion')
    pre = [item for item in build_data.get('included', []) if item['type'] == 'preReleaseVersions']
    if len(pre) != 1 or pre[0]['attributes'].get('version') != version:
        raise RuntimeError(f'Build marketing version is not {version}')
    app_version = find_or_create_version(token, version)
    vid = app_version['id']
    state = app_version['attributes']['appStoreState']
    if state in SUBMITTED:
        print(f'App Store {version} already submitted: {state}')
        return
    if state not in EDITABLE:
        raise RuntimeError(f'Unexpected App Store version state: {state}')
    locales = asc.request(token, 'GET', f'{asc.API}/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=200')['data']
    if not locales:
        raise RuntimeError('Version has no listing localizations')
    screenshots = False
    for loc in locales:
        send(token, 'PATCH', f"appStoreVersionLocalizations/{loc['id']}", {
            'type': 'appStoreVersionLocalizations', 'id': loc['id'],
            'attributes': {'whatsNew': whats_new(version, loc['attributes']['locale'])},
        })
        sets = asc.request(token, 'GET', f"{asc.API}/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets?include=appScreenshots&limit=50")
        screenshots = screenshots or any(i['type'] == 'appScreenshots' for i in sets.get('included', []))
    if not screenshots:
        raise RuntimeError('No inherited screenshots; refusing submission')
    asc.request(token, 'PATCH', f'{asc.API}/appStoreVersions/{vid}/relationships/build',
                json.dumps({'data': {'type': 'builds', 'id': build_id}}).encode())
    linked = asc.request(token, 'GET', f'{asc.API}/appStoreVersions/{vid}/build')['data']
    if linked['id'] != build_id or linked['attributes']['processingState'] != 'VALID':
        raise RuntimeError('Attached build is not the intended valid build')
    if not asc.request(token, 'GET', f'{asc.API}/appStoreVersions/{vid}/appStoreReviewDetail').get('data'):
        raise RuntimeError('Review contact not inherited; inspect before submission')
    query = urllib.parse.urlencode({'filter[app]': APP, 'filter[platform]': 'IOS', 'limit': 50})
    submissions = asc.request(token, 'GET', f'{asc.API}/reviewSubmissions?{query}')['data']
    active = [s for s in submissions if s['attributes']['state'] in ('READY_FOR_REVIEW', 'UNRESOLVED_ISSUES')]
    if len(active) > 1:
        raise RuntimeError('Multiple editable review submissions')
    submission = active[0] if active else send(token, 'POST', 'reviewSubmissions', {
        'type': 'reviewSubmissions', 'attributes': {'platform': 'IOS'},
        'relationships': {'app': {'data': {'type': 'apps', 'id': APP}}},
    })
    sid = submission['id']
    items = asc.request(token, 'GET', f'{asc.API}/reviewSubmissions/{sid}/items?include=appStoreVersion&limit=100')
    if items['data'] and (len(items['data']) != 1 or not any(
            i['id'] == vid and i['type'] == 'appStoreVersions' for i in items.get('included', []))):
        raise RuntimeError('Review submission contains other items')
    if not items['data']:
        send(token, 'POST', 'reviewSubmissionItems', {'type': 'reviewSubmissionItems', 'relationships': {
            'reviewSubmission': {'data': {'type': 'reviewSubmissions', 'id': sid}},
            'appStoreVersion': {'data': {'type': 'appStoreVersions', 'id': vid}},
        }})
    elif submission['attributes']['state'] == 'UNRESOLVED_ISSUES':
        item = items['data'][0]
        if item.get('attributes', {}).get('state') != 'REJECTED':
            raise RuntimeError('Unexpected unresolved review item state')
        send(token, 'PATCH', f"reviewSubmissionItems/{item['id']}", {
            'type': 'reviewSubmissionItems', 'id': item['id'], 'attributes': {'resolved': True},
        })
    result = send(token, 'PATCH', f'reviewSubmissions/{sid}', {
        'type': 'reviewSubmissions', 'id': sid, 'attributes': {'submitted': True},
    })
    latest = asc.request(token, 'GET', f'{asc.API}/appStoreVersions/{vid}')['data']
    print(f"Submitted {version} build {build_number}: review={result['attributes']['state']}, "
          f"version={latest['attributes']['appStoreState']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--version', required=True)
    parser.add_argument('--build-number', required=True)
    args = parser.parse_args()
    with tempfile.NamedTemporaryFile('w', suffix='.p8') as key:
        os.chmod(key.name, 0o600)
        key.write(os.environ['APPSTORE_PRIVATE_KEY'])
        key.flush()
        token = asc.mint_token(key.name, os.environ['APPSTORE_KEY_ID'], os.environ['APPSTORE_ISSUER_ID'])
        submit(token, args.version, args.build_number)


if __name__ == '__main__':
    main()
