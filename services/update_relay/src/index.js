// 旺铺通 Android 更新中转 Worker（免费计划）。
//
// 只读路由：
//   GET /health
//   GET /v1/android/latest?channel=edge
//   GET /v1/android/download/<asset>
// 仅使用 Workers Cache API（caches.default）做只读缓存；
// 不绑定任何付费云组件，不做写操作或代理任意 URL。

const GITHUB_API = 'https://api.github.com';
const GITHUB_WEB = 'https://github.com';
const DEFAULT_GITHUB_REPO = 'LuSrackhall/wang_pu_tong';
const USER_AGENT = 'wang_pu_tong-update-relay';

export const MANIFEST_MAX_AGE = 300;
export const DOWNLOAD_MAX_AGE = 3600;
export const ABI_APK_NAMES = Object.freeze([
  'app-arm64-v8a-release.apk',
  'app-armeabi-v7a-release.apk',
  'app-x86_64-release.apk',
]);

const ALLOWED_APK_SET = new Set(ABI_APK_NAMES);
const SAFE_ASSET_RE = /^app-(arm64-v8a|armeabi-v7a|x86_64)-release\.apk$/;
const REPO_RE = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;
const SHA256_RE = /^[0-9a-f]{64}$/;

export default {
  async fetch(request, env = {}, ctx) {
    if (request.method !== 'GET' && request.method !== 'HEAD') {
      return json({ error: 'method_not_allowed' }, 405, { Allow: 'GET, HEAD' });
    }

    const url = new URL(request.url);
    if (url.pathname === '/health') {
      return json({ status: 'ok' }, 200);
    }

    if (url.pathname === '/v1/android/latest') {
      const channel = url.searchParams.get('channel') || 'edge';
      if (channel !== 'edge') {
        return json({ error: 'unsupported_channel' }, 400);
      }
      return handleLatest(request, url, env, ctx);
    }

    if (url.pathname.startsWith('/v1/android/download/')) {
      const rawAsset = url.pathname.slice('/v1/android/download/'.length);
      return handleDownload(request, rawAsset, url, env, ctx);
    }

    return json({ error: 'not_found' }, 404);
  },
};

async function handleLatest(request, url, env, ctx) {
  const response = await loadManifestResponse(url, env, ctx);
  if (request.method === 'HEAD') {
    return withoutBody(response);
  }
  return response;
}

async function handleDownload(request, rawAsset, url, env, ctx) {
  const assetName = decodeAssetName(rawAsset);
  if (!assetName) {
    return json({ error: 'invalid_asset' }, 400);
  }

  if (request.method === 'HEAD') {
    const entry = await findAssetInLatestManifest(assetName, url, env, ctx);
    if (entry.errorResponse) {
      return entry.errorResponse;
    }
    const upstream = await fetchUpstreamAsset(entry.repo, entry.tagName, assetName, 'HEAD', env);
    if (upstream.errorResponse) {
      return upstream.errorResponse;
    }
    return buildDownloadResponse(upstream.response, assetName, true);
  }

  const cacheKey = downloadCacheKey(url, assetName);
  const cached = await matchCache(cacheKey);
  if (cached) {
    return cached;
  }

  const entry = await findAssetInLatestManifest(assetName, url, env, ctx);
  if (entry.errorResponse) {
    return entry.errorResponse;
  }

  const upstream = await fetchUpstreamAsset(entry.repo, entry.tagName, assetName, 'GET', env);
  if (upstream.errorResponse) {
    return upstream.errorResponse;
  }

  const response = buildDownloadResponse(upstream.response, assetName, false);
  await putCache(cacheKey, response.clone(), ctx);
  return response;
}

function decodeAssetName(rawAsset) {
  if (!rawAsset || rawAsset.includes('/') || rawAsset.includes('\\')) {
    return null;
  }
  let decoded;
  try {
    decoded = decodeURIComponent(rawAsset);
  } catch {
    return null;
  }
  if (
    !SAFE_ASSET_RE.test(decoded) ||
    !ALLOWED_APK_SET.has(decoded) ||
    decoded.includes('..') ||
    decoded.includes('/') ||
    decoded.includes('\\')
  ) {
    return null;
  }
  return decoded;
}

