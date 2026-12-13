import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledger_core/ledger_core.dart';
import 'package:pos_app/features/feedback/data/feedback_relay_client.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';

void main() {
  group('HttpFeedbackRelayClient', () {
    test('未配置端点时不可用且提交抛出配置异常', () async {
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: '   ',
      );

      expect(client.isAvailable, isFalse);
      await expectLater(
        () => client.submit(_package()),
        throwsA(
          isA<FeedbackRelayException>().having(
            (FeedbackRelayException e) => e.code,
            'code',
            'relay_not_configured',
          ),
        ),
      );
    });

    test('成功提交 POST 公开载荷并解析 Issue 编号与链接', () async {
      final _FakeHttpClient http = _FakeHttpClient(
        (Uri uri, String? body) async => _FakeHttpClientResponse(
          jsonEncode(<String, Object?>{
            'issue_number': 42,
            'issue_url':
                'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
          }),
          statusCode: 201,
        ),
      );
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev/',
        token: 'app-token',
        httpClient: http,
      );

      final Directory tempDir = await Directory.systemTemp.createTemp('relay');
      addTearDown(() => tempDir.delete(recursive: true));
      final File image = File('${tempDir.path}/photo.png');
      await image.writeAsBytes(<int>[137, 80, 78, 71]);

      final FeedbackRelayResult result = await client.submit(
        _package(contact: '老板微信', attachmentPath: image.path),
      );

      expect(result.issueNumber, 42);
      expect(
        result.issueUrl,
        'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
      );
      expect(http.lastUri, Uri.parse('https://relay.example.dev/v1/feedback'));
      expect(http.lastAuthorization, 'Bearer app-token');

      final Map<String, Object?> payload =
          jsonDecode(http.lastBody!) as Map<String, Object?>;
      expect(payload['feedback_id'], 'WPT-FB-20261213-ABC123');
      expect(payload['kind'], 'issue');
      expect(payload['description'], '收银时偶发闪退');
      expect(payload['app_version'], '0.1.0');
      expect(payload['platform'], 'android');
      expect(payload['diagnostics'], isA<Map<String, Object?>>());
      // 隐私边界：在线提交不携带联系方式，但会携带图片。
      expect(payload.containsKey('contact'), isFalse);
      expect(http.lastBody, isNot(contains('老板微信')));
      final List<Object?> images = payload['images']! as List<Object?>;
      expect(images, hasLength(1));
      final Map<String, Object?> image0 =
          images.single! as Map<String, Object?>;
      expect(image0['name'], 'photo.png');
      expect(image0['mime_type'], 'image/png');
      expect(image0['data_base64'], base64Encode(<int>[137, 80, 78, 71]));
    });

    test('无图片时载荷 images 为空数组', () async {
      final _FakeHttpClient http = _FakeHttpClient(
        (Uri uri, String? body) async => _FakeHttpClientResponse(
          jsonEncode(<String, Object?>{
            'issue_number': 1,
            'issue_url': 'https://x/1',
          }),
          statusCode: 201,
        ),
      );
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        httpClient: http,
      );

      await client.submit(_package());
      final Map<String, Object?> payload =
          jsonDecode(http.lastBody!) as Map<String, Object?>;
      expect(payload['images'], isEmpty);
    });

    test('图片文件缺失时抛出 image_read_failed', () async {
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        httpClient: _FakeHttpClient(
          (Uri uri, String? body) async => _FakeHttpClientResponse('{}'),
        ),
      );

      await expectLater(
        () =>
            client.submit(_package(attachmentPath: '/nonexistent/missing.png')),
        throwsA(
          isA<FeedbackRelayException>().having(
            (FeedbackRelayException e) => e.code,
            'code',
            'image_read_failed',
          ),
        ),
      );
    });

    test('单张图片超过上限时抛出 image_too_large 且不发起请求', () async {
      final _FakeHttpClient http = _FakeHttpClient(
        (Uri uri, String? body) async => _FakeHttpClientResponse('{}'),
      );
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        httpClient: http,
      );
      final Directory tempDir = await Directory.systemTemp.createTemp('relay');
      addTearDown(() => tempDir.delete(recursive: true));
      final File big = File('${tempDir.path}/big.png');
      await big.writeAsBytes(
        List<int>.filled(HttpFeedbackRelayClient.maxImageBytes + 1, 0),
      );

      await expectLater(
        () => client.submit(_package(attachmentPath: big.path)),
        throwsA(
          isA<FeedbackRelayException>().having(
            (FeedbackRelayException e) => e.code,
            'code',
            'image_too_large',
          ),
        ),
      );
      expect(http.lastUri, isNull);
    });

    test('buildPayload 按扩展名推断 mime 类型', () async {
      final Directory tempDir = await Directory.systemTemp.createTemp('relay');
      addTearDown(() => tempDir.delete(recursive: true));
      final File jpeg = File('${tempDir.path}/shot.JPEG');
      await jpeg.writeAsBytes(<int>[1, 2, 3]);

      final Map<String, Object?> payload =
          await HttpFeedbackRelayClient.buildPayload(
            _package(attachmentPath: jpeg.path, attachmentName: 'shot.JPEG'),
          );
      final List<Object?> images = payload['images']! as List<Object?>;
      expect(
        (images.single! as Map<String, Object?>)['mime_type'],
        'image/jpeg',
      );
    });

    test('超时抛出可读的 FeedbackRelayException', () async {
      final Completer<HttpClientResponse> never =
          Completer<HttpClientResponse>();
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        requestTimeout: const Duration(milliseconds: 20),
        httpClient: _FakeHttpClient((Uri uri, String? body) => never.future),
      );

      await expectLater(
        () => client.submit(_package()),
        throwsA(
          isA<FeedbackRelayException>().having(
            (FeedbackRelayException e) => e.code,
            'code',
            'timeout',
          ),
        ),
      );
    });

    test('HTTP 错误映射为中继错误码', () async {
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        httpClient: _FakeHttpClient(
          (Uri uri, String? body) async => _FakeHttpClientResponse(
            jsonEncode(<String, Object?>{'error': 'github_create_failed'}),
            statusCode: 502,
          ),
        ),
      );

      await expectLater(
        () => client.submit(_package()),
        throwsA(
          isA<FeedbackRelayException>()
              .having(
                (FeedbackRelayException e) => e.code,
                'code',
                'github_create_failed',
              )
              .having(
                (FeedbackRelayException e) => e.message,
                'message',
                '反馈中继创建 Issue 失败',
              ),
        ),
      );
    });

    test('无错误码的 HTTP 错误给出状态码提示', () async {
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        httpClient: _FakeHttpClient(
          (Uri uri, String? body) async =>
              _FakeHttpClientResponse('<html>', statusCode: 500),
        ),
      );

      await expectLater(
        () => client.submit(_package()),
        throwsA(
          isA<FeedbackRelayException>().having(
            (FeedbackRelayException e) => e.message,
            'message',
            '在线提交失败：HTTP 500',
          ),
        ),
      );
    });

    test('非法 JSON 响应视为非法响应', () async {
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        httpClient: _FakeHttpClient(
          (Uri uri, String? body) async =>
              _FakeHttpClientResponse('not-json', statusCode: 201),
        ),
      );

      await expectLater(
        () => client.submit(_package()),
        throwsA(
          isA<FeedbackRelayException>().having(
            (FeedbackRelayException e) => e.code,
            'code',
            'invalid_response',
          ),
        ),
      );
    });

    test('缺少 issue_number 的响应视为非法响应', () async {
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        httpClient: _FakeHttpClient(
          (Uri uri, String? body) async => _FakeHttpClientResponse(
            jsonEncode(<String, Object?>{'issue_url': 'https://x/1'}),
            statusCode: 201,
          ),
        ),
      );

      await expectLater(
        () => client.submit(_package()),
        throwsA(
          isA<FeedbackRelayException>().having(
            (FeedbackRelayException e) => e.code,
            'code',
            'invalid_response',
          ),
        ),
      );
    });

    test('网络错误映射为 network_error', () async {
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev',
        httpClient: _FakeHttpClient(
          (Uri uri, String? body) async =>
              throw const SocketException('connection refused'),
        ),
      );

      await expectLater(
        () => client.submit(_package()),
        throwsA(
          isA<FeedbackRelayException>().having(
            (FeedbackRelayException e) => e.code,
            'code',
            'network_error',
          ),
        ),
      );
    });

    test('默认超时为 30 秒（含图片上传）且端点去除尾部斜杠', () {
      final HttpFeedbackRelayClient client = HttpFeedbackRelayClient(
        endpoint: 'https://relay.example.dev/',
        httpClient: _FakeHttpClient(
          (Uri uri, String? body) async => _FakeHttpClientResponse('{}'),
        ),
      );

      expect(client.requestTimeout, const Duration(seconds: 30));
      expect(client.isAvailable, isTrue);
    });

    test('FeedbackRelayConfig 未注入时为空字符串', () {
      expect(FeedbackRelayConfig.endpoint, '');
      expect(FeedbackRelayConfig.token, '');
    });

    test('大量诊断日志时载荷受预算约束且保留最新条目', () async {
      final List<String> logs = <String>[
        for (int i = 0; i < 100; i++)
          '[${i.toString().padLeft(3, '0')}] ${'x' * 4080}',
      ];
      final Map<String, Object?> payload =
          await HttpFeedbackRelayClient.buildPayload(
            _package(recentLogs: logs),
          );

      expect(jsonEncode(payload).length, lessThan(60 * 1024));
      final Map<String, Object?> diagnostics =
          payload['diagnostics']! as Map<String, Object?>;
      final List<Object?> kept = diagnostics['recent_logs']! as List<Object?>;
      expect(kept, isNotEmpty);
      expect(kept.last, logs.last);
      expect(kept.contains(logs.first), isFalse);
      final int totalChars = kept.fold<int>(
        0,
        (int sum, Object? log) => sum + (log! as String).length,
      );
      expect(
        totalChars,
        lessThanOrEqualTo(HttpFeedbackRelayClient.relayLogBudgetChars),
      );
    });

    test('少量诊断日志原样保留', () async {
      final List<String> logs = <String>[
        '[2026-12-13T03:59:00.000Z] INFO 应用启动',
        '[2026-12-13T03:59:30.000Z] WARN 网络抖动',
      ];
      final Map<String, Object?> payload =
          await HttpFeedbackRelayClient.buildPayload(
            _package(recentLogs: logs),
          );
      final Map<String, Object?> diagnostics =
          payload['diagnostics']! as Map<String, Object?>;
      expect(diagnostics['recent_logs'], logs);
    });
  });
}

