// LLM 用户视角 E2E 的底层工具：给 Claude Code CLI / Codex CLI 用 Bash 调用。
//
// run_e2e.dart 把 VM Service 地址、isolate/library、输出目录与步骤预算写到
// E2E_LLM_STATE_FILE；本工具用这些状态读语义树 + 截图（observe）和执行动作（act）。
//
// 用法：
//   dart run tools/e2e_llm/e2e_tool.dart observe
//   dart run tools/e2e_llm/e2e_tool.dart act tap --node 12 --thought "..."
//   dart run tools/e2e_llm/e2e_tool.dart act input --node 5 --text "..." --submit
//   dart run tools/e2e_llm/e2e_tool.dart act scroll --direction down --distance 400
//   dart run tools/e2e_llm/e2e_tool.dart act back
//   dart run tools/e2e_llm/e2e_tool.dart act wait --seconds 1
//   dart run tools/e2e_llm/e2e_tool.dart act done --summary "..."

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'semantics.dart';
import 'vm_service_client.dart';

const String _usage = '''
用法: dart run tools/e2e_llm/e2e_tool.dart <命令> [选项]

命令:
  observe                         截图 + 读语义树，打印当前界面观察（下一步的输入）
  act tap --node <id> | --x <数> --y <数> [--thought <文字>]
  act input --node <id> --text <文字> [--submit] [--thought <文字>]
  act scroll --direction up|down [--distance <像素>] [--node <id>] [--thought <文字>]
  act back [--thought <文字>]
  act wait --seconds <数> [--thought <文字>]
  act done --summary <文字> [--thought <文字>]
  state                          打印当前步骤预算状态
''';

Future<void> main(List<String> arguments) async {
  if (arguments.isEmpty ||
      arguments.contains('--help') ||
      arguments.contains('-h')) {
    stdout.writeln(_usage);
    return;
  }
  final String command = arguments.first;
  final List<String> rest = arguments.sublist(1);
  try {
    switch (command) {
      case 'observe':
        exitCode = await _observe(rest);
      case 'act':
        exitCode = await _act(rest);
      case 'state':
        exitCode = _state(rest);
      default:
        stderr.writeln('未知命令：$command');
        stdout.writeln(_usage);
        exitCode = 2;
    }
  } catch (error) {
    stderr.writeln('e2e_tool 错误：$error');
    exitCode = 2;
  }
}

class _Opts {
  final Map<String, String> values = <String, String>{};
  final Set<String> flags = <String>{};

  String? operator [](String key) => values[key];
  bool flag(String key) => flags.contains(key);
}

_Opts _parseOptions(List<String> args) {
  final _Opts opts = _Opts();
  int i = 0;
  while (i < args.length) {
    final String arg = args[i];
    if (arg == '--submit') {
      opts.flags.add('submit');
      i++;
      continue;
    }
    if (arg.startsWith('--')) {
      if (i + 1 >= args.length) {
        throw FormatException('缺少 $arg 的值');
      }
      opts.values[arg.substring(2)] = args[i + 1];
      i += 2;
      continue;
    }
    throw FormatException('未知参数：$arg');
  }
  return opts;
}

String _statePath() {
  final String path = Platform.environment['E2E_LLM_STATE_FILE'] ?? '';
  if (path.isEmpty) {
    throw StateError('缺少 E2E_LLM_STATE_FILE 环境变量');
  }
  return path;
}

Map<String, Object?> _readState() {
  final File file = File(_statePath());
  final Object? decoded = jsonDecode(file.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw StateError('状态文件格式错误');
  }
  return decoded;
}

