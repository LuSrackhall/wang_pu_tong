import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/feedback/data/feedback_status_source.dart';
import 'package:pos_app/features/feedback/domain/feedback_status.dart';

void main() {
  test('状态枚举中文标签固定', () {
    expect(FeedbackIssueState.notFound.label, '未录入');
    expect(FeedbackIssueState.accepted.label, '已受理');
    expect(FeedbackIssueState.inProgress.label, '处理中');
    expect(FeedbackIssueState.fixed.label, '已修复');
    expect(FeedbackIssueState.closed.label, '已关闭');
    expect(FeedbackIssueState.unknown.label, '未知');
  });

  group('GitHubFeedbackStatusSource.parseSearchResponse', () {
    test('items 为空时映射未录入', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'total_count': 0,
            'items': <Object?>[],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.state, FeedbackIssueState.notFound);
      expect(status.hasIssue, isFalse);
      expect(status.issueNumber, isNull);
    });

    test('解析 open Issue 的编号、标题、标签与更新时间', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'items': <Object?>[
              _issue(
                number: 42,
                state: 'open',
                title: '[反馈] WPT-FB-20261213-ABC123 收银页闪退',
                labels: <String>[
                  'source:user-feedback｜用户反馈来源',
                  'status:in-progress｜处理中',
                ],
                updatedAt: '2026-12-13T06:00:00Z',
              ),
            ],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.state, FeedbackIssueState.inProgress);
      expect(status.issueNumber, 42);
      expect(
        status.htmlUrl,
        'https://github.com/LuSrackhall/wang_pu_tong/issues/42',
      );
      expect(status.title, contains('WPT-FB-20261213-ABC123'));
      expect(status.labels, contains('status:in-progress｜处理中'));
      expect(status.updatedAt, DateTime.utc(2026, 12, 13, 6));
    });

    test('非空 items 均不含反馈编号时返回未录入', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'items': <Object?>[
              _issue(
                number: 99,
                state: 'open',
                title: '[反馈] WPT-FB-20261212-ZZZ999 另一条无关反馈',
                body: '反馈编号：WPT-FB-20261212-ZZZ999',
              ),
              _issue(
                number: 100,
                state: 'closed',
                stateReason: 'completed',
                title: '[反馈] WPT-FB-20261213-OTHER1 又一条无关反馈',
                body: '反馈编号：WPT-FB-20261213-OTHER1',
              ),
            ],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.state, FeedbackIssueState.notFound);
      expect(status.hasIssue, isFalse);
      expect(status.issueNumber, isNull);
      expect(status.htmlUrl, isNull);
      expect(status.title, isNull);
    });

    test('编号仅出现在 body 时仍精确选中', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'items': <Object?>[
              _issue(
                number: 99,
                state: 'open',
                title: '[反馈] WPT-FB-20261213-OTHER1 无关反馈',
                body: '反馈编号：WPT-FB-20261213-OTHER1',
              ),
              _issue(
                number: 42,
                state: 'closed',
                stateReason: 'completed',
                title: '[反馈] 收银页闪退',
                body: '反馈编号：WPT-FB-20261213-ABC123',
              ),
            ],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.state, FeedbackIssueState.fixed);
      expect(status.issueNumber, 42);
    });

    test('从 Issue 正文解析修复版本', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'items': <Object?>[
              _issue(
                number: 42,
                state: 'closed',
                stateReason: 'completed',
                body: '反馈编号：WPT-FB-20261213-ABC123\n修复版本：0.2.0',
              ),
            ],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.state, FeedbackIssueState.fixed);
      expect(status.fixVersion, '0.2.0');
    });

    test('Issue 正文无修复版本时为 null', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'items': <Object?>[_issue(state: 'open')],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.fixVersion, isNull);
    });

    test('parseFixVersion 支持中文/英文冒号并忽略无效输入', () {
      expect(GitHubFeedbackStatusSource.parseFixVersion('修复版本：0.2.0'), '0.2.0');
      expect(
        GitHubFeedbackStatusSource.parseFixVersion('修复版本: 1.0.0'),
        '1.0.0',
      );
      expect(
        GitHubFeedbackStatusSource.parseFixVersion(
          '反馈编号：WPT-FB-20261213-ABC123',
        ),
        isNull,
      );
      expect(GitHubFeedbackStatusSource.parseFixVersion(null), isNull);
      expect(GitHubFeedbackStatusSource.parseFixVersion(''), isNull);
    });

    test('closed completed 映射已修复', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'items': <Object?>[
              _issue(state: 'closed', stateReason: 'completed'),
            ],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.state, FeedbackIssueState.fixed);
    });

    test('closed not_planned 映射已关闭', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'items': <Object?>[
              _issue(state: 'closed', stateReason: 'not_planned'),
            ],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.state, FeedbackIssueState.closed);
    });

    test('status 标签优先于 Issue 原生状态', () {
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: <String>['status:accepted'],
          issueState: 'closed',
          stateReason: 'not_planned',
        ),
        FeedbackIssueState.accepted,
      );
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: <String>['status:in_progress'],
          issueState: 'open',
        ),
        FeedbackIssueState.inProgress,
      );
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: <String>['status:fixed'],
          issueState: 'open',
        ),
        FeedbackIssueState.fixed,
      );
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: <String>['status:wontfix'],
          issueState: 'closed',
          stateReason: 'completed',
        ),
        FeedbackIssueState.closed,
      );
    });

    test('双语 status 标签按原 slug 前缀匹配', () {
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: <String>['status:accepted｜已受理'],
          issueState: 'closed',
          stateReason: 'not_planned',
        ),
        FeedbackIssueState.accepted,
      );
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: <String>['status:in-progress｜处理中'],
          issueState: 'open',
        ),
        FeedbackIssueState.inProgress,
      );
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: <String>['status:fixed｜已修复'],
          issueState: 'open',
        ),
        FeedbackIssueState.fixed,
      );
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: <String>['status:wontfix｜不处理'],
          issueState: 'closed',
          stateReason: 'completed',
        ),
        FeedbackIssueState.closed,
      );
    });

    test('未知 state 映射为 unknown', () {
      expect(
        GitHubFeedbackStatusSource.mapIssueState(
          labels: const <String>[],
          issueState: 'draft',
        ),
        FeedbackIssueState.unknown,
      );
    });
  });

  group('GitHubFeedbackStatusSource.lookup', () {
    test('请求搜索 API 并解析响应', () async {
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse(
          jsonEncode(<String, Object?>{
            'total_count': 1,
            'items': <Object?>[_issue(state: 'open')],
          }),
        );
      });
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
      );

      final FeedbackIssueStatus status = await source.lookup(
        'WPT-FB-20261213-ABC123',
      );

      expect(status.state, FeedbackIssueState.accepted);
      expect(client.lastUri!.path, '/search/issues');
      expect(
        client.lastUri!.queryParameters['q'],
        '"WPT-FB-20261213-ABC123" repo:LuSrackhall/wang_pu_tong',
      );
      expect(client.lastUri!.queryParameters['per_page'], '5');
    });

    test('HTTP 错误抛出 FeedbackStatusException', () async {
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse('{}', statusCode: 403);
      });
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
      );

      expect(
        () => source.lookup('WPT-FB-20261213-ABC123'),
        throwsA(isA<FeedbackStatusException>()),
      );
    });

    test('非法 JSON 抛出 FeedbackStatusException', () async {
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse('not-json');
      });
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
      );

      expect(
        () => source.lookup('WPT-FB-20261213-ABC123'),
        throwsA(isA<FeedbackStatusException>()),
      );
    });

    test('超过 8 秒默认超时配置可按需注入更短超时', () async {
      final Completer<HttpClientResponse> never =
          Completer<HttpClientResponse>();
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) => never.future);
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
        requestTimeout: const Duration(milliseconds: 20),
      );

      expect(
        () => source.lookup('WPT-FB-20261213-ABC123'),
        throwsA(isA<FeedbackStatusException>()),
      );
      expect(
        GitHubFeedbackStatusSource().requestTimeout,
        const Duration(seconds: 8),
      );
    });
  });

  group('FeedbackIssueStatus 可选字段', () {
    test('新字段全部可选且默认值向后兼容', () {
      const FeedbackIssueStatus status = FeedbackIssueStatus(
        state: FeedbackIssueState.unknown,
      );

      expect(status.body, isNull);
      expect(status.progressNotes, isEmpty);
      expect(status.createdAt, isNull);
      expect(status.feedbackId, isNull);
    });

    test('parseSearchResponse 解析正文、创建时间与标题反馈编号', () {
      final FeedbackIssueStatus status =
          GitHubFeedbackStatusSource.parseSearchResponse(<String, Object?>{
            'items': <Object?>[
              _issue(
                number: 42,
                title: '[反馈] WPT-FB-20261213-ABC123 收银页闪退',
                body: '反馈编号：WPT-FB-20261213-ABC123\n处理进展：已定位',
                createdAt: '2026-12-02T03:04:05Z',
              ),
            ],
          }, feedbackId: 'WPT-FB-20261213-ABC123');

      expect(status.feedbackId, 'WPT-FB-20261213-ABC123');
      expect(status.createdAt, DateTime.utc(2026, 12, 2, 3, 4, 5));
      expect(status.body, contains('处理进展：已定位'));
      expect(status.progressNotes, isNotEmpty);
    });
  });

  group('GitHubFeedbackStatusSource.searchByFeedbackId', () {
    test('返回全部匹配项并沿用编号查询参数', () async {
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse(
          jsonEncode(<String, Object?>{
            'total_count': 3,
            'items': <Object?>[
              _issue(number: 42, title: '[反馈] WPT-FB-20261213-ABC123 收银页闪退'),
              _issue(number: 43, title: '[反馈] WPT-FB-20261213-ABC123 另一条'),
              _issue(
                number: 44,
                title: '[反馈] WPT-FB-20261213-OTHER1 无关',
                body: '反馈编号：WPT-FB-20261213-OTHER1',
              ),
            ],
          }),
        );
      });
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
      );

      final List<FeedbackIssueStatus> results = await source.searchByFeedbackId(
        'WPT-FB-20261213-ABC123',
      );

      expect(results.length, 2);
      expect(
        results.map((FeedbackIssueStatus status) => status.issueNumber),
        <int?>[42, 43],
      );
      expect(client.lastUri!.path, '/search/issues');
      expect(
        client.lastUri!.queryParameters['q'],
        '"WPT-FB-20261213-ABC123" repo:LuSrackhall/wang_pu_tong',
      );
      expect(client.lastUri!.queryParameters['per_page'], '5');
    });
  });

  group('GitHubFeedbackStatusSource.listPublicFeedback', () {
    test('请求分页参数并只保留 [反馈] <编号> 标题的 Issue', () async {
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse(
          jsonEncode(<String, Object?>{
            'total_count': 5,
            'items': <Object?>[
              _issue(
                number: 7,
                title: '[反馈] WPT-FB-20261213-ABC123 收银页闪退',
                labels: <String>['source:user-feedback'],
                createdAt: '2026-12-13T01:00:00Z',
              ),
              _issue(number: 8, title: '[反馈] WPT-FB-20261213-ILOU00 非法字符'),
              _issue(number: 9, title: '与反馈无关的 Issue 标题'),
            ],
          }),
        );
      });
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
      );

      final FeedbackIssueSearchPage page = await source.listPublicFeedback(
        page: 2,
        perPage: 50,
      );

      expect(page.totalCount, 5);
      expect(page.items.length, 1);
      expect(page.items.single.feedbackId, 'WPT-FB-20261213-ABC123');
      expect(page.items.single.createdAt, DateTime.utc(2026, 12, 13, 1));
      expect(client.lastUri!.path, '/search/issues');
      expect(
        client.lastUri!.queryParameters['q'],
        'repo:LuSrackhall/wang_pu_tong '
        'label:"source:user-feedback｜用户反馈来源"',
      );
      expect(client.lastUri!.queryParameters['sort'], 'updated');
      expect(client.lastUri!.queryParameters['order'], 'desc');
      expect(client.lastUri!.queryParameters['per_page'], '50');
      expect(client.lastUri!.queryParameters['page'], '2');
    });
  });

  group('GitHubFeedbackStatusSource.fetchIssueComments', () {
    test('读取评论正文并以 apiRoot 为基址', () async {
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse(
          jsonEncode(<Object?>[
            <String, Object?>{'body': '已定位问题'},
            <String, Object?>{'body': '已修复，请更新'},
          ]),
        );
      });
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
      );

      final List<String> comments = await source.fetchIssueComments(42);

      expect(comments, <String>['已定位问题', '已修复，请更新']);
      expect(
        client.lastUri!.path,
        '/repos/LuSrackhall/wang_pu_tong/issues/42/comments',
      );
      expect(client.lastUri!.queryParameters['per_page'], '20');
    });

    test('HTTP 错误或非法 JSON 时软返回空列表', () async {
      final GitHubFeedbackStatusSource failed = GitHubFeedbackStatusSource(
        httpClient: _FakeHttpClient((Uri uri) async {
          return _FakeHttpClientResponse('{}', statusCode: 500);
        }),
      );
      final GitHubFeedbackStatusSource invalid = GitHubFeedbackStatusSource(
        httpClient: _FakeHttpClient((Uri uri) async {
          return _FakeHttpClientResponse('not-json');
        }),
      );

      expect(await failed.fetchIssueComments(42), isEmpty);
      expect(await invalid.fetchIssueComments(42), isEmpty);
    });
  });

  group('GitHubFeedbackStatusSource.buildProgressNotes', () {
    test('每条截断 200 字、最多 5 条', () {
      final String long = List<String>.filled(250, '长').join();
      final List<String> notes = GitHubFeedbackStatusSource.buildProgressNotes(
        body: long,
        comments: <String>['一', '二', '三', '四', '五'],
      );

      expect(notes.length, 5);
      expect(notes.first.length, 200);
      expect(notes, <String>[long.substring(0, 200), '一', '二', '三', '四']);
    });

    test('空正文与空评论返回空列表', () {
      expect(
        GitHubFeedbackStatusSource.buildProgressNotes(body: '  '),
        isEmpty,
      );
      expect(
        GitHubFeedbackStatusSource.buildProgressNotes(
          comments: <String>['', '   '],
        ),
        isEmpty,
      );
    });
  });

  group('WP-3 公开反馈列表与评论边界', () {
    test(
      'parsePublicFeedbackResponse 缺失 total_count 时回退 items.length 并跳过非标准标题',
      () {
        final FeedbackIssueSearchPage page =
            GitHubFeedbackStatusSource.parsePublicFeedbackResponse(
              <String, Object?>{
                'items': <Object?>[
                  _issue(number: 1, title: '[反馈] WPT-FB-20261219-A00001 摘要'),
                  _issue(number: 2, title: '[反馈]WPT-FB-20261219-A00002 缺空格'),
                  _issue(number: 3, title: '普通标题 WPT-FB-20261219-A00003'),
                ],
              },
            );

        expect(page.totalCount, 1);
        expect(page.items.single.feedbackId, 'WPT-FB-20261219-A00001');
      },
    );

    test('listPublicFeedback 默认使用 page=1、perPage=20', () async {
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse(
          jsonEncode(<String, Object?>{'total_count': 0, 'items': <Object?>[]}),
        );
      });
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
      );

      await source.listPublicFeedback();

      expect(client.lastUri!.queryParameters['page'], '1');
      expect(client.lastUri!.queryParameters['per_page'], '20');
    });

    test('searchByFeedbackId 无匹配时返回空列表', () async {
      final _FakeHttpClient client = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse(
          jsonEncode(<String, Object?>{'total_count': 0, 'items': <Object?>[]}),
        );
      });
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: client,
      );

      expect(
        await source.searchByFeedbackId('WPT-FB-20261219-A12345'),
        isEmpty,
      );
    });

    test('fetchIssueComments 超时软返回空列表', () async {
      final Completer<HttpClientResponse> never =
          Completer<HttpClientResponse>();
      final GitHubFeedbackStatusSource source = GitHubFeedbackStatusSource(
        httpClient: _FakeHttpClient((Uri uri) => never.future),
        requestTimeout: const Duration(milliseconds: 20),
      );

      expect(await source.fetchIssueComments(42), isEmpty);
    });

    test('fetchIssueComments 非列表响应与空白评论均软处理', () async {
      final _FakeHttpClient nonList = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse(
          jsonEncode(<String, Object?>{'message': 'not a list'}),
        );
      });
      final _FakeHttpClient blanks = _FakeHttpClient((Uri uri) async {
        return _FakeHttpClientResponse(
          jsonEncode(<Object?>[
            <String, Object?>{'body': '  '},
            <String, Object?>{'body': '已定位问题'},
            <String, Object?>{'body': null},
          ]),
        );
      });

      expect(
        await GitHubFeedbackStatusSource(
          httpClient: nonList,
        ).fetchIssueComments(42),
        isEmpty,
      );
      expect(
        await GitHubFeedbackStatusSource(
          httpClient: blanks,
        ).fetchIssueComments(42),
        <String>['已定位问题'],
      );
    });
  });
}

Map<String, Object?> _issue({
  int number = 42,
  String state = 'open',
  String? stateReason,
  String title = '[反馈] WPT-FB-20261213-ABC123 收银页闪退',
  String body = '反馈编号：WPT-FB-20261213-ABC123',
  List<String> labels = const <String>[],
  String updatedAt = '2026-12-13T05:00:00Z',
  String createdAt = '2026-12-13T04:00:00Z',
}) {
  return <String, Object?>{
    'number': number,
    'state': state,
    'state_reason': stateReason,
    'title': title,
    'body': body,
    'html_url': 'https://github.com/LuSrackhall/wang_pu_tong/issues/$number',
    'labels': <Map<String, Object?>>[
      for (final String label in labels) <String, Object?>{'name': label},
    ],
    'updated_at': updatedAt,
    'created_at': createdAt,
  };
}

class _FakeHttpClient implements HttpClient {
  _FakeHttpClient(this._respond);

  final Future<HttpClientResponse> Function(Uri uri) _respond;
  Uri? lastUri;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    lastUri = url;
    return _FakeHttpClientRequest(await _respond(url));
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this._response);

  final HttpClientResponse _response;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _response;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, Object> values = <String, Object>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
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
