#!/usr/bin/env bash
# 校验备份恢复整改后的店主可见 UI 文案（过滤注释行）不再出现旧术语，且 filePickerTimeout 默认值保持 30 秒。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$root" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
lib = root / "apps/pos_app/lib"
failed = False


def fail(message):
    global failed
    failed = True
    print("FAIL: " + message, file=sys.stderr)


def ok(message):
    print("OK: " + message)


def non_comment_lines(text):
    in_block = False
    for lineno, line in enumerate(text.splitlines(), start=1):
        stripped = line.strip()
        if in_block:
            if "*/" in stripped:
                in_block = False
            continue
        if stripped.startswith("/*"):
            if "*/" not in stripped:
                in_block = True
            continue
        if stripped.startswith("//"):
            continue
        yield lineno, line


dart_files = sorted(lib.rglob("*.dart"))
patterns = [
    ("全量导出 / 店主机全量备份 / 按时间范围导出", r"全量导出|店主机全量备份|按时间范围导出"),
    ("拓扑模式 / 校验信息", r"拓扑模式|校验信息"),
    ("店主机 / 终端 / 账本 / 全量备份", r"店主机|终端|账本|全量备份"),
]
for label, raw in patterns:
    pattern = re.compile(raw)
    hits = []
    for path in dart_files:
        for lineno, line in non_comment_lines(path.read_text(encoding="utf-8")):
            if pattern.search(line):
                hits.append("%s:%d: %s" % (path.relative_to(root), lineno, line.strip()))
    if hits:
        fail("旧 UI 文案 %s 命中 %d 处：\n  %s" % (label, len(hits), "\n  ".join(hits)))
    else:
        ok("旧 UI 文案 %s 0 命中（已过滤注释）" % label)

service = root / "apps/pos_app/lib/features/backup/data/backup_file_service.dart"
service_text = service.read_text(encoding="utf-8")
if re.search(r"filePickerTimeout\s*=\s*const\s+Duration\(seconds:\s*30\)", service_text):
    ok("filePickerTimeout 默认 30 秒保持不变")
else:
    fail("filePickerTimeout 默认值不再是 const Duration(seconds: 30)")

if failed:
    sys.exit(1)
PY