void _writeState(Map<String, Object?> state) {
  File(_statePath()).writeAsStringSync(jsonEncode(state));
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

bool _expired(Map<String, Object?> state) {
  final int deadline = _intOf(state['deadline_epoch_ms']);
  return deadline > 0 && DateTime.now().millisecondsSinceEpoch >= deadline;
}

/// 预算检查：超限时写 outcome 并返回非 0 提示文本。
int _budgetCheck(Map<String, Object?> state) {
  final int used = _intOf(state['steps_used']);
  final int maxSteps = _intOf(state['max_steps']);
  if (used >= maxSteps) {
    if (_stringOf(state['outcome']).isEmpty) {
      state['outcome'] = 'max_steps';
      _writeState(state);
    }
    stdout.writeln('预算用尽：已达到 max_steps=$maxSteps。请立即写 report.agent.json 并结束。');
    return 3;
  }
  if (_expired(state)) {
    if (_stringOf(state['outcome']).isEmpty) {
      state['outcome'] = 'max_minutes';
      _writeState(state);
    }
    stdout.writeln('预算用尽：已达到 max_minutes。请立即写 report.agent.json 并结束。');
    return 3;
  }
  return 0;
}

int _state(List<String> args) {
  final Map<String, Object?> state = _readState();
  final int used = _intOf(state['steps_used']);
  final int maxSteps = _intOf(state['max_steps']);
  final int deadline = _intOf(state['deadline_epoch_ms']);
  final int remain = deadline - DateTime.now().millisecondsSinceEpoch;
  stdout.writeln(
    'steps_used=$used max_steps=$maxSteps '
    'remaining_ms=$remain outcome=${_stringOf(state['outcome'])}',
  );
  return 0;
}

String _pad(int step) => step.toString().padLeft(3, '0');

String screenshotStatus({required String path, required bool captured}) {
  if (captured) {
    return '截图：$path\n截图失败时勿用本路径读取 PNG。';
  }
  return '截图：不可用（本次未生成有效 PNG：$path）\n'
      '截图失败：本步无 PNG 可查看，仅能依据语义树判断；不要读取该路径。\n'
      '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。';
}

void updateScreenshotState(
  Map<String, Object?> state, {
  required int step,
  required bool captured,
}) {
  state['last_observation'] = step;
  state['last_screenshot'] = captured
      ? 'screenshots/step-${_pad(step)}.png'
      : '';
  state['last_screenshot_captured'] = captured;
}

/// Windows 桌面截图走 Flutter Widget Inspector 服务扩展（ext.flutter.inspector.screenshot）：
/// Windows runner 的会话没有可用桌面句柄，System.Windows.Forms 的 Graphics.CopyFromScreen
/// 会抛「The handle is invalid」并以 1 退出；改由应用渲染层自己截图，不依赖宿主桌面。
Future<bool> _captureScreenshotWindows(
  VmServiceClient client,
  String isolateId, {
  required String path,
}) async {
  try {
    final Map<String, Object?> rootResponse = await client.call(
      'ext.flutter.inspector.getRootWidget',
      <String, Object?>{
        'isolateId': isolateId,
        'objectGroup': 'e2e-tool-screenshot',
      },
    );
    // inspector 扩展把返回值包在 JSON-RPC 结果的 `result` 键里；
    // `data` 只有 accessibility.getSemanticsTree 用。
    final String? valueId = findInspectorRootValueId(rootResponse);
    if (valueId == null) {
      stdout.writeln(
        '截图失败（inspector 未返回 root widget valueId）：本步无 PNG 可查看，仅能依据语义树判断；'
        '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
      );
      return false;
    }
    final Map<String, Object?> shotResponse = await client
        .call('ext.flutter.inspector.screenshot', <String, Object?>{
          'isolateId': isolateId,
          'id': valueId,
          'width': '4096',
          'height': '4096',
          'maxPixelRatio': '1.0',
        });
    final String? encoded = inspectorScreenshotBase64(shotResponse);
    if (encoded == null) {
      stdout.writeln(
        '截图失败（inspector 返回空）：本步无 PNG 可查看，仅能依据语义树判断；'
        '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
      );
      return false;
    }
    final List<int> bytes = base64Decode(encoded);
    if (bytes.isEmpty) {
      stdout.writeln(
        '截图失败（inspector 返回空）：本步无 PNG 可查看，仅能依据语义树判断；'
        '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
      );
      return false;
    }
    final File file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    if (!hasPngSignature(bytes)) {
      stdout.writeln(
        '截图失败（inspector 未返回 PNG 魔数）：本步无 PNG 可查看，仅能依据语义树判断；'
        '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
      );
      await file.delete();
      return false;
    }
    return true;
  } catch (error) {
    stdout.writeln(
      '截图异常：$error；本步无 PNG 可查看，仅能依据语义树判断；'
      '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
    );
    return false;
  }
}

bool hasPngSignature(List<int> bytes) {
  const List<int> signature = <int>[137, 80, 78, 71, 13, 10, 26, 10];
  if (bytes.length < signature.length) {
    return false;
  }
  for (int i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) {
      return false;
    }
  }
  return true;
}

