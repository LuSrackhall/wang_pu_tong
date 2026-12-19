// 旺铺通反馈中继 Worker。
//
// 接收 App 提交的反馈，校验后使用服务端 GitHub PAT 创建 Issue。
// 隐私约束：不记录请求正文与联系方式；日志只保留无敏感信息的计数与状态。

// 正文上限含 base64 图片（4/3 膨胀），因此远大于纯文本时代。
const MAX_BODY_BYTES = 16 * 1024 * 1024;
const MAX_DESCRIPTION_CHARS = 4000;
const MAX_CONTACT_CHARS = 200;
const MAX_IMAGES = 3;
const MAX_IMAGE_BYTES = 4 * 1024 * 1024;
const MAX_TOTAL_IMAGE_BYTES = 8 * 1024 * 1024;
const FEEDBACK_ID_RE = /^WPT-FB-\d{8}-[A-Z0-9]{6}$/;
const DEFAULT_LABELS = ['source:user-feedback｜用户反馈来源', 'needs-triage｜待分诊'];
const ALLOWED_KINDS = new Set(['issue', 'suggestion', 'consultation', 'other']);

const GITHUB_API = 'https://api.github.com';
const GITHUB_UPLOADS = 'https://uploads.github.com';
const FEEDBACK_ASSETS_TAG = 'feedback-assets';
const USER_AGENT = 'wang_pu_tong-feedback-relay';

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (request.method === 'GET' && url.pathname === '/health') {
      return json({ status: 'ok' }, 200);
    }

    if (request.method === 'POST' && url.pathname === '/v1/feedback') {
      return handleFeedback(request, env);
    }

    return json({ error: 'not_found' }, 404);
  },
};

async function handleFeedback(request, env) {
  const auth = authorize(request, env);
  if (auth.error) {
    return json({ error: auth.error }, auth.status);
  }

  const raw = await readLimitedBody(request);
  if (raw.error) {
    return json({ error: raw.error }, raw.status);
  }

  let payload;
  try {
    payload = JSON.parse(raw.text);
  } catch {
    return json({ error: 'invalid_json' }, 400);
  }

  const parsed = validatePayload(payload);
  if (parsed.error) {
    return json({ error: parsed.error, field: parsed.field }, 400);
  }

  let images = [];
  if (parsed.value.images.length > 0) {
    const uploaded = await uploadImages(env, parsed.value);
    if (uploaded.error) {
      return json({ error: uploaded.error }, uploaded.status);
    }
    images = uploaded.images;
  }

  const created = await createIssue(env, parsed.value, images);
  if (created.error) {
    return json({ error: created.error }, created.status);
  }

  return json(
    { ok: true, issue_number: created.issue_number, issue_url: created.issue_url },
    201,
  );
}

// 校验 App 调用令牌。未配置 APP_TOKEN 时不启用不安全模式，直接 503。
function authorize(request, env) {
  const expected = env && typeof env.APP_TOKEN === 'string' ? env.APP_TOKEN.trim() : '';
  if (!expected) {
    return { error: 'relay_not_configured', status: 503 };
  }

  const header = request.headers.get('authorization') || '';
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  if (!match || !constantTimeEqual(match[1].trim(), expected)) {
    return { error: 'unauthorized', status: 401 };
  }

  return {};
}

