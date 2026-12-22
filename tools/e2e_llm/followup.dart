// LLM 用户视角 E2E 报告 → 城市 triage：把 LLM 走查的 report.json 变成
// 交回城市的 triage 记录清单 e2e-followup-<run_id>.md。
//
// 用法：
//   dart run tools/e2e_llm/followup.dart <report.json> \
//     [--out <path>] [--run-url <url>]
//
// 只读 report.json 与同目录的 run-meta.json；不改仓库、不开 PR。
// 报告交回城市（Gas City）后，为报告建 triage bead（每个发现或汇总一条），
// 由 Mayor/规划判断：产品缺陷 / 固定 E2E 缺口 / 不采纳 / 其它，
// 再由正常 bead → worker 流程去办。

import 'dart:convert';
import 'dart:io';

import 'report_writer.dart';

const String _usage = '''
用法: dart run tools/e2e_llm/followup.dart <report.json> [选项]

  --out <path>      生成文件路径（默认与 report.json 同目录，文件名 e2e-followup-<run_id>.md）
  --run-url <url>   LLM 用户视角 E2E 的 run 链接（默认按 GITHUB_SERVER_URL /
                    GITHUB_REPOSITORY / run_id 拼；拼不出则留空待人工补）
  --help            显示本帮助

输入：run_e2e.dart 产出的 report.json（schema e2e.llm-report.v1），
同目录有 run-meta.json 时一并读取 run_id 与 commit。
''';

class FollowupOptions {
  FollowupOptions({required this.reportPath, this.outPath, this.runUrl});

  final String reportPath;
  final String? outPath;
  final String? runUrl;
}

FollowupOptions? parseFollowupArgs(List<String> args) {
  String reportPath = '';
  String? outPath;
  String? runUrl;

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
    if (arg == '--out') {
      outPath = valueAt(i);
      i++;
    } else if (arg == '--run-url') {
      runUrl = valueAt(i);
      i++;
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
  return FollowupOptions(
    reportPath: reportPath,
    outPath: outPath,
    runUrl: runUrl,
  );
}

Map<String, Object?> readJsonObject(File file) {
  final Object? decoded = jsonDecode(file.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw FormatException('${file.path} 不是 JSON 对象');
  }
  return decoded;
}

/// 读取 report.json；同目录有 run-meta.json 时合并其中的 run_id / sha。
Map<String, Object?> loadRunMeta(File reportFile) {
  final File metaFile = File(
    '${reportFile.parent.path}${Platform.pathSeparator}run-meta.json',
  );
  if (!metaFile.existsSync()) {
    return <String, Object?>{};
  }
  try {
    return readJsonObject(metaFile);
  } on FormatException {
    return <String, Object?>{};
  }
}

String resolveRunId(Map<String, Object?> runMeta) {
  final Object? fromMeta = runMeta['run_id'];
  if (fromMeta is String && fromMeta.isNotEmpty) {
    return fromMeta;
  }
  final String fromEnv = Platform.environment['GITHUB_RUN_ID'] ?? '';
  return fromEnv.isEmpty ? 'local' : fromEnv;
}

String defaultRunUrl(String runId) {
  final String server = Platform.environment['GITHUB_SERVER_URL'] ?? '';
  final String repo = Platform.environment['GITHUB_REPOSITORY'] ?? '';
  if (server.isEmpty || repo.isEmpty || runId == 'local') {
    return '';
  }
  return '$server/$repo/actions/runs/$runId';
}

String _readString(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  return value is String ? value : '';
}

String _readIntText(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value is int) {
    return '$value';
  }
  return value is String ? value : '';
}

String _findingBlock({
  required ReportFinding finding,
  required int index,
  required String section,
}) {
  final StringBuffer buffer = StringBuffer();
  buffer.writeln(
    '- [ ] **${finding.title.isEmpty ? '（未命名条目）' : finding.title}**',
  );
  buffer.writeln('  - 待 Mayor/规划 triage 判定：产品缺陷 / 固定 E2E 缺口 / 不采纳 / 其它');
  buffer.writeln('  - 对应报告段落：`## $section` 第 $index 条');
  if (finding.why.isNotEmpty) {
    buffer.writeln('  - why：${finding.why}');
  }
  if (finding.steps.isNotEmpty) {
    buffer.writeln('  - steps：${finding.steps}');
  }
  if (finding.repro.isNotEmpty) {
    buffer.writeln('  - repro：${finding.repro}');
  }
  buffer.writeln();
  return buffer.toString();
}

