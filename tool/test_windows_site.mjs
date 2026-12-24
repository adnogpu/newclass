import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

const read = file => readFileSync(new URL(`../website/${file}`, import.meta.url), 'utf8');
const source = read('edge-functions/api/windows.js');
const { onRequest } = await import('data:text/javascript,' + encodeURIComponent(source));
const request = new Request('https://newclass.afsmc.cn/api/windows?ignored=1');
const call = () => onRequest({ request });
const setup = 'NewClass-Setup-x64.exe';
const zip = 'NewClass-Windows-x64.zip';
const windowsBase = 'https://github.com/adnogpu/newclass/releases/download/windows-stable/';
const windowsMirror = `https://v4.gh-proxy.org/${windowsBase}`;
const metadata = { zipSha256: 'b'.repeat(64), totalBefore: 12000, versionCode: 40,
  setupSha256: 'a'.repeat(64), versionName: '1.9.0' };
const marker = fields => `<!-- newclass-windows ${JSON.stringify(fields)} -->`;
function release() {
  return { tag_name: 'windows-stable', draft: false, prerelease: false,
    body: `更新说明\r\n${marker(metadata)}\r\n`, assets: [
      { name: setup, id: 1, size: 2000, state: 'uploaded', digest: `sha256:${metadata.setupSha256}`, download_count: 32 },
      { name: zip, id: 2, size: 1000, state: 'uploaded', digest: `sha256:${metadata.zipSha256}`, download_count: 10 },
      { name: 'windows.json', state: 'uploaded', download_count: 999 },
    ] };
}
const expected = { versionName: '1.9.0', versionCode: 40, total: 12042, current: 42,
  assets: release().assets.slice(0, 2).map(({ state, ...asset }) => asset) };

function mockEdge(t) {
  const state = { now: Date.now(), calls: [], respond: () => Response.json(release()) };
  t.mock.method(Date, 'now', () => state.now);
  t.mock.method(globalThis, 'fetch', async (url, options) => {
    state.calls.push({ url, options });
    return state.respond();
  });
  globalThis.caches = { open: async name => {
    state.cacheName = name;
    return {
      match: async key => { state.key = key.url; return state.saved?.clone(); },
      put: async (key, response) => { state.saved = response; },
      delete: async () => { state.saved = undefined; },
    };
  } };
  t.after(() => { delete globalThis.caches; });
  return state;
}

test('fixed GitHub request, filtered packages, validated cache and expiry', async t => {
  const state = mockEdge(t);
  assert.equal((await onRequest({ request: new Request(request, { method: 'POST' }) })).status, 405);
  assert.equal(state.calls.length, 0);
  const response = await call();
  assert.equal(response.status, 200);
  assert.match(response.headers.get('cache-control'), /max-age=60, must-revalidate/);
  assert.deepEqual(await response.json(), expected);
  assert.equal(state.cacheName, 'newclass-windows-v1');
  assert.equal(state.key, 'https://newclass.afsmc.cn/api/windows');
  const [{ url, options }] = state.calls;
  assert.equal(url, 'https://api.github.com/repos/adnogpu/newclass/releases/tags/windows-stable');
  assert.equal(options.redirect, 'error');
  assert.ok(new Headers(options.headers).get('user-agent'));
  state.respond = () => { throw new Error('offline'); };
  state.now += 59000;
  assert.deepEqual(await (await call()).json(), expected);
  assert.equal(state.calls.length, 1);
  state.now += 2000;
  assert.deepEqual(await (await call()).json(), expected);
  assert.equal(state.calls.length, 2);
  state.now += 86400000;
  assert.equal((await call()).status, 503);
});

