// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:ledger_sqlite/ledger_sqlite.dart';

import '../sync/sync_controller.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({
    super.key,
    required this.store,
    required this.syncController,
  });

  final SqliteEventStore store;
  final SyncController syncController;

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final TextEditingController _hostController = TextEditingController();

  @override
  void dispose() {
    _hostController.dispose();
    super.dispose();
  }

  Future<void> _sync() async {
    await widget.syncController.syncFrom(_hostController.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.syncController,
      builder: (context, _) {
        final controller = widget.syncController;
        final eventCount = widget.store.count();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '本机：${widget.store.meta('device_id') ?? 'unknown'}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text('本地事件数：$eventCount'),
                    if (controller.addresses.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text('本机地址：${controller.addresses}'),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        FilledButton.icon(
                          onPressed: controller.busy
                              ? null
                              : controller.serverRunning
                              ? controller.stopServer
                              : controller.startServer,
                          icon: Icon(
                            controller.serverRunning
                                ? Icons.stop_circle
                                : Icons.play_circle,
                          ),
                          label: Text(
                            controller.serverRunning ? '停止服务' : '启动服务（作为接收端）',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '连接另一台设备',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _hostController,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: '对端 IP（如 192.168.1.20）',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: controller.busy ? null : _sync,
                      icon: const Icon(Icons.sync),
                      label: const Text('开始双向同步'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(controller.status),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '同步协议：Hello 交换版本向量 → 事件分批（500 条/批）→ Ack。'
              '双机验收：一端启动服务并生成 1000 条基准事件，另一端输入 IP 执行同步，'
              '记录耗时与事件数。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      },
    );
  }
}
