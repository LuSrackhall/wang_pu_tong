#!/usr/bin/env bash
# 静态断言 Android 应用内自动更新的平台边界、硬约束与可选进阶门禁（W6 / R-6）。
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$root" <<'PY'
import pathlib
import re
import subprocess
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


# ① pubspec 不得新增第三方安装/下载插件（BR-024 / AC-027）
pubspec = read_rel("apps/pos_app/pubspec.yaml")
if pubspec:
    banned_plugins = [
        "flutter_downloader",
        "open_file",
        "package_info_plus",
        "install_plugin",
        "ota_update",
        "android_package_installer",
        "permission_handler",
    ]
    hits = [
        name
        for name in banned_plugins
        if re.search(r"\b" + re.escape(name) + r"\b", pubspec)
    ]
    if hits:
        fail("pubspec.yaml 出现禁止的第三方插件：" + ", ".join(hits))
    else:
        ok("pubspec.yaml 未引入第三方安装/下载插件")

# ② AndroidManifest 与 FileProvider（BR-018 / AC-016）
manifest = read_rel("apps/pos_app/android/app/src/main/AndroidManifest.xml")
if manifest:
    for needle in [
        "android.permission.REQUEST_INSTALL_PACKAGES",
        "androidx.core.content.FileProvider",
        'android:authorities="dev.wangputong.pos_app.fileprovider"',
        "android.support.FILE_PROVIDER_PATHS",
        "@xml/file_paths",
    ]:
        if needle not in manifest:
            fail(f"AndroidManifest.xml 缺少 {needle}")
    file_paths = read_rel("apps/pos_app/android/app/src/main/res/xml/file_paths.xml")
    if file_paths:
        for needle in ["files-path", "cache-path"]:
            if needle not in file_paths:
                fail(f"file_paths.xml 缺少 {needle}")
    if not failed:
        ok("AndroidManifest 与 FileProvider 配置齐全")

# ③ MethodChannel 薄 Kotlin 桥（BR-024 / AC-027）
bridge_methods = [
    "getDeviceAbis",
    "getNetworkStatus",
    "getInstallPermissionStatus",
    "openInstallPermissionSettings",
    "getApkVersionCode",
    "getApkSignerSha256",
    "getCurrentVersionCode",
    "installApk",
]
main_activity = read_rel(
    "apps/pos_app/android/app/src/main/kotlin/dev/wangputong/pos_app/MainActivity.kt"
)
update_bridge_kt = read_rel(
    "apps/pos_app/android/app/src/main/kotlin/dev/wangputong/pos_app/UpdateBridge.kt"
)
update_installer_kt = read_rel(
    "apps/pos_app/android/app/src/main/kotlin/dev/wangputong/pos_app/UpdateInstaller.kt"
)
dart_bridge = read_rel(
    "apps/pos_app/lib/features/updates/platform/android_update_bridge.dart"
)
if main_activity:
    if "wangputong/android_update" not in main_activity:
        fail("MainActivity.kt 未注册 wangputong/android_update 频道")
    if "wangputong/backup_saf" not in main_activity:
        fail("MainActivity.kt 未保留 wangputong/backup_saf 先例频道")
    if "UpdateBridge(" not in main_activity:
        fail("MainActivity.kt 未挂载 UpdateBridge")
for method in bridge_methods:
    if update_bridge_kt and f'"{method}"' not in update_bridge_kt:
        fail(f"UpdateBridge.kt 缺少通道方法 {method}")
    if dart_bridge and f"'{method}'" not in dart_bridge:
        fail(f"android_update_bridge.dart 缺少通道方法 {method}")
if (
    dart_bridge
    and "static const String channelName = 'wangputong/android_update';" not in dart_bridge
):
    fail("android_update_bridge.dart 频道名不是 wangputong/android_update")
