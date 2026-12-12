import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:ledger_core/ledger_core.dart';

/// 模拟器 CLI 的解析结果。
class SimulatorCliOptions {
  int seeds = 1;
  bool seedsWasSet = false;
  int seedBase = 1;
  int? deviceCount;
  int? durationMs;
  bool verbose = false;
  bool json = false;
  bool minimize = true;
  bool smoke = false;
  bool long = false;
  bool seedRandom = false;
  bool help = false;
  String? reportPath;
  String? failureSeedDir;
  String? planPath;

  /// 调试用：在其他设备导入时丢弃来自该设备的事件，用于验证失败
  /// 定位与场景最小化输出。
  String? dropImportsFromDevice;
}

/// 解析命令行参数；非法参数抛出 [FormatException]。
SimulatorCliOptions parseSimulatorArgs(List<String> args) {
  final options = SimulatorCliOptions();
  for (var index = 0; index < args.length; index++) {
    final arg = args[index];
    String valueOf(String name) {
      if (index + 1 >= args.length) {
        throw FormatException('$name requires a value');
      }
      index++;
      return args[index];
    }

    switch (arg) {
      case '--seeds':
        options.seeds = int.parse(valueOf('--seeds'));
        options.seedsWasSet = true;
      case '--seed-base':
        options.seedBase = int.parse(valueOf('--seed-base'));
      case '--devices':
        options.deviceCount = int.parse(valueOf('--devices'));
      case '--duration':
        options.durationMs = int.parse(valueOf('--duration')) * 1000;
      case '--report':
        options.reportPath = valueOf('--report');
      case '--failure-seed-dir':
        options.failureSeedDir = valueOf('--failure-seed-dir');
      case '--plan':
        options.planPath = valueOf('--plan');
      case '--inject-drop-imports':
        options.dropImportsFromDevice = valueOf('--inject-drop-imports');
      case '--smoke':
        options.smoke = true;
      case '--long':
        options.long = true;
      case '--seed-random':
        options.seedRandom = true;
      case '--verbose':
        options.verbose = true;
      case '--json':
        options.json = true;
      case '--no-minimize':
        options.minimize = false;
      case '--help' || '-h':
        options.help = true;
      default:
        throw FormatException('unknown argument: $arg');
    }
  }
  if (options.seeds < 1) {
    throw const FormatException('--seeds must be positive');
  }
  final deviceCount = options.deviceCount;
  if (deviceCount != null && (deviceCount < 2 || deviceCount > 5)) {
    throw const FormatException('--devices must be between 2 and 5');
  }
  return options;
}

/// 执行模拟器 CLI，返回进程退出码（0 全部通过，1 有失败，2 参数错误）。
Future<int> runSimulatorCli(
  List<String> args, {
  StringSink? stdoutSink,
  StringSink? stderrSink,
}) async {
  final out = stdoutSink ?? stdout;
  final err = stderrSink ?? stderr;
  SimulatorCliOptions options;
  try {
    options = parseSimulatorArgs(args);
  } on FormatException catch (error) {
    err.writeln('参数错误：${error.message}');
    err.writeln(usageText);
    return 2;
  }
  if (options.help) {
    out.writeln(usageText);
    return 0;
  }

  if (options.planPath != null) {
    return _runPlanFile(options, out, err);
  }

  final runner = SimulationRunner(options: _simulationOptions(options));
  final seeds = _resolveSeeds(options);
  var failed = 0;
  final reports = <SimulationReport>[];
  final startedAt = DateTime.now();
  for (final seed in seeds) {
    final plan = SimulationPlanGenerator.generate(
      seed: seed,
      deviceCount: options.deviceCount,
      durationMs: options.smoke ? 8000 : options.durationMs,
    );
    final report = runner.run(plan);
    reports.add(report);
    if (!report.passed) {
      failed++;
    }
    if (options.json) {
      out.writeln(jsonEncode(report.toJson()));
    } else {
      out.writeln(_formatSummaryLine(report));
    }
    if (options.verbose || !report.passed) {
      _printReportDetails(report, out);
    }
    if (!report.passed) {
      await _writeFailureArtifacts(options, report, plan, out, err);
      if (options.long) {
        break;
      }
    }
  }
  final elapsed = DateTime.now().difference(startedAt);

  if (!options.json) {
    out.writeln(
      '总共 ${reports.length} 个 seed：通过 ${reports.length - failed}，失败 $failed，'
      '耗时 ${(elapsed.inMilliseconds / 1000).toStringAsFixed(2)}s',
    );
  }

  if (options.reportPath != null) {
    await _writeAggregateReport(options, reports, failed, out, err);
  }
  return failed == 0 ? 0 : 1;
}

