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
    ...overrides,
  };
}

const IMAGE_PNG = {
  name: 'screenshot.png',
  mime_type: 'image/png',
  data_base64: Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]).toString('base64'),
};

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
    if (url.startsWith('https://api.github.com') || url.startsWith('https://uploads.github.com')) {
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

// 无图场景的响应器：Release 不存在(404) → 建 Issue。
function issueOnlyResponder(number = 42) {
  return (url) => {
    if (url.includes('/releases/tags/')) {
      return new Response('{}', { status: 404 });
    }
    return githubOk(number);
  };
}

// 有图场景的响应器：复用 Release → 上传资产 → 建 Issue。
function imagesResponder({ number = 42, releaseExists = true, uploadOk = true } = {}) {
  return (url, init) => {
    if (url.includes('/releases/tags/feedback-assets')) {
      return releaseExists
        ? new Response(JSON.stringify({ id: 900 }), { status: 200 })
        : new Response('{}', { status: 404 });
    }
    if (url.endsWith('/releases') && init?.method === 'POST') {
      return new Response(JSON.stringify({ id: 901 }), { status: 201 });
    }
    if (url.startsWith('https://uploads.github.com')) {
      if (!uploadOk) {
        return new Response(JSON.stringify({ message: 'boom' }), { status: 422 });
      }
      const name = new URL(url).searchParams.get('name');
      return new Response(
        JSON.stringify({
          id: 7000 + Math.floor(Math.random() * 1000),
          browser_download_url: `https://github.com/owner/repo/releases/download/feedback-assets/${name}`,
        }),
        { status: 201, headers: { 'Content-Type': 'application/json' } },
      );
    }
    return githubOk(number);
  };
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
  assert.deepEqual(sent.labels, ['source:user-feedback｜用户反馈来源', 'needs-triage｜待分诊']);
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
  });
  assert.ok(body.includes(FEEDBACK_ID));
  assert.ok(!body.includes('wx: user-123'));
  assert.ok(!body.includes('联系方式'));
  assert.ok(body.includes('abc123def456'));
  assert.ok(!body.includes('should-not-appear'));
  assert.ok(!body.includes('## 图片附件'));
});

test('有图正文嵌入图片 Markdown 链接与附件清单', () => {
  const body = buildIssueBody(
    {
      feedbackId: FEEDBACK_ID,
      kind: 'issue',
      description: '截图如下',
      diagnostics: null,
    },
    [
      { name: 'screenshot.png', url: 'https://example.com/a.png' },
      { name: 'photo.jpg', url: 'https://example.com/b.jpg' },
    ],
  );
  assert.ok(body.includes('## 图片附件'));
  assert.ok(body.includes('![图片1](https://example.com/a.png)'));
  assert.ok(body.includes('![图片2](https://example.com/b.jpg)'));
  assert.ok(body.includes('- 图片 1：screenshot.png'));
  assert.ok(body.includes('- 图片 2：photo.jpg'));
});

test('带图片提交：复用 Release、上传资产并在正文嵌入链接', async (t) => {
  const calls = stubGithubFetch(t, imagesResponder({ number: 11 }));
  const res = await worker.fetch(
    postRequest(validPayload({ images: [IMAGE_PNG] })),
    makeEnv(),
  );
  assert.equal(res.status, 201);
  assert.equal((await res.json()).issue_number, 11);

  const urls = calls.map((c) => c.url);
  assert.equal(urls[0], 'https://api.github.com/repos/owner/repo/releases/tags/feedback-assets');
  assert.match(urls[1], /^https:\/\/uploads\.github\.com\/repos\/owner\/repo\/releases\/900\/assets\?name=/);
  assert.match(urls[2], /\/repos\/owner\/repo\/issues$/);

  const upload = calls[1];
  assert.equal(upload.init.method, 'POST');
  assert.equal(upload.init.headers['Content-Type'], 'image/png');
  const sent = JSON.parse(calls[2].init.body);
  assert.match(sent.body, /!\[图片1\]\(https:\/\/github\.com\/owner\/repo\/releases\/download\/feedback-assets\/WPT-FB-20261213-AB12CD-1-screenshot\.png\)/);
  assert.ok(!sent.body.includes('wx: user-123'));
});

test('带图片提交：重试遇到同名资产 422 时复用已有链接', async (t) => {
  const existingName = 'WPT-FB-20261213-AB12CD-1-screenshot.png';
  const existingUrl = `https://github.com/owner/repo/releases/download/feedback-assets/${existingName}`;
  const calls = stubGithubFetch(t, (url, init) => {
    if (url.includes('/releases/tags/feedback-assets')) {
      return new Response(JSON.stringify({ id: 900 }), { status: 200 });
    }
    if (url.startsWith('https://uploads.github.com')) {
      return new Response(JSON.stringify({ message: 'already_exists' }), { status: 422 });
    }
    if (url.includes('/releases/900/assets') && (!init?.method || init.method === 'GET')) {
      return new Response(
        JSON.stringify([{ id: 1, name: existingName, browser_download_url: existingUrl }]),
        { status: 200 },
      );
    }
    return githubOk(13);
  });

  const res = await worker.fetch(
    postRequest(validPayload({ images: [IMAGE_PNG] })),
    makeEnv(),
  );
  assert.equal(res.status, 201);

  const sent = JSON.parse(calls.find((c) => c.url.endsWith('/issues')).init.body);
  assert.match(sent.body, new RegExp(`!\\[图片1\\]\\(${existingUrl.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\)`));
});

