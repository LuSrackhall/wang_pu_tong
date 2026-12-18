import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/services/sync/sync_status_store.dart';

void main() {
  late Directory tempDir;
  late FileSyncStatusStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sync-status-store-test');
    store = FileSyncStatusStore(directoryProvider: () async => tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('缺失状态文件返回 null', () async {
    expect(await store.read(), isNull);
  });

  test('写入后从默认路径读回', () async {
    await store.write('{"version":1,"peers":{}}');

    expect(await store.read(), '{"version":1,"peers":{}}');
    expect(
      await File('${tempDir.path}/sync/sync_status.json').exists(),
      isTrue,
    );
  });

  test('支持自定义相对路径', () async {
    final custom = FileSyncStatusStore(
      directoryProvider: () async => tempDir,
      relativePath: 'sync/hub_sync_status.json',
    );

    await custom.write('hub');
    expect(await custom.read(), 'hub');
    expect(
      await File('${tempDir.path}/sync/hub_sync_status.json').exists(),
      isTrue,
    );
  });
}