test('unavailable or malformed releases never populate the cache', async t => {
  const state = mockEdge(t);
  for (const respond of [() => new Response(null, { status: 404 }), () => { throw new Error('offline'); },
    () => new Response('not JSON'), () => Response.json(release(), { headers: { 'Content-Length': '999999' } })]) {
    state.respond = respond;
    assert.equal((await call()).status, 503);
  }
  for (const change of [
    r => r.tag_name = 'latest', r => r.draft = true, r => r.prerelease = true,
    r => r.body += 'more notes', r => r.body = ' ' + marker(metadata), r => r.body = 'no marker',
    r => r.body += marker(metadata), r => r.body = `<!-- newclass-windows-pending {} -->\n${marker(metadata)}`,
    r => r.assets.push({ ...r.assets[0], state: 'starter' }),
    r => r.assets[1].browser_download_url = 'https://github.com/adnogpu/newclass/releases/download/latest/bad.zip',
    ...[{ versionName: 'dev' }, { versionCode: 0 }, { versionCode: 65535 }, { totalBefore: -1 }, { totalBefore: Number.MAX_SAFE_INTEGER },
      { setupSha256: 'A'.repeat(64) }, { zipSha256: 'c'.repeat(64) }, { extra: true }]
      .map(patch => r => r.body = marker({ ...metadata, ...patch })),
    r => r.assets.splice(1, 1), r => r.assets.push(r.assets[0]), r => r.assets[0].state = 'new',
    r => r.assets[1].name = zip.toLowerCase(), r => r.assets[0].digest = metadata.setupSha256,
    r => r.assets[1].id = 0, r => r.assets[0].size = 0, r => r.assets[1].download_count = -1,
    r => r.assets[0].download_count = '10', r => r.assets[0].download_count = Number.MAX_SAFE_INTEGER,
  ]) {
    const data = release();
    change(data);
    state.respond = () => Response.json(data);
    const response = await call();
    assert.equal(response.status, 503, String(change));
    assert.equal(response.headers.get('cache-control'), 'no-store');
    assert.deepEqual(await response.json(), {});
    assert.equal(state.saved, undefined);
  }
});

test('withdrawal or draft conversion clears stale Windows links before an outage', async t => {
  const state = mockEdge(t);
  for (const unavailable of [() => new Response(null, { status: 404 }), () => new Response(null, { status: 410 }),
    () => Response.json({ ...release(), draft: true }), () => Response.json({ ...release(), prerelease: true })]) {
    state.respond = () => Response.json(release());
    assert.equal((await call()).status, 200);
    state.now += 61000;
    state.respond = unavailable;
    assert.equal((await call()).status, 503);
    assert.equal(state.saved, undefined);
    state.respond = () => { throw new Error('offline'); };
    assert.equal((await call()).status, 503);
  }
});

test('replacement packages must match the marker even after a successful release', async t => {
  const state = mockEdge(t);
  assert.equal((await call()).status, 200);
  state.now += 61000;
  const data = release();
  data.assets[0].digest = `sha256:${'f'.repeat(64)}`;
  state.respond = () => Response.json(data);
  assert.equal((await call()).status, 503);
  assert.equal(state.saved, undefined);
  delete globalThis.caches;
  data.body = marker({ ...metadata, setupSha256: 'f'.repeat(64), totalBefore: 0 });
  data.assets.forEach(asset => { asset.download_count = 0; });
  const result = await (await call()).json();
  assert.equal(result.current, 0);
  assert.equal(result.total, 0);
});

const html = read('index.html');
const page = read('site.js');
const mobile = { versionName: '1.8.0', publishedAt: '2026-12-01', notes: '更新' };
const site = { schema: 1, content: { features: [], faq: [], sponsors: ['校园猫'] },
  android: { ...mobile, assets: [{ name: 'newclass.apk' }] },
  ios: { ...mobile, assets: [{ name: 'newclass-unsigned.ipa' }, { name: 'newclass-extended-unsigned.ipa' }] },
  downloads: { android: { total: 1103, current: 14 }, ios: { total: 81, current: 6 } } };