test('带图片提交：上传 422 且查不到同名资产时仍判失败并回滚', async (t) => {
  let uploads = 0;
  const calls = stubGithubFetch(t, (url, init) => {
    if (url.includes('/releases/tags/feedback-assets')) {
      return new Response(JSON.stringify({ id: 900 }), { status: 200 });
    }
    if (url.startsWith('https://uploads.github.com')) {
      uploads += 1;
      if (uploads === 1) {
        return new Response(
          JSON.stringify({
            id: 5555,
            browser_download_url: 'https://github.com/owner/repo/releases/download/feedback-assets/first.png',
          }),
          { status: 201, headers: { 'Content-Type': 'application/json' } },
        );
      }
      return new Response(JSON.stringify({ message: 'boom' }), { status: 422 });
    }
    if (url.includes('/releases/900/assets') && (!init?.method || init.method === 'GET')) {
      return new Response(JSON.stringify([]), { status: 200 });
    }
    return githubOk(14);
  });

  const res = await worker.fetch(
    postRequest(validPayload({ images: [IMAGE_PNG, IMAGE_PNG] })),
    makeEnv(),
  );
  assert.equal(res.status, 502);
  assert.equal((await res.json()).error, 'image_upload_failed');

  const rollback = calls.find(
    (c) => c.url === 'https://api.github.com/repos/owner/repo/releases/900/assets/5555',
  );
  assert.ok(rollback, 'expected rollback DELETE for the already-uploaded asset');
  assert.equal(rollback.init.method, 'DELETE');
  assert.ok(!calls.some((c) => c.url.endsWith('/issues')), 'must not create an issue');
});

test('带图片提交：Release 不存在时创建 feedback-assets Release', async (t) => {
  const calls = stubGithubFetch(t, imagesResponder({ number: 12, releaseExists: false }));
  const res = await worker.fetch(
    postRequest(validPayload({ images: [IMAGE_PNG] })),
    makeEnv(),
  );
  assert.equal(res.status, 201);

  const createRelease = calls.find(
    (c) => c.url === 'https://api.github.com/repos/owner/repo/releases' && c.init?.method === 'POST',
  );
  assert.ok(createRelease, 'expected release creation call');
  const body = JSON.parse(createRelease.init.body);
  assert.equal(body.tag_name, 'feedback-assets');
  assert.equal(body.prerelease, true);
});

test('图片上传失败返回 image_upload_failed 且不创建 Issue', async (t) => {
  const calls = stubGithubFetch(t, imagesResponder({ uploadOk: false }));
  const res = await worker.fetch(
    postRequest(validPayload({ images: [IMAGE_PNG] })),
    makeEnv(),
  );
  assert.equal(res.status, 502);
  assert.equal((await res.json()).error, 'image_upload_failed');
  assert.ok(!calls.some((c) => c.url.endsWith('/issues')), 'must not create an issue');
});

test('图片数量超过 3 张返回 400', async (t) => {
  stubGithubFetch(t, imagesResponder());
  const res = await worker.fetch(
    postRequest(validPayload({ images: [IMAGE_PNG, IMAGE_PNG, IMAGE_PNG, IMAGE_PNG] })),
    makeEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, 'too_many_images');
});

test('图片 base64 非法返回 400', async (t) => {
  stubGithubFetch(t, imagesResponder());
  const res = await worker.fetch(
    postRequest(validPayload({ images: [{ name: 'x.png', data_base64: '!!!not-base64!!!' }] })),
    makeEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, 'invalid_images');
});

test('单张图片超过 4MB 返回 400', async (t) => {
  stubGithubFetch(t, imagesResponder());
  const big = Buffer.alloc(4 * 1024 * 1024 + 1).toString('base64');
  const res = await worker.fetch(
    postRequest(validPayload({ images: [{ name: 'big.png', data_base64: big }] })),
    makeEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, 'image_too_large');
});

test('图片名中的路径分隔符被清理为安全资产名', async (t) => {
  const calls = stubGithubFetch(t, imagesResponder());
  const res = await worker.fetch(
    postRequest(validPayload({ images: [{ name: '../../etc/passwd.png', data_base64: IMAGE_PNG.data_base64 }] })),
    makeEnv(),
  );
  assert.equal(res.status, 201);
  const upload = calls.find((c) => c.url.startsWith('https://uploads.github.com'));
  const name = new URL(upload.url).searchParams.get('name');
  assert.ok(name.endsWith('-passwd.png'));
  assert.ok(!name.includes('..'));
  assert.ok(!name.includes('/'));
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
  const big = 'x'.repeat(17 * 1024 * 1024);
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
