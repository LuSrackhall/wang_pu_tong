import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';

void main() {
  group('shortIdentifierHash', () {
    test('返回 SHA-256 前 12 位十六进制', () {
      const String raw = 'store-1234567890';
      final String expected = sha256
          .convert(utf8.encode(raw))
          .toString()
          .substring(0, 12);

      expect(shortIdentifierHash(raw), expected);
      expect(shortIdentifierHash(raw)!.length, 12);
    });

    test('空值返回 null', () {
      expect(shortIdentifierHash(null), isNull);
      expect(shortIdentifierHash('   '), isNull);
    });
  });

  test('FeedbackPackage.toMarkdown 渲染反馈与诊断信息', () {
    final FeedbackDiagnostics diagnostics = _diagnostics();
    final String markdown = FeedbackPackage(
      draft: const FeedbackDraft(
        kind: FeedbackKind.issue,
        description: '收银页闪退',
        contact: '13800000000',
      ),
      diagnostics: diagnostics,
    ).toMarkdown();

    expect(markdown, contains('# 旺铺通意见反馈'));
    expect(markdown, contains('- 类型：问题'));
    expect(markdown, contains('- 描述：收银页闪退'));
    expect(markdown, contains('- 联系方式：13800000000'));
    expect(markdown, contains('## 图片附件'));
    expect(markdown, contains('（无附件）'));
    expect(markdown, contains('| 应用版本 | 0.1.0+1 |'));
    expect(markdown, contains('| 构建提交 | abc1234 |'));
    expect(markdown, contains('| 构建时间 | 2025-12-13T04:00:00.000Z |'));
    expect(markdown, contains('| 设备型号 | Pixel 7 |'));
    expect(markdown, contains('| 店铺 ID（哈希） | aaaaaaaaaaaa |'));
    expect(markdown, contains('| 设备 ID（哈希） | bbbbbbbbbbbb |'));
    expect(markdown, contains('| 店铺拓扑 | 主收银机档 |'));
    expect(markdown, contains('| 设备角色 | 主收银机 |'));
    expect(markdown, contains('| 店铺数据事件总数 | 42 |'));
    expect(markdown, contains('## 最近日志（最多 100 条）'));
    expect(markdown, contains('INFO 应用启动'));
  });

  test('FeedbackPackage.toMarkdown 渲染图片附件清单', () {
    final String markdown = FeedbackPackage(
      draft: const FeedbackDraft(
        kind: FeedbackKind.consultation,
        description: '如何使用同步功能',
        attachments: <FeedbackAttachment>[
          FeedbackAttachment(
            path: '/tmp/screenshot.png',
            name: 'screenshot.png',
          ),
          FeedbackAttachment(path: '/tmp/photo.jpg', name: 'photo.jpg'),
        ],
      ),
    ).toMarkdown();

    expect(markdown, contains('- 类型：使用咨询'));
    expect(markdown, contains('## 图片附件'));
    expect(markdown, contains('- 图片 1：screenshot.png'));
    expect(markdown, contains('- 图片 2：photo.jpg'));
    expect(markdown, isNot(contains('（无附件）')));
  });

  test('反馈类型包含问题、建议、使用咨询与其他四类', () {
    expect(FeedbackKind.values, hasLength(4));
    expect(
      FeedbackKind.values.map((FeedbackKind kind) => kind.label).toList(),
      <String>['问题', '建议', '使用咨询', '其他'],
    );
    expect(FeedbackKind.tryParse('consultation'), FeedbackKind.consultation);
    expect(FeedbackKind.tryParse('other'), FeedbackKind.other);
  });

  test('未附带诊断信息时明确标注', () {
    final String markdown = FeedbackPackage(
      draft: const FeedbackDraft(
        kind: FeedbackKind.suggestion,
        description: '希望支持批量导入',
        includeDiagnostics: false,
      ),
    ).toMarkdown();

    expect(markdown, contains('未包含诊断信息。'));
    expect(markdown, isNot(contains('| 字段 | 值 |')));
  });

  test('构建时间非法或缺失时保留原文或标注未知', () {
    final FeedbackDiagnostics invalid = _diagnosticsWithBuildTimestamp(
      'build-1234',
    );
    final String invalidMarkdown = FeedbackPackage(
      draft: const FeedbackDraft(kind: FeedbackKind.issue, description: '构建时间'),
      diagnostics: invalid,
    ).toMarkdown();
    expect(invalidMarkdown, contains('| 构建时间 | build-1234 |'));

    final FeedbackDiagnostics missing = _diagnosticsWithBuildTimestamp(null);
    final String missingMarkdown = FeedbackPackage(
      draft: const FeedbackDraft(kind: FeedbackKind.issue, description: '构建时间'),
      diagnostics: missing,
    ).toMarkdown();
    expect(missingMarkdown, contains('| 构建时间 | 未知 |'));
  });

  test('FeedbackDiagnostics.toJson 使用白名单字段与哈希 ID', () {
    final Map<String, Object?> json = _diagnostics().toJson();
    final String encoded = jsonEncode(json);

    expect(json['schema_version'], feedbackDiagnosticsSchemaVersion);
    expect(json['store_id_hash'], 'aaaaaaaaaaaa');
    expect(json['device_id_hash'], 'bbbbbbbbbbbb');
    expect(json.containsKey('store_id'), isFalse);
    expect(json.containsKey('device_id'), isFalse);
    expect(json.containsKey('amount'), isFalse);
    expect(encoded, isNot(contains('01J8ZQ4V7K2M9R5T3X6B8N0C1D')));
    expect(encoded, isNot(contains('device-abcdefghijklmnopqrstuvwxyz')));
  });

  group('generateFeedbackId', () {
    test('输出 WPT-FB-YYYYMMDD-XXXXXX 格式', () {
      final String id = generateFeedbackId(
        now: DateTime(2026, 7, 4),
        random: Random(42),
      );

      expect(id, matches(RegExp(r'^WPT-FB-20260704-[0-9A-HJKMNP-TV-Z]{6}$')));
    });

    test('测试可注入时间与随机源', () {
      final String first = generateFeedbackId(
        now: DateTime.utc(2026, 12, 13),
        random: Random(1),
      );
      final String second = generateFeedbackId(
        now: DateTime.utc(2026, 12, 13),
        random: Random(2),
      );

      expect(first.startsWith('WPT-FB-20261213-'), isTrue);
      expect(second.startsWith('WPT-FB-20261213-'), isTrue);
      expect(first, isNot(second));
    });
  });

  test('FeedbackPackage.toMarkdown 输出机器可读 frontmatter 与可见编号', () {
    final FeedbackPackage package = FeedbackPackage(
      draft: const FeedbackDraft(
        kind: FeedbackKind.suggestion,
        description: '希望支持批量导入',
      ),
      diagnostics: _diagnostics(),
      feedbackId: 'WPT-FB-20261213-ABC123',
      createdAt: DateTime.utc(2026, 12, 13, 5),
    );

    final String markdown = package.toMarkdown();

    expect(markdown, startsWith('---\nfeedback_id: WPT-FB-20261213-ABC123\n'));
    expect(markdown, contains('feedback_kind: suggestion'));
    expect(markdown, contains('created_at: 2026-12-13T05:00:00.000Z'));
    expect(markdown, contains('app_version: 0.1.0+1'));
    expect(markdown, contains('platform: android'));
    expect(markdown, contains('- 反馈编号：WPT-FB-20261213-ABC123'));
  });

  test('FeedbackPackage.toIssueMarkdown 去除联系方式但保留反馈编号', () {
    final FeedbackPackage package = FeedbackPackage(
      draft: const FeedbackDraft(
        kind: FeedbackKind.issue,
        description: '收银页闪退',
        contact: '13800000000',
      ),
      diagnostics: _diagnostics(),
      feedbackId: 'WPT-FB-20261213-ABC123',
      createdAt: DateTime.utc(2026, 12, 13, 5),
    );

    final String markdown = package.toIssueMarkdown();

    expect(markdown, contains('feedback_id: WPT-FB-20261213-ABC123'));
    expect(markdown, contains('- 反馈编号：WPT-FB-20261213-ABC123'));
    expect(markdown, isNot(contains('联系方式')));
    expect(markdown, isNot(contains('13800000000')));
    expect(package.toMarkdown(), contains('联系方式：13800000000'));
  });

  test('FeedbackPackage 未显式传入编号时自动生成', () {
    final FeedbackPackage package = FeedbackPackage(
      draft: const FeedbackDraft(kind: FeedbackKind.other, description: '其他反馈'),
    );

    expect(
      package.feedbackId,
      matches(RegExp(r'^WPT-FB-\d{8}-[0-9A-HJKMNP-TV-Z]{6}$')),
    );
    expect(package.createdAt.isUtc, isTrue);
  });
}

FeedbackDiagnostics _diagnostics() =>
    _diagnosticsWithBuildTimestamp('1765598400');

FeedbackDiagnostics _diagnosticsWithBuildTimestamp(String? buildTimestamp) {
  return FeedbackDiagnostics(
    generatedAt: DateTime.utc(2026, 12, 13, 4),
    appVersion: '0.1.0+1',
    buildCommit: 'abc1234',
    buildTimestamp: buildTimestamp,
    platform: 'android',
    osVersion: 'Android 14',
    processorCount: 8,
    deviceModel: 'Pixel 7',
    storeIdHash: 'aaaaaaaaaaaa',
    deviceIdHash: 'bbbbbbbbbbbb',
    topology: StoreTopology.hub,
    role: StoreRole.storeHost,
    pairedDeviceCount: 3,
    lastSuccessfulSyncAt: DateTime.utc(2026, 12, 13, 3, 50),
    syncFailureCount: 1,
    syncGapEventCount: 2,
    eventCount: 42,
    lastEventAt: DateTime.utc(2026, 12, 13, 3, 55),
    recentLogs: <String>['[2026-12-13T03:59:00.000Z] INFO 应用启动'],
  );
}
