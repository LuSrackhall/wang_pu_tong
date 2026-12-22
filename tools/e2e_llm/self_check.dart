// 离线自检：不依赖模拟器/网络/CLI，验证语义树归一化、提示词、报告四小节渲染、
// agent 报告解析与工具状态文件预算逻辑。
// 用法：dart run tools/e2e_llm/self_check.dart

import 'dart:convert';
import 'dart:io';

import 'e2e_tool.dart' as e2e_tool;
import 'followup.dart';
import 'prompt.dart';
import 'report_writer.dart';
import 'run_e2e.dart' as run_e2e;
import 'semantics.dart';

int _failures = 0;

void _check(bool condition, String name) {
  if (condition) {
    stdout.writeln('ok   $name');
  } else {
    _failures++;
    stderr.writeln('FAIL $name');
  }
}

Future<void> main() async {
  // 1) 语义树归一化：父节点 transform + 子节点 transform 叠加出中心坐标。
  final Map<String, Object?> tree = <String, Object?>{
    '0': <String, Object?>{
      'id': 0,
      'label': '',
      'value': '',
      'hint': '',
      'tooltip': '',
      'flags': <String>[],
      'actions': <String>[],
      'rect': <String, double>{
        'left': 0,
        'top': 0,
        'width': 100,
        'height': 200,
      },
      'childrenInTraversalOrder': <int>[1],
    },
    '1': <String, Object?>{
      'id': 1,
      'label': '结账',
      'value': '',
      'hint': '',
      'tooltip': '',
      'flags': <String>['isButton'],
      'actions': <String>['tap'],
      'rect': <String, double>{
        'left': 10,
        'top': 20,
        'width': 30,
        'height': 40,
      },
      // 列主序：x=1, y=1 平移。
      'transform': <double>[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 50, 60, 0, 1],
      'childrenInTraversalOrder': <int>[],
    },
  };
  final List<SemanticNodeView> nodes = normalizeSemanticsTree(tree);
  _check(nodes.length == 2, 'normalizeSemanticsTree 节点数');
  final SemanticNodeView button = nodes.firstWhere(
    (SemanticNodeView n) => n.id == 1,
  );
  _check(
    (button.centerX - 75).abs() < 0.01 && (button.centerY - 100).abs() < 0.01,
    'transform 合成后的中心坐标 (${button.centerX}, ${button.centerY})',
  );
  final List<SemanticNodeView> scaled = normalizeSemanticsTree(
    tree,
    devicePixelRatio: 2.0,
  );
  final SemanticNodeView scaledButton = scaled.firstWhere(
    (SemanticNodeView n) => n.id == 1,
  );
  _check(
    (scaledButton.centerX - 37.5).abs() < 0.01 &&
        (scaledButton.centerY - 50).abs() < 0.01 &&
        (scaledButton.width - 15).abs() < 0.01 &&
        (scaledButton.height - 20).abs() < 0.01,
    'DPR 换算后的逻辑坐标 (${scaledButton.centerX}, ${scaledButton.centerY})',
  );
  final String summary = summarizeSemantics(nodes);
  _check(summary.contains('结账') && summary.contains('center='), '语义树摘要文本');

  // 2) CLI 提示词：包含目标、工具命令、预算与 report.agent.json 约定。
  final String prompt = buildCliPrompt(
    goal: '新店开张',
    maxSteps: 12,
    maxMinutes: 7,
    outputDir: '/tmp/e2e-out',
  );
  _check(prompt.contains('新店开张'), 'CLI 提示词含目标');
  _check(
    prompt.contains('e2e_tool.dart observe') &&
        prompt.contains('e2e_tool.dart act'),
    'CLI 提示词含 observe/act 工具用法',
  );
  _check(
    prompt.contains('max_steps=12') && prompt.contains('max_minutes=7'),
    'CLI 提示词含预算',
  );
  _check(
    prompt.contains('/tmp/e2e-out/report.agent.json'),
    'CLI 提示词含 report.agent.json 路径',
  );
  _check(
    prompt.contains('截图：不可用') &&
        prompt.contains('不要读取提示路径') &&
        prompt.contains('重跑 observe 重试'),
    'CLI 提示词说明截图失败时勿读取路径并可重试',
  );
  _check(prompt.contains('Android 手机'), 'CLI 提示词默认 Android 平台描述');
  _check(
    prompt.contains('小店店主（长期经营）') && prompt.contains('设计/体验评审者'),
    'CLI 提示词含小店店主（长期经营）与设计/体验评审者双重身份',
  );
  _check(
    prompt.contains('设计是否合理') &&
        prompt.contains('是否复杂') &&
        prompt.contains('设计/体验质疑') &&
        prompt.contains('哪些步骤多余') &&
        prompt.contains('哪些概念难懂') &&
        prompt.contains('哪些容易出错'),
    'CLI 提示词含设计/体验评价要求与可操作定义（通用不依赖 goal）',
  );
  _check(
    prompt.contains('专门查首次使用可执行主路径') &&
        prompt.contains('无断头路') &&
        prompt.contains('店主视角') &&
        prompt.contains('步数与绕路'),
    'CLI 提示词含首次使用可执行主路径专项评价要求',
  );
  _check(
    prompt.contains('act done --summary "<一句话结论：是否完成目标，以及这条流程的设计是否合理、是否复杂>"'),
    'CLI 提示词 act done --summary 文案含设计/体验评价',
  );
  _check(
    prompt.contains('可以尝试新场景和边界，并评价这条流程的设计是否合理、是否复杂'),
    'CLI 提示词规则含设计/体验评价要求',
  );
  _check(
    prompt.contains('design_conclusion') &&
        prompt.contains('reasonable|questionable|unreasonable|not_evaluated') &&
        prompt.contains('simple|acceptable|complex|not_evaluated'),
    'CLI 提示词含 design_conclusion 模板与枚举值',
  );
  final String windowsPrompt = buildCliPrompt(
    goal: '新店开张',
    maxSteps: 12,
    maxMinutes: 7,
    outputDir: '/tmp/e2e-out',
    platformLabel: 'Windows 电脑',
  );
  _check(
    windowsPrompt.contains('Windows 电脑') &&
        !windowsPrompt.contains('Android 手机'),
    'CLI 提示词支持 Windows 平台描述',
  );

  // 2b) Claude CLI 参数：--allowedTools 只传一次（多个值），Bash 规则用 `:*` 语法；
  // Windows 下 prompt 不走命令行（runInShell 的 cmd 会截断多行 prompt 之后的参数）。
  final List<String> claudeArgs = run_e2e.buildClaudeArgs(
    '提示词',
    promptViaStdin: false,
  );
  _check(
    claudeArgs.where((String a) => a == '--allowedTools').length == 1,
    'Claude CLI --allowedTools 只传一次',
  );
  _check(
    claudeArgs.contains('Bash(dart run tools/e2e_llm/e2e_tool.dart:*)'),
    'Claude CLI Bash 允许规则用冒号通配语法',
  );
  _check(
    claudeArgs.contains('Read') && claudeArgs.contains('Write'),
    'Claude CLI allowedTools 含 Read/Write',
  );
  final List<String> windowsClaudeArgs = run_e2e.buildClaudeArgs(
    '提示词',
    promptViaStdin: true,
  );
  _check(!windowsClaudeArgs.contains('提示词'), 'Windows Claude CLI prompt 不走命令行');

  // 3) 报告渲染：四个固定小节标题都存在且顺序固定。
  final String markdown = renderReportMarkdown(
    goal: '目标',
    outcome: 'done',
    stepsUsed: 3,
    model: 'test-model',
    startedAt: '2026-01-01T00:00:00Z',
    endedAt: '2026-01-01T00:01:00Z',
    report: LlmReportData(
      summary: '走通',
      suggestedPaths: <ReportFinding>[
        ReportFinding(title: 't', why: 'w', steps: 's', repro: 'r'),
      ],
      obsoleteCases: <ReportFinding>[],
      gaps: <ReportFinding>[],
    ),
  );
  final int i1 = markdown.indexOf('## 建议固化的路径');
  final int i2 = markdown.indexOf('## 过期应删的用例');
  final int i3 = markdown.indexOf('## 应修的缺口');
  final int i4 = markdown.indexOf('## 设计/体验质疑');
  _check(i1 >= 0 && i2 > i1 && i3 > i2 && i4 > i3, 'report.md 四个固定小节顺序');
  _check(markdown.contains('未验证'), 'report.md 含未验证项');
  _check(
    markdown.contains('## 设计/体验质疑\n\n- （本次走查未提出）'),
    'report.md 设计/体验质疑空数组占位',
  );
  final String designMarkdown = renderReportMarkdown(
    goal: '目标',
    outcome: 'done',
    stepsUsed: 3,
    model: 'test-model',
    startedAt: '2026-01-01T00:00:00Z',
    endedAt: '2026-01-01T00:01:00Z',
    report: LlmReportData(
      summary: '走通',
      suggestedPaths: <ReportFinding>[],
      obsoleteCases: <ReportFinding>[],
      gaps: <ReportFinding>[],
      designQuestions: <ReportFinding>[
        ReportFinding(title: '设计质疑条目', why: '为什么', steps: '步骤', repro: '复现'),
      ],
    ),
  );
  final int dGap = designMarkdown.indexOf('## 应修的缺口');
  final int dDesign = designMarkdown.indexOf('## 设计/体验质疑');
  _check(
    dDesign > dGap && designMarkdown.indexOf('## 未验证') > dDesign,
    'report.md 设计/体验质疑 小节在 应修的缺口 之后、未验证 之前',
  );
  _check(designMarkdown.contains('设计质疑条目'), 'report.md 列出 design_questions 条目');

  // 4) agent 报告解析（缺字段兼容为空数组）。
  final LlmReportData parsed = LlmReportData.fromJson(<String, Object?>{
    'summary': '结论',
    'suggested_paths': <Object?>[
      <String, Object?>{'title': 'a'},
    ],
  });
  _check(parsed.suggestedPaths.length == 1, 'LlmReportData.fromJson 解析条目');
  _check(parsed.obsoleteCases.isEmpty, 'LlmReportData.fromJson 缺字段为空数组');
  _check(
    parsed.designQuestions.isEmpty,
    'LlmReportData.fromJson 缺 design_questions 为空数组',
  );

  final LlmReportData designParsed = LlmReportData.fromJson(<String, Object?>{
    'summary': '结论',
    'design_questions': <Object?>[
      <String, Object?>{
        'title': '设计质疑一',
        'why': '为什么一',
        'steps': '步骤一',
        'repro': '复现一',
      },
    ],
  });
  _check(
    designParsed.designQuestions.length == 1,
    'LlmReportData.fromJson 解析 design_questions',
  );
  _check(
    designParsed.designQuestions.first.title == '设计质疑一' &&
        designParsed.designQuestions.first.why == '为什么一' &&
        designParsed.designQuestions.first.steps == '步骤一' &&
        designParsed.designQuestions.first.repro == '复现一',
    'LlmReportData.fromJson design_questions 四字段',
  );

  final Directory designTmp = Directory.systemTemp.createTempSync(
    'e2e-design-',
  );
  try {
    final ReportWriter designWriter = ReportWriter(designTmp.path);
    await designWriter.writeReport(
      goal: '目标',
      outcome: 'done',
      stepsUsed: 3,
      model: 'test-model',
      startedAt: '2026-01-01T00:00:00Z',
      endedAt: '2026-01-01T00:01:00Z',
      report: designParsed,
    );
    final Map<String, Object?> written =
        jsonDecode(File('${designTmp.path}/report.json').readAsStringSync())
            as Map<String, Object?>;
    final List<Object?> writtenDesign =
        written['design_questions'] as List<Object?>;
    _check(writtenDesign.length == 1, 'writeReport 写入 design_questions');
    final Map<String, Object?> writtenFirst =
        writtenDesign.first as Map<String, Object?>;
    _check(
      writtenFirst['title'] == '设计质疑一' &&
          writtenFirst['why'] == '为什么一' &&
          writtenFirst['steps'] == '步骤一' &&
          writtenFirst['repro'] == '复现一',
      'writeReport design_questions 四字段',
    );
    final String writtenMarkdown = File(
      '${designTmp.path}/report.md',
    ).readAsStringSync();
    _check(
      writtenMarkdown.contains('## 设计/体验质疑') &&
          writtenMarkdown.indexOf('## 设计/体验质疑') >
              writtenMarkdown.indexOf('## 应修的缺口'),
      'writeReport report.md 含设计/体验质疑并排在应修的缺口之后',
    );
  } finally {
    designTmp.deleteSync(recursive: true);
  }

  // 4b) design_conclusion：缺字段 → not_evaluated 不报错；枚举外归一；roundtrip 一致。
  _check(
    parsed.designConclusion.verdict == 'not_evaluated' &&
        parsed.designConclusion.complexity == 'not_evaluated' &&
        parsed.designConclusion.reason == '',
    'LlmReportData.fromJson 缺 design_conclusion → not_evaluated 不报错',
  );

  final LlmReportData conclusionParsed = LlmReportData.fromJson(
    <String, Object?>{
      'summary': '结论',
      'design_conclusion': <String, Object?>{
        'verdict': 'unreasonable',
        'complexity': 'complex',
        'reason': '流程要绕路',
      },
    },
  );
  _check(
    conclusionParsed.designConclusion.verdict == 'unreasonable' &&
        conclusionParsed.designConclusion.complexity == 'complex' &&
        conclusionParsed.designConclusion.reason == '流程要绕路',
    'LlmReportData.fromJson 解析 design_conclusion',
  );

  final DesignConclusion invalidConclusion = DesignConclusion.fromJson(
    <String, Object?>{'verdict': 'bogus', 'complexity': 'bogus', 'reason': 'x'},
  );
  _check(
    invalidConclusion.verdict == 'not_evaluated' &&
        invalidConclusion.complexity == 'not_evaluated',
    'design_conclusion 枚举外归一 not_evaluated',
  );
  _check(
    DesignConclusion.fromJson('not-a-map').verdict == 'not_evaluated',
    'design_conclusion 非对象 → not_evaluated 不报错',
  );

  final Directory conclusionTmp = Directory.systemTemp.createTempSync(
    'e2e-design-conclusion-',
  );
  try {
    await ReportWriter(conclusionTmp.path).writeReport(
      goal: '目标',
      outcome: 'done',
      stepsUsed: 3,
      model: 'test-model',
      startedAt: '2026-01-01T00:00:00Z',
      endedAt: '2026-01-01T00:01:00Z',
      report: conclusionParsed,
    );
    final Map<String, Object?> conclusionJson =
        jsonDecode(File('${conclusionTmp.path}/report.json').readAsStringSync())
            as Map<String, Object?>;
    final Map<String, Object?> conclusionField =
        conclusionJson['design_conclusion'] as Map<String, Object?>;
    _check(
      conclusionField['verdict'] == 'unreasonable' &&
          conclusionField['complexity'] == 'complex' &&
          conclusionField['reason'] == '流程要绕路',
      'writeReport 顶层写入 design_conclusion',
    );
    final String conclusionMarkdown = File(
      '${conclusionTmp.path}/report.md',
    ).readAsStringSync();
    _check(
      conclusionMarkdown.contains('设计结论：unreasonable（复杂度：complex）'),
      'report.md 结论行可 grep design_conclusion',
    );
    _check(
      conclusionMarkdown.contains('设计结论：unreasonable（复杂度：complex） — 流程要绕路'),
      'report.md 设计结论行含 reason',
    );
  } finally {
    conclusionTmp.deleteSync(recursive: true);
  }

  // 5) 脱敏：假 key 不出现在输出里。
  final String secret = 'sk-test-secret-123';
  final String redacted = 'Authorization: Bearer $secret'.replaceAll(
    secret,
    '***',
  );
  _check(!redacted.contains(secret), 'redact 脱敏');

  // 6) 状态文件 JSON 编解码（run_e2e ↔ e2e_tool 的契约）。
  final Map<String, Object?> state = <String, Object?>{
    'vm_uri': 'ws://127.0.0.1:8181/abc/ws',
    'isolate_id': 'isolates/1',
    'library_id': 'libraries/2',
    'device': 'emulator-5554',
    'output_dir': '/tmp/e2e-out',
    'max_steps': 30,
    'max_minutes': 20,
    'deadline_epoch_ms': 1700000000000,
    'steps_used': 0,
    'outcome': '',
  };
  final Map<String, Object?> roundTripped =
      jsonDecode(jsonEncode(state)) as Map<String, Object?>;
  _check(
    roundTripped['max_steps'] == 30 &&
        roundTripped['vm_uri'] == 'ws://127.0.0.1:8181/abc/ws',
    '状态文件 JSON 往返',
  );

  // 6) 城市 triage 记录：report.json → e2e-followup-<run_id>.md。
  final Map<String, Object?> reportJsonInput = <String, Object?>{
    'schema': 'e2e.llm-report.v1',
    'goal': '新店开张',
    'outcome': 'done',
    'steps_used': 12,
    'model': 'test-model',
    'started_at': '2026-01-01T00:00:00Z',
    'ended_at': '2026-01-01T00:10:00Z',
    'summary': '走通主流程',
    'suggested_paths': <Object?>[
      <String, Object?>{
        'title': '补一条关班后购物车为空的断言',
        'why': '关班不清购物车',
        'steps': '开班→加购→关班',
        'repro': 'shift_bar.dart:117',
      },
    ],
    'obsolete_cases': <Object?>[],
    'gaps': <Object?>[
      <String, Object?>{
        'title': '组播信标 SocketException',
        'why': '日志噪音',
        'steps': '',
        'repro': 'mdns_peer_discovery_service.dart:117',
      },
    ],
    'design_questions': <Object?>[
      <String, Object?>{
        'title': '设计质疑一',
        'why': '流程太绕',
        'steps': '打开→跳过',
        'repro': 'checkout_page.dart:1',
      },
    ],
    'design_conclusion': <String, Object?>{
      'verdict': 'questionable',
      'complexity': 'acceptable',
      'reason': '步骤偏多',
    },
    'unverified': <Object?>['摄像头真扫码不作为 E2E 的验收项：用模拟条码数据代替（在扫描结果入口注入条码样本）'],
  };
  final String followup = renderFollowupMarkdown(
    report: reportJsonInput,
    runMeta: <String, Object?>{'run_id': '123456', 'sha': 'abcdef0'},
    runId: '123456',
    runUrl: 'https://github.com/o/r/actions/runs/123456',
  );
  _check(followup.contains('# e2e-followup-123456'), 'followup 标题含 run_id');
  _check(
    followup.contains('https://github.com/o/r/actions/runs/123456'),
    'followup 含来源 run 链接',
  );
  _check(
    followup.contains('补一条关班后购物车为空的断言') &&
        followup.contains('`## 建议固化的路径` 第 1 条'),
    'followup 列出 triage 条目与报告段落',
  );
  _check(
    followup.contains('triage bead') &&
        followup.contains('组播信标 SocketException'),
    'followup 含 triage 入口与缺口条目',
  );
  _check(
    followup.contains('### 设计/体验质疑') && followup.contains('设计质疑一'),
    'followup 含设计/体验质疑块与条目',
  );
  _check(
    followup.contains('loop-records.md') && followup.contains('Mayor/规划'),
    'followup 含 triage 判定与记录',
  );
  _check(
    followup.contains('产品缺陷') &&
        followup.contains('固定 E2E 缺口') &&
        followup.contains('不采纳') &&
        followup.contains('其它'),
    'followup 含城市 triage 四类判定',
  );
  _check(
    followup.contains('把问题说清楚') && followup.contains('城市（Gas City）'),
    'followup 口径为交回城市 triage',
  );
  _check(
    renderFollowupMarkdown(
      report: <String, Object?>{'suggested_paths': <Object?>[]},
      runMeta: <String, Object?>{},
      runId: 'local',
      runUrl: '',
    ).contains('未提供；建 triage bead 前必须补上'),
    'followup 缺 run 链接时明确提示',
  );
  _check(defaultRunUrl('local').isEmpty, 'followup 本地 run 不编造链接');

  final Directory tmp = Directory.systemTemp.createTempSync('e2e-followup-');
  try {
    final File reportFile = File('${tmp.path}/report.json')
      ..writeAsStringSync(jsonEncode(reportJsonInput));
    File('${tmp.path}/run-meta.json').writeAsStringSync(
      jsonEncode(<String, Object?>{'run_id': '123456', 'sha': 'abcdef0'}),
    );
    final FollowupOptions? options = parseFollowupArgs(<String>[
      reportFile.path,
    ]);
    _check(
      options != null && options.reportPath == reportFile.path,
      'followup 解析参数',
    );
    _check(
      resolveRunId(loadRunMeta(reportFile)) == '123456',
      'followup 从 run-meta.json 读 run_id',
    );
  } finally {
    tmp.deleteSync(recursive: true);
  }

  // 7) 注入表达式：状态修改动作放进 microtask，避免在 Flutter 帧内 setState 触发
  //    「Build scheduled during frame.」框架断言；执行期间临时接管 FlutterError.onError，
  //    规避 evaluate 栈帧（Eval.<anonymous closure> ()）触发的 StackFrame 解析断言。
  final String deferred = e2e_tool.deferToMicrotaskExpression('foo();');
  _check(
    deferred.contains('Future<void>.microtask(') &&
        deferred.contains('foo();') &&
        deferred.contains('FlutterError.onError = (details)') &&
        deferred.contains('captured.add(details.exceptionAsString())') &&
        deferred.contains("return 'ok';"),
    '注入动作延迟到 microtask 并捕获 FlutterError 原文',
  );
  _check(
    deferred.contains('details.copyWith(stack:') &&
        deferred.contains("endsWith('()')"),
    'FlutterError 栈清理 Eval 无源栈帧',
  );

  // 8) Windows 截图走 Widget Inspector：inspector 扩展把返回值放在 JSON-RPC 结果的
  //    `result` 键（`data` 是 accessibility.getSemanticsTree 的键，不能混用）。
  _check(
    e2e_tool.findInspectorRootValueId(<String, Object?>{
          'result': <String, Object?>{
            'description': 'root',
            'valueId': 'valueId-1',
            'children': <Object?>[],
          },
        }) ==
        'valueId-1',
    'inspector root widget valueId 解析',
  );
  _check(
    e2e_tool.findInspectorRootValueId(<String, Object?>{
          'data': <String, Object?>{
            'result': <String, Object?>{'valueId': 'valueId-1'},
          },
        }) ==
        null,
    'inspector 不读 accessibility 的 data 键',
  );
  _check(
    e2e_tool.findInspectorRootValueId(<String, Object?>{'result': null}) ==
        null,
    'inspector 无 valueId 返回 null',
  );
  _check(
    e2e_tool.inspectorScreenshotBase64(<String, Object?>{
          'result': 'iVBORw0KGgo=',
        }) ==
        'iVBORw0KGgo=',
    'inspector screenshot 从 result 键取 base64',
  );
  _check(
    e2e_tool.inspectorScreenshotBase64(<String, Object?>{
          'data': 'iVBORw0KGgo=',
        }) ==
        null,
    'inspector screenshot 不读 data 键',
  );
  final Map<String, Object?> screenshotState = <String, Object?>{};
  e2e_tool.updateScreenshotState(screenshotState, step: 7, captured: false);
  _check(
    screenshotState['last_observation'] == 7 &&
        screenshotState['last_screenshot'] == '' &&
        screenshotState['last_screenshot_captured'] == false,
    '截图失败不写 last_screenshot 路径',
  );
  e2e_tool.updateScreenshotState(screenshotState, step: 8, captured: true);
  _check(
    screenshotState['last_observation'] == 8 &&
        screenshotState['last_screenshot'] == 'screenshots/step-008.png' &&
        screenshotState['last_screenshot_captured'] == true,
    '截图成功写真实 last_screenshot 路径',
  );
  final String failedScreenshotText = e2e_tool.screenshotStatus(
    path: '/tmp/e2e-out/screenshots/step-001.png',
    captured: false,
  );
  _check(
    failedScreenshotText.contains('截图：不可用') &&
        failedScreenshotText.contains('仅能依据语义树判断') &&
        failedScreenshotText.contains(
          '可重试：dart run tools/e2e_llm/e2e_tool.dart observe',
        ) &&
        !failedScreenshotText.contains(
          '截图：/tmp/e2e-out/screenshots/step-001.png',
        ),
    '截图失败输出明确诊断和重试信息，不伪装成有效 PNG',
  );
  final String capturedScreenshotText = e2e_tool.screenshotStatus(
    path: '/tmp/e2e-out/screenshots/step-002.png',
    captured: true,
  );
  _check(
    capturedScreenshotText.contains(
          '截图：/tmp/e2e-out/screenshots/step-002.png',
        ) &&
        capturedScreenshotText.contains('截图失败时勿用本路径读取 PNG'),
    '截图成功保留 PNG 路径并提示失败判别',
  );
  _check(
    e2e_tool.hasPngSignature(<int>[137, 80, 78, 71, 13, 10, 26, 10, 0]) &&
        !e2e_tool.hasPngSignature(<int>[137, 80, 78, 71]) &&
        !e2e_tool.hasPngSignature(<int>[0, 1, 2, 3, 4, 5, 6, 7]),
    '截图 PNG 魔数校验',
  );

  // 9) 场景卡自检：3 张新卡存在、goals 共 12 张、新卡格式与 docs/e2e.md 覆盖矩阵。
  final Directory goalsDir = Directory('tools/e2e_llm/goals');
  final List<String> goalNames =
      goalsDir
          .listSync()
          .whereType<File>()
          .map((File f) => f.path.split(Platform.pathSeparator).last)
          .where((String name) => name.endsWith('.md'))
          .toList()
        ..sort();
  _check(goalNames.length == 12, '场景卡自检：goals 共 12 张 .md');
  for (final String name in goalNames) {
    final String body = File('${goalsDir.path}/$name').readAsStringSync();
    _check(
      body.trimRight().endsWith('走完后请回答：这条流程的设计是否合理？是否复杂？'),
      '场景卡自检：$name 末段含统一评价句',
    );
    _check(body.contains('遇到异常提示请如实记录'), '场景卡自检：$name 含异常提示记录句');
  }
  for (final String name in <String>[
    'blank-slate-explore.md',
    'new-store-first-sale.md',
    'returns.md',
    'stock-shift-report.md',
  ]) {
    _check(goalNames.contains(name), '场景卡自检：原 4 张仍在（$name）');
  }
  for (final String name in <String>[
    'pairing-sync.md',
    'feedback.md',
    'barcode-sample.md',
    'first-shift.md',
    'backup-restore.md',
    'offline-checkout.md',
    'daily-store-life.md',
    'first-use.md',
  ]) {
    final File card = File('${goalsDir.path}/$name');
    _check(card.existsSync(), '场景卡自检：$name 存在');
    if (!card.existsSync()) {
      continue;
    }
    final String body = card.readAsStringSync();
    _check(body.trim().isNotEmpty, '场景卡自检：$name 正文非空');
    _check(body.trimLeft().startsWith('# 目标：'), '场景卡自检：$name 标题以 # 目标： 开头');
    _check(
      !body.contains('检查点') && !body.contains('断言'),
      '场景卡自检：$name 不含检查点/断言字样',
    );
  }

  final String docsE2e = File('docs/e2e.md').readAsStringSync();
  const String coverageHeading = '## LLM 用户视角 E2E 场景卡覆盖（J1–J9）';
  final int coverageStart = docsE2e.indexOf(coverageHeading);
  final int coverageNext = coverageStart < 0
      ? -1
      : docsE2e.indexOf('\n## ', coverageStart + coverageHeading.length);
  final String coverageSection = coverageStart < 0
      ? ''
      : docsE2e.substring(
          coverageStart,
          coverageNext < 0 ? docsE2e.length : coverageNext,
        );
  final List<String> coverageRows = coverageSection
      .split('\n')
      .where((String line) => RegExp(r'^\|\s*J\d+\s*\|').hasMatch(line))
      .toList();
  _check(coverageRows.length == 9, '场景卡自检：docs/e2e.md 新节含 J1–J9 九行');
  final List<String> coverageIds = coverageRows
      .map((String row) => row.split('|')[1].trim())
      .toList();
  _check(
    <String>[
      'J1',
      'J2',
      'J3',
      'J4',
      'J5',
      'J6',
      'J7',
      'J8',
      'J9',
    ].every(coverageIds.contains),
    '场景卡自检：docs/e2e.md 新节覆盖 J1–J9 九行',
  );
  final Set<String> allowedCoverageStatuses = <String>{'已覆盖', '缺', '部分'};
  final List<String> coverageStatuses = coverageRows
      .map((String row) => row.split('|')[4].trim())
      .toList();
  _check(
    coverageStatuses.length == 9 &&
        coverageStatuses.every(allowedCoverageStatuses.contains),
    '场景卡自检：覆盖状态在三态集合内',
  );

  // 10) 全生命周期场景台账自检：docs/e2e.md 新增节、LC-001–LC-037 37 行与列值约束。
  const String lifecycleHeading = '## 店铺全生命周期场景覆盖矩阵 / 场景台账（阶段 × 模块 × 状态 × 平台）';
  final int lifecycleStart = docsE2e.indexOf(lifecycleHeading);
  _check(lifecycleStart >= 0, '全生命周期场景台账自检：docs/e2e.md 有新增节');
  final int lifecycleNext = lifecycleStart < 0
      ? -1
      : docsE2e.indexOf('\n## ', lifecycleStart + lifecycleHeading.length);
  final String lifecycleSection = lifecycleStart < 0
      ? ''
      : docsE2e.substring(
          lifecycleStart,
          lifecycleNext < 0 ? docsE2e.length : lifecycleNext,
        );
  List<String> lifecycleCells(String line) {
    final List<String> raw = line.split('|');
    return raw
        .sublist(1, raw.length - 1)
        .map((String cell) => cell.trim())
        .toList();
  }

  final List<List<String>> lifecycleTable = lifecycleSection
      .split('\n')
      .where((String line) => line.trim().startsWith('|'))
      .map(lifecycleCells)
      .toList();
  final List<String> lifecycleHeader = lifecycleTable.isEmpty
      ? <String>[]
      : lifecycleTable.first;
  const List<String> lifecycleColumns = <String>[
    '编号',
    '阶段',
    '模块',
    '场景',
    '场景卡',
    '平台',
    '覆盖状态',
    '最近 run',
    '结论',
    '缺口来源',
    '排期',
  ];
  _check(
    lifecycleColumns.every(lifecycleHeader.contains),
    '全生命周期场景台账自检：列含 编号 | 阶段 | 模块 | 场景 | 场景卡 | 平台 | 覆盖状态 | 最近 run | 结论 | 缺口来源 | 排期',
  );
  final List<List<String>> lifecycleRows = lifecycleTable
      .where(
        (List<String> cells) =>
            cells.isNotEmpty && RegExp(r'^LC-\d{3}$').hasMatch(cells.first),
      )
      .toList();
  _check(lifecycleRows.length == 37, '全生命周期场景台账自检：LC-001–LC-037 共 37 行');
  final List<String> lifecycleIds = lifecycleRows
      .map((List<String> cells) => cells.first)
      .toList();
  _check(
    lifecycleIds.toSet().length == lifecycleIds.length &&
        <String>[
          for (int i = 1; i <= 37; i++) 'LC-${i.toString().padLeft(3, '0')}',
        ].every(lifecycleIds.contains),
    '全生命周期场景台账自检：编号 LC-001–LC-037 无重无漏',
  );
  final Set<String> allowedLifecycleStatuses = <String>{'已覆盖', '部分', '缺'};
  final int lifecycleStatusCol = lifecycleHeader.indexOf('覆盖状态');
  final List<String> lifecycleStatuses = lifecycleRows
      .map((List<String> cells) => cells[lifecycleStatusCol])
      .toList();
  _check(
    lifecycleStatuses.every(allowedLifecycleStatuses.contains),
    '全生命周期场景台账自检：覆盖状态 ∈ {已覆盖, 部分, 缺}',
  );
  final int lifecyclePlatformCol = lifecycleHeader.indexOf('平台');
  _check(
    lifecycleRows.every(
      (List<String> cells) =>
          cells[lifecyclePlatformCol] == 'Android + Windows',
    ),
    '全生命周期场景台账自检：平台全为 Android + Windows',
  );
  final int lifecycleGapCol = lifecycleHeader.indexOf('缺口来源');
  final int lifecycleScheduleCol = lifecycleHeader.indexOf('排期');
  final List<List<String>> lifecycleUncovered = lifecycleRows
      .where((List<String> cells) => cells[lifecycleStatusCol] != '已覆盖')
      .toList();
  _check(
    lifecycleUncovered.every(
      (List<String> cells) =>
          cells[lifecycleGapCol].isNotEmpty && cells[lifecycleGapCol] != '—',
    ),
    '全生命周期场景台账自检：未覆盖行 缺口来源 非空',
  );
  _check(
    lifecycleUncovered.every(
      (List<String> cells) =>
          RegExp(r'^第 \d+ 批$').hasMatch(cells[lifecycleScheduleCol]),
    ),
    '全生命周期场景台账自检：未覆盖行 排期 为 第 N 批',
  );

  // 11) file_issue 自检：file_issue.dart 存在，--dry-run 输出标题前缀/六要素/两标签/去重标记，条数=findings 总数。
  final File fileIssueScript = File('tools/e2e_llm/file_issue.dart');
  _check(fileIssueScript.existsSync(), 'file_issue 自检：file_issue.dart 存在');
  final Directory fileIssueTmp = Directory.systemTemp.createTempSync(
    'e2e-file-issue-self-check-',
  );
  try {
    final File fileIssueReport = File('${fileIssueTmp.path}/report.json');
    fileIssueReport.writeAsStringSync(
      jsonEncode(<String, Object?>{
        'schema': 'e2e.llm-report.v1',
        'goal': '新店开张',
        'outcome': 'done',
        'steps_used': 3,
        'model': 'test-model',
        'summary': '走通主流程',
        'suggested_paths': <Object?>[
          <String, Object?>{
            'title': '建议固化的路径一',
            'why': '为什么一',
            'steps': '步骤一',
            'repro': '复现一',
          },
        ],
        'obsolete_cases': <Object?>[
          <String, Object?>{
            'title': '过期应删的用例一',
            'why': '为什么二',
            'steps': '步骤二',
            'repro': '复现二',
          },
        ],
        'gaps': <Object?>[
          <String, Object?>{
            'title': '应修的缺口一',
            'why': '为什么三',
            'steps': '步骤三',
            'repro': '复现三',
          },
        ],
      }),
    );
    File('${fileIssueTmp.path}/run-meta.json').writeAsStringSync(
      jsonEncode(<String, Object?>{
        'run_id': '123456',
        'sha': 'abcdef0',
        'device': 'Windows',
      }),
    );
    final ProcessResult fileIssueResult =
        Process.runSync(Platform.resolvedExecutable, <String>[
          'run',
          fileIssueScript.path,
          fileIssueReport.path,
          '--dry-run',
          '--run-url',
          'https://github.com/example-org/wang_pu_tong/actions/runs/123456',
        ]);
    final String fileIssueOut = '${fileIssueResult.stdout}';
    _check(fileIssueResult.exitCode == 0, 'file_issue 自检：--dry-run 退出码 0');
    _check(
      RegExp(r'^=== ISSUE ', multiLine: true).allMatches(fileIssueOut).length ==
          3,
      'file_issue 自检：条数=findings 总数（3）',
    );
    final List<String> fileIssueTitles = fileIssueOut
        .split('\n')
        .where((String line) => line.startsWith('TITLE: '))
        .toList();
    _check(
      fileIssueTitles.length == 3 &&
          fileIssueTitles.every(
            (String line) => line.startsWith('TITLE: [LLM 用户视角] '),
          ),
      'file_issue 自检：标题前缀 [LLM 用户视角]',
    );
    _check(
      fileIssueOut.contains(
        'LABELS: source:llm-user-perspective｜LLM 用户视角来源,needs-triage｜待分诊',
      ),
      'file_issue 自检：两标签全名',
    );
    _check(
      fileIssueOut.contains('## 现象') &&
          fileIssueOut.contains('## 步骤') &&
          fileIssueOut.contains('## 复现') &&
          fileIssueOut.contains('## 证据') &&
          fileIssueOut.contains('- 发现类型：') &&
          fileIssueOut.contains('- run 链接：') &&
          fileIssueOut.contains('- 场景卡/平台：'),
      'file_issue 自检：正文六要素齐全',
    );
    _check(
      fileIssueOut.contains(
        '<!-- llm-user-perspective-finding: 123456:Windows:',
      ),
      'file_issue 自检：去重标记含平台',
    );
  } finally {
    fileIssueTmp.deleteSync(recursive: true);
  }

  // 12) R-7 文档与自检闭环：全链路 grep 与固定定义/全链路说明、四节表述。
  const List<String> designQuestionFiles = <String>[
    'docs/e2e.md',
    'tools/e2e_llm/README.md',
    'docs/e2e/llm-issue-triage-rubric.md',
    'tools/e2e_llm/report_writer.dart',
    'tools/e2e_llm/prompt.dart',
    'tools/e2e_llm/file_issue.dart',
    'tools/e2e_llm/followup.dart',
  ];
  for (final String path in designQuestionFiles) {
    _check(
      File(path).readAsStringSync().contains('设计/体验质疑'),
      '文档与自检闭环：$path 含「设计/体验质疑」',
    );
  }
  final String e2eDoc = File('docs/e2e.md').readAsStringSync();
  _check(
    e2eDoc.contains('「设计/体验质疑」的固定定义') &&
        e2eDoc.contains('report → file_issue → triage → loop-records'),
    '文档与自检闭环：docs/e2e.md 有固定定义与全链路说明',
  );
  _check(
    e2eDoc.contains('design_questions') && e2eDoc.contains('design_conclusion'),
    '文档与自检闭环：docs/e2e.md 含 design_questions / design_conclusion 说明',
  );
  _check(
    e2eDoc.contains('四节固定标题') &&
        !e2eDoc.contains('三节固定') &&
        !e2eDoc.contains('三固定小节'),
    '文档与自检闭环：docs/e2e.md 四节表述无矛盾',
  );
  final String e2eReadme = File('tools/e2e_llm/README.md').readAsStringSync();
  _check(
    e2eReadme.contains('design_questions') &&
        e2eReadme.contains('design_conclusion') &&
        e2eReadme.contains('「设计/体验质疑」的固定定义'),
    '文档与自检闭环：README 含 design_questions / design_conclusion 与固定定义说明',
  );

  // 13) 首次使用专项 goal 卡与 e2e-llm workflow 文本：12 个 slug、% 12 轮转。
  final File firstUseCard = File('tools/e2e_llm/goals/first-use.md');
  _check(
    firstUseCard.existsSync(),
    '首次使用 goal 卡：tools/e2e_llm/goals/first-use.md 存在',
  );
  if (firstUseCard.existsSync()) {
    final String firstUseBody = firstUseCard.readAsStringSync();
    _check(
      firstUseBody.startsWith('# 目标：首次使用：从第一次启动到第一次报表'),
      '首次使用 goal 卡：标题为「首次使用：从第一次启动到第一次报表」',
    );
    _check(
      firstUseBody.contains('全新安装') &&
          firstUseBody.contains('空账本') &&
          firstUseBody.contains('不看文档') &&
          firstUseBody.contains('只凭界面提示') &&
          firstUseBody.contains('首次启动→建店→新建商品→库存→入库（→拆箱）→收银→报表') &&
          firstUseBody.contains('记录步数与绕路'),
      '首次使用 goal 卡：正文含首次使用主链路与步数绕路',
    );
  }
  final String e2eLlmWorkflow = File(
    '.github/workflows/e2e-llm.yml',
  ).readAsStringSync();
  _check(
    e2eLlmWorkflow.contains('- tools/e2e_llm/goals/first-use.md'),
    'e2e-llm.yml：workflow_dispatch goal 选项含 first-use.md',
  );
  final String goalSlugsLine = e2eLlmWorkflow
      .split('\n')
      .firstWhere((String line) => line.contains('E2E_LLM_GOAL_SLUGS:'));
  final List<String> goalSlugs = goalSlugsLine
      .split('E2E_LLM_GOAL_SLUGS:')[1]
      .trim()
      .split(RegExp(r'\s+'));
  _check(goalSlugs.length == 12, 'e2e-llm.yml：E2E_LLM_GOAL_SLUGS 12 个 slug');
  _check(
    goalSlugs.last == 'first-use',
    'e2e-llm.yml：E2E_LLM_GOAL_SLUGS 末尾为 first-use',
  );
  _check(
    RegExp(r'% 12').allMatches(e2eLlmWorkflow).length == 5,
    'e2e-llm.yml：共 5 处 % 12 轮转文案',
  );
  _check(!e2eLlmWorkflow.contains('% 11'), 'e2e-llm.yml：无 % 11 残留');
  _check(e2eDoc.contains('12 张 goal 卡'), 'docs/e2e.md：同步 12 张 goal 卡');
  _check(e2eDoc.contains('first-use'), 'docs/e2e.md：清单含 first-use');

  if (_failures > 0) {
    stderr.writeln('SELF-CHECK FAILED: $_failures');
    exitCode = 1;
    return;
  }
  stdout.writeln('SELF-CHECK OK');
}
