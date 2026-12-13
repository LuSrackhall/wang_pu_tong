import { test } from 'node:test';
import assert from 'node:assert/strict';

import worker, { buildIssueBody, buildIssueTitle } from '../src/index.js';

const FEEDBACK_ID = 'WPT-FB-20261213-AB12CD';
const APP_TOKEN = 'test-app-token';

function makeEnv(overrides = {}) {
  return {
    GITHUB_TOKEN: 'test-token',
    GITHUB_REPO: 'owner/repo',
    APP_TOKEN,
    ...overrides,
  };
}

function validPayload(overrides = {}) {
  return {
    feedback_id: FEEDBACK_ID,
    kind: 'issue',
    description: '结账后小票金额显示错误',
    contact: 'wx: user-123',
    diagnostics: {
      generated_at: '2026-12-13T10:00:00Z',
      app_version: '1.0.0',
      platform: 'windows',
      os_version: 'Windows 11',
      store_id_hash: 'abc123def456',
    },
    attachments: [{ name: 'screenshot.png', mime_type: 'image/png' }],
    ...overrides,
  };
}

function postRequest(payload, { raw = false, headers = {} } = {}) {
  return new Request('https://relay.example.com/v1/feedback', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${APP_TOKEN}`,
      ...headers,
    },
    body: raw ? payload : JSON.stringify(payload),
  });
}

// 拦截全局 fetch，记录对 GitHub 的调用并返回受控响应。
function stubGithubFetch(t, responder) {
  const original = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (input, init) => {
    const url = typeof input === 'string' ? input : input.url;
    if (url.startsWith('https://api.github.com')) {
      calls.push({ url, init });
      return responder(url, init);
    }
    return original(input, init);
  };
  t.after(() => {
    globalThis.fetch = original;
  });
  return calls;
}

function githubOk(number = 42) {
  return new Response(
    JSON.stringify({ number, html_url: `https://github.com/owner/repo/issues/${number}` }),
    { status: 201, headers: { 'Content-Type': 'application/json' } },
  );
}

test('GET /health 返回 200 且 ok', async () => {
  const res = await worker.fetch(new Request('https://relay.example.com/health'), makeEnv());
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { status: 'ok' });
});

test('未知路由返回 404', async () => {
  const res = await worker.fetch(new Request('https://relay.example.com/nope'), makeEnv());
  assert.equal(res.status, 404);
});

test('合法请求创建 Issue 并返回编号与 URL', async (t) => {
  const calls = stubGithubFetch(t, () => githubOk(7));
  const res = await worker.fetch(postRequest(validPayload()), makeEnv());
  assert.equal(res.status, 201);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.issue_number, 7);
  assert.equal(body.issue_url, 'https://github.com/owner/repo/issues/7');

  assert.equal(calls.length, 1);
  assert.match(calls[0].url, /\/repos\/owner\/repo\/issues$/);
  const sent = JSON.parse(calls[0].init.body);
  assert.equal(sent.labels.length, 2);
  assert.deepEqual(sent.labels, ['source:user-feedback', 'needs-triage']);
  assert.match(sent.title, new RegExp(`^\\[反馈\\] ${FEEDBACK_ID} `));
});

test('标题为 [反馈] <编号> <摘要> 并截断长摘要', () => {
  const title = buildIssueTitle({
    feedbackId: FEEDBACK_ID,
    description: 'A'.repeat(120),
  });
  assert.ok(title.startsWith(`[反馈] ${FEEDBACK_ID} `));
  assert.ok(title.length <= `[反馈] ${FEEDBACK_ID} `.length + 61);
});

test('正文不含联系方式，含反馈编号与诊断白名单字段', () => {
  const body = buildIssueBody({
    feedbackId: FEEDBACK_ID,
    kind: 'issue',
    description: '结账后小票金额显示错误',
    contact: 'wx: user-123',
    diagnostics: {
      generated_at: '2026-12-13T10:00:00Z',
      app_version: '1.0.0',
      store_id_hash: 'abc123def456',
      secret_field: 'should-not-appear',
    },
    attachments: [],
  });
  assert.ok(body.includes(FEEDBACK_ID));
  assert.ok(!body.includes('wx: user-123'));
  assert.ok(!body.includes('联系方式'));
  assert.ok(body.includes('abc123def456'));
  assert.ok(!body.includes('should-not-appear'));
});

test('非法反馈编号返回 400', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(
    postRequest(validPayload({ feedback_id: 'bad-id' })),
    makeEnv(),
  );
  assert.equal(res.status, 400);
  const body = await res.json();
  assert.equal(body.error, 'invalid_feedback_id');
});

test('非法类型返回 400', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(
    postRequest(validPayload({ kind: 'unknown' })),
    makeEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, 'invalid_kind');
});

test('空描述返回 400', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(
    postRequest(validPayload({ description: '   ' })),
    makeEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, 'missing_description');
});

test('超大正文返回 413', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const big = 'x'.repeat(61 * 1024);
  const res = await worker.fetch(
    postRequest(validPayload({ description: big })),
    makeEnv(),
  );
  assert.equal(res.status, 413);
  assert.equal((await res.json()).error, 'payload_too_large');
});

test('描述过长返回 400', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(
    postRequest(validPayload({ description: 'x'.repeat(5000) })),
    makeEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, 'description_too_long');
});

test('诊断日志较大（32–60KB 区间）仍可提交', async (t) => {
  const calls = stubGithubFetch(t, () => githubOk(9));
  const recentLogs = Array.from({ length: 10 }, () => 'y'.repeat(4000));
  const res = await worker.fetch(
    postRequest(validPayload({ diagnostics: { app_version: '1.0.0', recent_logs: recentLogs } })),
    makeEnv(),
  );
  assert.equal(res.status, 201);
  assert.equal(calls.length, 1);
});

test('缺失 Authorization 返回 401', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(
    postRequest(validPayload(), { headers: { Authorization: '' } }),
    makeEnv(),
  );
  assert.equal(res.status, 401);
  assert.equal((await res.json()).error, 'unauthorized');
});

test('错误令牌返回 401', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(
    postRequest(validPayload(), { headers: { Authorization: 'Bearer wrong-token' } }),
    makeEnv(),
  );
  assert.equal(res.status, 401);
  assert.equal((await res.json()).error, 'unauthorized');
});

test('未配置 APP_TOKEN 时返回 503', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(
    postRequest(validPayload()),
    makeEnv({ APP_TOKEN: '' }),
  );
  assert.equal(res.status, 503);
  assert.equal((await res.json()).error, 'relay_not_configured');
});

test('非法 JSON 返回 400', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(postRequest('{not json', { raw: true }), makeEnv());
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, 'invalid_json');
});

test('未配置 token 时返回 503', async (t) => {
  stubGithubFetch(t, () => githubOk());
  const res = await worker.fetch(postRequest(validPayload()), makeEnv({ GITHUB_TOKEN: '' }));
  assert.equal(res.status, 503);
  assert.equal((await res.json()).error, 'relay_not_configured');
});

test('GitHub 创建失败时返回 502 且不回显响应正文', async (t) => {
  stubGithubFetch(
    t,
    () =>
      new Response(JSON.stringify({ message: 'secret-leak-attempt' }), {
        status: 500,
        headers: { 'Content-Type': 'application/json' },
      }),
  );
  const res = await worker.fetch(postRequest(validPayload()), makeEnv());
  assert.equal(res.status, 502);
  const body = await res.json();
  assert.equal(body.error, 'github_create_failed');
  assert.ok(!JSON.stringify(body).includes('secret-leak-attempt'));
});