function constantTimeEqual(a, b) {
  if (a.length !== b.length) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

async function readLimitedBody(request) {
  const contentLength = Number(request.headers.get('content-length') || '0');
  if (contentLength > MAX_BODY_BYTES) {
    return { error: 'payload_too_large', status: 413 };
  }
  const text = await request.text();
  if (new TextEncoder().encode(text).length > MAX_BODY_BYTES) {
    return { error: 'payload_too_large', status: 413 };
  }
  return { text };
}

function validatePayload(payload) {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    return { error: 'invalid_body' };
  }

  const feedbackId = typeof payload.feedback_id === 'string' ? payload.feedback_id.trim() : '';
  if (!FEEDBACK_ID_RE.test(feedbackId)) {
    return { error: 'invalid_feedback_id', field: 'feedback_id' };
  }

  const kind = typeof payload.kind === 'string' ? payload.kind.trim() : '';
  if (!ALLOWED_KINDS.has(kind)) {
    return { error: 'invalid_kind', field: 'kind' };
  }

  const description = typeof payload.description === 'string' ? payload.description.trim() : '';
  if (description.length === 0) {
    return { error: 'missing_description', field: 'description' };
  }
  if (description.length > MAX_DESCRIPTION_CHARS) {
    return { error: 'description_too_long', field: 'description' };
  }

  const contact = typeof payload.contact === 'string' ? payload.contact.trim() : '';
  if (contact.length > MAX_CONTACT_CHARS) {
    return { error: 'contact_too_long', field: 'contact' };
  }

  const diagnostics = normalizeDiagnostics(payload.diagnostics);

  const images = normalizeImages(payload.images);
  if (images.error) {
    return { error: images.error, field: 'images' };
  }

  return {
    value: {
      feedbackId,
      kind,
      description,
      contact,
      diagnostics,
      images: images.images,
    },
  };
}

function normalizeDiagnostics(raw) {
  if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
    return raw;
  }
  return null;
}

// 校验并解码图片：最多 3 张、单张与总量限额、必须是合法 base64。
function normalizeImages(raw) {
  if (raw === undefined || raw === null) {
    return { images: [] };
  }
  if (!Array.isArray(raw)) {
    return { error: 'invalid_images' };
  }
  if (raw.length > MAX_IMAGES) {
    return { error: 'too_many_images' };
  }
  const images = [];
  let totalBytes = 0;
  for (const item of raw) {
    if (!item || typeof item !== 'object' || Array.isArray(item)) {
      return { error: 'invalid_images' };
    }
    const name = typeof item.name === 'string' ? item.name.trim() : '';
    const data = typeof item.data_base64 === 'string' ? item.data_base64.trim() : '';
    if (!name || !data) {
      return { error: 'invalid_images' };
    }
    const bytes = decodeBase64(data);
    if (!bytes) {
      return { error: 'invalid_images' };
    }
    if (bytes.length > MAX_IMAGE_BYTES) {
      return { error: 'image_too_large' };
    }
    totalBytes += bytes.length;
    if (totalBytes > MAX_TOTAL_IMAGE_BYTES) {
      return { error: 'images_too_large' };
    }
    images.push({
      name: safeAssetName(name),
      mimeType: typeof item.mime_type === 'string' && item.mime_type.trim()
        ? item.mime_type.trim()
        : 'application/octet-stream',
      bytes,
    });
  }
  return { images };
}

function decodeBase64(value) {
  try {
    const binary = atob(value);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i += 1) {
      bytes[i] = binary.charCodeAt(i);
    }
    return bytes;
  } catch {
    return null;
  }
}

// 资产名只保留安全字符，避免路径/特殊字符破坏 uploads 端点。
function safeAssetName(rawName) {
  const base = rawName.split(/[/\\]/).pop() || 'image';
  const cleaned = base.replace(/[^A-Za-z0-9._-]/g, '_').slice(0, 80);
  return cleaned && cleaned !== '.' && cleaned !== '..' ? cleaned : 'image';
}

