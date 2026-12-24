const SOURCE = 'https://api.github.com/repos/adnogpu/newclass/releases/tags/windows-stable';
const DOWNLOAD = 'https://github.com/adnogpu/newclass/releases/download/windows-stable/';
const MAX_BYTES = 256 * 1024;
const MINUTE = 60 * 1000;
const positive = value => Number.isSafeInteger(value) && value > 0;
const count = value => Number.isSafeInteger(value) && value >= 0;
const sha256 = value => typeof value === 'string' && /^[a-f0-9]{64}$/.test(value);

function packageAsset(assets, name, hash) {
  const matches = assets.filter(asset => asset?.name === name);
  if (matches.length !== 1 || matches[0].state !== 'uploaded') throw new Error('Missing or ambiguous Windows package');
  const { id, size, digest, download_count, browser_download_url } = matches[0];
  if ((browser_download_url !== undefined && browser_download_url !== DOWNLOAD + name) ||
      !positive(id) || !positive(size) || !count(download_count) || !sha256(hash) || digest !== `sha256:${hash}`) {
    throw new Error('Invalid Windows package');
  }
  return { name, id, size, digest, download_count };
}

function validate(body) {
  if (new TextEncoder().encode(body).length > MAX_BYTES) throw new Error('Oversized release');
  const release = JSON.parse(body);
  if (release.tag_name !== 'windows-stable' || release.draft !== false || release.prerelease !== false ||
      !Array.isArray(release.assets) || typeof release.body !== 'string') throw new Error('Invalid release');

  const marker = /(?:^|\n)<!-- newclass-windows (\{[^\r\n]*\}) -->(?:\r?\n)?$/.exec(release.body);
  if (!marker || release.body.includes('<!-- newclass-windows-pending ') ||
      release.body.indexOf('<!-- newclass-windows ') !== release.body.lastIndexOf('<!-- newclass-windows ')) {
    throw new Error('Missing or ambiguous Windows marker');
  }
  const metadata = JSON.parse(marker[1]);
  const { versionName, versionCode, totalBefore, setupSha256, zipSha256 } = metadata;
  if (Object.keys(metadata).length !== 5 || typeof versionName !== 'string' || !/^\d+\.\d+\.\d+$/.test(versionName) ||
      !positive(versionCode) || versionCode > 65534 || !count(totalBefore)) throw new Error('Invalid Windows marker');

  const setup = packageAsset(release.assets, 'NewClass-Setup-x64.exe', setupSha256);
  const zip = packageAsset(release.assets, 'NewClass-Windows-x64.zip', zipSha256);
  const current = setup.download_count + zip.download_count;
  const total = totalBefore + current;
  if (setup.id === zip.id || !count(current) || !count(total)) throw new Error('Invalid Windows totals or IDs');
  return JSON.stringify({ versionName, versionCode, assets: [setup, zip], current, total });
}

function respond(body, status = 200) {
  return new Response(body, { status, headers: {
    'Content-Type': 'application/json; charset=utf-8',
    'X-Content-Type-Options': 'nosniff',
    'Cache-Control': status === 200 ? 'public, max-age=60, must-revalidate' : 'no-store',
  } });
}

export async function onRequest({ request }) {
  if (request.method !== 'GET') return respond('{}', 405);
  const key = new Request(new URL('/api/windows', request.url).href);
  let cache, fallback;
  try {
    cache = await caches.open('newclass-windows-v1');
    const cached = await cache.match(key);
    if (cached) {
      const age = Date.now() - Number(cached.headers.get('X-Saved-At'));
      if (age >= 0 && age < 1440 * MINUTE) {
        fallback = validate(await cached.text());
        if (age < MINUTE) return respond(fallback);
      }
    }
  } catch { /* The live API also works without Cache API access. */ }

  // A removed or inconsistent release invalidates cached links even if the next request fails.
  async function invalidate() {
    if (cache) {
      try { await cache.delete(key); } catch { /* Cache access is optional. */ }
    }
    return respond('{}', 503);
  }

  let body;
  try {
    const upstream = await fetch(SOURCE, {
      redirect: 'error', headers: { 'User-Agent': 'newclass-website', Accept: 'application/vnd.github+json' },
    });
    if (upstream.status === 404 || upstream.status === 410) return invalidate();
    if (upstream.status !== 200) throw new Error('Source unavailable');
    if (Number(upstream.headers.get('Content-Length')) > MAX_BYTES) return invalidate();
    body = await upstream.text();
  } catch {
    return fallback ? respond(fallback) : respond('{}', 503);
  }

  let result;
  try {
    result = validate(body);
  } catch {
    return invalidate();
  }
  if (cache) {
    try {
      await cache.put(key, new Response(body, { headers: {
        'Cache-Control': 'public, max-age=86400', 'X-Saved-At': String(Date.now()),
      } }));
    } catch { /* A cache write failure must not hide a valid release. */ }
  }
  return respond(result);
}
