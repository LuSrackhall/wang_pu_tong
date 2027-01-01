#!/usr/bin/env bash
# 静态断言更新中转 Worker、部署 workflow、edge Android 构建参数与默认渠道符合 W1 / R-5。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$root" <<'PY'
import json
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
failed = False


def fail(message):
    global failed
    failed = True
    print("FAIL: " + message, file=sys.stderr)


def ok(message):
    print("OK: " + message)


def read_rel(rel):
    path = root / rel
    if not path.is_file():
        fail(f"缺少文件 {rel}")
        return ""
    return path.read_text(encoding="utf-8")


package_raw = read_rel("services/update_relay/package.json")
if package_raw:
    try:
        package = json.loads(package_raw)
        if package.get("scripts", {}).get("test") != "node --test test/*.test.js":
            fail("update_relay package.json test 脚本不是 node --test test/*.test.js")
        else:
            ok("update_relay package.json test 脚本正确")
        if "wrangler" not in package.get("devDependencies", {}):
            fail("update_relay devDependencies 缺少 wrangler")
    except json.JSONDecodeError as exc:
        fail(f"update_relay package.json 不是合法 JSON: {exc}")

wrangler = read_rel("services/update_relay/wrangler.toml")
if wrangler:
    non_comment = "\n".join(
        line for line in wrangler.splitlines() if not line.strip().startswith("#")
    )
    if re.search(r"r2_buckets|d1_databases|durable_objects|\bqueues\b|kv_namespaces", non_comment, re.I):
        fail("wrangler.toml 含 R2/D1/Queues/Durable Objects/KV 付费或额外绑定")
    else:
        ok("wrangler.toml 无 R2/D1/Queues/Durable Objects/KV 绑定")
    if 'main = "src/index.js"' not in non_comment:
        fail('wrangler.toml 缺少 main = "src/index.js"')

src = read_rel("services/update_relay/src/index.js")
if src:
    for needle in [
        "/health",
        "/v1/android/latest",
        "/v1/android/download/",
        "SHA256SUMS",
        "max-age=${MANIFEST_MAX_AGE}",
        "max-age=${DOWNLOAD_MAX_AGE}",
        "MANIFEST_MAX_AGE = 300",
        "DOWNLOAD_MAX_AGE = 3600",
        "caches",
    ]:
        if needle not in src:
            fail(f"worker src 缺少 {needle}")
    if re.search(r"env\.(R2|DB|QUEUE|DURABLE|KV)\b", src):
        fail("worker src 访问了付费绑定")
    if not any(f"{x}" in src for x in ["app-arm64-v8a-release.apk", "app-armeabi-v7a-release.apk"]):
        fail("worker src 缺少 ABI APK 白名单")
    for apk in [
        "app-arm64-v8a-release.apk",
        "app-armeabi-v7a-release.apk",
        "app-x86_64-release.apk",
    ]:
        if apk not in src:
            fail(f"worker src 白名单缺少 {apk}")

worker_test = read_rel("services/update_relay/test/worker.test.js")
if worker_test and "node:test" not in worker_test:
    fail("worker.test.js 未使用 node:test")

deploy = read_rel(".github/workflows/deploy-update-relay.yml")
if deploy:
    if "workflow_dispatch:" not in deploy:
        fail("deploy-update-relay.yml 缺少 workflow_dispatch")
    if '"services/update_relay/**"' not in deploy:
        fail("deploy-update-relay.yml 缺少 services/update_relay/** 路径触发")
    for secret in ["secrets.CLOUDFLARE_API_TOKEN", "secrets.CLOUDFLARE_ACCOUNT_ID"]:
        if secret not in deploy:
            fail(f"deploy-update-relay.yml 缺少 {secret}")
    if "wrangler deploy" not in deploy:
        fail("deploy-update-relay.yml 缺少 wrangler deploy")
    if re.search(r"(?:echo|printf)[^\n#]*\$\{\{\s*secrets\.", deploy):
        fail("deploy-update-relay.yml 存在直接打印 secrets 的行")

ci = read_rel(".github/workflows/ci.yml")
if ci:
    for needle in [
        "tools/release/test_edge_build_number.sh",
        "tools/ci/check-update-relay.sh",
        "services/update_relay",
    ]:
        if needle not in ci:
            fail(f"ci.yml 缺少 {needle}")

edge = read_rel(".github/workflows/edge.yml")
if edge:
    android_match = re.search(r"\n  android:\n(.*?)(?=\n  windows:\n)", "\n" + edge, re.S)
    if not android_match:
        fail("edge.yml 找不到 android job 段落")
    else:
        android = android_match.group(1)
        if "fetch-depth: 0" not in android:
            fail("edge.yml android Checkout 缺少 fetch-depth: 0（F3）")
        if "tools/release/edge-build-number.sh" not in android or "build_number=" not in android:
            fail("edge.yml detect 未计算并输出 build_number")
        build_number_flag = "--build-number=${{ steps.detect.outputs.build_number }}"
        count = android.count(build_number_flag)
        if count != 2:
            fail(f"edge.yml android 应有 2 处 {build_number_flag}，实际 {count} 处")
        for dart_define in [
            "--dart-define=GC_UPDATE_CHANNEL=edge",
            "--dart-define=GC_UPDATE_RELAY_URL=${{ vars.GC_UPDATE_RELAY_URL }}",
            "--dart-define=GC_ANDROID_CERT_SHA256=${{ vars.GC_ANDROID_CERT_SHA256 }}",
        ]:
            dcount = android.count(dart_define)
            if dcount != 2:
                fail(f"edge.yml android 应有 2 处 {dart_define}，实际 {dcount} 处")
        if "version_code:" not in android:
            fail("edge.yml BUILD-INFO.txt 缺少 version_code")

channel = read_rel("apps/pos_app/lib/features/updates/domain/update_channel.dart")
if channel:
    if "static const UpdateChannel fallback = UpdateChannel.edge;" not in channel:
        fail("update_channel.dart fallback 不是 UpdateChannel.edge")
    if "fromCode(configured) ?? fallback" not in channel:
        fail("update_channel.dart 未保留 GC_UPDATE_CHANNEL 优先于 fallback 的逻辑")

if failed:
    raise SystemExit(1)

print("OK: update relay, deploy workflow, edge build args and default channel checks passed")
PY