async function uploadImages(env, value) {
  const release = await ensureFeedbackAssetsRelease(env);
  if (release.error) {
    return { error: release.error, status: release.status };
  }

  const uploaded = [];
  const createdIds = [];
  for (const [index, image] of value.images.entries()) {
    const assetName = `${value.feedbackId}-${index + 1}-${image.name}`;
    const response = await fetch(
      `${GITHUB_UPLOADS}/repos/${env.GITHUB_REPO}/releases/${release.id}/assets?name=${encodeURIComponent(assetName)}`,
      {
        method: 'POST',
        headers: githubHeaders(env.GITHUB_TOKEN, {
          'Content-Type': image.mimeType,
          'Content-Length': String(image.bytes.length),
        }),
        body: image.bytes,
      },
    );
    if (!response.ok) {
      // 重试时同名资产可能已存在（GitHub 返回 422）：复用其链接而非判失败。
      if (response.status === 422) {
        const reused = await findExistingAssetUrl(env, release.id, assetName);
        if (reused) {
          uploaded.push({ name: image.name, url: reused });
          continue;
        }
      }
      // 不记录响应正文；返回明确错误让 App 引导用户改用发送/导出。
      await rollbackAssets(env, release.id, createdIds);
      return { error: 'image_upload_failed', status: 502 };
    }
    const data = await response.json();
    if (!data || typeof data.browser_download_url !== 'string') {
      await rollbackAssets(env, release.id, createdIds);
      return { error: 'image_upload_failed', status: 502 };
    }
    if (Number.isInteger(data.id)) {
      createdIds.push(data.id);
    }
    uploaded.push({ name: image.name, url: data.browser_download_url });
  }
  return { images: uploaded };
}

// 失败批次尽力回滚，避免留下没有对应 Issue 的孤儿公开资产；回滚失败不影响错误返回。
async function rollbackAssets(env, releaseId, assetIds) {
  for (const assetId of assetIds) {
    try {
      await fetch(
        `${GITHUB_API}/repos/${env.GITHUB_REPO}/releases/${releaseId}/assets/${assetId}`,
        { method: 'DELETE', headers: githubHeaders(env.GITHUB_TOKEN) },
      );
    } catch {
      // 忽略回滚失败：主错误已记录，孤立资产不影响正确性。
    }
  }
}

// 按名字查找已有资产链接。仅在上传返回 422 时调用；翻页以覆盖累积资产。
async function findExistingAssetUrl(env, releaseId, assetName) {
  try {
    let page = 1;
    for (let guard = 0; guard < 50; guard += 1) {
      const response = await fetch(
        `${GITHUB_API}/repos/${env.GITHUB_REPO}/releases/${releaseId}/assets?per_page=100&page=${page}`,
        { headers: githubHeaders(env.GITHUB_TOKEN) },
      );
      if (!response.ok) {
        return null;
      }
      const data = await response.json();
      if (!Array.isArray(data)) {
        return null;
      }
      const match = data.find(
        (asset) => asset && asset.name === assetName && typeof asset.browser_download_url === 'string',
      );
      if (match) {
        return match.browser_download_url;
      }
      if (data.length < 100) {
        return null;
      }
      page += 1;
    }
    return null;
  } catch {
    return null;
  }
}

// 创建或复用 feedback-assets Release（公开资产存储）。
async function ensureFeedbackAssetsRelease(env) {
  const existing = await fetch(
    `${GITHUB_API}/repos/${env.GITHUB_REPO}/releases/tags/${FEEDBACK_ASSETS_TAG}`,
    { headers: githubHeaders(env.GITHUB_TOKEN) },
  );
  if (existing.ok) {
    const data = await existing.json();
    if (data && Number.isInteger(data.id)) {
      return { id: data.id };
    }
    return { error: 'image_upload_failed', status: 502 };
  }
  if (existing.status !== 404) {
    return { error: 'image_upload_failed', status: 502 };
  }

  const created = await fetch(`${GITHUB_API}/repos/${env.GITHUB_REPO}/releases`, {
    method: 'POST',
    headers: githubHeaders(env.GITHUB_TOKEN, { 'Content-Type': 'application/json' }),
    body: JSON.stringify({
      tag_name: FEEDBACK_ASSETS_TAG,
      name: '反馈图片附件',
      body: '旺铺通用户反馈图片的公开存储区，由反馈中继自动维护。',
      prerelease: true,
    }),
  });
  if (!created.ok) {
    return { error: 'image_upload_failed', status: 502 };
  }
  const data = await created.json();
  if (!data || !Number.isInteger(data.id)) {
    return { error: 'image_upload_failed', status: 502 };
  }
  return { id: data.id };
}