FeedbackPackage _package({
  String? contact,
  String? attachmentPath,
  String? attachmentName,
  List<String>? recentLogs,
}) {
  return FeedbackPackage(
    draft: FeedbackDraft(
      kind: FeedbackKind.issue,
      description: '收银时偶发闪退',
      contact: contact,
      attachments: <FeedbackAttachment>[
        if (attachmentPath != null)
          FeedbackAttachment(
            path: attachmentPath,
            name: attachmentName ?? attachmentPath.split('/').last,
          ),
      ],
    ),
    diagnostics: FeedbackDiagnostics(
      generatedAt: DateTime.utc(2026, 12, 13, 4),
      appVersion: '0.1.0',
      buildCommit: 'abc1234',
      buildTimestamp: '2026-12-13T00:00:00Z',
      platform: 'android',
      osVersion: 'Android 14',
      processorCount: 8,
      deviceModel: 'Pixel 8',
      storeIdHash: 'aabbccddeeff',
      deviceIdHash: '112233445566',
      topology: StoreTopology.standalone,
      role: StoreRole.terminal,
      pairedDeviceCount: 0,
      lastSuccessfulSyncAt: null,
      syncFailureCount: 0,
      syncGapEventCount: 0,
      eventCount: 42,
      lastEventAt: DateTime.utc(2026, 12, 13, 3, 59),
      recentLogs:
          recentLogs ?? const <String>['[2026-12-13T03:59:00.000Z] INFO 应用启动'],
    ),
    feedbackId: 'WPT-FB-20261213-ABC123',
    createdAt: DateTime.utc(2026, 12, 13, 4),
  );
}

typedef _Respond = Future<HttpClientResponse> Function(Uri uri, String? body);

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._respond);

  final _Respond _respond;
  Uri? lastUri;
  String? lastBody;
  String? lastAuthorization;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    lastUri = url;
    return _FakeHttpClientRequest(this);
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._client);

  final _FakeHttpClient _client;
  final StringBuffer _body = StringBuffer();

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  void write(Object? object) {
    if (object != null) {
      _body.write(object);
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    _client.lastBody = _body.toString();
    _client.lastAuthorization =
        (headers as _FakeHttpHeaders).values[HttpHeaders.authorizationHeader]
            as String?;
    return _client._respond(_client.lastUri!, _client.lastBody);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, Object> values = <String, Object>{};

  @override
  ContentType? contentType;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeHttpClientResponse(this.body, {this.statusCode = 200});

  final String body;

  @override
  final int statusCode;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.value(utf8.encode(body)).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
