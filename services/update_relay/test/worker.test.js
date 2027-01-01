import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import worker, { ABI_APK_NAMES, parseSha256Sums } from '../src/index.js';

const REPO = 'LuSrackhall/wang_pu_tong';
const TAG = 'edge-20270101-1500-abcdef0';

const HASH_ARM64 = 'a'.repeat(64);
const HASH_ARM32 = 'b'.repeat(64);
const HASH_X64 = 'c'.repeat(64);
const HASH_WIN = 'd'.repeat(64);
const HASH_AAB = 'e'.repeat(64);

function makeEnv(overrides = {}) {
  return {
    GITHUB_REPO: REPO,
    ...overrides,
  };
}

// 内存版 Cache API mock：按响应 Cache-Control max-age 记录过期时间，命中返回 clone。
function installFakeCache(t) {
  const entries = new Map();
  const fakeCache = {
    async match(request) {
      const key = typeof request === 'string' ? request : request.url;
      const entry = entries.get(key);
      if (!entry) {
        return undefined;
      }
      if (Date.now() >= entry.expiresAt) {
        entries.delete(key);
        return undefined;
      }
      return new Response(entry.body, {
        status: entry.status,
        headers: new Headers(entry.headers),
      });
    },
    async put(request, response) {
      const key = typeof request === 'string' ? request : request.url;
      const cacheControl = response.headers.get('cache-control') || '';
      const match = /max-age=(\d+)/.exec(cacheControl);
      const maxAgeSeconds = match ? Number(match[1]) : 0;
      const now = Date.now();
      const body = await response.arrayBuffer();
      entries.set(key, {
        body,
        status: response.status,
        headers: [...response.headers.entries()],
        storedAt: now,
        maxAgeSeconds,
        expiresAt: now + maxAgeSeconds * 1000,
      });
    },
  };
  const originalCaches = globalThis.caches;
  globalThis.caches = { default: fakeCache };
  t.after(() => {
    if (originalCaches === undefined) {
      delete globalThis.caches;
    } else {
      globalThis.caches = originalCaches;
    }
  });
  return entries;
}

function releaseFixture({ tag = TAG, publishedAt = '2027-01-01T15:00:00Z', withShaSums = true, fullApks = true } = {}) {
  const assets = [
    {
      name: 'app-arm64-v8a-release.apk',
      size: 12000001,
      browser_download_url: `https://github.com/${REPO}/releases/download/${tag}/app-arm64-v8a-release.apk`,
    },
  ];
  if (fullApks) {
    assets.push(
      {
        name: 'app-armeabi-v7a-release.apk',
        size: 11000002,
        browser_download_url: `https://github.com/${REPO}/releases/download/${tag}/app-armeabi-v7a-release.apk`,
      },
      {
        name: 'app-x86_64-release.apk',
        size: 13000003,
        browser_download_url: `https://github.com/${REPO}/releases/download/${tag}/app-x86_64-release.apk`,
      },
    );
  }
  assets.push(
    {
      name: 'app-release.aab',
      size: 20000000,
      browser_download_url: `https://github.com/${REPO}/releases/download/${tag}/app-release.aab`,
    },
    {
      name: 'wangputong-setup-0.1.0-x64.exe',
      size: 30000000,
      browser_download_url: `https://github.com/${REPO}/releases/download/${tag}/wangputong-setup-0.1.0-x64.exe`,
    },
    {
      name: 'SHA256SUMS-windows.txt',
      size: 200,
      browser_download_url: `https://github.com/${REPO}/releases/download/${tag}/SHA256SUMS-windows.txt`,
    },
  );
  if (withShaSums) {
    assets.push({
      name: 'SHA256SUMS',
      size: 1024,
      browser_download_url: `https://github.com/${REPO}/releases/download/${tag}/SHA256SUMS`,
    });
  }
  return {
    tag_name: tag,
    prerelease: true,
    published_at: publishedAt,
    assets,
  };
}

const SHA256SUMS_BODY = [
  `${HASH_WIN}  wangputong-setup-0.1.0-x64.exe`,
  `${HASH_WIN}  SHA256SUMS-windows.txt`,
  `${HASH_AAB}  app-release.aab`,
  `${HASH_ARM64}  ./app-arm64-v8a-release.apk`,
  `${HASH_ARM32} *app-armeabi-v7a-release.apk`,
  `${HASH_X64}  app-x86_64-release.apk`,
  '',
].join('\n');

