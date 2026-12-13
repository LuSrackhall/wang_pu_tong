import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_app/features/feedback/data/feedback_export_service.dart';
import 'package:pos_app/features/feedback/domain/feedback_models.dart';

void main() {
  group('buildFeedbackZipBytes', () {
    test('ZIP 包包含 feedback.md 与全部图片文件', () async {
      final Directory temp = await Directory.systemTemp.createTemp(
        'feedback-zip-test-',
      );
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });
      final File imageOne = File('${temp.path}${Platform.pathSeparator}one.png')
        ..writeAsBytesSync(<int>[1, 2, 3, 4]);
      final File imageTwo = File('${temp.path}${Platform.pathSeparator}two.jpg')
        ..writeAsBytesSync(<int>[9, 8, 7]);

      final List<int> bytes = await buildFeedbackZipBytes(
        markdown: '# 反馈\n\n正文内容',
        attachments: <FeedbackAttachment>[
          FeedbackAttachment(
            path: imageOne.path,
            name: 'one.png',
            mimeType: 'image/png',
          ),
          FeedbackAttachment(
            path: imageTwo.path,
            name: 'two.jpg',
            mimeType: 'image/jpeg',
          ),
        ],
      );

      final Archive archive = ZipDecoder().decodeBytes(bytes);
      final Map<String, List<int>> files = <String, List<int>>{
        for (final ArchiveFile file in archive.files)
          file.name: List<int>.from(file.content as List<int>),
      };

      expect(
        files.keys,
        containsAll(<String>[
          'feedback.md',
          'attachments/1-one.png',
          'attachments/2-two.jpg',
        ]),
      );
      expect(utf8.decode(files['feedback.md']!), contains('# 反馈'));
      expect(files['attachments/1-one.png'], <int>[1, 2, 3, 4]);
      expect(files['attachments/2-two.jpg'], <int>[9, 8, 7]);
    });

    test('附件名中的路径分隔符不会进入 ZIP 目录', () async {
      final Directory temp = await Directory.systemTemp.createTemp(
        'feedback-zip-test-',
      );
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });
      final File image = File('${temp.path}${Platform.pathSeparator}evil.png')
        ..writeAsBytesSync(<int>[5]);
      final List<int> bytes = await buildFeedbackZipBytes(
        markdown: '反馈',
        attachments: <FeedbackAttachment>[
          FeedbackAttachment(path: image.path, name: '../evil.png'),
        ],
      );
      final Archive archive = ZipDecoder().decodeBytes(bytes);
      expect(
        archive.files.map((ArchiveFile file) => file.name),
        contains('attachments/1-evil.png'),
      );
    });

    test('图片文件不存在时抛出 FileSystemException', () async {
      await expectLater(
        buildFeedbackZipBytes(
          markdown: '反馈',
          attachments: const <FeedbackAttachment>[
            FeedbackAttachment(
              path: '/tmp/not-exists.png',
              name: 'not-exists.png',
            ),
          ],
        ),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  test('feedbackZipFileName 使用 UTC 时间戳与 zip 后缀', () {
    expect(
      feedbackZipFileName(DateTime.utc(2026, 12, 13, 4, 5, 6, 7)),
      'wanputong-feedback-2026-12-13T04-05-06-007Z.zip',
    );
  });
}