if update_installer_kt:
    for needle in [
        "PackageInstaller.SessionParams",
        "MODE_FULL_INSTALL",
        "createSession",
        "openWrite",
        "STATUS_PENDING_USER_ACTION",
        "STATUS_SUCCESS",
        "onInstallResult",
    ]:
        if needle not in update_installer_kt:
            fail(f"UpdateInstaller.kt 缺少 {needle}")
for label, text in [
    ("UpdateBridge.kt", update_bridge_kt),
    ("UpdateInstaller.kt", update_installer_kt),
]:
    for forbidden in [
        "HttpURLConnection",
        "URLConnection",
        "OkHttp",
        "HttpClient",
        "java.net.URL",
        "DevicePolicyManager",
        "BIND_DEVICE_ADMIN",
        "DeviceAdminReceiver",
        "device_owner",
        "WifiP2pManager",
        "NfcAdapter",
        "ServerSocket",
    ]:
        for lineno, line in non_comment_lines(text):
            if forbidden in line:
                fail(f"{label}:{lineno} 命中禁止实现 {forbidden}")
ok("Kotlin 桥 8 方法、PackageInstaller Session 与薄 Kotlin 约束通过")

# ④ Android 强制 SHA-256 路径无 checksumVerified:false 放行；Windows 原路径保持
# F1 裁决（plan-review / W7）：BR-004 / OOS-002 要求 Windows downloadInstaller 保持
# 原样，因此不做全仓 `checksumVerified: false` 0 命中断言，只限定到 Android 专用
# downloadAndroidInstaller 方法块内；Windows 原软校验分支保留且恰好 2 处。
service_text = read_rel(
    "apps/pos_app/lib/features/updates/application/update_service.dart"
)
if service_text:
    start = service_text.find(
        "Future<AndroidDownloadResult> downloadAndroidInstaller("
    )
    if start < 0:
        fail("update_service.dart 缺少 downloadAndroidInstaller")
    else:
        end = service_text.find("  void _cleanupAndroidFile(", start)
        block = service_text[start : end if end > start else len(service_text)]
        if "checksumVerified: false" in block:
            fail("downloadAndroidInstaller 出现 checksumVerified: false 软校验放行")
        if "checksumVerified: true" not in block:
            fail("downloadAndroidInstaller 缺少 checksumVerified: true 强制校验")
    for needle in [
        "Future<UpdateInstallResult> downloadInstaller(",
        "findInstallerAsset",
        "if (!Platform.isWindows)",
        "仅 Windows 支持自动安装更新",
    ]:
        if needle not in service_text:
            fail(f"update_service.dart Windows 原路径缺少 {needle}")
    if service_text.count("checksumVerified: false") != 2:
        fail("Windows downloadInstaller 原软校验分支应保持 2 处 checksumVerified: false")
    ok("Android 强制校验路径无软校验放行，Windows 原路径保留")

# ⑤ 平台边界文案、Device Owner 与可选进阶不实现（BR-017/BR-027/AC-015/AC-030）
updates_lib = root / "apps/pos_app/lib/features/updates"
if updates_lib.is_dir():
    for dart_file in sorted(updates_lib.rglob("*.dart")):
        rel = dart_file.relative_to(root)
        for lineno, line in non_comment_lines(
            dart_file.read_text(encoding="utf-8")
        ):
            for match in re.finditer("完全静默安装", line):
                prefix = line[max(0, match.start() - 2) : match.start()]
                if prefix != "无法":
                    fail(f"{rel}:{lineno} 出现未否定的「完全静默安装」承诺")
            for token in ["无需确认", "无需用户确认"]:
                if token in line:
                    fail(f"{rel}:{lineno} 出现「{token}」误导承诺")
            for token in [
                "DevicePolicyManager",
                "BIND_DEVICE_ADMIN",
                "device_owner",
                "DeviceAdminReceiver",
                "WifiP2pManager",
                "NfcAdapter",
                "ServerSocket",
            ]:
                if token in line:
                    fail(f"{rel}:{lineno} 命中禁止实现或可选进阶 {token}")
            if (
                "Device Owner" in line
                and "不提供" not in line
                and "不做" not in line
            ):
                fail(f"{rel}:{lineno} Device Owner 仅允许否定的平台边界说明")
    ok("更新模块文案与可选进阶静态门禁通过")