/// 从 getRootWidget 的 JSON-RPC 响应里取根节点 valueId。
String? findInspectorRootValueId(Map<String, Object?> response) =>
    findInspectorValueId(response['result']);

/// 从 inspector.screenshot 的 JSON-RPC 响应里取 PNG 的 base64 文本。
String? inspectorScreenshotBase64(Map<String, Object?> response) {
  final Object? result = response['result'];
  return result is String && result.isNotEmpty ? result : null;
}

/// 在 Widget Inspector 的 getRootWidget 结果里找根节点的 valueId。
String? findInspectorValueId(Object? node) {
  if (node is Map<String, Object?>) {
    final Object? valueId = node['valueId'];
    if (valueId is String && valueId.isNotEmpty) {
      return valueId;
    }
    for (final Object? value in node.values) {
      final String? found = findInspectorValueId(value);
      if (found != null) {
        return found;
      }
    }
  } else if (node is List<Object?>) {
    for (final Object? value in node) {
      final String? found = findInspectorValueId(value);
      if (found != null) {
        return found;
      }
    }
  }
  return null;
}

bool _isAndroidEmulatorDevice(String device) => device.startsWith('emulator-');

Future<bool> _captureScreenshot({
  required String device,
  required String path,
}) async {
  // CI 宿主是 Linux，Platform.isAndroid 只反映宿主平台；Android 模拟器按设备 id 判定走 adb。
  if (!Platform.isAndroid && !_isAndroidEmulatorDevice(device)) {
    stdout.writeln(
      '截图失败（不支持的平台：${Platform.operatingSystem}）：本步无 PNG 可查看，仅能依据语义树判断；'
      '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
    );
    return false;
  }
  try {
    final ProcessResult result = await Process.run('adb', <String>[
      '-s',
      device,
      'exec-out',
      'screencap',
      '-p',
    ], stdoutEncoding: null).timeout(const Duration(seconds: 30));
    if (result.exitCode != 0) {
      stdout.writeln(
        '截图失败（adb exit ${result.exitCode}）：本步无 PNG 可查看，仅能依据语义树判断；'
        '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
      );
      return false;
    }
    final Object? out = result.stdout;
    if (out is List<int> && out.isNotEmpty) {
      final File file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(Uint8List.fromList(out), flush: true);
      if (!hasPngSignature(out)) {
        stdout.writeln(
          '截图失败（screencap 未返回 PNG 魔数）：本步无 PNG 可查看，仅能依据语义树判断；'
          '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
        );
        await file.delete();
        return false;
      }
      return true;
    }
    stdout.writeln(
      '截图失败（screencap 返回空）：本步无 PNG 可查看，仅能依据语义树判断；'
      '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
    );
    return false;
  } catch (error) {
    stdout.writeln(
      '截图异常：$error；本步无 PNG 可查看，仅能依据语义树判断；'
      '可重试：dart run tools/e2e_llm/e2e_tool.dart observe。',
    );
    return false;
  }
}

