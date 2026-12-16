#!/usr/bin/env bash
# E2E fail-fast 输出看门狗。
#
# 用法: e2e-watchdog.sh <log-file> <timeout-seconds> <silence-seconds> -- <command...>
#
# 把 <command...> 的输出写到 <log-file> 并盯着它：
#   - 总时长超过 <timeout-seconds>：杀掉子进程，退出 124（非零）
#   - 日志连续 <silence-seconds> 没有新输出：杀掉子进程，退出 124（非零）
#   - 日志出现失败标记（[E]、Some tests failed 等）：立即杀掉子进程，退出 124
# 正常结束时原样返回子进程退出码。
set -uo pipefail

if [ "$#" -lt 4 ]; then
  echo "usage: e2e-watchdog.sh <log-file> <timeout-seconds> <silence-seconds> -- <command...>" >&2
  exit 2
fi

log_file="$1"
timeout_seconds="$2"
silence_seconds="$3"
shift 3
if [ "${1:-}" = "--" ]; then
  shift
fi
if [ "$#" -eq 0 ]; then
  echo "e2e-watchdog.sh: missing command" >&2
  exit 2
fi

mkdir -p "$(dirname "$log_file")"
: > "$log_file"

started_at="$(date +%s)"
last_change="$started_at"
last_size=0
use_setsid=0
if command -v setsid >/dev/null 2>&1; then
  use_setsid=1
  setsid "$@" >"$log_file" 2>&1 &
else
  "$@" >"$log_file" 2>&1 &
fi
child=$!

kill_tree() {
  if [ "$use_setsid" = "1" ]; then
    kill -TERM -- "-$child" 2>/dev/null || true
    sleep 1
    kill -KILL -- "-$child" 2>/dev/null || true
  elif command -v taskkill >/dev/null 2>&1; then
    taskkill //F //T //PID "$child" >/dev/null 2>&1 || true
  else
    pkill -TERM -P "$child" 2>/dev/null || true
    kill -TERM "$child" 2>/dev/null || true
    sleep 1
    pkill -KILL -P "$child" 2>/dev/null || true
    kill -KILL "$child" 2>/dev/null || true
  fi
}

while kill -0 "$child" 2>/dev/null; do
  sleep 2
  now="$(date +%s)"
  size="$(wc -c < "$log_file" | tr -d '[:space:]')"
  if [ "$size" -gt "$last_size" ]; then
    last_size="$size"
    last_change="$now"
    if grep -qE '\[E\]|Some tests failed|EXCEPTION CAUGHT|Flutter 框架错误|未捕获错误|未捕获的平台错误' "$log_file"; then
      echo "::error title=E2E watchdog::日志出现失败标记，立即终止（${log_file}）" >&2
      kill_tree
      exit 124
    fi
  fi
  if [ $((now - last_change)) -ge "$silence_seconds" ]; then
    echo "::error title=E2E watchdog::日志无输出 ${silence_seconds}s，watchdog 终止（${log_file}）" >&2
    kill_tree
    exit 124
  fi
  if [ $((now - started_at)) -ge "$timeout_seconds" ]; then
    echo "::error title=E2E watchdog::超过 ${timeout_seconds}s，watchdog 终止（${log_file}）" >&2
    kill_tree
    exit 124
  fi
done

status=0
wait "$child" || status=$?
exit "$status"
