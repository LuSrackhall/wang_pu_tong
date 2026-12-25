import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/feedback/data/feedback_draft_store.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';

void main() {
  late Directory tempDir;
  late FileFeedbackDraftStore store;
  late DateTime fakeNow;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('wpt_draft_store_test_');
    fakeNow = DateTime.utc(2026, 12, 25, 12);
    store = FileFeedbackDraftStore(
      directoryProvider: () async => tempDir,
      clock: () => fakeNow,
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('1. drafts.json 原子结构与读回往返', () {
    test(
      'upsert 后 drafts.json 含 schema_version 与 active_feedback_id，新实例读回一致',
      () async {
        final FeedbackDraftRecord record = FeedbackDraftRecord(
          feedbackId: 'draft-roundtrip-1',
          kind: FeedbackKind.suggestion,
          description: '希望增加草稿箱',
          contact: '13800000000',
          includeDiagnostics: false,
          createdAt: DateTime.utc(2026, 12, 25, 10),
          updatedAt: DateTime.utc(2026, 12, 25, 11),
        );

        await store.upsert(record);

        final File file = File('${tempDir.path}/feedback/drafts.json');
        expect(file.existsSync(), isTrue);
        expect(File('${file.path}.tmp').existsSync(), isFalse);
        final Map<String, Object?> json =
            jsonDecode(await file.readAsString()) as Map<String, Object?>;
        expect(json['schema_version'], 1);
        expect(json['active_feedback_id'], 'draft-roundtrip-1');
        final List<Object?> drafts = json['drafts']! as List<Object?>;
        expect(drafts, hasLength(1));
        final Map<String, Object?> draft =
            drafts.single as Map<String, Object?>;
        expect(draft['feedbackId'], 'draft-roundtrip-1');
        expect(draft['kind'], 'suggestion');
        expect(draft['schema_version'], 1);

        final FileFeedbackDraftStore reopened = FileFeedbackDraftStore(
          directoryProvider: () async => tempDir,
          clock: () => fakeNow,
        );
        final List<FeedbackDraftRecord> listed = await reopened.list();
        expect(listed, hasLength(1));
        expect(listed.single.feedbackId, 'draft-roundtrip-1');
        expect(listed.single.kind, FeedbackKind.suggestion);
        expect(listed.single.description, '希望增加草稿箱');
        expect(listed.single.contact, '13800000000');
        expect(listed.single.includeDiagnostics, isFalse);
        expect(listed.single.createdAt, DateTime.utc(2026, 12, 25, 10));
        expect(listed.single.updatedAt, DateTime.utc(2026, 12, 25, 11));
        expect((await reopened.active())?.feedbackId, 'draft-roundtrip-1');
        expect(await reopened.activeId(), 'draft-roundtrip-1');
      },
    );
  });

  group('2. 多草稿 list/load/setActive/delete 与活跃回退', () {
    test('list 按 updatedAt 倒序，删除活跃草稿回退到最新剩余，全删后 activeId 为 null', () async {
      final FeedbackDraftRecord a = _record(
        'draft-multi-a',
        description: '草稿 A',
        updatedAt: DateTime.utc(2026, 12, 25, 9),
      );
      final FeedbackDraftRecord b = _record(
        'draft-multi-b',
        description: '草稿 B',
        updatedAt: DateTime.utc(2026, 12, 25, 10),
      );
      final FeedbackDraftRecord c = _record(
        'draft-multi-c',
        description: '草稿 C',
        updatedAt: DateTime.utc(2026, 12, 25, 11),
      );
      await store.upsert(a);
      await store.upsert(b);
      await store.upsert(c);

      final List<FeedbackDraftRecord> listed = await store.list();
      expect(
        listed.map((FeedbackDraftRecord r) => r.feedbackId).toList(),
        <String>['draft-multi-c', 'draft-multi-b', 'draft-multi-a'],
      );
      expect((await store.load('draft-multi-b'))?.description, '草稿 B');
      expect(await store.load('draft-missing'), isNull);

      await store.setActive('draft-multi-a');
      expect(await store.activeId(), 'draft-multi-a');
      expect((await store.active())?.feedbackId, 'draft-multi-a');

      await store.delete('draft-multi-a');
      expect(await store.activeId(), 'draft-multi-c');
      expect((await store.active())?.feedbackId, 'draft-multi-c');

      await store.delete('draft-multi-c');
      expect(await store.activeId(), 'draft-multi-b');

      await store.delete('draft-multi-b');
      expect(await store.activeId(), isNull);
      expect(await store.active(), isNull);
      expect(await store.list(), isEmpty);
    });
  });

  group('3. cacheAttachment 真实复制与路径安全', () {
    test('cacheAttachment 把真实源 PNG 复制到 draft_attachments 且字节一致', () async {
      final File sourceFile = File('${tempDir.path}/src_1.png');
      await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);
      final FeedbackAttachment source = FeedbackAttachment(
        path: sourceFile.path,
        name: 'src_1.png',
        mimeType: 'image/png',
      );

      final CachedFeedbackAttachment cached = await store.cacheAttachment(
        'draft-cache-1',
        source,
      );
      final String cachedName = cached.meta.cachedFileName;
      expect(RegExp(r'^[a-z0-9_.]+$').hasMatch(cachedName), isTrue);
      expect(cachedName.contains('/'), isFalse);
      expect(cachedName.contains('..'), isFalse);
      final File cachedFile = File(
        '${tempDir.path}/feedback/draft_attachments/draft-cache-1/$cachedName',
      );
      expect(cachedFile.existsSync(), isTrue);
      expect(await cachedFile.readAsBytes(), _tinyPngBytes);
      expect(cached.attachment.path, cachedFile.path);
      expect(cached.attachment.name, 'src_1.png');
      expect(cached.attachment.mimeType, 'image/png');
      expect(cached.meta.name, 'src_1.png');
      expect(cached.meta.sizeBytes, _tinyPngBytes.length);
      expect(cached.meta.mimeType, 'image/png');

      final FeedbackDraftRecord? loaded = await store.load('draft-cache-1');
      expect(loaded, isNotNull);
      expect(loaded!.attachments, hasLength(1));
      expect(loaded.attachments.single.cachedFileName, cachedName);

      final Directory dir = await store.getDraftAttachmentDirectory(
        'draft-cache-1',
      );
      expect(
        dir.path,
        '${tempDir.path}/feedback/draft_attachments/draft-cache-1',
      );
    });

    test('源 name 带路径穿越片段时 cachedFileName 只含安全字符且展示名保留', () async {
      final File sourceFile = File('${tempDir.path}/src_evil.png');
      await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);
      final CachedFeedbackAttachment cached = await store.cacheAttachment(
        'draft-cache-2',
        FeedbackAttachment(
          path: sourceFile.path,
          name: '../../evil name.png',
          mimeType: 'image/png',
        ),
      );

      expect(cached.meta.name, '../../evil name.png');
      expect(
        RegExp(r'^[a-z0-9_.]+$').hasMatch(cached.meta.cachedFileName),
        isTrue,
      );
      expect(cached.meta.cachedFileName.contains('/'), isFalse);
      expect(cached.meta.cachedFileName.contains('..'), isFalse);
      final File cachedFile = File(
        '${tempDir.path}/feedback/draft_attachments/draft-cache-2/${cached.meta.cachedFileName}',
      );
      expect(cachedFile.existsSync(), isTrue);
      expect(
        cachedFile.parent.path,
        '${tempDir.path}/feedback/draft_attachments/draft-cache-2',
      );
    });
  });

  group('4. 扩展名白名单', () {
    test('.txt 被拒绝且不产生新缓存文件', () async {
      final File sourceFile = File('${tempDir.path}/note.txt');
      await sourceFile.writeAsString('not an image');
      await expectLater(
        store.cacheAttachment(
          'draft-ext-1',
          FeedbackAttachment(path: sourceFile.path, name: 'note.txt'),
        ),
        throwsA(
          isA<FeedbackDraftCacheException>().having(
            (FeedbackDraftCacheException e) => e.userMessage,
            'userMessage',
            '仅支持 JPG/PNG 等常见图片格式',
          ),
        ),
      );
      final Directory dir = Directory(
        '${tempDir.path}/feedback/draft_attachments/draft-ext-1',
      );
      expect(dir.existsSync(), isFalse);
      expect(await store.load('draft-ext-1'), isNull);
    });

    test('.PNG 大写后缀被接受并规范化为小写扩展名', () async {
      final File sourceFile = File('${tempDir.path}/photo.PNG');
      await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);
      final CachedFeedbackAttachment cached = await store.cacheAttachment(
        'draft-ext-2',
        FeedbackAttachment(path: sourceFile.path, name: 'photo.PNG'),
      );
      expect(cached.meta.cachedFileName.endsWith('.png'), isTrue);
      final File cachedFile = File(
        '${tempDir.path}/feedback/draft_attachments/draft-ext-2/${cached.meta.cachedFileName}',
      );
      expect(cachedFile.existsSync(), isTrue);
    });
  });

  group('5. 单图 10 MB 上限', () {
    test('10 MB + 1 字节源文件被拒绝且不产生缓存文件', () async {
      final File sourceFile = File('${tempDir.path}/too_big.png');
      await sourceFile.writeAsBytes(
        Uint8List(10 * 1024 * 1024 + 1),
        flush: true,
      );
      await expectLater(
        store.cacheAttachment(
          'draft-big-1',
          FeedbackAttachment(path: sourceFile.path, name: 'too_big.png'),
        ),
        throwsA(
          isA<FeedbackDraftCacheException>().having(
            (FeedbackDraftCacheException e) => e.userMessage,
            'userMessage',
            '单张图片不能超过 10 MB',
          ),
        ),
      );
      final Directory dir = Directory(
        '${tempDir.path}/feedback/draft_attachments/draft-big-1',
      );
      expect(dir.existsSync(), isFalse);
    });
  });

  group('6. 总缓存 50 MB 最旧淘汰', () {
    test('写第 6 张 9 MB 图时淘汰最旧草稿附件且不改 updatedAt、无孤儿文件', () async {
      final List<File> sources = <File>[];
      for (int i = 1; i <= 6; i++) {
        final File file = File('${tempDir.path}/evict_src_$i.png');
        await file.writeAsBytes(Uint8List(9 * 1024 * 1024), flush: true);
        sources.add(file);
      }

      final Map<String, DateTime> updatedAtById = <String, DateTime>{};
      String? firstCachedName;
      for (int i = 1; i <= 5; i++) {
        final String id = 'evict-$i';
        final DateTime updatedAt = fakeNow.subtract(Duration(minutes: 30 - i));
        updatedAtById[id] = updatedAt;
        await store.upsert(
          _record(id, description: '草稿 $i', updatedAt: updatedAt),
        );
        final CachedFeedbackAttachment cached = await store.cacheAttachment(
          id,
          FeedbackAttachment(
            path: sources[i - 1].path,
            name: 'evict_src_$i.png',
            mimeType: 'image/png',
          ),
        );
        if (i == 1) {
          firstCachedName = cached.meta.cachedFileName;
        }
      }
      expect(await store.list(), hasLength(5));

      await store.upsert(
        _record('evict-6', description: '草稿 6', updatedAt: fakeNow),
      );
      final CachedFeedbackAttachment cached6 = await store.cacheAttachment(
        'evict-6',
        FeedbackAttachment(
          path: sources[5].path,
          name: 'evict_src_6.png',
          mimeType: 'image/png',
        ),
      );

      final FeedbackDraftRecord r1 = (await store.load('evict-1'))!;
      expect(r1.description, '草稿 1');
      expect(r1.attachments, isEmpty);
      expect(r1.updatedAt, updatedAtById['evict-1']);
      expect(
        File(
          '${tempDir.path}/feedback/draft_attachments/evict-1/$firstCachedName',
        ).existsSync(),
        isFalse,
      );
      expect(File(cached6.attachment.path).existsSync(), isTrue);
      expect(await File(cached6.attachment.path).length(), 9 * 1024 * 1024);

      final FeedbackDraftRecord r2 = (await store.load('evict-2'))!;
      expect(r2.updatedAt, updatedAtById['evict-2']);
      expect(r2.attachments, hasLength(1));

      final List<FeedbackDraftRecord> all = await store.list();
      expect(all, hasLength(6));
      final Set<String> onDisk = <String>{
        for (final FileSystemEntity entity in Directory(
          '${tempDir.path}/feedback/draft_attachments',
        ).listSync(recursive: true).whereType<File>())
          entity.path,
      };
      final Set<String> referenced = <String>{
        for (final FeedbackDraftRecord record in all)
          for (final FeedbackDraftAttachment attachment in record.attachments)
            '${tempDir.path}/feedback/draft_attachments/${record.feedbackId}/${attachment.cachedFileName}',
      };
      expect(onDisk, referenced);
    });
  });

  group('7. maxDrafts=20 淘汰', () {
    test('写入第 21 条草稿时删除最旧第 1 条及其附件目录，剩余 20 条', () async {
      final File sourceFile = File('${tempDir.path}/max_src.png');
      await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);

      for (int i = 1; i <= 20; i++) {
        await store.upsert(
          _record(
            'max-$i',
            description: '草稿 $i',
            updatedAt: fakeNow.subtract(Duration(minutes: 100 - i)),
          ),
        );
        await store.cacheAttachment(
          'max-$i',
          FeedbackAttachment(path: sourceFile.path, name: 'max_src.png'),
        );
      }
      expect(await store.list(), hasLength(20));
      expect(await store.activeId(), 'max-20');

      await store.upsert(
        _record(
          'max-21',
          description: '草稿 21',
          updatedAt: fakeNow.subtract(const Duration(minutes: 79)),
        ),
      );
      await store.cacheAttachment(
        'max-21',
        FeedbackAttachment(path: sourceFile.path, name: 'max_src.png'),
      );

      final List<FeedbackDraftRecord> listed = await store.list();
      expect(listed, hasLength(20));
      expect(
        listed.map((FeedbackDraftRecord r) => r.feedbackId).toSet(),
        isNot(contains('max-1')),
      );
      expect(await store.load('max-1'), isNull);
      expect(
        Directory(
          '${tempDir.path}/feedback/draft_attachments/max-1',
        ).existsSync(),
        isFalse,
      );
      expect(await store.activeId(), 'max-21');
    });
  });

  group('8. 30 天过期交叉', () {
    test('活跃旧草稿过期后回退到最近草稿，全部过期后 active 为 null', () async {
      final DateTime base = DateTime.utc(2026, 12, 25, 12);
      fakeNow = base.subtract(const Duration(days: 35));
      final File sourceFile = File('${tempDir.path}/exp_src.png');
      await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);

      await store.upsert(
        _record(
          'exp-old',
          description: '旧草稿',
          updatedAt: base.subtract(const Duration(days: 34)),
        ),
      );
      await store.cacheAttachment(
        'exp-old',
        FeedbackAttachment(path: sourceFile.path, name: 'exp_src.png'),
      );
      await store.upsert(
        _record(
          'exp-active-old',
          description: '过期活跃草稿',
          updatedAt: base.subtract(const Duration(days: 33)),
        ),
      );
      await store.cacheAttachment(
        'exp-active-old',
        FeedbackAttachment(path: sourceFile.path, name: 'exp_src.png'),
      );
      await store.upsert(
        _record(
          'exp-recent',
          description: '最近草稿',
          updatedAt: base.subtract(const Duration(days: 10)),
        ),
      );
      await store.cacheAttachment(
        'exp-recent',
        FeedbackAttachment(path: sourceFile.path, name: 'exp_src.png'),
      );
      await store.setActive('exp-active-old');

      fakeNow = base;
      final List<FeedbackDraftRecord> listed = await store.list();
      expect(
        listed.map((FeedbackDraftRecord r) => r.feedbackId).toList(),
        <String>['exp-recent'],
      );
      expect(await store.activeId(), 'exp-recent');
      expect((await store.active())?.feedbackId, 'exp-recent');
      expect(
        Directory(
          '${tempDir.path}/feedback/draft_attachments/exp-old',
        ).existsSync(),
        isFalse,
      );
      expect(
        Directory(
          '${tempDir.path}/feedback/draft_attachments/exp-active-old',
        ).existsSync(),
        isFalse,
      );
      expect(
        Directory(
          '${tempDir.path}/feedback/draft_attachments/exp-recent',
        ).existsSync(),
        isTrue,
      );

      fakeNow = base.add(const Duration(days: 30));
      expect(await store.active(), isNull);
      expect(await store.activeId(), isNull);
    });

    test('非活跃旧草稿过期被清理而活跃新草稿保留', () async {
      final DateTime base = DateTime.utc(2026, 12, 25, 12);
      fakeNow = base.subtract(const Duration(days: 30));
      final File sourceFile = File('${tempDir.path}/exp2_src.png');
      await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);

      await store.upsert(
        _record(
          'exp-stale',
          description: '过期非活跃草稿',
          updatedAt: base.subtract(const Duration(days: 31)),
        ),
      );
      await store.cacheAttachment(
        'exp-stale',
        FeedbackAttachment(path: sourceFile.path, name: 'exp2_src.png'),
      );
      await store.upsert(
        _record(
          'exp-new',
          description: '活跃新草稿',
          updatedAt: base.subtract(const Duration(days: 1)),
        ),
      );
      await store.cacheAttachment(
        'exp-new',
        FeedbackAttachment(path: sourceFile.path, name: 'exp2_src.png'),
      );
      await store.setActive('exp-new');

      fakeNow = base;
      final List<FeedbackDraftRecord> listed = await store.list();
      expect(
        listed.map((FeedbackDraftRecord r) => r.feedbackId).toList(),
        <String>['exp-new'],
      );
      expect(await store.activeId(), 'exp-new');
      expect((await store.active())?.feedbackId, 'exp-new');
      expect(
        Directory(
          '${tempDir.path}/feedback/draft_attachments/exp-stale',
        ).existsSync(),
        isFalse,
      );
    });
  });

  group('9. removeAttachment 与 delete 清盘', () {
    test('removeAttachment 删除缓存文件且不改 updatedAt，delete 递归删除附件目录', () async {
      final File sourceFile = File('${tempDir.path}/clean_src.png');
      await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);
      final FeedbackDraftRecord record = _record(
        'clean-1',
        description: '原文',
        updatedAt: fakeNow,
      );
      await store.upsert(record);
      final CachedFeedbackAttachment cached = await store.cacheAttachment(
        'clean-1',
        FeedbackAttachment(path: sourceFile.path, name: 'clean_src.png'),
      );

      await store.removeAttachment('clean-1', cached.meta.cachedFileName);
      final FeedbackDraftRecord afterRemove = (await store.load('clean-1'))!;
      expect(afterRemove.description, '原文');
      expect(afterRemove.updatedAt, record.updatedAt);
      expect(afterRemove.attachments, isEmpty);
      expect(File(cached.attachment.path).existsSync(), isFalse);

      await store.cacheAttachment(
        'clean-1',
        FeedbackAttachment(path: sourceFile.path, name: 'clean_src.png'),
      );
      await store.cacheAttachment(
        'clean-1',
        FeedbackAttachment(path: sourceFile.path, name: 'clean_src.png'),
      );
      final Directory dir = await store.getDraftAttachmentDirectory('clean-1');
      expect(dir.existsSync(), isTrue);
      expect(dir.listSync().whereType<File>().length, 2);

      await store.delete('clean-1');
      expect(dir.existsSync(), isFalse);
      expect(await store.load('clean-1'), isNull);
    });
  });

  group('10. 缓存文件外部丢失容错', () {
    test(
      '手动删除 1 个缓存文件后 load/list 只返回存在项并置 lastLoadDroppedMissingAttachments',
      () async {
        final File sourceFile = File('${tempDir.path}/missing_src.png');
        await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);
        await store.upsert(
          _record('missing-1', description: '缺失附件草稿', updatedAt: fakeNow),
        );
        final CachedFeedbackAttachment first = await store.cacheAttachment(
          'missing-1',
          FeedbackAttachment(path: sourceFile.path, name: 'missing_src.png'),
        );
        final CachedFeedbackAttachment second = await store.cacheAttachment(
          'missing-1',
          FeedbackAttachment(path: sourceFile.path, name: 'missing_src.png'),
        );
        await File(first.attachment.path).delete();

        final List<FeedbackDraftRecord> listed = await store.list();
        expect(listed.single.attachments, hasLength(1));
        expect(
          listed.single.attachments.single.cachedFileName,
          second.meta.cachedFileName,
        );
        expect(store.lastLoadDroppedMissingAttachments, isTrue);

        final FeedbackDraftRecord? loaded = await store.load('missing-1');
        expect(loaded!.attachments, hasLength(1));
        expect(
          loaded.attachments.single.cachedFileName,
          second.meta.cachedFileName,
        );
      },
    );
  });

  group('11. JSON 损坏容错', () {
    test('drafts.json 损坏时 list 返回空列表，后续 upsert 重建合法 JSON', () async {
      final File file = File('${tempDir.path}/feedback/drafts.json');
      await file.parent.create(recursive: true);
      await file.writeAsString('{broken json');

      expect(await store.list(), isEmpty);

      await store.upsert(
        _record('recover-1', description: '损坏后重建', updatedAt: fakeNow),
      );
      final Map<String, Object?> rebuilt =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      expect(rebuilt['schema_version'], 1);
      expect(rebuilt['drafts'], hasLength(1));
      expect((await store.list()).single.feedbackId, 'recover-1');
    });
  });

  group('12. 串行写队列并发安全', () {
    test('30 个并发 upsert 不丢写且磁盘 JSON 可解析', () async {
      final List<Future<void>> futures = <Future<void>>[];
      for (int i = 0; i < 30; i++) {
        futures.add(
          store.upsert(
            _record(
              'queue-$i',
              description: '并发 $i',
              updatedAt: fakeNow.add(Duration(minutes: i)),
            ),
          ),
        );
      }
      await Future.wait(futures);

      final List<FeedbackDraftRecord> listed = await store.list();
      expect(listed, hasLength(20));
      expect(
        listed.map((FeedbackDraftRecord r) => r.feedbackId).toSet(),
        <String>{for (int i = 10; i < 30; i++) 'queue-$i'},
      );
      final Map<String, Object?> json =
          jsonDecode(
                await File(
                  '${tempDir.path}/feedback/drafts.json',
                ).readAsString(),
              )
              as Map<String, Object?>;
      expect(json['drafts'], hasLength(20));

      await Future.wait(<Future<void>>[
        store.setActive('queue-15'),
        store.delete('queue-12'),
      ]);
      expect(await store.activeId(), 'queue-15');
      expect(await store.load('queue-12'), isNull);
    });

    test('同一 feedbackId 并发 upsert 最终 load 等于最后一次入队值', () async {
      await Future.wait(<Future<void>>[
        for (int i = 0; i < 10; i++)
          store.upsert(
            _record(
              'queue-same',
              description: '版本 $i',
              updatedAt: fakeNow.add(Duration(minutes: i)),
            ),
          ),
      ]);
      final FeedbackDraftRecord? loaded = await store.load('queue-same');
      expect(loaded, isNotNull);
      expect(loaded!.description, '版本 9');
    });

    test('跨实例并发 upsert 不互抢 .tmp 文件且 drafts.json 始终可解析', () async {
      final List<FileFeedbackDraftStore> instances =
          List<FileFeedbackDraftStore>.generate(
            2,
            (_) => FileFeedbackDraftStore(
              directoryProvider: () async => tempDir,
              clock: () => fakeNow,
            ),
          );
      final List<Future<void>> writes = <Future<void>>[];
      for (int i = 0; i < instances.length; i++) {
        for (int j = 0; j < 5; j++) {
          writes.add(
            instances[i].upsert(
              _record(
                'cross-$i-$j',
                description: '跨实例 $i-$j',
                updatedAt: fakeNow.add(Duration(minutes: i * 10 + j)),
              ),
            ),
          );
        }
      }
      await Future.wait(writes);

      final File file = File('${tempDir.path}/feedback/drafts.json');
      final Map<String, Object?> json =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      final List<Object?> drafts = json['drafts']! as List<Object?>;
      expect(
        drafts.length,
        lessThanOrEqualTo(FileFeedbackDraftStore.maxDrafts),
      );
      expect(drafts, isNotEmpty);
      expect(
        Directory('${tempDir.path}/feedback')
            .listSync()
            .whereType<File>()
            .where((File f) => f.path.endsWith('.tmp')),
        isEmpty,
      );
    });
  });

  group('13. 隔离：history.json 与数据库文件字节不变', () {
    test('执行全部草稿操作后 history.json 与 wang_pu_tong_ledger.db 字节未变', () async {
      final File historyFile = File('${tempDir.path}/feedback/history.json');
      await historyFile.parent.create(recursive: true);
      const String historyText =
          '{"schema_version":1,"entries":[{"feedback_id":"WPT-FB-20261225-AAAAAA"}]}';
      await historyFile.writeAsString(historyText);
      final File dbFile = File('${tempDir.path}/wang_pu_tong_ledger.db');
      final List<int> dbBytes = List<int>.generate(128, (int i) => i % 256);
      await dbFile.writeAsBytes(dbBytes, flush: true);
      final List<int> historyBefore = await historyFile.readAsBytes();
      final List<int> dbBefore = await dbFile.readAsBytes();

      final File sourceFile = File('${tempDir.path}/iso_src.png');
      await sourceFile.writeAsBytes(_tinyPngBytes, flush: true);
      await store.upsert(
        _record('iso-1', description: '隔离草稿', updatedAt: fakeNow),
      );
      await store.cacheAttachment(
        'iso-1',
        FeedbackAttachment(path: sourceFile.path, name: 'iso_src.png'),
      );
      await store.list();
      await store.load('iso-1');
      await store.active();
      await store.activeId();
      await store.setActive('iso-1');
      final CachedFeedbackAttachment cached = await store.cacheAttachment(
        'iso-1',
        FeedbackAttachment(path: sourceFile.path, name: 'iso_src.png'),
      );
      await store.removeAttachment('iso-1', cached.meta.cachedFileName);
      await store.delete('iso-1');
      fakeNow = fakeNow.add(const Duration(days: 31));
      await store.list();

      expect(await historyFile.readAsBytes(), historyBefore);
      expect(await dbFile.readAsBytes(), dbBefore);
      expect(await historyFile.readAsString(), historyText);
    });
  });
}

FeedbackDraftRecord _record(
  String feedbackId, {
  required DateTime updatedAt,
  String description = '',
  FeedbackKind kind = FeedbackKind.issue,
  String? contact,
  bool includeDiagnostics = true,
  DateTime? createdAt,
}) {
  return FeedbackDraftRecord(
    feedbackId: feedbackId,
    kind: kind,
    description: description,
    contact: contact,
    includeDiagnostics: includeDiagnostics,
    createdAt: createdAt ?? updatedAt,
    updatedAt: updatedAt,
  );
}

// 1x1 透明 PNG，与 feedback_page_test.dart 的 _tinyPngBytes 相同。
final Uint8List _tinyPngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);
