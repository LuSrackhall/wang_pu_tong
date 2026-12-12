import 'package:ledger_core/ledger_core.dart';
import 'package:test/test.dart';

void main() {
  group('VirtualNetwork', () {
    test('正常投递消息', () {
      final clock = VirtualClock();
      final scheduler = SimulationScheduler(clock: clock);
      final delivered = <String>[];
      final network = VirtualNetwork(
        scheduler: scheduler,
        clock: clock,
        profile: const NetworkProfile(baseLatencyMs: 0, jitterMs: 0),
        random: DeterministicRandom(1),
        isDeviceRunning: (deviceId) => true,
        onMessage: (from, to, message) {
          delivered.add('$from->$to:${message['payload']}');
        },
      );
      network.send(
        from: 'device-01',
        to: 'device-02',
        message: <String, Object?>{'payload': 'hello'},
      );
      _drain(clock, scheduler);
      expect(delivered, <String>['device-01->device-02:hello']);
      expect(network.stats.delivered, 1);
    });

    test('分区窗口内消息被丢弃', () {
      final clock = VirtualClock();
      final scheduler = SimulationScheduler(clock: clock);
      final delivered = <String>[];
      final network =
          VirtualNetwork(
            scheduler: scheduler,
            clock: clock,
            profile: const NetworkProfile(baseLatencyMs: 0, jitterMs: 0),
            random: DeterministicRandom(1),
            isDeviceRunning: (deviceId) => true,
            onMessage: (from, to, message) => delivered.add(from),
          )..setFaults(<NetworkFaultWindow>[
            const NetworkFaultWindow(
              kind: NetworkFaultKind.partition,
              devices: <String>['device-01', 'device-02'],
              startMs: 0,
              endMs: 1000,
            ),
          ]);
      network.send(
        from: 'device-01',
        to: 'device-02',
        message: <String, Object?>{'payload': 'blocked'},
      );
      _drain(clock, scheduler);
      expect(delivered, isEmpty);
      expect(network.stats.droppedPartition, 1);
    });

    test('丢包与重复投递可控', () {
      final clock = VirtualClock();
      final scheduler = SimulationScheduler(clock: clock);
      final delivered = <String>[];
      final network = VirtualNetwork(
        scheduler: scheduler,
        clock: clock,
        profile: const NetworkProfile(
          baseLatencyMs: 0,
          jitterMs: 0,
          lossProbability: 1,
        ),
        random: DeterministicRandom(2),
        isDeviceRunning: (deviceId) => true,
        onMessage: (from, to, message) => delivered.add(from),
      );
      network.send(
        from: 'device-01',
        to: 'device-02',
        message: <String, Object?>{'payload': 'lost'},
      );
      _drain(clock, scheduler);
      expect(delivered, isEmpty);
      expect(network.stats.droppedLoss, 1);

      final duplicateClock = VirtualClock();
      final duplicateScheduler = SimulationScheduler(clock: duplicateClock);
      final duplicateDelivered = <String>[];
      final duplicateNetwork = VirtualNetwork(
        scheduler: duplicateScheduler,
        clock: duplicateClock,
        profile: const NetworkProfile(
          baseLatencyMs: 0,
          jitterMs: 0,
          duplicationProbability: 1,
        ),
        random: DeterministicRandom(3),
        isDeviceRunning: (deviceId) => true,
        onMessage: (from, to, message) => duplicateDelivered.add(from),
      );
      duplicateNetwork.send(
        from: 'device-01',
        to: 'device-02',
        message: <String, Object?>{'payload': 'duplicated'},
      );
      _drain(duplicateClock, duplicateScheduler);
      expect(duplicateDelivered, <String>['device-01', 'device-01']);
      expect(duplicateNetwork.stats.duplicated, 1);
    });

    test('接收方崩溃时消息被丢弃', () {
      final clock = VirtualClock();
      final scheduler = SimulationScheduler(clock: clock);
      final delivered = <String>[];
      final network = VirtualNetwork(
        scheduler: scheduler,
        clock: clock,
        profile: const NetworkProfile(baseLatencyMs: 5, jitterMs: 0),
        random: DeterministicRandom(4),
        isDeviceRunning: (deviceId) => deviceId != 'device-02',
        onMessage: (from, to, message) => delivered.add(from),
      );
      network.send(
        from: 'device-01',
        to: 'device-02',
        message: <String, Object?>{'payload': 'down'},
      );
      _drain(clock, scheduler);
      expect(delivered, isEmpty);
      expect(network.stats.droppedReceiverDown, 1);
    });
  });
}

void _drain(VirtualClock clock, SimulationScheduler scheduler) {
  while (!scheduler.isEmpty) {
    final task = scheduler.popNext();
    clock.advanceTo(task.timeMs);
    task.task();
  }
}