// 拦截全局 fetch，所有上游请求都在内存应答并记录 URL/method。
function stubFetch(t, overrides = {}) {
  const original = globalThis.fetch;
  const calls = [];
  const releases = overrides.releases ?? [
    {
      tag_name: 'v0.9.0',
      prerelease: false,
      published_at: '2027-01-02T00:00:00Z',
      assets: [],
    },
    releaseFixture({
      tag: 'edge-20270101-1600-missing',
      publishedAt: '2027-01-01T16:00:00Z',
      withShaSums: false,
    }),
    releaseFixture(),
    releaseFixture({
      tag: 'edge-20270101-1400-older12',
      publishedAt: '2027-01-01T14:00:00Z',
    }),
  ];

  globalThis.fetch = async (input, init = {}) => {
    const url = typeof input === 'string' ? input : input.url;
    const method = (init.method || 'GET').toUpperCase();
    calls.push({ url, method, init });

    if (url.startsWith(`https://api.github.com/repos/${REPO}/releases`)) {
      if (overrides.releasesStatus) {
        return new Response('upstream error', { status: overrides.releasesStatus });
      }
      return new Response(JSON.stringify(releases), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (url.endsWith('/SHA256SUMS') && !url.endsWith('/SHA256SUMS-windows.txt')) {
      if (url.includes('edge-20270101-1600-missing')) {
        return new Response('not found', { status: 404 });
      }
      const body = overrides.sumsBody ?? SHA256SUMS_BODY;
      return new Response(body, {
        status: 200,
        headers: { 'Content-Type': 'text/plain' },
      });
    }

    if (url.startsWith(`https://github.com/${REPO}/releases/download/`)) {
      const assetName = decodeURIComponent(url.split('/').pop());
      if (assetName.endsWith('.apk')) {
        const body = overrides.apkBytes ?? new TextEncoder().encode(`apk-binary:${assetName}`);
        return new Response(method === 'HEAD' ? null : body, {
          status: 200,
          headers: {
            'Content-Type': 'application/vnd.android.package-archive',
            'Content-Length': String(body.length),
          },
        });
      }
      return new Response('forbidden asset', { status: 404 });
    }

    throw new Error(`unexpected outbound fetch: ${url}`);
  };
  t.after(() => {
    globalThis.fetch = original;
  });
  return calls;
}

function apiReleaseCalls(calls) {
  return calls.filter((call) => call.url.startsWith('https://api.github.com/'));
}

function downloadCalls(calls) {
  return calls.filter((call) => call.url.includes('/releases/download/') && call.url.endsWith('.apk'));
}

test('GET /health 返回 ok，且无需访问 GitHub', async (t) => {
  const calls = stubFetch(t);
  const res = await worker.fetch(new Request('https://relay.test/health'), makeEnv());
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { status: 'ok' });
  assert.equal(calls.length, 0);
});

test('非 GET/HEAD 方法一律返回 405', async (t) => {
  const calls = stubFetch(t);
  for (const [method, path] of [
    ['POST', '/health'],
    ['POST', '/v1/android/latest?channel=edge'],
    ['PUT', '/v1/android/download/app-arm64-v8a-release.apk'],
    ['DELETE', '/v1/android/latest?channel=edge'],
  ]) {
    const res = await worker.fetch(
      new Request(`https://relay.test${path}`, { method }),
      makeEnv(),
    );
    assert.equal(res.status, 405, `${method} ${path}`);
    assert.match(res.headers.get('allow') || '', /GET/);
  }
  assert.equal(calls.length, 0);
});

test('未知路径返回 404，stable 渠道参数返回 400', async (t) => {
  const calls = stubFetch(t);
  const notFound = await worker.fetch(new Request('https://relay.test/nope'), makeEnv());
  assert.equal(notFound.status, 404);

  const badChannel = await worker.fetch(
    new Request('https://relay.test/v1/android/latest?channel=stable'),
    makeEnv(),
  );
  assert.equal(badChannel.status, 400);
  assert.equal(calls.length, 0);
});

test('manifest 路由返回最新可用 edge tag、三个 ABI APK 的 sha256，并缓存 300 秒', async (t) => {
  const entries = installFakeCache(t);
  const calls = stubFetch(t);

  const first = await worker.fetch(
    new Request('https://relay.test/v1/android/latest?channel=edge'),
    makeEnv(),
  );
  assert.equal(first.status, 200);
  assert.equal(first.headers.get('cache-control'), 'public, max-age=300');

  const manifest = await first.json();
  assert.equal(manifest.tag_name, TAG);
  assert.equal(manifest.published_at, '2027-01-01T15:00:00Z');
  assert.deepEqual(
    manifest.assets.map((asset) => asset.name),
    [...ABI_APK_NAMES],
  );
  assert.equal(manifest.assets[0].sha256, HASH_ARM64);
  assert.equal(manifest.assets[1].sha256, HASH_ARM32);
  assert.equal(manifest.assets[2].sha256, HASH_X64);
  for (const asset of manifest.assets) {
    assert.equal(typeof asset.size, 'number');
    assert.match(asset.sha256, /^[0-9a-f]{64}$/);
    assert.equal(
      asset.download_url,
      `https://relay.test/v1/android/download/${asset.name}`,
    );
  }
  const names = manifest.assets.map((asset) => asset.name);
  assert.ok(!names.includes('app-release.aab'));
  assert.ok(!names.includes('SHA256SUMS-windows.txt'));

  const stored = entries.get('https://relay.test/v1/android/latest?channel=edge');
  assert.ok(stored, 'manifest 已写入 Workers Cache');
  assert.equal(stored.maxAgeSeconds, 300);
  assert.equal(stored.expiresAt - stored.storedAt, 300000);

  const apiCountAfterFirst = apiReleaseCalls(calls).length;
  assert.ok(apiCountAfterFirst >= 1);

  const second = await worker.fetch(
    new Request('https://relay.test/v1/android/latest?channel=edge'),
    makeEnv(),
  );
  assert.equal(second.status, 200);
  assert.deepEqual(await second.json(), manifest);
  assert.equal(apiReleaseCalls(calls).length, apiCountAfterFirst, '第二次命中缓存，不再请求 GitHub API');

  const head = await worker.fetch(
    new Request('https://relay.test/v1/android/latest?channel=edge', { method: 'HEAD' }),
    makeEnv(),
  );
  assert.equal(head.status, 200);
  assert.equal(head.headers.get('cache-control'), 'public, max-age=300');
  assert.equal(await head.text(), '');
});

test('SHA256SUMS 缺失或不含 APK 条目时不产出伪 sha256，且无可用版本返回 404', async (t) => {
  installFakeCache(t);
  const calls = stubFetch(t, {
    releases: [releaseFixture({ tag: 'edge-20270101-1700-aaaaaaa', withShaSums: false })],
  });
  const res = await worker.fetch(
    new Request('https://relay.test/v1/android/latest?channel=edge'),
    makeEnv(),
  );
  assert.equal(res.status, 404);
  assert.equal(res.headers.get('cache-control'), 'no-store');
  assert.ok(calls.length >= 1);
});

test('download 路由白名单放行 APK、跟随跳转并流式透传，缓存 3600 秒', async (t) => {
  const entries = installFakeCache(t);
  const calls = stubFetch(t);
  const assetName = 'app-arm64-v8a-release.apk';

  const first = await worker.fetch(
    new Request(`https://relay.test/v1/android/download/${assetName}`),
    makeEnv(),
  );
  assert.equal(first.status, 200);
  assert.equal(first.headers.get('content-type'), 'application/vnd.android.package-archive');
  assert.equal(first.headers.get('cache-control'), 'public, max-age=3600');
  const expectedBody = `apk-binary:${assetName}`;
  assert.equal(first.headers.get('content-length'), String(Buffer.byteLength(expectedBody)));
  assert.equal(await first.text(), expectedBody);

  const stored = entries.get(`https://relay.test/v1/android/download/${assetName}`);
  assert.ok(stored, 'APK 已写入 Workers Cache');
  assert.equal(stored.maxAgeSeconds, 3600);
  assert.equal(stored.expiresAt - stored.storedAt, 3600000);

  const assetFetches = downloadCalls(calls);
  assert.equal(assetFetches.length, 1);
  assert.equal(assetFetches[0].init.redirect, 'follow');
  assert.ok(assetFetches[0].url.includes(`/releases/download/${TAG}/${assetName}`));
  assert.equal(assetFetches[0].init.headers.Authorization, undefined, '下载跳转不得携带 GitHub Token');

  const second = await worker.fetch(
    new Request(`https://relay.test/v1/android/download/${assetName}`),
    makeEnv(),
  );
  assert.equal(second.status, 200);
  assert.equal(await second.text(), expectedBody);
  assert.equal(downloadCalls(calls).length, 1, '第二次命中下载缓存，不重复回源');

  const head = await worker.fetch(
    new Request(`https://relay.test/v1/android/download/${assetName}`, { method: 'HEAD' }),
    makeEnv(),
  );
  assert.equal(head.status, 200);
  assert.equal(await head.text(), '');
  const headCalls = downloadCalls(calls).filter((call) => call.method === 'HEAD');
  assert.equal(headCalls.length, 1);
});

test('download 白名单拒绝 aab、路径穿越、非法字符与未知资产且不回源下载', async (t) => {
  installFakeCache(t);
  const calls = stubFetch(t);

  const rejectedPaths = [
    '/v1/android/download/app-release.aab',
    '/v1/android/download/app-release.apk',
    '/v1/android/download/app-unknown-release.apk',
    '/v1/android/download/wangputong-setup-0.1.0-x64.exe',
    '/v1/android/download/SHA256SUMS',
    '/v1/android/download/SHA256SUMS-windows.txt',
    '/v1/android/download/..%2f..%2fSHA256SUMS',
    '/v1/android/download/..%2Fapp-arm64-v8a-release.apk',
    '/v1/android/download/%2e%2e%2f%2e%2e%2fetc%2fpasswd',
    '/v1/android/download/https:%2f%2fevil.example%2fx.apk',
    '/v1/android/download/foo%2fapp-arm64-v8a-release.apk',
    '/v1/android/download/',
    '/v1/android/download/../../app-arm64-v8a-release.apk',
  ];

  for (const path of rejectedPaths) {
    const res = await worker.fetch(new Request(`https://relay.test${path}`), makeEnv());
    assert.ok(
      res.status === 400 || res.status === 404,
      `${path} 应被拒绝，实际 ${res.status}`,
    );
  }
  assert.equal(downloadCalls(calls).length, 0, '任何被拒绝的文件名都不得回源下载');
  assert.equal(apiReleaseCalls(calls).length, 0, '非法文件名在查 GitHub 前即拦截');
});

test('白名单内但当前 release 未提供的资产返回 404，不回源下载', async (t) => {
  installFakeCache(t);
  const calls = stubFetch(t, {
    releases: [releaseFixture({ fullApks: false })],
    sumsBody: `${HASH_ARM64}  app-arm64-v8a-release.apk\n`,
  });
  const res = await worker.fetch(
    new Request('https://relay.test/v1/android/download/app-x86_64-release.apk'),
    makeEnv(),
  );
  assert.equal(res.status, 404);
  assert.equal(downloadCalls(calls).length, 0);
});

test('GitHub API 失败返回 502 且不写入缓存', async (t) => {
  installFakeCache(t);
  stubFetch(t, { releasesStatus: 403 });
  const failed = await worker.fetch(
    new Request('https://relay.test/v1/android/latest?channel=edge'),
    makeEnv(),
  );
  assert.equal(failed.status, 502);
  assert.equal(failed.headers.get('cache-control'), 'no-store');
});

test('parseSha256Sums 解析标准 sha256sum 行并忽略非哈希行', () => {
  const parsed = parseSha256Sums(
    `${HASH_ARM64}  ./app-arm64-v8a-release.apk\n` +
      `${HASH_ARM32} *app-armeabi-v7a-release.apk\r\n` +
      'bad-line\n',
  );
  assert.deepEqual(parsed, {
    'app-arm64-v8a-release.apk': HASH_ARM64,
    'app-armeabi-v7a-release.apk': HASH_ARM32,
  });
});

test('wrangler.toml 与 Worker 不使用 R2/D1/Queues/Durable Objects/KV 等绑定', () => {
  const wranglerRaw = readFileSync(new URL('../wrangler.toml', import.meta.url), 'utf8');
  const wranglerNoComments = wranglerRaw
    .split(/\r?\n/)
    .filter((line) => !line.trim().startsWith('#'))
    .join('\n');
  assert.doesNotMatch(
    wranglerNoComments,
    /r2_buckets|d1_databases|durable_objects|\bqueues\b|kv_namespaces/i,
  );
  assert.match(wranglerNoComments, /main\s*=\s*"src\/index\.js"/);

  const src = readFileSync(new URL('../src/index.js', import.meta.url), 'utf8');
  assert.doesNotMatch(src, /env\.(R2|DB|QUEUE|DURABLE|KV)\b/);
  assert.match(src, /caches\.default/);
});