function manifestCacheKey(url) {
  return new Request(`${url.origin}/v1/android/latest?channel=edge`, { method: 'GET' });
}

function downloadCacheKey(url, assetName) {
  return new Request(`${url.origin}/v1/android/download/${encodeURIComponent(assetName)}`, {
    method: 'GET',
  });
}

async function loadManifestResponse(url, env, ctx) {
  const cacheKey = manifestCacheKey(url);
  const cached = await matchCache(cacheKey);
  if (cached) {
    return cached;
  }

  const built = await buildLatestManifest(url, env);
  if (built.errorResponse) {
    return built.errorResponse;
  }

  const response = json(built.manifest, 200, {
    'Cache-Control': `public, max-age=${MANIFEST_MAX_AGE}`,
  });
  await putCache(cacheKey, response.clone(), ctx);
  return response;
}

async function findAssetInLatestManifest(assetName, url, env, ctx) {
  const manifestResponse = await loadManifestResponse(url, env, ctx);
  if (!manifestResponse.ok) {
    return { errorResponse: manifestResponse };
  }
  const manifest = await manifestResponse.json();
  const entry = Array.isArray(manifest.assets)
    ? manifest.assets.find((asset) => asset && asset.name === assetName)
    : null;
  if (!entry) {
    return { errorResponse: json({ error: 'asset_not_found' }, 404) };
  }
  return { repo: resolveRepo(env), tagName: manifest.tag_name, entry };
}

async function buildLatestManifest(url, env) {
  const repo = resolveRepo(env);
  const headers = {
    Accept: 'application/vnd.github+json',
    'User-Agent': USER_AGENT,
  };
  if (typeof env.GITHUB_TOKEN === 'string' && env.GITHUB_TOKEN.trim()) {
    headers.Authorization = `Bearer ${env.GITHUB_TOKEN.trim()}`;
  }

  let releasesResponse;
  try {
    releasesResponse = await fetch(
      `${GITHUB_API}/repos/${repo}/releases?per_page=30`,
      { method: 'GET', headers, redirect: 'follow' },
    );
  } catch {
    return { errorResponse: json({ error: 'github_unreachable' }, 502) };
  }
  if (!releasesResponse.ok) {
    return { errorResponse: json({ error: 'github_releases_failed' }, 502) };
  }

  let releases;
  try {
    releases = await releasesResponse.json();
  } catch {
    return { errorResponse: json({ error: 'invalid_github_payload' }, 502) };
  }
  if (!Array.isArray(releases)) {
    return { errorResponse: json({ error: 'invalid_github_payload' }, 502) };
  }

  const candidates = releases
    .filter(
      (release) =>
        release &&
        release.prerelease === true &&
        typeof release.tag_name === 'string' &&
        release.tag_name.startsWith('edge-') &&
        Array.isArray(release.assets),
    )
    .sort((a, b) => timestampOf(b) - timestampOf(a));

  for (const release of candidates) {
    const checksumAsset = release.assets.find(
      (asset) => asset && asset.name === 'SHA256SUMS' && typeof asset.browser_download_url === 'string',
    );
    if (!checksumAsset) {
      continue;
    }

    const sumsText = await fetchText(checksumAsset.browser_download_url);
    if (sumsText === null) {
      continue;
    }
    const sums = parseSha256Sums(sumsText);

    const assets = [];
    for (const apkName of ABI_APK_NAMES) {
      const sha256 = sums[apkName];
      if (!sha256 || !SHA256_RE.test(sha256)) {
        continue;
      }
      const githubAsset = release.assets.find((asset) => asset && asset.name === apkName);
      if (!githubAsset || typeof githubAsset.size !== 'number') {
        continue;
      }
      assets.push({
        name: apkName,
        size: githubAsset.size,
        sha256,
        download_url: `${url.origin}/v1/android/download/${encodeURIComponent(apkName)}`,
      });
    }

    if (assets.length > 0) {
      return {
        manifest: {
          tag_name: release.tag_name,
          published_at: release.published_at || release.created_at || null,
          assets,
        },
      };
    }
  }

  return { errorResponse: json({ error: 'no_android_edge_release' }, 404) };
}