# ⑥ 不新增 role、不改固定 verdict / recommended_next_action 词表
vocab_files = [
    "docs/e2e/llm-issue-triage-rubric.md",
    "docs/feedback/triage-rubric.md",
]
fixed_verdicts = [
    "reproduced",
    "not_reproduced",
    "needs_info",
    "not_a_bug",
    "duplicate",
    "security_sensitive",
]
fixed_actions = [
    "fix",
    "test_hardening",
    "close",
    "ask_reporter",
    "defer",
    "security_process",
]
for rel in vocab_files:
    text = read_rel(rel)
    if not text:
        continue
    for token in fixed_verdicts + fixed_actions:
        if f"`{token}`" not in text:
            fail(f"{rel} 缺少固定词表 {token}")
if (root / ".gc" / "roles").exists():
    fail(".gc/roles 不应新增 role 定义")
ok("固定 verdict / recommended_next_action 词表保留且未新增 role")

# ⑦ OQ-026 入口文案、非模态 banner 与边界文案
settings_page = read_rel("apps/pos_app/lib/features/settings/settings_page.dart")
if settings_page:
    for needle in [
        "'settings-update'",
        "const Text('应用更新')",
        "const Text('Android 应用内自动更新')",
    ]:
        if needle not in settings_page:
            fail(f"settings_page.dart 缺少 {needle}")
app_shell = read_rel("apps/pos_app/lib/app/shell/app_shell.dart")
if app_shell:
    for needle in [
        "'update-notice-banner'",
        "'update-notice-view'",
        "'update-notice-later'",
        "'update-notice-dismiss'",
        "发现新版本 $tag",
    ]:
        if needle not in app_shell:
            fail(f"app_shell.dart 缺少 {needle}")
update_page = read_rel("apps/pos_app/lib/features/updates/update_page.dart")
if update_page:
    for needle in [
        "Android 系统会弹一次安装确认，普通应用无法完全静默安装",
        "update-permission-guide",
        "update-signature-conflict-hint",
    ]:
        if needle not in update_page:
            fail(f"update_page.dart 缺少 {needle}")
ok("OQ-026 入口文案与非模态提醒、边界文案断言通过")

# ⑧ 仅 Android 范围、非 Android 工作流零接入与 CI 接入本脚本
for workflow in [
    ".github/workflows/build-harmony.yml",
    ".github/workflows/build-apple.yml",
]:
    text = read_rel(workflow)
    if text and (
        "android_update" in text or "GC_ANDROID_CERT_SHA256" in text
    ):
        fail(f"{workflow} 不应出现 Android 自动更新配置")
ci = read_rel(".github/workflows/ci.yml")
if ci and "tools/ci/check-android-update-constraints.sh" not in ci:
    fail("ci.yml 未接入 tools/ci/check-android-update-constraints.sh")
script_path = root / "tools/ci/check-android-update-constraints.sh"
if script_path.is_file() and not (script_path.stat().st_mode & 0o111):
    fail("check-android-update-constraints.sh 缺少可执行位")
if not failed:
    ok("仅 Android 范围与 CI 接入断言通过")

