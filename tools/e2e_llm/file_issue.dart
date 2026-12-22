// LLM 用户视角 E2E 的 report.json → GitHub Issue 创建脚本。
//
// 用法：
//   dart run tools/e2e_llm/file_issue.dart <report.json> [--run-url <url>]
//     [--repo <owner/repo>] [--scenario-card <name>] [--platform <Android|Windows>] [--dry-run]
//
// 每条发现（suggested_paths / obsolete_cases / gaps / design_questions）创建一条 GitHub Issue。

import 'dart:convert';
import 'dart:io';

import 'report_writer.dart';

const String defaultRepo = 'LuSrackhall/wang_pu_tong';
const String llmPerspectiveSourceLabel =
    'source:llm-user-perspective｜LLM 用户视角来源';
const String needsTriageLabel = 'needs-triage｜待分诊';

const String _usage = '''
用法: dart run tools/e2e_llm/file_issue.dart <report.json> [选项]

从 LLM 用户视角 E2E 的 report.json 为每条发现创建 GitHub Issue。
  --run-url <url>               LLM 用户视角 E2E 的 run 链接（缺省按 GITHUB_SERVER_URL /
                                GITHUB_REPOSITORY / GITHUB_RUN_ID 拼，拼不出则要求补）
  --repo <owner/repo>           目标仓库（默认: LuSrackhall/wang_pu_tong）
  --scenario-card <name>        场景卡名（默认取 report 的 goal）
  --platform <Android|Windows>  平台（默认取 run-meta.json 的 device）
  --dry-run                     只打印将创建的 Issue，不调用 gh
  -h, --help                    显示帮助

输入：run_e2e.dart 产出的 report.json（schema e2e.llm-report.v1）+ 同目录 run-meta.json。
''';

class FileIssueOptions {
  FileIssueOptions({
    required this.reportPath,
    required this.repo,
    required this.runUrl,
    required this.scenarioCard,
    required this.platform,
    required this.dryRun,
  });

  final String reportPath;
  final String repo;
  final String? runUrl;
  final String? scenarioCard;
  final String? platform;
  final bool dryRun;
}

FileIssueOptions? parseFileIssueArgs(List<String> args) {
  String reportPath = '';
  String repo = defaultRepo;
  String? runUrl;
  String? scenarioCard;
  String? platform;
  bool dryRun = false;

  String? valueAt(int index) {
    if (index + 1 >= args.length) {
      return null;
    }
    return args[index + 1];
  }

  for (int i = 0; i < args.length; i++) {
    final String arg = args[i];
    if (arg == '--help' || arg == '-h') {
      stdout.writeln(_usage);
      return null;
    }
    if (arg == '--run-url') {
      runUrl = valueAt(i);
      i++;
    } else if (arg == '--repo') {
      repo = valueAt(i) ?? '';
      i++;
    } else if (arg == '--scenario-card') {
      scenarioCard = valueAt(i);
      i++;
    } else if (arg == '--platform') {
      platform = valueAt(i);
      i++;
    } else if (arg == '--dry-run') {
      dryRun = true;
    } else if (arg.startsWith('-')) {
      stderr.writeln('未知参数：$arg');
      return null;
    } else if (reportPath.isEmpty) {
      reportPath = arg;
    } else {
      stderr.writeln('只接受一个 report.json 路径，多余参数：$arg');
      return null;
    }
  }

  if (reportPath.isEmpty) {
    stderr.writeln('缺少 report.json 路径');
    stderr.writeln(_usage);
    return null;
  }
  if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(repo)) {
    stderr.writeln('--repo 必须为 owner/repo 格式：$repo');
    return null;
  }
  if (platform != null && platform != 'Android' && platform != 'Windows') {
    stderr.writeln('--platform 只能是 Android 或 Windows：$platform');
    return null;
  }

  return FileIssueOptions(
    reportPath: reportPath,
    repo: repo,
    runUrl: runUrl,
    scenarioCard: scenarioCard,
    platform: platform,
    dryRun: dryRun,
  );
}