SimulationOptions _simulationOptions(SimulatorCliOptions options) {
  final dropDevice = options.dropImportsFromDevice;
  return SimulationOptions(
    minimizeFailures: options.minimize,
    hooks: dropDevice == null
        ? const SimulationHooks()
        : SimulationHooks(
            acceptImportedEvent: (device, event) =>
                event.deviceId != dropDevice || device.deviceId == dropDevice,
          ),
  );
}

List<int> _resolveSeeds(SimulatorCliOptions options) {
  if (options.smoke) {
    return <int>[1, 2, 3];
  }
  if (options.seedRandom) {
    final count = options.seedsWasSet ? options.seeds : (options.long ? 3 : 1);
    final generator = math.Random(DateTime.now().microsecondsSinceEpoch);
    return <int>{
      for (var index = 0; index < count; index++) generator.nextInt(1 << 31),
    }.toList(growable: false);
  }
  final count = options.seedsWasSet ? options.seeds : 1;
  return <int>[
    for (var index = 0; index < count; index++) options.seedBase + index,
  ];
}

String _formatSummaryLine(SimulationReport report) {
  final nonEmptyDifferences = report.preConvergenceDifferences
      .where((difference) => !difference.isEmpty)
      .length;
  final status = report.passed ? 'PASS' : 'FAIL';
  return 'seed=${report.seed} devices=${report.deviceCount} '
      'actions=${report.stats.plannedActions} '
      'events=${report.devices.isEmpty ? 0 : report.devices.first.eventCount} '
      'messages=${report.networkStats.sent} '
      'dropped=${report.networkStats.droppedLoss + report.networkStats.droppedPartition + report.networkStats.droppedReceiverDown} '
      'duplicated=${report.networkStats.duplicated} '
      'pre_diff_pairs=$nonEmptyDifferences result=$status';
}

void _printReportDetails(SimulationReport report, StringSink out) {
  out.writeln('  -- 操作日志 (${report.operationLog.length} 条) --');
  for (final entry in report.operationLog) {
    out.writeln('  $entry');
  }
  out.writeln('  -- 设备事件集 --');
  for (final device in report.devices) {
    out.writeln(
      '  ${device.deviceId}: events=${device.eventCount} '
      'hash=${device.contentHash} vector=${device.vector}',
    );
  }
  out.writeln('  -- 收敛前差异 --');
  _printDifferences(report.preConvergenceDifferences, out);
  out.writeln('  -- 收敛后差异 --');
  _printDifferences(report.postConvergenceDifferences, out);
  final failure = report.failure;
  if (failure != null) {
    out.writeln('  -- 失败 --');
    out.writeln('  invariant=${failure.invariant}');
    out.writeln('  message=${failure.message}');
    out.writeln('  details=${jsonEncode(failure.details)}');
  }
  final minimal = report.minimalScenario;
  if (minimal != null) {
    out.writeln('  -- 最小化场景 --');
    out.writeln(
      '  evaluations=${minimal.evaluations} '
      'actions=${minimal.plan.actions.length} '
      'faults=${minimal.plan.faults.length} '
      '(原始 actions=${minimal.originalActionCount} '
      'faults=${minimal.originalFaultCount})',
    );
    out.writeln(
      const JsonEncoder.withIndent('  ').convert(minimal.plan.toJson()),
    );
  }
}

void _printDifferences(List<EventSetDifference> differences, StringSink out) {
  var printed = 0;
  for (final difference in differences) {
    if (difference.isEmpty) {
      continue;
    }
    printed++;
    out.writeln(
      '  ${difference.left} vs ${difference.right}: '
      'only_left=${difference.onlyInLeft.length} '
      'only_right=${difference.onlyInRight.length}',
    );
    if (difference.onlyInLeft.isNotEmpty) {
      out.writeln('    only_in_left=${difference.onlyInLeft}');
    }
    if (difference.onlyInRight.isNotEmpty) {
      out.writeln('    only_in_right=${difference.onlyInRight}');
    }
  }
  if (printed == 0) {
    out.writeln('  （无差异）');
  }
}