# ⑨ W7 / plan-review F1/F3/F4 口径核对与中文 commit message 断言
if service_text:

    def method_block(text, signature):
        start = text.find(signature)
        if start < 0:
            return ""
        end = text.find("\n  }\n", start)
        return text[start : end + 5] if end > start else text[start:]

    windows_methods = {
        "findInstallerAsset": (
            "static ReleaseAsset? findInstallerAsset(",
            [".exe", "setup"],
        ),
        "downloadInstaller": (
            "Future<UpdateInstallResult> downloadInstaller(",
            [
                "checksumVerified: false",
                "installer.delete()",
                "findInstallerAsset(release)",
            ],
        ),
        "launchInstaller": (
            "Future<void> launchInstaller(",
            [
                "if (!Platform.isWindows)",
                "仅 Windows 支持自动安装更新",
                "Process.start",
            ],
        ),
    }
    windows_ok = True
    for name, (signature, needles) in windows_methods.items():
        block = method_block(service_text, signature)
        if not block:
            windows_ok = False
            fail(f"update_service.dart 无法定位 Windows 原方法 {name}")
            continue
        for needle in needles:
            if needle not in block:
                windows_ok = False
                fail(f"update_service.dart {name} 原 Windows 逻辑缺少 {needle}")
    if windows_ok:
        ok(
            "Windows downloadInstaller / findInstallerAsset / launchInstaller "
            "原逻辑结构核对通过（F1）"
        )

edge_text = read_rel(".github/workflows/edge.yml")
if edge_text:
    android_match = re.search(
        r"\n  android:\n(.*?)(?=\n  windows:\n)", "\n" + edge_text, re.S
    )
    if not android_match:
        fail("edge.yml 找不到 android job 段落")
    else:
        android_job = android_match.group(1)
        edge_ok = True
        if "fetch-depth: 0" not in android_job:
            edge_ok = False
            fail("edge.yml android Checkout 缺少 fetch-depth: 0（plan-review F3）")
        if "tools/release/edge-build-number.sh" not in android_job:
            edge_ok = False
            fail("edge.yml detect 未调用 tools/release/edge-build-number.sh")
        build_number_flag = "--build-number=${{ steps.detect.outputs.build_number }}"
        if android_job.count(build_number_flag) != 2:
            edge_ok = False
            fail("edge.yml android 应存在 2 处 --build-number 注入")
        for define in [
            "--dart-define=GC_UPDATE_CHANNEL=edge",
            "--dart-define=GC_UPDATE_RELAY_URL=${{ vars.GC_UPDATE_RELAY_URL }}",
            "--dart-define=GC_ANDROID_CERT_SHA256=${{ vars.GC_ANDROID_CERT_SHA256 }}",
        ]:
            if android_job.count(define) != 2:
                edge_ok = False
                fail(f"edge.yml android 应存在 2 处 {define}（plan-review F4）")
        if edge_ok:
            ok("edge.yml fetch-depth / build-number / 渠道与中转变量断言通过（F3 / F4）")


def run_git(args):
    try:
        return subprocess.run(
            ["git", "-C", str(root), *args],
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError:
        return None


gc_tracked = run_git(["ls-files", ".gc"])
if gc_tracked is not None and gc_tracked.returncode == 0:
    tracked = [line for line in gc_tracked.stdout.splitlines() if line.strip()]
    if tracked:
        fail(".gc/ 不应被 git 跟踪：" + ", ".join(tracked[:3]))
    else:
        ok(".gc/ 未被 git 跟踪且无新增 role 定义")

commit_log = run_git(["log", "-n", "10", "--format=%s", "HEAD"])
if commit_log is None or commit_log.returncode != 0:
    fail("无法读取 git 提交信息以核对中文 commit message")
else:
    subjects = [
        line.strip() for line in commit_log.stdout.splitlines() if line.strip()
    ]
    candidates = [
        subject
        for subject in subjects
        if not subject.startswith("Merge ")
        and not subject.startswith('Revert "Merge ')
    ]
    if not candidates:
        ok("当前浅克隆仅见 merge 提交，跳过中文 commit message 断言")
    else:
        non_chinese = [
            subject
            for subject in candidates
            if not re.search("[\u4e00-\u9fff]", subject)
        ]
        if non_chinese:
            fail("存在非中文 commit message：" + "; ".join(non_chinese[:3]))
        else:
            ok(f"最近 {len(candidates)} 条非 merge 提交 message 均为中文")

if failed:
    sys.exit(1)

print("OK: android update constraints checks passed")
PY