async function render(windows, { legacy = false, markup = html, main = site } = {}) {
  const calls = [], nodes = new Map();
  const node = () => ({ hidden: true, addEventListener() {}, append() {},
    replaceChildren(...children) { this.children = children; } });
  function find(selector) {
    if (!nodes.has(selector)) nodes.set(selector, node());
    return nodes.get(selector);
  }
  const document = { querySelector: find, querySelectorAll: () => [], createElement: node };
  if (!legacy) document.getElementById = id => markup.includes(`id="${id}"`) ? find(`#${id}`) : null;
  await runInNewContext(page, { document, location: { hash: '' }, AbortController, fetch: async url => {
    calls.push(url);
    if (url === '/api/site') return Response.json(main);
    return windows();
  } });
  await new Promise(resolve => setImmediate(resolve));
  return { find, calls };
}

test('Windows links, version and counts render independently of the original site', async () => {
  const section = html.match(/<section id="windows-download" hidden[^>]*>[\s\S]*?<\/section>/)[0];
  assert.match(section, /Windows 10\/11 x64/);
  assert.match(section, /未签名/);
  assert.deepEqual([...section.matchAll(/href="([^"]+)"/g)].map(match => match[1]),
    [setup, zip].map(name => `${windowsMirror}${name}`).concat([setup, zip].map(name => `${windowsBase}${name}`)));
  const { find, calls } = await render(() => Response.json(expected), { main: null });
  assert.deepEqual(calls.sort(), ['/api/site', '/api/windows']);
  assert.equal(find('#windows-download').hidden, false);
  assert.equal(find('#windows-version').textContent, 'v1.9.0');
  assert.equal(find('#windows-total').textContent, '12,042 次');
  assert.equal(find('#windows-current').textContent, '42 次');
});

test('official PC downloads coexist with mobile downloads, new features and sponsors', async t => {
  const state = mockEdge(t);
  const data = release();
  data.assets[0].browser_download_url = `${windowsBase}${setup}`;
  data.assets[1].browser_download_url = `${windowsBase}${zip}`;
  state.respond = () => Response.json(data);
  const { find } = await render(call);
  assert.equal(find('#windows-download').hidden, false);
  assert.equal(find('#download-stats').hidden, false);
  for (const [id, text] of [['android-total', '1,103 次'], ['android-current', '14 次'], ['ios-total', '81 次'],
    ['ios-current', '6 次'], ['windows-total', '12,042 次'], ['windows-current', '42 次']]) {
    assert.equal(find(`#${id}`).textContent, text);
  }
  assert.equal(find('.ios-links').children.length, 2);
  assert.equal(find('#sponsor-list').children[0].textContent, '校园猫');
  assert.match(html, /href="sponsor-wechat\.png" download=/);
  assert.ok(html.indexOf('id="windows-download"') < html.indexOf('class="actions"'));
  assert.match(html, /PC 版/);
  const update = html.match(/<div class="study-update">([\s\S]*?)<\/div>/)[1];
  assert.match(update, /手机和电脑.*考试安排/);
  assert.match(update, /课表.*学年.*上学期.*下学期/);
  assert.match(update, /每日自动检查本学期考试安排.*系统.*后台.*会话/);
});

test('missing ID or Windows failure leaves Android, iOS and sponsors intact', async () => {
  assert.deepEqual((await render(null, { legacy: true })).calls, ['/api/site']);
  assert.deepEqual((await render(null, { markup: '' })).calls, ['/api/site']);
  for (const respond of [() => new Response(null, { status: 404 }), () => { throw new Error('offline'); },
    () => Response.json({}), () => Response.json({ ...expected, total: 1 }),
    () => Response.json({ ...expected, assets: [] }), () => Response.json({ ...expected, current: 12 }),
    () => Response.json({ ...expected, assets: [expected.assets[1]] }),
    () => Response.json({ ...expected, assets: expected.assets.map(a => ({ ...a, digest: null })) })]) {
    const { find } = await render(respond);
    assert.equal(find('#windows-download').hidden, true);
    assert.equal(find('#apk-version').textContent, 'v1.8.0');
    assert.equal(find('.ios').hidden, false);
    assert.equal(find('#sponsor-list').children[0].textContent, '校园猫');
  }
});