List<Map<String, Object?>> _nodesToJson(List<SemanticNodeView> nodes) {
  return <Map<String, Object?>>[
    for (final SemanticNodeView n in nodes)
      <String, Object?>{
        'id': n.id,
        'label': n.label,
        'value': n.value,
        'hint': n.hint,
        'tooltip': n.tooltip,
        'flags': n.flags,
        'actions': n.actions,
        'left': n.left,
        'top': n.top,
        'width': n.width,
        'height': n.height,
      },
  ];
}

List<SemanticNodeView> _nodesFromJson(List<Object?> raw) {
  final List<SemanticNodeView> nodes = <SemanticNodeView>[];
  for (final Object? item in raw) {
    if (item is! Map<String, Object?>) {
      continue;
    }
    double numOf(Object? v) => v is num ? v.toDouble() : 0;
    List<String> listOf(Object? v) => v is List<Object?>
        ? <String>[
            for (final Object? x in v)
              if (x is String) x,
          ]
        : <String>[];
    nodes.add(
      SemanticNodeView(
        id: _intOf(item['id']),
        label: _stringOf(item['label']),
        value: _stringOf(item['value']),
        hint: _stringOf(item['hint']),
        tooltip: _stringOf(item['tooltip']),
        flags: listOf(item['flags']),
        actions: listOf(item['actions']),
        left: numOf(item['left']),
        top: numOf(item['top']),
        width: numOf(item['width']),
        height: numOf(item['height']),
      ),
    );
  }
  return nodes;
}

List<SemanticNodeView> _loadObservedNodes(String outDir, int step) {
  final File file = File('$outDir/observations/step-${_pad(step)}.json');
  if (!file.existsSync()) {
    return <SemanticNodeView>[];
  }
  final Object? decoded = jsonDecode(file.readAsStringSync());
  if (decoded is! List<Object?>) {
    return <SemanticNodeView>[];
  }
  return _nodesFromJson(decoded);
}

Future<int> _observe(List<String> args) async {
  final Map<String, Object?> state = _readState();
  final int blocked = _budgetCheck(state);
  if (blocked != 0) {
    return blocked;
  }

  final int used = _intOf(state['steps_used']);
  final int maxSteps = _intOf(state['max_steps']);
  final int step = used + 1;
  final String outDir = _stringOf(state['output_dir']);
  final String pad = _pad(step);
  final String shotAbs = '$outDir/screenshots/step-$pad.png';

  bool screenshotCaptured = false;
  if (!Platform.isWindows) {
    screenshotCaptured = await _captureScreenshot(
      device: _stringOf(state['device']),
      path: shotAbs,
    );
  }

  List<SemanticNodeView> nodes = <SemanticNodeView>[];
  String semanticsSummary = '（语义树不可用）';
  VmServiceClient? client;
  try {
    client = await VmServiceClient.connect(_stringOf(state['vm_uri']));
    if (Platform.isWindows) {
      screenshotCaptured = await _captureScreenshotWindows(
        client,
        _stringOf(state['isolate_id']),
        path: shotAbs,
      );
    }
    final Map<String, Object?> response = await client.call(
      'ext.flutter.accessibility.getSemanticsTree',
      <String, Object?>{'isolateId': _stringOf(state['isolate_id'])},
    );
    final Object? data = response['data'];
    if (data is Map<String, Object?>) {
      final double devicePixelRatio = await _queryDevicePixelRatio(
        client,
        _stringOf(state['isolate_id']),
        _stringOf(state['library_id']),
      );
      nodes = normalizeSemanticsTree(data, devicePixelRatio: devicePixelRatio);
      semanticsSummary = summarizeSemantics(nodes);
    } else {
      semanticsSummary = '（语义树不可用：${response['error'] ?? 'unknown'}）';
      await client.call(
        'ext.flutter.accessibility.enableSemantics',
        <String, Object?>{'isolateId': _stringOf(state['isolate_id'])},
      );
    }
  } catch (error) {
    semanticsSummary = '（语义树读取失败：$error）';
  } finally {
    try {
      await client?.close();
    } catch (_) {}
  }

  await Directory('$outDir/observations').create(recursive: true);
  await File(
    '$outDir/observations/step-$pad.json',
  ).writeAsString(jsonEncode(_nodesToJson(nodes)));
  final int deadline = _intOf(state['deadline_epoch_ms']);
  final int remainMinutes =
      ((deadline - DateTime.now().millisecondsSinceEpoch) / 60000).ceil();
  final String lastResult = _stringOf(state['last_result']);
  final StringBuffer buffer = StringBuffer()
    ..writeln('第 $step / $maxSteps 步（剩余约 $remainMinutes 分钟）')
    ..writeln(lastResult.isEmpty ? '' : '上一步结果：$lastResult')
    ..writeln(screenshotStatus(path: shotAbs, captured: screenshotCaptured))
    ..writeln('语义树：')
    ..writeln(semanticsSummary);
  final String text = buffer.toString();
  await File('$outDir/observations/step-$pad.txt').writeAsString(text);
  stdout.writeln(text);

  updateScreenshotState(state, step: step, captured: screenshotCaptured);
  _writeState(state);
  return 0;
}

