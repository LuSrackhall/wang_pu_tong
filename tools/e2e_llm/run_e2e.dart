// CLI 驱动的 LLM 用户视角 E2E 入口。
//
// 不在 Dart 里自写 LLM 调度循环：本文件只做环境编排——
//   启动 flutter run --machine 拿 VM Service 地址 → 写 e2e_tool 状态文件 →
//   用非交互模式跑 Claude Code CLI（claude -p，首选）或 Codex CLI（codex exec）→
//   把 CLI 写下的 trajectory / report.agent.json 汇总成 report.md / report.json / run-meta.json。
// CLI 自己用 Bash 调 tools/e2e_llm/e2e_tool.dart 读语义树与截图、做点击/文本注入。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'prompt.dart';
import 'report_writer.dart';
import 'vm_service_client.dart';

const String _usage = '''
用法: dart run tools/e2e_llm/run_e2e.dart [选项]

  --goal <文字>         走查目标（默认「新店开张：从首次启动到第一笔收银」）
  --max-steps <n>       最大步数（默认 30）
  --max-minutes <n>     最大时长分钟（默认 20）
  --output-dir <dir>    产物目录（默认 e2e-artifacts/llm/run）
  --device <id>         设备 id：Android 设备 id 或 windows（默认 emulator-5554，仅 Android）
  --app-dir <dir>       Flutter 应用目录（默认 apps/pos_app）
  --agent-cli <name>    claude（默认，Claude Code CLI）或 codex（Codex CLI）
  --vm-uri <ws://...>   已有的 VM Service 地址（给了就不再启动 flutter run）
  --help                显示本帮助

环境变量: LLM_E2E_API_KEY、LLM_E2E_BASE_URL、LLM_E2E_MODEL、LLM_E2E_AGENT_CLI
''';

const String defaultGoal = '新店开张：从首次启动到第一笔收银';

class AgentConfig {
  AgentConfig({
    required this.goal,
    required this.maxSteps,
    required this.maxMinutes,
    required this.outputDir,
    required this.device,
    required this.appDir,
    required this.vmUri,
    required this.agentCli,
  });

  final String goal;
  final int maxSteps;
  final int maxMinutes;
  final String outputDir;
  final String device;
  final String appDir;
  final String vmUri;
  final String agentCli;
}

AgentConfig? parseArgs(List<String> args) {
  String goal = '';
  int maxSteps = 30;
  int maxMinutes = 20;
  String outputDir = 'e2e-artifacts/llm/run';
  String device = 'emulator-5554';
  String appDir = 'apps/pos_app';
  String vmUri = '';
  String agentCli = Platform.environment['LLM_E2E_AGENT_CLI'] ?? 'claude';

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
    if (arg == '--goal') {
      goal = valueAt(i) ?? '';
      i++;
    } else if (arg == '--max-steps') {
      maxSteps = int.tryParse(valueAt(i) ?? '') ?? maxSteps;
      i++;
    } else if (arg == '--max-minutes') {
      maxMinutes = int.tryParse(valueAt(i) ?? '') ?? maxMinutes;
      i++;
    } else if (arg == '--output-dir') {
      outputDir = valueAt(i) ?? outputDir;
      i++;
    } else if (arg == '--device') {
      device = valueAt(i) ?? device;
      i++;
    } else if (arg == '--app-dir') {
      appDir = valueAt(i) ?? appDir;
      i++;
    } else if (arg == '--agent-cli') {
      agentCli = valueAt(i) ?? agentCli;
      i++;
    } else if (arg == '--vm-uri') {
      vmUri = valueAt(i) ?? '';
      i++;
    } else {
      stderr.writeln('未知参数：$arg');
      return null;
    }
  }
  if (goal.isEmpty) {
    goal = defaultGoal;
  }
  // goal 也可以是一个 goals/*.md 文件路径
  if (!goal.contains('\n') && goal.length < 260) {
    final File candidate = File(goal);
    if (candidate.existsSync()) {
      goal = candidate.readAsStringSync().trim();
    }
  }
  return AgentConfig(
    goal: goal,
    maxSteps: maxSteps,
    maxMinutes: maxMinutes,
    outputDir: outputDir,
    device: device,
    appDir: appDir,
    vmUri: vmUri,
    agentCli: agentCli,
  );
}