class IssueDraft {
  IssueDraft({
    required this.title,
    required this.body,
    required this.marker,
    required this.legacyMarker,
    required this.section,
    required this.index,
  });

  final String title;
  final String body;
  final String marker;
  final String legacyMarker;
  final String section;
  final int index;
}

String _stringOf(Object? value) => value is String ? value : '';

String resolveFileIssueRunId(Map<String, Object?> runMeta) {
  final String fromMeta = _stringOf(runMeta['run_id']);
  if (fromMeta.isNotEmpty) {
    return fromMeta;
  }
  final String fromEnv = Platform.environment['GITHUB_RUN_ID'] ?? '';
  return fromEnv.isEmpty ? 'local' : fromEnv;
}

String defaultFileIssueRunUrl(String runId) {
  final String server = Platform.environment['GITHUB_SERVER_URL'] ?? '';
  final String repo = Platform.environment['GITHUB_REPOSITORY'] ?? '';
  if (server.isEmpty || repo.isEmpty || runId == 'local') {
    return '';
  }
  return '$server/$repo/actions/runs/$runId';
}

Map<String, Object?> _loadRunMeta(File reportFile) {
  final File metaFile = File(
    '${reportFile.parent.path}${Platform.pathSeparator}run-meta.json',
  );
  if (!metaFile.existsSync()) {
    return <String, Object?>{};
  }
  try {
    final Object? decoded = jsonDecode(metaFile.readAsStringSync());
    if (decoded is Map<String, Object?>) {
      return decoded;
    }
  } on FormatException {
    // run-meta.json 损坏时按缺省值处理
  }
  return <String, Object?>{};
}

Map<String, Object?> _readReportJson(File reportFile) {
  final Object? decoded = jsonDecode(reportFile.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('report.json 不是 JSON 对象');
  }
  return decoded;
}

class _SectionSpec {
  const _SectionSpec(this.key, this.typeLabel, this.findings);

  final String key;
  final String typeLabel;
  final List<ReportFinding> findings;
}

String _findingTitle(ReportFinding finding) {
  return finding.title.trim().isEmpty ? '未命名条目' : finding.title;
}

String _reportExcerpt(ReportFinding finding) {
  final StringBuffer buffer = StringBuffer();
  buffer.writeln('- **${finding.title}**');
  if (finding.why.isNotEmpty) {
    buffer.writeln('  - why：${finding.why}');
  }
  if (finding.steps.isNotEmpty) {
    buffer.writeln('  - steps：${finding.steps}');
  }
  if (finding.repro.isNotEmpty) {
    buffer.writeln('  - repro：${finding.repro}');
  }
  return buffer.toString();
}

String _issueBody({
  required String marker,
  required String typeLabel,
  required String runUrl,
  required String scenarioCard,
  required String platform,
  required ReportFinding finding,
  required int index,
  required String sha,
  required String model,
}) {
  final StringBuffer buffer = StringBuffer();
  buffer.writeln(marker);
  buffer.writeln('- 发现类型：$typeLabel');
  buffer.writeln('- run 链接：$runUrl');
  buffer.writeln('- 场景卡/平台：$scenarioCard / $platform');
  buffer.writeln();
  buffer.writeln('## 现象');
  buffer.writeln();
  buffer.writeln(finding.why);
  buffer.writeln();
  buffer.writeln('## 步骤');
  buffer.writeln();
  buffer.writeln(finding.steps);
  buffer.writeln();
  buffer.writeln('## 复现');
  buffer.writeln();
  buffer.writeln(finding.repro);
  buffer.writeln();
  buffer.writeln('## 证据');
  buffer.writeln();
  buffer.writeln('报告原文（report.md）：');
  buffer.write(_reportExcerpt(finding));
  buffer.writeln('- 报告条目：`## $typeLabel` 第 $index 条');
  buffer.writeln('- run 链接：$runUrl');
  buffer.writeln('- sha：$sha');
  buffer.writeln('- 模型：$model');
  return buffer.toString();
}