Map<String, Object?> _buildAction(String type, _Opts opts) {
  switch (type) {
    case 'tap':
      if (opts['node'] != null) {
        return <String, Object?>{
          'type': 'tap',
          'node_id': int.parse(opts['node']!),
        };
      }
      if (opts['x'] != null && opts['y'] != null) {
        return <String, Object?>{
          'type': 'tap',
          'x': double.parse(opts['x']!),
          'y': double.parse(opts['y']!),
        };
      }
      throw const FormatException('tap 需要 --node 或 --x/--y');
    case 'input':
      if (opts['text'] == null) {
        throw const FormatException('input 需要 --text');
      }
      return <String, Object?>{
        'type': 'input',
        if (opts['node'] != null) 'node_id': int.parse(opts['node']!),
        'text': opts['text'],
        if (opts.flag('submit')) 'submit': true,
      };
    case 'scroll':
      return <String, Object?>{
        'type': 'scroll',
        'direction': opts['direction'] ?? 'down',
        'distance': double.tryParse(opts['distance'] ?? '') ?? 400,
        if (opts['node'] != null) 'node_id': int.parse(opts['node']!),
      };
    case 'back':
      return <String, Object?>{'type': 'back'};
    case 'wait':
      return <String, Object?>{
        'type': 'wait',
        'seconds': double.tryParse(opts['seconds'] ?? '') ?? 1,
      };
    case 'done':
      return <String, Object?>{
        'type': 'done',
        'summary': opts['summary'] ?? '',
      };
    default:
      throw FormatException('未知 act 类型：$type');
  }
}