/// 简单日志器：所有输出都先经过 key 的脱敏（绝不打印 key）。
class AgentLogger {
  AgentLogger({required this.file, required this.secret});

  final File file;
  final String secret;

  String redact(String text) {
    if (secret.isEmpty) {
      return text;
    }
    return text.replaceAll(secret, '***');
  }

  void log(String message) {
    final String line =
        '${DateTime.now().toUtc().toIso8601String()} ${redact(message)}';
    stdout.writeln(line);
    try {
      file.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    } on FileSystemException {
      // 日志文件写失败不影响主流程
    }
  }
}

/// 启动 `flutter run -d <device> --machine` 并解析 app.debugPort 的 wsUri。
class FlutterRunSession {
  FlutterRunSession._(this._process, this._logger);

  final Process _process;
  final AgentLogger _logger;
  final Completer<String> _vmUri = Completer<String>();

  static Future<FlutterRunSession> start({
    required String appDir,
    required String device,
    required AgentLogger logger,
  }) async {
    final Process process = await Process.start(
      'flutter',
      <String>['run', '--machine', '-d', device, '--no-pub'],
      workingDirectory: appDir,
      runInShell: Platform.isWindows,
    );
    final FlutterRunSession session = FlutterRunSession._(process, logger);
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(session._onStdoutLine);
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((String line) => logger.log('[flutter:stderr] $line'));
    unawaited(
      process.exitCode.then((int code) {
        if (!session._vmUri.isCompleted) {
          session._vmUri.completeError(
            StateError('flutter run 提前退出（exit $code）'),
          );
        }
      }),
    );
    return session;
  }

  void _onStdoutLine(String line) {
    final String trimmed = line.trim();
    if (trimmed.isEmpty) {
      return;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      _logger.log('[flutter] $trimmed');
      return;
    }
    if (decoded is List<Object?> &&
        decoded.length == 1 &&
        decoded.first is Map<String, Object?>) {
      final Map<String, Object?> event = decoded.first as Map<String, Object?>;
      final Object? name = event['event'];
      final Object? rawParams = event['params'];
      final Map<String, Object?> params = rawParams is Map<String, Object?>
          ? rawParams
          : <String, Object?>{};
      if (name == 'app.debugPort') {
        final Object? wsUri = params['wsUri'];
        if (wsUri is String && wsUri.isNotEmpty && !_vmUri.isCompleted) {
          _logger.log('flutter run 已给出 VM Service 地址');
          _vmUri.complete(wsUri);
        }
      } else if (name == 'app.log') {
        final Object? log = params['log'];
        if (log is String && log.isNotEmpty) {
          _logger.log('[app.log] $log');
        }
      } else if (name == 'app.stop' || name == 'daemon.missing') {
        if (!_vmUri.isCompleted) {
          _vmUri.completeError(StateError('flutter run 上报 $name'));
        }
      }
      return;
    }
    if (decoded is Map<String, Object?>) {
      // JSON-RPC 响应或 app.progress 等其它机器消息：忽略
      return;
    }
    _logger.log('[flutter] $trimmed');
  }

  Future<String> waitForVmUri(Duration timeout) async {
    return _vmUri.future.timeout(
      timeout,
      onTimeout: () =>
          throw TimeoutException('等待 flutter run 的 VM Service 地址超时'),
    );
  }

  Future<void> stop() async {
    if (Platform.isWindows) {
      // Windows 的 flutter 是 .bat，runInShell 起的是 cmd 外壳：只 kill 外壳会留下
      // dart/pos_app 子进程占着 stdout 管道，run_e2e 进程永不退出（30 分钟 step 超时）。
      await Process.run('taskkill', <String>[
        '/PID',
        '${_process.pid}',
        '/T',
        '/F',
      ]);
    } else {
      _process.kill(ProcessSignal.sigterm);
    }
    try {
      await _process.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      _process.kill(ProcessSignal.sigkill);
    }
  }
}

/// 连上 VM Service，返回 isolate / library 标识。
class VmTarget {
  VmTarget({
    required this.wsUri,
    required this.isolateId,
    required this.libraryId,
  });