/// 按 report.md 的四节顺序（建议固化的路径 → 过期应删的用例 → 应修的缺口 → 设计/体验质疑）生成草稿。
List<IssueDraft> buildIssueDrafts({
  required Map<String, Object?> reportJson,
  required Map<String, Object?> runMeta,
  required String runUrl,
  required String scenarioCard,
  required String platform,
}) {
  final LlmReportData report = LlmReportData.fromJson(reportJson);
  final String runId = resolveFileIssueRunId(runMeta);
  final String sha = _stringOf(runMeta['sha']);
  final String model = _stringOf(reportJson['model']).isNotEmpty
      ? _stringOf(reportJson['model'])
      : _stringOf(runMeta['model']);

  final List<_SectionSpec> sections = <_SectionSpec>[
    _SectionSpec('suggested_paths', '建议固化的路径', report.suggestedPaths),
    _SectionSpec('obsolete_cases', '过期应删的用例', report.obsoleteCases),
    _SectionSpec('gaps', '应修的缺口', report.gaps),
    _SectionSpec('design_questions', '设计/体验质疑', report.designQuestions),
  ];

  final List<IssueDraft> drafts = <IssueDraft>[];
  for (final _SectionSpec section in sections) {
    for (int i = 0; i < section.findings.length; i++) {
      final ReportFinding finding = section.findings[i];
      final int index = i + 1;
      final String legacyMarker =
          '<!-- llm-user-perspective-finding: $runId:${section.key}:$index -->';
      final String marker = platform.isEmpty
          ? legacyMarker
          : '<!-- llm-user-perspective-finding: $runId:$platform:${section.key}:$index -->';
      drafts.add(
        IssueDraft(
          title: '[LLM 用户视角] ${_findingTitle(finding)}',
          body: _issueBody(
            marker: marker,
            typeLabel: section.typeLabel,
            runUrl: runUrl,
            scenarioCard: scenarioCard,
            platform: platform,
            finding: finding,
            index: index,
            sha: sha,
            model: model,
          ),
          marker: marker,
          legacyMarker: legacyMarker,
          section: section.key,
          index: index,
        ),
      );
    }
  }
  return drafts;
}

String _dryRunBlock(int position, int total, IssueDraft draft, String repo) {
  final StringBuffer buffer = StringBuffer();
  buffer.writeln('=== ISSUE $position/$total ===');
  buffer.writeln('REPO: $repo');
  buffer.writeln('TITLE: ${draft.title}');
  buffer.writeln('LABELS: $llmPerspectiveSourceLabel,$needsTriageLabel');
  buffer.writeln('BODY:');
  buffer.write(draft.body);
  return buffer.toString();
}

List<String> _issueBodiesMatching(String repo, String marker) {
  final ProcessResult result = Process.runSync('gh', <String>[
    'issue',
    'list',
    '--repo',
    repo,
    '--state',
    'all',
    '--search',
    '"$marker"',
    '--json',
    'number,title,body',
    '--limit',
    '100',
  ]);
  if (result.exitCode != 0) {
    stderr.writeln('gh issue list 失败：${result.stderr}');
    return const <String>[];
  }
  final Object? decoded = jsonDecode(result.stdout as String);
  final List<String> bodies = <String>[];
  if (decoded is List<Object?>) {
    for (final Object? item in decoded) {
      if (item is Map<String, Object?>) {
        bodies.add(_stringOf(item['body']));
      }
    }
  }
  return bodies;
}

bool _issueBodyMatchesPlatform(String body, String platform) {
  for (final String line in body.split('\n')) {
    final String trimmed = line.trim();
    if (trimmed.startsWith('- 场景卡/平台：') && trimmed.endsWith(' / $platform')) {
      return true;
    }
  }
  return false;
}

