"""Publish a verified Windows build without replacing either mobile release."""
import argparse
import hashlib
from http.client import HTTPSConnection
import json
import os
from pathlib import Path
import re
import subprocess

REPO = 'adnogpu/newclass'
TAG = 'windows-stable'
API = f'repos/{REPO}/releases'
SETUP, ZIP, SUMS, MANIFEST = FILES = ('NewClass-Setup-x64.exe', 'NewClass-Windows-x64.zip',
                                     'SHA256SUMS.txt', 'windows.json')
MARKER = '<!-- newclass-windows '
PENDING = '<!-- newclass-windows-pending '


def require(value, reason):
    if not value:
        raise ValueError(reason)


def number(value, minimum=0):
    return type(value) is int and minimum <= value < 2**53


def version(info):
    name, code = info['versionName'], info['versionCode']
    require(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', name) and number(code, 1) and code <= 65534,
            'Invalid Windows version')
    return (*map(int, name.split('.')), code)


def inspect_build(folder):
    hashes = {n: hashlib.sha256((folder / n).read_bytes()).hexdigest() for n in FILES}
    checksums = ''.join(f'{hashes[n]}  {n}\n' for n in (SETUP, ZIP, MANIFEST))
    require((folder / SUMS).read_text('ascii') == checksums, 'Checksum list mismatch')
    data = json.loads((folder / MANIFEST).read_text('utf-8'))
    version(data)
    require(data['assets'] == [{'name': n, 'sha256': hashes[n], 'size': (folder / n).stat().st_size}
                               for n in (SETUP, ZIP)] and data['sha256'] == hashes[SETUP]
            and data['size'] == (folder / SETUP).stat().st_size, 'Inconsistent Windows manifest')
    require('<!--' not in data['notes'], 'Unexpected HTML comment in release notes')
    return data, hashes


def read_marker(body, prefix):
    last = body.rstrip().split('\n')[-1]
    require(last.startswith(prefix) and last.endswith(' -->') and body.count(prefix) == 1,
            'Missing or ambiguous Windows release record')
    return json.loads(last[len(prefix):-4])


def assets(release):
    require(release['tag_name'] == TAG and release['prerelease'] is False and number(release['id'], 1),
            'Unexpected release')
    items = release['assets']
    require(all(number(a['id'], 1) for a in items) and len({a['id'] for a in items}) == len(items)
            and len({a['name'] for a in items}) == len(items), 'Invalid asset IDs or names')
    return {a['name']: a for a in items}


def uploaded(asset, digest):
    require(re.fullmatch('[0-9a-f]{64}', digest) and asset['state'] == 'uploaded'
            and number(asset['size'], 1) and asset['digest'] == 'sha256:' + digest
            and number(asset['download_count']), 'Invalid Windows asset or digest')


def previous(release):
    files = assets(release)
    if release['draft'] is True:
        require(release['body'] == 'Preparing Windows' and not set(FILES).intersection(files),
                'Unknown draft')
        return None, 0
    require(release['draft'] is False and set(FILES) <= files.keys(), 'Incomplete Windows release')
    info = read_marker(release['body'], MARKER)
    version(info)
    total = info['totalBefore']
    require(number(total), 'Invalid download history')
    for name, key in [(SETUP, 'setupSha256'), (ZIP, 'zipSha256')]:
        uploaded(files[name], info[key])
        total += files[name]['download_count']
    require(number(total), 'Invalid cumulative downloads')
    return info, total


def api(path='', method='GET', **fields):
    cmd = ['gh', 'api', API + path, '--method', method]
    if fields:
        cmd += ['--input', '-']
    raw = subprocess.check_output(cmd, input=json.dumps(fields).encode() if fields else None)
    return json.loads(raw) if raw else None


def upload(release_id, path, digest):
    # A draft may not resolve by tag. Address the exact release, even before its tag exists.
    name = 'next-' + path.name
    connection = HTTPSConnection('uploads.github.com', timeout=180)
    try:
        with path.open('rb') as payload:
            connection.request('POST', f'/{API}/{release_id}/assets?name={name}', payload, headers={
                'Authorization': 'Bearer ' + os.environ['GH_TOKEN'], 'User-Agent': 'newclass-windows',
                'Content-Type': 'application/octet-stream', 'Content-Length': str(path.stat().st_size),
            })
        response = connection.getresponse()
        require(response.status == 201, f'Upload of {name} failed (HTTP {response.status})')
        asset = json.load(response)
        require(asset['name'] == name, 'Unexpected upload name')
        uploaded(asset, digest)
    finally:
        connection.close()


def find_release():
    # The tag lookup omits drafts. Enumerate with write credentials to resume a first publish.
    for page in range(1, 101):
        batch = api(f'?per_page=100&page={page}')
        matches = [r for r in batch if r['tag_name'] == TAG]
        if matches:
            require(len(matches) == 1, 'Duplicate Windows release')
            return api('/' + str(matches[0]['id']))
        if len(batch) < 100:
            return None
    raise ValueError('Release history too long')


