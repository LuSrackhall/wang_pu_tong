import 'package:simulator/simulator.dart';
import 'package:test/test.dart';

void main() {
  group('simulator CLI', () {
    test('--smoke 通过', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final exitCode = await runSimulatorCli(
        <String>['--smoke'],
        stdoutSink: out,
        stderrSink: err,
      );
      expect(exitCode, 0);
      expect(out.toString(), contains('result=PASS'));
      expect(err.toString(), isEmpty);
    });

    test('--seeds 5 运行 5 个 seed', () async {
      final out = StringBuffer();
      final exitCode = await runSimulatorCli(
        <String>['--seeds', '5'],
        stdoutSink: out,
        stderrSink: StringBuffer(),
      );
      expect(exitCode, 0);
      final lines = out.toString().split('\n');
      expect(lines.where((line) => line.startsWith('seed=')), hasLength(5));
    });

    test('非法参数返回退出码 2', () async {
      final err = StringBuffer();
      final exitCode = await runSimulatorCli(
        <String>['--devices', '9'],
        stdoutSink: StringBuffer(),
        stderrSink: err,
      );
      expect(exitCode, 2);
      expect(err.toString(), contains('--devices'));
    });

    test('--seeds 100 满足 5 分钟短跑要求', () async {
      final stopwatch = Stopwatch()..start();
      final exitCode = await runSimulatorCli(
        <String>['--seeds', '100'],
        stdoutSink: StringBuffer(),
        stderrSink: StringBuffer(),
      );
      stopwatch.stop();
      expect(exitCode, 0);
      expect(stopwatch.elapsed.inMinutes, lessThan(5));
    });
  });
}