  final String wsUri;
  final String isolateId;
  final String libraryId;
}

Future<VmTarget> _resolveVmTarget(String wsUri) async {
  final VmServiceClient client = await VmServiceClient.connect(wsUri);
  try {
    final Map<String, Object?> vm = await client.call('getVM');
    final String isolateId = firstIsolateId(vm);
    final Map<String, Object?> isolate = await client.call(
      'getIsolate',
      <String, Object?>{'isolateId': isolateId},
    );
    final String libraryId = findEvaluationLibraryId(isolate);
    await client.call(
      'ext.flutter.accessibility.enableSemantics',
      <String, Object?>{'isolateId': isolateId},
    );
    return VmTarget(wsUri: wsUri, isolateId: isolateId, libraryId: libraryId);
  } finally {
    await client.close();
  }
}

/// 构造 Claude Code CLI 的启动参数。
///
/// Windows 的 Process.start 走 runInShell（cmd.exe）时，多行 prompt 的换行与引号
/// 会把其后的 --permission-mode / --allowedTools 等参数整段截掉；promptViaStdin
/// 为 true 时不把 prompt 放进命令行（`claude -p` 会从 stdin 读）。
List<String> buildClaudeArgs(String prompt, {required bool promptViaStdin}) {
  return <String>[
    'claude',
    '-p',
    if (!promptViaStdin) prompt,
    '--output-format',
    'stream-json',
    '--verbose',
    '--permission-mode',
    'acceptEdits',
    // 无人值守：任何会弹审批的动作直接拒绝，避免挂在 CI 上。
    '--permission-prompts',
    'none',
    // --allowedTools 只传一次（多个值）：重复传可能互相覆盖。
    // Bash 前缀规则是 `Bash(...:*)`（冒号 + *），空格 + * 匹配不到。
    '--allowedTools',
    'Bash(dart run tools/e2e_llm/e2e_tool.dart:*)',
    'Read',
    'Write',
  ];
}

/// 运行 agent CLI。返回 CLI 的退出码。
Future<int> _runAgentCli({
  required AgentConfig config,
  required String prompt,
  required String stateFile,
  required AgentLogger logger,
  required Map<String, String> extraEnv,
}) async {
  final List<String> command;
  final bool promptViaStdin = config.agentCli != 'codex' && Platform.isWindows;
  if (config.agentCli == 'codex') {
    command = <String>[
      'codex',
      'exec',
      '--skip-git-repo-check',
      // CI 无人值守：给 workspace 写权限以便 Write report.agent.json，不请求审批。
      '--sandbox',
      'workspace-write',
      '--json',
      prompt,
    ];
  } else {
    command = buildClaudeArgs(prompt, promptViaStdin: promptViaStdin);
  }
  logger.log(
    '启动 agent CLI（${config.agentCli}），预算 ${config.maxSteps} 步 / ${config.maxMinutes} 分钟',
  );
  final Process process = await Process.start(
    command.first,
    command.sublist(1),
    environment: <String, String>{
      ...Platform.environment,
      'E2E_LLM_STATE_FILE': stateFile,
      ...extraEnv,
    },
    runInShell: Platform.isWindows,
  );
  if (promptViaStdin) {
    process.stdin.add(utf8.encode(prompt));
    await process.stdin.close();
  }
  process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((String line) => logger.log('[agent] $line'));
  process.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((String line) => logger.log('[agent:stderr] $line'));
  return process.exitCode;
}

int _intOf(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value is String ? value : '') ?? 0;
}

String _stringOf(Object? value) => value is String ? value : '';

/// 读 CLI 最终报告；缺失或格式错误时返回 null。
LlmReportData? _readAgentReport(String outDir, AgentLogger logger) {
  final File file = File('$outDir/report.agent.json');
  if (!file.existsSync()) {
    logger.log('未找到 report.agent.json（agent 未写最终报告）');
    return null;
  }
  try {
    final Object? decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map<String, Object?>) {
      logger.log('report.agent.json 不是 JSON 对象');
      return null;
    }
    return LlmReportData.fromJson(decoded);
  } catch (error) {
    logger.log('解析 report.agent.json 失败：$error');
    return null;
  }
}