def promote(release):
    # The journal is stored before any rename. A retry finishes this same set of asset IDs.
    plan = read_marker(release['body'], PENDING)
    files = assets(release)
    old, new = plan['old'], plan['new']
    require(set(new) == set(FILES) and (not old or set(old) == set(FILES)), 'Invalid release journal')
    version(plan['info'])
    require(number(plan['before']) and plan['info']['setupSha256'] == plan['hashes'][SETUP]
            and plan['info']['zipSha256'] == plan['hashes'][ZIP], 'Damaged release journal')
    for name in FILES:
        item = files.get(name)
        if not item or item['id'] != new[name]:
            item = files['next-' + name]
        require(item['id'] == new[name], 'Staged asset changed')
        uploaded(item, plan['hashes'][name])
        if old:
            prior = files.get('old-' + name) or files[name]
            require(prior['id'] == old[name], 'Previous asset changed')
    # Take the old manifest out of circulation first. Activate the new manifest last.
    for name in reversed(FILES):
        if old and 'old-' + name not in files:
            api(f'/assets/{old[name]}', 'PATCH', name='old-' + name)
    for name in FILES:
        if 'next-' + name in files:
            api(f'/assets/{new[name]}', 'PATCH', name=name)
    path = '/' + str(release['id'])
    changed = assets(api(path))
    for name in FILES:
        require(changed[name]['id'] == new[name], 'Incomplete promotion')
        uploaded(changed[name], plan['hashes'][name])
    total = plan['before']
    require(number(total), 'Invalid history')
    if old:
        for name in (SETUP, ZIP):
            prior = changed['old-' + name]
            require(prior['id'] == old[name] and number(prior['download_count']), 'Invalid past count')
            total += prior['download_count']
    info = dict(plan['info'], totalBefore=total)
    version(info)
    require(number(total), 'Invalid total')
    body = plan['notes'] + '\n\n' + MARKER + json.dumps(info, separators=(',', ':')) + ' -->'
    result = api(path, 'PATCH', tag_name=TAG, body=body, draft=False, prerelease=False, make_latest='false',
                 name=f"NewClass Windows {info['versionName']} ({info['versionCode']})")
    require(previous(result)[0] == info, 'Could not confirm publication')
    return result


def publish(folder, sha):
    data, hashes = inspect_build(folder)
    release = find_release()
    if not release:
        release = api('', 'POST', tag_name=TAG, target_commitish=sha, draft=True,
                      name='NewClass Windows', body='Preparing Windows')
    if PENDING in release['body']:
        release = promote(release)
    prior, _ = previous(release)
    files = assets(release)
    same = prior and version(data) == version(prior)
    if same:
        for name in FILES:
            uploaded(files[name], hashes[name])
    require(not prior or same or version(data) > version(prior), 'Refusing Windows downgrade')
    # Only remove leftovers after validating the live release and its counters.
    for prefix in ('old-', 'next-'):
        for name in FILES:
            if prefix + name in files:
                api('/assets/' + str(files[prefix + name]['id']), 'DELETE')
    if same:
        return
    for name in FILES:
        upload(release['id'], folder / name, hashes[name])
    path = '/' + str(release['id'])
    staged = api(path)
    require(staged['body'] == release['body'] and previous(staged)[0] == prior, 'Release changed')
    items = assets(staged)
    for name in FILES:
        uploaded(items['next-' + name], hashes[name])
    plan = dict(old={n: files[n]['id'] for n in FILES} if prior else {},
                new={n: items['next-' + n]['id'] for n in FILES}, hashes=hashes,
                before=prior['totalBefore'] if prior else 0, notes=data['notes'],
                info=dict(versionName=data['versionName'], versionCode=data['versionCode'],
                          setupSha256=hashes[SETUP], zipSha256=hashes[ZIP]))
    journal = PENDING + json.dumps(plan, ensure_ascii=False) + ' -->'
    # GitHub may replace a draft's tag with untagged-* when PATCH omits tag_name.
    options = {'tag_name': TAG, 'target_commitish': sha, 'draft': True} if staged['draft'] else {'make_latest': 'false'}
    published = promote(api(path, 'PATCH', body=journal, **options))
    for name, identifier in plan['old'].items():
        require(assets(published)['old-' + name]['id'] == identifier, 'Archive changed')
        api('/assets/' + str(identifier), 'DELETE')


def publish_tag(folder):
    sha = os.environ['GITHUB_SHA']
    require(os.getenv('GITHUB_REPOSITORY') == REPO and re.fullmatch('[a-f0-9]{40}', sha)
            and os.getenv('GITHUB_REF') == 'refs/tags/windows-release-' + sha, 'Windows release tag required')
    head = subprocess.check_output(['gh', 'api', f'repos/{REPO}/branches/windows', '--jq', '.commit.sha'])
    require(head.decode().strip() == sha, 'Release commit must be the windows branch tip')
    publish(folder, sha)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('folder', type=Path)
    publish_tag(parser.parse_args().folder)
