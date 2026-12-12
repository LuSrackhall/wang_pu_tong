// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../sync/sync_controller.dart';

class EventsPage extends StatefulWidget {
  const EventsPage({
    super.key,
    required this.store,
    required this.syncController,
  });

  final SqliteEventStore store;
  final SyncController syncController;

  @override
  State<EventsPage> createState() => _EventsPageState();
}

class _EventsPageState extends State<EventsPage> {
  List<LedgerEvent> _events = const <LedgerEvent>[];
  int _count = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() {
      _count = widget.store.count();
      _events = widget.store.latest(limit: 100);
    });
  }

  Future<void> _generateBenchmark() async {
    await widget.syncController.generateBenchmarkEvents(count: 1000);
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.syncController,
      builder: (context, _) {
        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '事件总数：$_count',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          widget.syncController.status,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新',
                    onPressed: _reload,
                    icon: const Icon(Icons.refresh),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: widget.syncController.busy
                        ? null
                        : _generateBenchmark,
                    icon: const Icon(Icons.bolt),
                    label: const Text('生成 1000 条基准事件'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _events.isEmpty
                  ? const Center(child: Text('暂无事件，先扫码或生成基准事件。'))
                  : ListView.separated(
                      itemCount: _events.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final event = _events[index];
                        final payload = event.payload;
                        final value = payload['value'];
                        final valueMap = value is Map
                            ? value
                            : const <String, Object?>{};
                        final barcode = valueMap['barcode'] as String?;
                        final benchIndex = valueMap['index'];
                        final spikeKey = payload['key'] as String?;
                        return ListTile(
                          dense: true,
                          leading: Icon(
                            spikeKey == 'spike.scan'
                                ? Icons.qr_code
                                : Icons.bolt,
                          ),
                          title: Text(
                            barcode ??
                                (benchIndex == null
                                    ? event.type
                                    : '${event.type} #$benchIndex'),
                          ),
                          subtitle: Text(
                            '${event.deviceId.substring(0, 8)} · seq ${event.seq} · '
                            '${event.eventId.substring(0, 8)}',
                          ),
                          trailing: Text(
                            event.receivedAt
                                .toLocal()
                                .toIso8601String()
                                .substring(11, 19),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}