Future<void> _writeFailureArtifacts(
  SimulatorCliOptions options,
  SimulationReport report,
  SimulationPlan plan,
  StringSink out,
  StringSink err,
) async {
  final directory = options.failureSeedDir;
  if (directory == null) {
    return;
  }
  try {
    final dir = Directory(directory);
    await dir.create(recursive: true);
    final prefix = 'seed-${report.seed}';
    await File(
      '${dir.path}/$prefix-plan.json',
    ).writeAsString(const JsonEncoder.withIndent('  ').convert(plan.toJson()));
    await File('${dir.path}/$prefix-report.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert(report.toJson()),
    );
    final minimal = report.minimalScenario;
    if (minimal != null) {
      final minimalPath = '${dir.path}/$prefix-minimal-plan.json';
      await File(minimalPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(minimal.plan.toJson()),
      );
      final injection = options.dropImportsFromDevice == null
          ? ''
          : ' --inject-drop-imports ${options.dropImportsFromDevice}';
      out.writeln('  复现命令: dart run simulator --plan $minimalPath$injection');
    }
    out.writeln('  失败产物已写入 ${dir.path}');
  } on FileSystemException catch (error) {
    err.writeln('无法写入失败产物目录 $directory: ${error.message}');
  }
}

Future<void> _writeAggregateReport(
  SimulatorCliOptions options,
  List<SimulationReport> reports,
  int failed,
  StringSink out,
  StringSink err,
) async {
  final path = options.reportPath!;
  try {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'mode': options.smoke
            ? 'smoke'
            : options.long
            ? 'long'
            : 'seeds',
        'seed_count': reports.length,
        'failed_count': failed,
        'passed': failed == 0,
        'reports': reports.map((report) => report.toJson()).toList(),
      }),
    );
    out.writeln('聚合报告已写入 $path');
  } on FileSystemException catch (error) {
    err.writeln('无法写入聚合报告 $path: ${error.message}');
  }
}

Future<int> _runPlanFile(
  SimulatorCliOptions options,
  StringSink out,
  StringSink err,
) async {
  final path = options.planPath!;
  late final SimulationPlan plan;
  try {
    final content = await File(path).readAsString();
    final json = jsonDecode(content);
    if (json is! Map) {
      throw const FormatException('plan file must contain a JSON object');
    }
    plan = SimulationPlan.fromJson(Map<String, Object?>.from(json));
  } on FileSystemException catch (error) {
    err.writeln('无法读取计划文件 $path: ${error.message}');
    return 2;
  } on FormatException catch (error) {
    err.writeln('计划文件 $path 无效：${error.message}');
    return 2;
  }
  final runner = SimulationRunner(options: _simulationOptions(options));
  final report = runner.run(plan);
  if (options.json) {
    out.writeln(jsonEncode(report.toJson()));
  } else {
    out.writeln(_formatSummaryLine(report));
    _printReportDetails(report, out);
  }
  if (!report.passed) {
    await _writeFailureArtifacts(options, report, plan, out, err);
  }
  return report.passed ? 0 : 1;
}

/// CLI 帮助文本。
const String usageText = '''
旺铺通确定性模拟器

用法：
  dart run tools/simulator --seeds <N> [选项]

选项：
  --seeds <N>            依次运行 seed 1..N（默认 1）
  --seed-base <N>        起始 seed（默认 1）
  --devices <2-5>        固定设备数（默认按 seed 在 2..5 中生成）
  --duration <秒>        虚拟运行时长（默认按 seed 生成 20..40 秒）
  --smoke                CI 冒烟模式：跑 3 个短 seed
  --long                 夜间长跑模式
  --seed-random          随机选择 seed（运行报告会记录实际 seed）
  --report <路径>        写出聚合 JSON 报告
  --failure-seed-dir <目录>  写入失败 seed 的计划与报告
  --plan <路径>          运行指定的计划 JSON（用于复现最小化场景）
  --inject-drop-imports <设备ID>  调试用：丢弃该设备事件的导入以演示失败最小化
  --verbose              打印每个 seed 的完整操作日志与事件集差异
  --json                 以 JSON Lines 输出每个 seed 的完整报告
  --no-minimize          失败时不执行场景最小化
  --help                 显示本帮助
''';