Future<int> _act(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('act 需要动作类型（tap/input/scroll/back/wait/done）');
    return 2;
  }
  final String type = args.first;
  final _Opts opts = _parseOptions(args.sublist(1));
  final String thought = opts['thought'] ?? '';
  final Map<String, Object?> state = _readState();

  if (type != 'done') {
    final int blocked = _budgetCheck(state);
    if (blocked != 0) {
      return blocked;
    }
  }

  final int used = _intOf(state['steps_used']);
  final int obsStep = _intOf(state['last_observation']);
  if (obsStep != used + 1) {
    stdout.writeln('请先运行 dart run tools/e2e_llm/e2e_tool.dart observe 再 act。');
    return 4;
  }

  final Map<String, Object?> action = _buildAction(type, opts);
  final List<SemanticNodeView> nodes = _loadObservedNodes(
    _stringOf(state['output_dir']),
    obsStep,
  );

  String resultText;
  try {
    resultText = await _executeAction(state, action, nodes);
  } catch (error) {
    resultText = '执行异常：$error';
  }

  final Map<String, Object?> entry = <String, Object?>{
    'step': obsStep,
    'ts': DateTime.now().toUtc().toIso8601String(),
    'screenshot': _stringOf(state['last_screenshot']),
    'thought': thought,
    'action': action,
    'result': resultText,
  };
  await File(
    '${_stringOf(state['output_dir'])}/trajectory.jsonl',
  ).writeAsString('${jsonEncode(entry)}\n', mode: FileMode.append, flush: true);

  state['steps_used'] = obsStep;
  state['last_observation'] = 0;
  state['last_screenshot'] = '';
  state['last_screenshot_captured'] = false;
  state['last_result'] = resultText;
  if (type == 'done') {
    state['outcome'] = 'done';
  } else if (obsStep >= _intOf(state['max_steps'])) {
    state['outcome'] = 'max_steps';
  }
  _writeState(state);
  stdout.writeln(resultText);
  return 0;
}

String _point(double x, double y) =>
    'Offset(${x.toStringAsFixed(1)}, ${y.toStringAsFixed(1)})';

Future<String> _evaluate(
  VmServiceClient client,
  String isolateId,
  String libraryId,
  String expression,
) async {
  final Map<String, Object?> result = await client.call(
    'evaluate',
    <String, Object?>{
      'isolateId': isolateId,
      'targetId': libraryId,
      'expression': expression,
    },
  );
  final Object? value = result['valueAsString'];
  if (value is String) {
    return value;
  }
  final Object? type = result['type'];
  if (type == 'Error' || (type is String && type.contains('Error'))) {
    throw StateError('evaluate 失败：${_evaluateErrorMessage(result['message'])}');
  }
  return '';
}

/// 去掉 VM Service evaluate 错误文本里协议层的重复前缀，保留异常原文。
String _evaluateErrorMessage(Object? message) {
  var text = '${message ?? ''}'.trim();
  text = text.replaceFirst(RegExp(r'^Unhandled exception:\s*'), '');
  text = text.replaceFirst(RegExp(r'^Bad state:\s*'), '');
  return text.trim();
}

/// VM Service 的 evaluate 可能在任意安全点执行，包括 Flutter 的 build/layout/paint
/// 阶段（此时 debugBuildingDirtyElements 为 true）。在帧内调用 setState 会触发
/// 「Build scheduled during frame.」框架断言，因此把注入动作放进 microtask，等当前
/// 帧结束后再执行。
///
/// evaluate 的调用栈还会带 `Eval.<anonymous closure> ()` / `Eval ()` 这类无源位置
/// 的栈帧：Flutter 的 StackFrame.fromStackTraceLine 对 `#N ...` 行断言正则匹配
/// （stack_frame.dart:211），FlutterError 上报序列化时再抛 AssertionError，把真正
/// 的 FlutterError 掩盖成 Bad state。这里在 body 执行期间临时接管 FlutterError.onError：
/// 记下 exceptionAsString 原文，并给原处理器一份去掉了 Eval 栈帧的栈，最后把原文
/// 作为 evaluate 错误抛回工具。
String deferToMicrotaskExpression(String body) =>
    '''
(() {
  Future<void>.microtask(() {
    final previous = FlutterError.onError;
    final captured = <String>[];
    FlutterError.onError = (details) {
      captured.add(details.exceptionAsString());
      try {
        final rawStack = details.stack?.toString() ?? '';
        final cleaned = rawStack
            .split('\\n')
            .where((line) => !(line.trimRight().startsWith('#') && line.trimRight().endsWith('()')))
            .join('\\n');
        previous?.call(
          cleaned == rawStack
              ? details
              : details.copyWith(stack: StackTrace.fromString(cleaned)),
        );
      } catch (_) {}
    };
    try {
      $body
    } catch (error) {
      captured.add(error.toString());
    } finally {
      FlutterError.onError = previous;
    }
    if (captured.isNotEmpty) {
      throw StateError('Flutter 异常：\${captured.join(' | ')}');
    }
  });
  return 'ok';
})()
''';

