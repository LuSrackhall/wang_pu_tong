// 旺铺通反馈中继 Worker。
//
// 接收 App 提交的反馈，校验后使用服务端 GitHub PAT 创建 Issue。
// 隐私约束：不记录请求正文与联系方式；日志只保留无敏感信息的计数与状态。

const MAX_BODY_BYTES = 60 * 1024;
const MAX_DESCRIPTION_CHARS = 4000;
const MAX_CONTACT_CHARS = 200;
const FEEDBACK_ID_RE = /^WPT-FB-\d{8}-[A-Z0-9]{6}$/;
const DEFAULT_LABELS = ['source:user-feedback', 'needs-triage'];
const ALLOWED_KINDS = new Set(['issue', 'suggestion', 'consultation', 'other']);

const GITHUB_API = 'https://api.github.com';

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

  const created = await createIssue(env, parsed.value);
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

  return {
    value: {
      feedbackId,
      kind,
      description,
      contact,
      diagnostics,
      attachments: normalizeAttachments(payload.attachments),
    },
  };
}

function normalizeDiagnostics(raw) {
  if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
    return raw;
  }
  return null;
}

function normalizeAttachments(raw) {
  if (!Array.isArray(raw)) {
    return [];
  }
  return raw
    .filter((item) => item && typeof item === 'object' && typeof item.name === 'string')
    .slice(0, 3)
    .map((item) => ({ name: item.name.trim(), mime_type: typeof item.mime_type === 'string' ? item.mime_type : null }));
}

function summarize(description) {
  const firstLine = description.split(/\r?\n/, 1)[0].trim();
  return firstLine.length > 60 ? `${firstLine.slice(0, 60)}…` : firstLine;
}

export function buildIssueTitle(value) {
  return `[反馈] ${value.feedbackId} ${summarize(value.description)}`.trim();
}

export function buildIssueBody(value) {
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

  if (value.attachments.length > 0) {
    lines.push('## 图片附件', '');
    value.attachments.forEach((attachment, index) => {
      lines.push(`- 图片 ${index + 1}：${escapeCell(attachment.name)}`);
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

async function createIssue(env, value) {
  const token = env && env.GITHUB_TOKEN;
  const repo = env && env.GITHUB_REPO;
  if (!token || !repo) {
    return { error: 'relay_not_configured', status: 503 };
  }

  const response = await fetch(`${GITHUB_API}/repos/${repo}/issues`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: 'application/vnd.github+json',
      'Content-Type': 'application/json',
      'User-Agent': 'wang_pu_tong-feedback-relay',
    },
    body: JSON.stringify({
      title: buildIssueTitle(value),
      body: buildIssueBody(value),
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