function githubHeaders(token, extra = {}) {
  return {
    Authorization: `Bearer ${token}`,
    Accept: 'application/vnd.github+json',
    'User-Agent': USER_AGENT,
    ...extra,
  };
}

function summarize(description) {
  const firstLine = description.split(/\r?\n/, 1)[0].trim();
  return firstLine.length > 60 ? `${firstLine.slice(0, 60)}…` : firstLine;
}

export function buildIssueTitle(value) {
  return `[反馈] ${value.feedbackId} ${summarize(value.description)}`.trim();
}

export function buildIssueBody(value, images = []) {
  // 公开版 Markdown：不含联系方式；诊断信息只写白名单字段。
  const lines = [
    '## 反馈内容',
    '',
    `- 反馈编号：${value.feedbackId}`,
    `- 类型：${kindLabel(value.kind)}`,
    '',
    '### 描述',
    '',
    value.description,
    '',
  ];

  if (images.length > 0) {
    lines.push('## 图片附件', '');
    images.forEach((image, index) => {
      lines.push(`![图片${index + 1}](${image.url})`);
    });
    lines.push('');
    lines.push('### 附件清单', '');
    images.forEach((image, index) => {
      lines.push(`- 图片 ${index + 1}：${escapeCell(image.name)}`);
    });
    lines.push('');
  }

  if (value.diagnostics) {
    lines.push('## 诊断信息', '');
    const rows = diagnosticsRows(value.diagnostics);
    if (rows.length === 0) {
      lines.push('（无诊断字段）', '');
    } else {
      lines.push('| 字段 | 值 |', '| --- | --- |');
      for (const [key, val] of rows) {
        lines.push(`| ${escapeCell(key)} | ${escapeCell(val)} |`);
      }
      lines.push('');
    }
  }

  lines.push('---', '本 Issue 由旺铺通反馈中继自动创建，正文已脱敏处理。');
  return lines.join('\n');
}

function kindLabel(kind) {
  switch (kind) {
    case 'issue':
      return '问题';
    case 'suggestion':
      return '建议';
    case 'consultation':
      return '使用咨询';
    default:
      return '其他';
  }
}

function diagnosticsRows(diagnostics) {
  const ordered = [
    ['生成时间', 'generated_at'],
    ['应用版本', 'app_version'],
    ['构建提交', 'build_commit'],
    ['平台', 'platform'],
    ['系统版本', 'os_version'],
    ['设备型号', 'device_model'],
    ['店铺 ID（哈希）', 'store_id_hash'],
    ['设备 ID（哈希）', 'device_id_hash'],
    ['店铺拓扑', 'topology'],
    ['设备角色', 'role'],
    ['已配对设备数', 'paired_device_count'],
    ['账本事件总数', 'event_count'],
  ];
  const rows = [];
  for (const [label, key] of ordered) {
    const value = diagnostics[key];
    if (value === null || value === undefined || value === '') {
      continue;
    }
    rows.push([label, String(value)]);
  }
  return rows;
}

function escapeCell(value) {
  return String(value).replaceAll('|', '\\|').replaceAll('\n', ' ');
}

async function createIssue(env, value, images = []) {
  const token = env && env.GITHUB_TOKEN;
  const repo = env && env.GITHUB_REPO;
  if (!token || !repo) {
    return { error: 'relay_not_configured', status: 503 };
  }

  const response = await fetch(`${GITHUB_API}/repos/${repo}/issues`, {
    method: 'POST',
    headers: githubHeaders(token, { 'Content-Type': 'application/json' }),
    body: JSON.stringify({
      title: buildIssueTitle(value),
      body: buildIssueBody(value, images),
      labels: DEFAULT_LABELS,
    }),
  });

  if (!response.ok) {
    // 不记录响应正文中的任何内容，避免回显敏感信息。
    return { error: 'github_create_failed', status: 502 };
  }

  const data = await response.json();
  return {
    issue_number: data.number,
    issue_url: data.html_url,
  };
}

function json(body, status) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8' },
  });
}