Future<int> runE2E(AgentConfig config) async {
  final String apiKey = Platform.environment['LLM_E2E_API_KEY'] ?? '';
  final String baseUrl = Platform.environment['LLM_E2E_BASE_URL'] ?? '';
  final String model = Platform.environment['LLM_E2E_MODEL'] ?? '';

  final Directory outDir = Directory(config.outputDir);
  await outDir.create(recursive: true);
  await Directory('${outDir.path}/logs').create(recursive: true);
  await Directory('${outDir.path}/screenshots').create(recursive: true);

  final String startedAt = DateTime.now().toUtc().toIso8601String();
  final File logFile = File('${outDir.path}/logs/run.log');
  final AgentLogger logger = AgentLogger(file: logFile, secret: apiKey);
  final ReportWriter writer = ReportWriter(outDir.path);
  final String runId = Platform.environment['GITHUB_RUN_ID'] ?? 'local';
  final String sha = Platform.environment['GITHUB_SHA'] ?? '';
  final String modelName = model.isEmpty ? config.agentCli : model;

  final List<String> missingConfig = <String>[
    if (apiKey.isEmpty) 'LLM_E2E_API_KEY',
    if (baseUrl.isEmpty) 'LLM_E2E_BASE_URL',
    if (model.isEmpty) 'LLM_E2E_MODEL',
  ];
  if (missingConfig.isNotEmpty) {
    logger.log('模型配置缺失：${missingConfig.join('、')}（本次走查未执行，未打印任何凭据）');
    await writer.writeReport(
      goal: config.goal,
      outcome: '配置缺失，未执行',
      stepsUsed: 0,
      model: modelName,
      startedAt: startedAt,
      endedAt: DateTime.now().toUtc().toIso8601String(),
      report: LlmReportData(
        summary: '模型配置缺失：${missingConfig.join('、')}，未执行走查。',
        suggestedPaths: <ReportFinding>[],
        obsoleteCases: <ReportFinding>[],
        gaps: <ReportFinding>[],
      ),
    );
    await writer.writeRunMeta(<String, Object?>{
      'run_id': runId,
      'sha': sha,
      'model': modelName,
      'agent_cli': config.agentCli,
      'device': config.device == 'windows' ? 'Windows' : 'Android',
      'goal': config.goal,
      'started_at': startedAt,
      'ended_at': DateTime.now().toUtc().toIso8601String(),
      'steps_used': 0,
      'outcome': 'config-missing',
    });
    return 2;
  }

  FlutterRunSession? session;
  final Stopwatch clock = Stopwatch()..start();
  int stepsUsed = 0;
  String outcome = 'max_steps';
  LlmReportData? report;

  try {
    String wsUri = config.vmUri;
    if (wsUri.isEmpty) {
      logger.log('启动 flutter run --machine（device=${config.device}）');
      session = await FlutterRunSession.start(
        appDir: config.appDir,
        device: config.device,
        logger: logger,
      );
      wsUri = await session.waitForVmUri(const Duration(minutes: 15));
    }
    final VmTarget target = await _resolveVmTarget(wsUri);

    final String stateFile = '${outDir.path}/state.json';
    final int deadlineEpochMs = DateTime.now()
        .add(Duration(minutes: config.maxMinutes))
        .millisecondsSinceEpoch;
    await File(stateFile).writeAsString(
      jsonEncode(<String, Object?>{
        'vm_uri': target.wsUri,
        'isolate_id': target.isolateId,
        'library_id': target.libraryId,
        'device': config.device,
        'output_dir': outDir.absolute.path,
        'max_steps': config.maxSteps,
        'max_minutes': config.maxMinutes,
        'deadline_epoch_ms': deadlineEpochMs,
        'steps_used': 0,
        'last_observation': 0,
        'last_screenshot': '',
        'last_screenshot_captured': false,
        'last_result': '',
        'outcome': '',
      }),
    );

    final String prompt = buildCliPrompt(
      goal: config.goal,
      maxSteps: config.maxSteps,
      maxMinutes: config.maxMinutes,
      outputDir: outDir.absolute.path,
      platformLabel: config.device == 'windows' ? 'Windows 电脑' : 'Android 手机',
    );

    final int cliExit = await _runAgentCli(
      config: config,
      prompt: prompt,
      stateFile: stateFile,
      logger: logger,
      extraEnv: <String, String>{
        'ANTHROPIC_API_KEY': apiKey,
        if (baseUrl.isNotEmpty) 'ANTHROPIC_BASE_URL': baseUrl,
        if (model.isNotEmpty) 'ANTHROPIC_MODEL': model,
        'OPENAI_API_KEY': apiKey,
        if (baseUrl.isNotEmpty) 'OPENAI_BASE_URL': baseUrl,
        if (model.isNotEmpty) 'OPENAI_MODEL': model,
      },
    );
    logger.log('agent CLI 退出码：$cliExit');

    final Map<String, Object?> state =
        jsonDecode(File(stateFile).readAsStringSync()) as Map<String, Object?>;
    stepsUsed = _intOf(state['steps_used']);
    final String stateOutcome = _stringOf(state['outcome']);
    if (stateOutcome.isNotEmpty) {
      outcome = stateOutcome;
    } else if (stepsUsed >= config.maxSteps) {
      outcome = 'max_steps';
    } else if (DateTime.now().millisecondsSinceEpoch >=
        _intOf(state['deadline_epoch_ms'])) {
      outcome = 'max_minutes';
    } else if (cliExit != 0) {
      outcome = 'agent_error';
    } else {
      outcome = 'agent_finished';
    }

    report = _readAgentReport(outDir.path, logger);
    final LlmReportData finalReport =
        report ??
        LlmReportData(
          summary: 'agent 未写 report.agent.json，报告内容缺失（见日志与轨迹）。',
          suggestedPaths: <ReportFinding>[],
          obsoleteCases: <ReportFinding>[],
          gaps: <ReportFinding>[],
        );

    final String endedAt = DateTime.now().toUtc().toIso8601String();
    await writer.writeReport(
      goal: config.goal,
      outcome: outcome,
      stepsUsed: stepsUsed,
      model: modelName,
      startedAt: startedAt,
      endedAt: endedAt,
      report: finalReport,
    );
    await writer.writeRunMeta(<String, Object?>{
      'run_id': runId,
      'sha': sha,
      'model': modelName,
      'agent_cli': config.agentCli,
      'device': config.device == 'windows' ? 'Windows' : 'Android',
      'goal': config.goal,
      'started_at': startedAt,
      'ended_at': endedAt,
      'steps_used': stepsUsed,
      'outcome': outcome,
    });

    return (outcome == 'agent_error') ? 1 : 0;
  } catch (error) {
    logger.log('走查异常：$error');
    await writer.writeReport(
      goal: config.goal,
      outcome: 'error',
      stepsUsed: stepsUsed,
      model: modelName,
      startedAt: startedAt,
      endedAt: DateTime.now().toUtc().toIso8601String(),
      report: LlmReportData(
        summary: '走查异常：$error',
        suggestedPaths: <ReportFinding>[],
        obsoleteCases: <ReportFinding>[],
        gaps: <ReportFinding>[],
      ),
    );
    await writer.writeRunMeta(<String, Object?>{
      'run_id': runId,
      'sha': sha,
      'model': modelName,
      'agent_cli': config.agentCli,
      'device': config.device == 'windows' ? 'Windows' : 'Android',
      'goal': config.goal,
      'started_at': startedAt,
      'ended_at': DateTime.now().toUtc().toIso8601String(),
      'steps_used': stepsUsed,
      'outcome': 'error',
    });
    return 1;
  } finally {
    if (session != null) {
      await session.stop();
    }
    clock.stop();
  }
}

Future<void> main(List<String> arguments) async {
  final AgentConfig? config = parseArgs(arguments);
  if (config == null) {
    if (arguments.contains('--help') || arguments.contains('-h')) {
      return;
    }
    exitCode = 2;
    return;
  }
  exitCode = await runE2E(config);
  // 残留子进程持有 stdout 管道时事件循环不会空，主动退出保证失败即退、不挂到 step 超时。
  await stdout.flush();
  await stderr.flush();
  exit(exitCode);
}
