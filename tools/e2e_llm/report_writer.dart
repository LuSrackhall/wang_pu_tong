// LLM 用户视角 E2E 的报告与产物写出：report.md（四固定小节）、report.json、
// trajectory.jsonl、run-meta.json。

import 'dart:convert';
import 'dart:io';

/// 一条「建议固化 / 过期应删 / 应修缺口」条目：必含 title/why/steps/repro。
class ReportFinding {
  ReportFinding({
    required this.title,
    required this.why,
    required this.steps,
    required this.repro,
  });

  final String title;
  final String why;
  final String steps;
  final String repro;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'title': title,
      'why': why,
      'steps': steps,
      'repro': repro,
    };
  }

  static ReportFinding fromJson(Object? value) {
    if (value is! Map<String, Object?>) {
      return ReportFinding(title: '', why: '', steps: '', repro: '');
    }
    String read(String key) {
      final Object? field = value[key];
      return field is String ? field : '';
    }

    return ReportFinding(
      title: read('title'),
      why: read('why'),
      steps: read('steps'),
      repro: read('repro'),
    );
  }

  static List<ReportFinding> listFromJson(Object? value) {
    if (value is! List<Object?>) {
      return <ReportFinding>[];
    }
    return <ReportFinding>[
      for (final Object? item in value)
        if (item is Map<String, Object?>) ReportFinding.fromJson(item),
    ];
  }
}

/// 「设计是否合理 / 是否复杂」的结论（report.json 顶层 design_conclusion）。
class DesignConclusion {
  const DesignConclusion({
    this.verdict = 'not_evaluated',
    this.complexity = 'not_evaluated',
    this.reason = '',
  });

  static const Set<String> allowedVerdicts = <String>{
    'reasonable',
    'questionable',
    'unreasonable',
    'not_evaluated',
  };
  static const Set<String> allowedComplexities = <String>{
    'simple',
    'acceptable',
    'complex',
    'not_evaluated',
  };

  final String verdict;
  final String complexity;
  final String reason;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'verdict': verdict,
      'complexity': complexity,
      'reason': reason,
    };
  }

  static DesignConclusion fromJson(Object? value) {
    if (value is! Map<String, Object?>) {
      return const DesignConclusion();
    }
    final Object? verdict = value['verdict'];
    final Object? complexity = value['complexity'];
    final Object? reason = value['reason'];
    return DesignConclusion(
      verdict: verdict is String && allowedVerdicts.contains(verdict)
          ? verdict
          : 'not_evaluated',
      complexity:
          complexity is String && allowedComplexities.contains(complexity)
          ? complexity
          : 'not_evaluated',
      reason: reason is String ? reason : '',
    );
  }
}

/// 走查报告数据（四个固定小节 + 未验证清单）。
class LlmReportData {
  LlmReportData({
    required this.summary,
    required this.suggestedPaths,
    required this.obsoleteCases,
    required this.gaps,
    this.designQuestions = const <ReportFinding>[],
    this.designConclusion = const DesignConclusion(),
    this.unverified = defaultUnverified,
  });

  final String summary;
  final List<ReportFinding> suggestedPaths;
  final List<ReportFinding> obsoleteCases;
  final List<ReportFinding> gaps;
  final List<ReportFinding> designQuestions;
  final DesignConclusion designConclusion;
  final List<String> unverified;

  static const List<String> defaultUnverified = <String>[
    '摄像头真扫码不作为 E2E 的验收项：用模拟条码数据代替（在扫描结果入口注入条码样本）',
    '蓝牙、打印机等实体硬件：未验证（模拟器无对应硬件）',
  ];

  /// 从模型返回的 JSON 里构造（缺字段时为空数组，不编造）。
  static LlmReportData fromJson(Map<String, Object?>? json) {
    if (json == null) {
      return LlmReportData(
        summary: '',
        suggestedPaths: <ReportFinding>[],
        obsoleteCases: <ReportFinding>[],
        gaps: <ReportFinding>[],
        designQuestions: <ReportFinding>[],
      );
    }
    final Object? summary = json['summary'];
    return LlmReportData(
      summary: summary is String ? summary : '',
      suggestedPaths: ReportFinding.listFromJson(json['suggested_paths']),
      obsoleteCases: ReportFinding.listFromJson(json['obsolete_cases']),
      gaps: ReportFinding.listFromJson(json['gaps']),
      designQuestions: ReportFinding.listFromJson(json['design_questions']),
      designConclusion: DesignConclusion.fromJson(json['design_conclusion']),
    );
  }
}