bool _issueAlreadyExists(String repo, IssueDraft draft, String platform) {
  for (final String body in _issueBodiesMatching(repo, draft.marker)) {
    if (body.contains(draft.marker)) {
      return true;
    }
  }
  if (draft.legacyMarker == draft.marker) {
    return false;
  }
  // 旧标记不含 platform：只有正文的「场景卡/平台」也指向当前平台时才算已存在，
  // 否则同 run 另一平台的旧 Issue 会把本平台的发现误判为已存在。
  for (final String body in _issueBodiesMatching(repo, draft.legacyMarker)) {
    if (body.contains(draft.legacyMarker) &&
        _issueBodyMatchesPlatform(body, platform)) {
      return true;
    }
  }
  return false;
}

void main(List<String> args) {
  exitCode = _run(args);
}

int _run(List<String> args) {
  final FileIssueOptions? options = parseFileIssueArgs(args);
  if (options == null) {
    if (args.contains('--help') || args.contains('-h')) {
      return 0;
    }
    return 2;
  }

  final File reportFile = File(options.reportPath);
  if (!reportFile.existsSync()) {
    stderr.writeln('report.json 不存在：${reportFile.path}');
    return 2;
  }

  final Map<String, Object?> reportJson;
  try {
    reportJson = _readReportJson(reportFile);
  } on FormatException catch (error) {
    stderr.writeln('report.json 解析失败：${error.message}');
    return 2;
  }

  final Map<String, Object?> runMeta = _loadRunMeta(reportFile);
  final String runId = resolveFileIssueRunId(runMeta);
  final String runUrl = options.runUrl ?? defaultFileIssueRunUrl(runId);
  if (runUrl.isEmpty) {
    stderr.writeln(
      '无法自动拼出 run 链接（缺 GITHUB_SERVER_URL / GITHUB_REPOSITORY / GITHUB_RUN_ID），请用 --run-url 提供',
    );
    return 2;
  }

  final String goal = _stringOf(reportJson['goal']).isNotEmpty
      ? _stringOf(reportJson['goal'])
      : _stringOf(runMeta['goal']);
  final String scenarioCard = options.scenarioCard ?? goal;
  final String platform = options.platform ?? _stringOf(runMeta['device']);

  final List<IssueDraft> drafts = buildIssueDrafts(
    reportJson: reportJson,
    runMeta: runMeta,
    runUrl: runUrl,
    scenarioCard: scenarioCard,
    platform: platform,
  );

  if (drafts.isEmpty) {
    stdout.writeln('未发现可创建的 Issue（四数组条目数之和 = 0）');
    return 0;
  }

  if (options.dryRun) {
    for (int i = 0; i < drafts.length; i++) {
      stdout.writeln(
        _dryRunBlock(i + 1, drafts.length, drafts[i], options.repo),
      );
      if (i < drafts.length - 1) {
        stdout.writeln();
      }
    }
    return 0;
  }

  int created = 0;
  int skipped = 0;
  for (final IssueDraft draft in drafts) {
    if (_issueAlreadyExists(options.repo, draft, platform)) {
      skipped++;
      stdout.writeln('跳过已存在的 Issue：${draft.title}');
      continue;
    }
    final Directory tempDir = Directory.systemTemp.createTempSync(
      'e2e-file-issue-',
    );
    try {
      final File bodyFile = File('${tempDir.path}/body.md');
      bodyFile.writeAsStringSync(draft.body);
      final ProcessResult result = Process.runSync('gh', <String>[
        'issue',
        'create',
        '--repo',
        options.repo,
        '--title',
        draft.title,
        '--body-file',
        bodyFile.path,
        '--label',
        llmPerspectiveSourceLabel,
        '--label',
        needsTriageLabel,
      ]);
      if (result.exitCode != 0) {
        stderr.writeln('gh issue create 失败：${result.stderr}');
        return 1;
      }
      created++;
      stdout.writeln('${result.stdout}'.trim());
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  }
  stdout.writeln('已创建 $created 条，跳过 $skipped 条');
  return 0;
}
