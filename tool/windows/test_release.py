import copy
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import release as win


class RollingReleaseTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.record = None
        self.next_id = 10
        self.interrupt = None
        self.enterContext(patch.object(win, 'api', side_effect=self.api))
        self.enterContext(patch.dict(win.os.environ, GH_TOKEN='test-token'))
        self.connection = self.enterContext(patch.object(win, 'HTTPSConnection'))
        self.connection.return_value.request.side_effect = self.upload
        self.build(41)

    def build(self, code):
        packages = []
        for name in (win.SETUP, win.ZIP):
            content = f'{name}-{code}'.encode()
            (self.root / name).write_bytes(content)
            packages.append(dict(name=name, size=len(content), sha256=hashlib.sha256(content).hexdigest()))
        data = dict(versionName='1.9.0', versionCode=code, notes='课表更新', assets=packages,
                    sha256=packages[0]['sha256'], size=packages[0]['size'])
        (self.root / win.MANIFEST).write_text(json.dumps(data), 'utf-8')
        sums = ''.join(f'{hashlib.sha256((self.root / n).read_bytes()).hexdigest()}  {n}\n'
                       for n in (win.SETUP, win.ZIP, win.MANIFEST))
        (self.root / win.SUMS).write_text(sums, 'ascii')

    def upload(self, method, path, payload, headers):
        self.assertEqual(self.connection.call_args.args, ('uploads.github.com',))
        self.assertEqual(method, 'POST')
        name = 'next-' + Path(payload.name).name
        self.assertEqual(path, f'/repos/adnogpu/newclass/releases/1/assets?name={name}')
        self.assertNotIn(name, win.assets(self.record))
        content = payload.read()
        self.assertEqual(headers['Authorization'], 'Bearer test-token')
        self.assertEqual(headers['Content-Type'], 'application/octet-stream')
        self.assertEqual(headers['Content-Length'], str(len(content)))
        self.next_id += 1
        asset = dict(id=self.next_id, name=name, size=len(content), state='uploaded',
                     digest='sha256:' + hashlib.sha256(content).hexdigest(), download_count=0)
        self.record['assets'].append(asset)
        response = self.connection.return_value.getresponse.return_value
        response.status = 201
        response.read.return_value = json.dumps(asset).encode()
        if self.interrupt == name:
            self.interrupt = None
            response.status = 502
            asset['state'] = 'starter'

    def api(self, path='', method='GET', **fields):
        if path.startswith('?'):
            return [copy.deepcopy(self.record)] if self.record else []
        if method == 'POST':
            self.assertIsNone(self.record)
            self.assertEqual(fields['tag_name'], 'windows-stable')
            self.assertTrue(fields['draft'])
            self.assertNotIn('make_latest', fields)
            self.record = dict(id=1, assets=[], prerelease=False, **fields)
        elif path.startswith('/assets/'):
            item = next(a for a in self.record['assets'] if path == '/assets/' + str(a['id']))
            if method == 'DELETE':
                self.record['assets'].remove(item)
                return None
            self.assertEqual(method, 'PATCH')
            self.assertNotIn(fields['name'], win.assets(self.record))
            item.update(fields)
            if self.interrupt == fields['name']:
                self.interrupt = None
                raise TimeoutError('lost response after rename')
            return copy.deepcopy(item)
        else:
            self.assertEqual(path, '/1')
            if method == 'PATCH':
                if self.record['draft']:
                    self.assertEqual(fields.get('tag_name'), 'windows-stable')
                if fields.get('draft', self.record['draft']):
                    self.assertNotIn('make_latest', fields)
                else:
                    self.assertEqual(fields['make_latest'], 'false')
                self.record.update(fields)
        return copy.deepcopy(self.record)

    def publish(self):
        win.publish(self.root, '1' * 40)

    @patch.object(win.subprocess, 'check_output')
    def test_only_full_release_tag_for_windows_tip_can_publish(self, gh):
        sha = 'ab' * 20
        ref = 'refs/tags/windows-release-' + sha
        with patch.dict(win.os.environ, GITHUB_REPOSITORY=win.REPO, GITHUB_SHA=sha, GITHUB_REF=ref):
            for override in [dict(GITHUB_REPOSITORY='other/newclass'), dict(GITHUB_REF='refs/heads/windows'),
                             dict(GITHUB_REF='refs/tags/windows-stable'), dict(GITHUB_REF=ref[:-1]),
                             dict(GITHUB_REF=ref[:-1] + '0'), dict(GITHUB_REF=ref[:-1], GITHUB_SHA=sha[:-1])]:
                with self.subTest(override=override), patch.dict(win.os.environ, override):
                    with self.assertRaisesRegex(ValueError, 'release tag required'):
                        win.publish_tag(self.root)
            gh.assert_not_called()
            gh.return_value = b'0' * 40
            with self.assertRaisesRegex(ValueError, 'branch tip'):
                win.publish_tag(self.root)
            self.assertIsNone(self.record)
            gh.return_value = (sha + '\n').encode()
            win.publish_tag(self.root)
            gh.assert_called_with(['gh', 'api', 'repos/adnogpu/newclass/branches/windows', '--jq', '.commit.sha'])
            self.assertEqual(self.record['target_commitish'], sha)
            self.assertEqual(self.record['tag_name'], 'windows-stable')
            self.assertEqual(self.record['make_latest'], 'false')

    def test_counts_only_packages_and_idempotent(self):
        self.publish()
        items = win.assets(self.record)
        for name, count in zip(win.FILES, [11, 17, 7, 91]):
            items[name]['download_count'] = count
        self.build(42)
        self.publish()
        self.assertEqual(set(win.assets(self.record)), set(win.FILES))
        self.assertEqual(win.previous(self.record)[1], 28)
        win.assets(self.record)[win.SETUP]['download_count'] = 3
        self.publish()
        self.assertEqual(win.previous(self.record)[1], 31)
        self.build(43)
        self.publish()
        self.assertEqual(win.previous(self.record)[0]['totalBefore'], 31)

    def test_partial_upload_resumes_draft_by_id_without_touching_live_counts(self):
        self.interrupt = 'next-' + win.ZIP
        with self.assertRaisesRegex(ValueError, 'HTTP 502'):
            self.publish()
        self.assertTrue(self.record['draft'])
        self.assertNotIn(win.SETUP, win.assets(self.record))
        win.publish(self.root, '2' * 40)
        self.assertEqual(self.record['target_commitish'], '2' * 40)
        self.assertFalse(self.record['draft'])
        win.assets(self.record)[win.ZIP]['download_count'] = 7
        self.build(42)
        self.interrupt = 'next-' + win.MANIFEST
        with self.assertRaisesRegex(ValueError, 'HTTP 502'):
            self.publish()
        self.assertEqual(win.previous(self.record)[1], 7)
        self.publish()
        self.assertEqual(win.previous(self.record)[1], 7)
        self.assertEqual(set(win.assets(self.record)), set(win.FILES))

    def test_resume_first_draft_and_all_rename_boundaries(self):
        self.interrupt = win.ZIP
        with self.assertRaises(TimeoutError):
            self.publish()
        self.publish()
        for i, name in enumerate([prefix + n for prefix in ['old-', ''] for n in win.FILES]):
            with self.subTest(name=name):
                win.assets(self.record)[win.SETUP]['download_count'] = 5
                self.build(42 + i)
                self.interrupt = name
                with self.assertRaises(TimeoutError):
                    self.publish()
                self.publish()
                self.assertEqual(win.previous(self.record)[1], 5 * (i + 1))
                self.assertEqual(set(win.assets(self.record)), set(win.FILES))

    def test_reject_corrupt_or_incomplete_history_and_downgrades(self):
        self.publish()
        original = copy.deepcopy(self.record)
        with self.assertRaises(ValueError):
            win.previous(dict(original, tag_name='latest'))
        self.build(42)
        for field, value in [('body', 'missing'), ('prerelease', True),
                             ('draft', True), ('assets', original['assets'][:-1])]:
            self.record = dict(copy.deepcopy(original), **{field: value})
            with self.assertRaises(ValueError):
                self.publish()
        for field, value in [('digest', 'sha256:' + '0' * 64), ('download_count', -1), ('state', 'starter')]:
            self.record = copy.deepcopy(original)
            win.assets(self.record)[win.ZIP][field] = value
            with self.assertRaises(ValueError):
                self.publish()
        self.record = original
        self.build(40)
        with self.assertRaises(ValueError):
            self.publish()

    def test_invalid_local_artifact_is_never_uploaded(self):
        (self.root / win.SETUP).write_bytes(b'bad')
        with self.assertRaises(ValueError):
            self.publish()
        self.assertIsNone(self.record)


if __name__ == '__main__':
    unittest.main()