/// 把 report.md 的正文渲染出来（含四个固定标题，顺序固定）。
String renderReportMarkdown({
  required String goal,
  required String outcome,
  required int stepsUsed,
  required String model,
  required String startedAt,
  required String endedAt,
  required LlmReportData report,
}) {
  final StringBuffer buffer = StringBuffer();
  buffer.writeln('# LLM 用户视角 E2E 走查报告');
  buffer.writeln();
  buffer.writeln('- 目标：$goal');
  buffer.writeln('- 结束原因：$outcome');
  buffer.writeln('- 步数：$stepsUsed');
  buffer.writeln('- 模型：$model');
  buffer.writeln('- 起止（UTC）：$startedAt → $endedAt');
  if (report.summary.isNotEmpty) {
    buffer.writeln('- 结论：${report.summary}');
  }
  buffer.writeln(
    '- 设计结论：${report.designConclusion.verdict}（复杂度：${report.designConclusion.complexity}）'
    '${report.designConclusion.reason.isNotEmpty ? ' — ${report.designConclusion.reason}' : ''}',
  );
  buffer.writeln();
  _writeSection(buffer, '建议固化的路径', report.suggestedPaths);
  _writeSection(buffer, '过期应删的用例', report.obsoleteCases);
  _writeSection(buffer, '应修的缺口', report.gaps);
  _writeSection(buffer, '设计/体验质疑', report.designQuestions);
  buffer.writeln('## 未验证');
  buffer.writeln();
  for (final String item in report.unverified) {
    buffer.writeln('- $item');
  }
  buffer.writeln();
  return buffer.toString();
}

void _writeSection(
  StringBuffer buffer,
  String title,
  List<ReportFinding> items,
) {
  buffer.writeln('## $title');
  buffer.writeln();
  if (items.isEmpty) {
    buffer.writeln('- （本次走查未提出）');
    buffer.writeln();
    return;
  }
  for (final ReportFinding item in items) {
    buffer.writeln('- **${item.title}**');
    if (item.why.isNotEmpty) {
      buffer.writeln('  - why：${item.why}');
    }
    if (item.steps.isNotEmpty) {
      buffer.writeln('  - steps：${item.steps}');
    }
    if (item.repro.isNotEmpty) {
      buffer.writeln('  - repro：${item.repro}');
    }
  }
  buffer.writeln();
}

/// 报告、轨迹、run-meta 的落盘器。
class ReportWriter {
  ReportWriter(this.outputDir);

  final String outputDir;

  Future<void> appendTrajectory(Map<String, Object?> entry) async {
    final File file = File('$outputDir/trajectory.jsonl');
    await file.writeAsString(
      '${jsonEncode(entry)}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  Future<void> writeReport({
    required String goal,
    required String outcome,
    required int stepsUsed,
    required String model,
    required String startedAt,
    required String endedAt,
    required LlmReportData report,
  }) async {
    await Directory(outputDir).create(recursive: true);
    await File('$outputDir/report.md').writeAsString(
      renderReportMarkdown(
        goal: goal,
        outcome: outcome,
        stepsUsed: stepsUsed,
        model: model,
        startedAt: startedAt,
        endedAt: endedAt,
        report: report,
      ),
    );
    await File('$outputDir/report.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'schema': 'e2e.llm-report.v1',
        'goal': goal,
        'outcome': outcome,
        'steps_used': stepsUsed,
        'model': model,
        'started_at': startedAt,
        'ended_at': endedAt,
        'summary': report.summary,
        'design_conclusion': report.designConclusion.toJson(),
        'suggested_paths': <Object?>[
          for (final ReportFinding f in report.suggestedPaths) f.toJson(),
        ],
        'obsolete_cases': <Object?>[
          for (final ReportFinding f in report.obsoleteCases) f.toJson(),
        ],
        'gaps': <Object?>[
          for (final ReportFinding f in report.gaps) f.toJson(),
        ],
        'design_questions': <Object?>[
          for (final ReportFinding f in report.designQuestions) f.toJson(),
        ],
        'unverified': report.unverified,
      }),
    );
  }

  Future<void> writeRunMeta(Map<String, Object?> meta) async {
    await Directory(outputDir).create(recursive: true);
    await File(
      '$outputDir/run-meta.json',
    ).writeAsString(const JsonEncoder.withIndent('  ').convert(meta));
  }
}