async function fetchUpstreamAsset(repo, tagName, assetName, method, env) {
  const url = `${GITHUB_WEB}/${repo}/releases/download/${encodeURIComponent(tagName)}/${encodeURIComponent(assetName)}`;
  try {
    const response = await fetch(url, {
      method,
      redirect: 'follow',
      headers: {
        'User-Agent': USER_AGENT,
        Accept: 'application/octet-stream',
      },
    });
    if (!response.ok) {
      return { errorResponse: json({ error: 'upstream_download_failed' }, 502) };
    }
    return { response };
  } catch {
    return { errorResponse: json({ error: 'upstream_unreachable' }, 502) };
  }
}

function buildDownloadResponse(upstream, assetName, headOnly) {
  const headers = new Headers();
  headers.set(
    'Content-Type',
    upstream.headers.get('content-type') || 'application/vnd.android.package-archive',
  );
  const contentLength = upstream.headers.get('content-length');
  if (contentLength !== null) {
    headers.set('Content-Length', contentLength);
  }
  headers.set('Content-Disposition', `attachment; filename="${assetName}"`);
  headers.set('Cache-Control', `public, max-age=${DOWNLOAD_MAX_AGE}`);
  return new Response(headOnly ? null : upstream.body, { status: 200, headers });
}

async function fetchText(url) {
  try {
    const parsed = new URL(url);
    if (parsed.protocol !== 'https:' && parsed.hostname !== 'localhost') {
      return null;
    }
    const response = await fetch(url, {
      method: 'GET',
      redirect: 'follow',
      headers: {
        'User-Agent': USER_AGENT,
        Accept: 'text/plain, application/octet-stream;q=0.9, */*;q=0.1',
      },
    });
    if (!response.ok) {
      return null;
    }
    return await response.text();
  } catch {
    return null;
  }
}

export function parseSha256Sums(text) {
  const sums = {};
  for (const rawLine of String(text).split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) {
      continue;
    }
    const match = /^([0-9a-fA-F]{64})\s+\*?(.+)$/.exec(line);
    if (!match) {
      continue;
    }
    let name = match[2].trim();
    while (name.startsWith('./')) {
      name = name.slice(2);
    }
    while (name.startsWith('*')) {
      name = name.slice(1);
    }
    if (name) {
      sums[name] = match[1].toLowerCase();
    }
  }
  return sums;
}

function resolveRepo(env) {
  const configured = typeof env.GITHUB_REPO === 'string' ? env.GITHUB_REPO.trim() : '';
  return REPO_RE.test(configured) ? configured : DEFAULT_GITHUB_REPO;
}

function timestampOf(release) {
  const value = Date.parse(release.published_at || release.created_at || '');
  return Number.isNaN(value) ? 0 : value;
}

function withoutBody(response) {
  return new Response(null, {
    status: response.status,
    statusText: response.statusText,
    headers: response.headers,
  });
}

function json(payload, status, extraHeaders = {}) {
  const headers = new Headers({
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    ...extraHeaders,
  });
  return new Response(JSON.stringify(payload), { status, headers });
}

function getDefaultCache() {
  return globalThis.caches && globalThis.caches.default ? globalThis.caches.default : null;
}

async function matchCache(keyRequest) {
  const cache = getDefaultCache();
  if (!cache) {
    return null;
  }
  try {
    return await cache.match(keyRequest);
  } catch {
    return null;
  }
}

async function putCache(keyRequest, response, ctx) {
  const cache = getDefaultCache();
  if (!cache) {
    return;
  }
  const task = Promise.resolve()
    .then(() => cache.put(keyRequest, response))
    .catch(() => {});
  if (ctx && typeof ctx.waitUntil === 'function') {
    ctx.waitUntil(task);
    return;
  }
  await task;
}