/// 语义树坐标是物理像素，PointerEvent 注入要逻辑像素，需按设备 DPR 换算。
Future<double> _queryDevicePixelRatio(
  VmServiceClient client,
  String isolateId,
  String libraryId,
) async {
  try {
    final String text = await _evaluate(
      client,
      isolateId,
      libraryId,
      'WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio.toString()',
    );
    final double? ratio = double.tryParse(text.trim());
    if (ratio != null && ratio > 0) {
      return ratio;
    }
  } catch (_) {}
  return 1.0;
}

Future<void> _injectTap(
  VmServiceClient client,
  String isolateId,
  String libraryId,
  double x,
  double y,
) async {
  final String p = _point(x, y);
  await _evaluate(
    client,
    isolateId,
    libraryId,
    deferToMicrotaskExpression(
      'WidgetsBinding.instance.handlePointerEvent(PointerDownEvent(position: $p, pointer: 7));',
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 80));
  await _evaluate(
    client,
    isolateId,
    libraryId,
    deferToMicrotaskExpression(
      'WidgetsBinding.instance.handlePointerEvent(PointerUpEvent(position: $p, pointer: 7));',
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 250));
}

Future<void> _injectScroll(
  VmServiceClient client,
  String isolateId,
  String libraryId,
  double x,
  double y,
  double dy,
) async {
  await _evaluate(
    client,
    isolateId,
    libraryId,
    deferToMicrotaskExpression(
      'WidgetsBinding.instance.handlePointerEvent(PointerDownEvent(position: ${_point(x, y)}, pointer: 9));',
    ),
  );
  const int steps = 12;
  for (int i = 1; i <= steps; i++) {
    final double cy = y - dy * i / steps;
    final double delta = -dy / steps;
    await _evaluate(
      client,
      isolateId,
      libraryId,
      deferToMicrotaskExpression(
        'WidgetsBinding.instance.handlePointerEvent(PointerMoveEvent(position: ${_point(x, cy)}, delta: Offset(0, $delta), pointer: 9));',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  await _evaluate(
    client,
    isolateId,
    libraryId,
    deferToMicrotaskExpression(
      'WidgetsBinding.instance.handlePointerEvent(PointerUpEvent(position: ${_point(x, y - dy)}, pointer: 9));',
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 400));
}

Future<void> _injectText(
  VmServiceClient client,
  String isolateId,
  String libraryId,
  String text,
) async {
  final String literal = jsonEncode(text).replaceAll(r'$', r'\$');
  await _evaluate(
    client,
    isolateId,
    libraryId,
    deferToMicrotaskExpression(
      'final String text = $literal; '
      "final Map<String, Object?> editing = <String, Object?>{'text': text, 'selectionBase': text.length, 'selectionExtent': text.length, 'composingBase': -1, 'composingExtent': -1}; "
      "final Map<String, Object?> msg = <String, Object?>{'method': 'TextInputClient.updateEditingState', 'args': <Object?>[-1, editing]}; "
      "ServicesBinding.instance.channelBuffers.push('flutter/textinput', const JSONMessageCodec().encodeMessage(msg), (ByteData? _) {}); ",
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 200));
}

Future<void> _injectSubmit(
  VmServiceClient client,
  String isolateId,
  String libraryId,
) async {
  await _evaluate(
    client,
    isolateId,
    libraryId,
    deferToMicrotaskExpression(
      "final Map<String, Object?> msg = <String, Object?>{'method': 'TextInputClient.performAction', 'args': <Object?>[-1, 'TextInputAction.done']}; "
      "ServicesBinding.instance.channelBuffers.push('flutter/textinput', const JSONMessageCodec().encodeMessage(msg), (ByteData? _) {}); ",
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 250));
}

SemanticNodeView? _nodeById(List<SemanticNodeView> nodes, Object? rawId) {
  int? id;
  if (rawId is int) {
    id = rawId;
  } else if (rawId is String) {
    id = int.tryParse(rawId);
  }
  if (id == null) {
    return null;
  }
  for (final SemanticNodeView node in nodes) {
    if (node.id == id) {
      return node;
    }
  }
  return null;
}

List<double>? _resolvePoint(
  Map<String, Object?> action,
  List<SemanticNodeView> nodes,
) {
  final SemanticNodeView? node = _nodeById(nodes, action['node_id']);
  if (node != null) {
    return <double>[node.centerX, node.centerY];
  }
  final Object? x = action['x'];
  final Object? y = action['y'];
  if (x is num && y is num) {
    return <double>[x.toDouble(), y.toDouble()];
  }
  return null;
}

Future<String> _executeAction(
  Map<String, Object?> state,
  Map<String, Object?> action,
  List<SemanticNodeView> nodes,
) async {
  final VmServiceClient client = await VmServiceClient.connect(
    _stringOf(state['vm_uri']),
  );
  final String isolateId = _stringOf(state['isolate_id']);
  final String libraryId = _stringOf(state['library_id']);
  try {
    final Object? rawType = action['type'];
    final String type = rawType is String ? rawType : '';
    switch (type) {
      case 'tap':
        final List<double>? point = _resolvePoint(action, nodes);
        if (point == null) {
          return '失败：tap 需要 node_id 或 x/y';
        }
        await _injectTap(client, isolateId, libraryId, point[0], point[1]);
        return '已点按 (${point[0].round()},${point[1].round()})';
      case 'input':
        final Object? text = action['text'];
        if (text is! String) {
          return '失败：input 需要 text';
        }
        final SemanticNodeView? node = _nodeById(nodes, action['node_id']);
        if (node != null) {
          await _injectTap(
            client,
            isolateId,
            libraryId,
            node.centerX,
            node.centerY,
          );
        }
        await _injectText(client, isolateId, libraryId, text);
        if (action['submit'] == true) {
          await _injectSubmit(client, isolateId, libraryId);
        }
        return '已输入 ${text.length} 个字符';
      case 'scroll':
        final double distance = (action['distance'] is num)
            ? (action['distance'] as num).toDouble()
            : 400;
        final String direction = action['direction'] is String
            ? action['direction'] as String
            : 'down';
        final double signed = direction == 'up' ? -distance : distance;
        List<double>? point = _resolvePoint(action, nodes);
        if (point == null && nodes.isNotEmpty) {
          final SemanticNodeView best = nodes.firstWhere(
            (SemanticNodeView n) =>
                n.actions.contains('scrollUp') ||
                n.actions.contains('scrollDown'),
            orElse: () => nodes.first,
          );
          point = <double>[best.centerX, best.centerY];
        }
        if (point == null) {
          return '失败：scroll 需要坐标';
        }
        await _injectScroll(
          client,
          isolateId,
          libraryId,
          point[0],
          point[1],
          signed,
        );
        return '已滚动 $direction $distance';
      case 'back':
        await _evaluate(
          client,
          isolateId,
          libraryId,
          deferToMicrotaskExpression(
            'WidgetsBinding.instance.handlePopRoute();',
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return '已返回';
      case 'wait':
        final num seconds = action['seconds'] is num
            ? action['seconds'] as num
            : 1;
        final int ms = (seconds * 1000).round().clamp(0, 10000);
        await Future<void>.delayed(Duration(milliseconds: ms));
        return '已等待 $ms ms';
      case 'done':
        final Object? summary = action['summary'];
        return 'done: ${summary is String ? summary : ''}';
      default:
        return '失败：未知 action 类型 "$type"';
    }
  } finally {
    await client.close();
  }
}