/// 渲染 `e2e-followup-<run_id>.md`。
String renderFollowupMarkdown({
  required Map<String, Object?> report,
  required Map<String, Object?> runMeta,
  required String runId,
  required String runUrl,
}) {
  final LlmReportData data = LlmReportData.fromJson(report);
  final StringBuffer buffer = StringBuffer();

  buffer.writeln('# e2e-followup-$runId');
  buffer.writeln();
  buffer.writeln(
    '> 由 `tools/e2e_llm/followup.dart` 根据 LLM 用户视角 E2E 的 `report.json` 生成，供交回城市（Gas City）做 triage 记录。',
  );
  buffer.writeln(
    '> LLM 用户视角 E2E 只负责把问题说清楚：报告交回城市（Gas City）→ '
    '为报告建 triage bead（每个发现或汇总一条）→ 由 Mayor/规划判定：'
    '产品缺陷 / 固定 E2E 缺口 / 不采纳 / 其它 → 再由正常 bead → worker 流程去办。',
  );
  buffer.writeln();

  buffer.writeln('## 来源 run');
  buffer.writeln();
  if (runUrl.isEmpty) {
    buffer.writeln('- run 链接：（未提供；建 triage bead 前必须补上 LLM 用户视角 E2E 的 run 链接）');
  } else {
    buffer.writeln('- run 链接：$runUrl');
  }
  buffer.writeln('- run id：$runId');
  final String sha = _readString(runMeta, 'sha');
  if (sha.isNotEmpty) {
    buffer.writeln('- commit：$sha');
  }
  final String model = _readString(report, 'model').isEmpty
      ? _readString(runMeta, 'model')
      : _readString(report, 'model');
  if (model.isNotEmpty) {
    buffer.writeln('- 模型：$model');
  }
  final String goal = _readString(report, 'goal').isEmpty
      ? _readString(runMeta, 'goal')
      : _readString(report, 'goal');
  if (goal.isNotEmpty) {
    buffer.writeln('- 目标：$goal');
  }
  final String outcome = _readString(report, 'outcome');
  if (outcome.isNotEmpty) {
    buffer.writeln('- 结束原因：$outcome');
  }
  final String stepsUsed = _readIntText(report, 'steps_used');
  if (stepsUsed.isNotEmpty) {
    buffer.writeln('- 步数：$stepsUsed');
  }
  final String startedAt = _readString(report, 'started_at');
  final String endedAt = _readString(report, 'ended_at');
  if (startedAt.isNotEmpty || endedAt.isNotEmpty) {
    buffer.writeln('- 起止（UTC）：$startedAt → $endedAt');
  }
  if (data.summary.isNotEmpty) {
    buffer.writeln('- 走查结论：${data.summary}');
  }
  buffer.writeln();

  buffer.writeln('## 待 triage 条目');
  buffer.writeln();
  buffer.writeln(
    '交回城市（Gas City）后，为报告建 triage bead（每个发现或汇总一条），'
    '由 Mayor/规划判定：产品缺陷 / 固定 E2E 缺口 / 不采纳 / 其它。',
  );
  buffer.writeln();

  buffer.writeln('### 建议固化的路径');
  buffer.writeln();
  if (data.suggestedPaths.isEmpty) {
    buffer.writeln('- （本次走查未提出）');
    buffer.writeln();
  } else {
    for (int i = 0; i < data.suggestedPaths.length; i++) {
      buffer.write(
        _findingBlock(
          finding: data.suggestedPaths[i],
          index: i + 1,
          section: '建议固化的路径',
        ),
      );
    }
  }

  buffer.writeln('### 过期应删的用例');
  buffer.writeln();
  if (data.obsoleteCases.isEmpty) {
    buffer.writeln('- （本次走查未提出）');
    buffer.writeln();
  } else {
    for (int i = 0; i < data.obsoleteCases.length; i++) {
      buffer.write(
        _findingBlock(
          finding: data.obsoleteCases[i],
          index: i + 1,
          section: '过期应删的用例',
        ),
      );
    }
  }

  buffer.writeln('### 应修的缺口');
  buffer.writeln();
  buffer.writeln(
    '缺口是 App 或固定用例覆盖不到的问题，同样交回城市（Gas City）做 triage 判定：'
    '产品缺陷 / 固定 E2E 缺口 / 不采纳 / 其它 → 正常 bead → worker 流程去办。',
  );
  buffer.writeln();
  if (data.gaps.isEmpty) {
    buffer.writeln('- （本次走查未提出）');
    buffer.writeln();
  } else {
    for (int i = 0; i < data.gaps.length; i++) {
      buffer.write(
        _findingBlock(finding: data.gaps[i], index: i + 1, section: '应修的缺口'),
      );
    }
  }

  buffer.writeln('### 设计/体验质疑');
  buffer.writeln();
  if (data.designQuestions.isEmpty) {
    buffer.writeln('- （本次走查未提出）');
    buffer.writeln();
  } else {
    for (int i = 0; i < data.designQuestions.length; i++) {
      buffer.write(
        _findingBlock(
          finding: data.designQuestions[i],
          index: i + 1,
          section: '设计/体验质疑',
        ),
      );
    }
  }

  buffer.writeln('## 城市 triage 入口');
  buffer.writeln();
  buffer.writeln('- [ ] 为报告建 triage bead（每个发现或汇总一条）');
  buffer.writeln('- [ ] 由 Mayor/规划判定：产品缺陷 / 固定 E2E 缺口 / 不采纳 / 其它');
  buffer.writeln('- [ ] 判定后走正常 bead → worker 流程去办');
  buffer.writeln(
    '- [ ] `docs/e2e/loop-records.md` 已追加一行（日期 | LLM run | triage bead | 判定 | 后续 bead | 结论）',
  );
  buffer.writeln();

  return buffer.toString();
}

void main(List<String> args) {
  final FollowupOptions? options = parseFollowupArgs(args);
  if (options == null) {
    exitCode = 2;
    return;
  }

  final File reportFile = File(options.reportPath);
  if (!reportFile.existsSync()) {
    stderr.writeln('report.json 不存在：${reportFile.path}');
    exitCode = 2;
    return;
  }

  final Map<String, Object?> report;
  try {
    report = readJsonObject(reportFile);
  } on FormatException catch (error) {
    stderr.writeln('report.json 解析失败：${error.message}');
    exitCode = 2;
    return;
  }

  final Map<String, Object?> runMeta = loadRunMeta(reportFile);
  final String runId = resolveRunId(runMeta);
  final String runUrl = options.runUrl ?? defaultRunUrl(runId);

  final String markdown = renderFollowupMarkdown(
    report: report,
    runMeta: runMeta,
    runId: runId,
    runUrl: runUrl,
  );

  final String outPath =
      options.outPath ??
      '${reportFile.parent.path}${Platform.pathSeparator}e2e-followup-$runId.md';
  File(outPath).writeAsStringSync(markdown);
  stdout.writeln(outPath);
}
