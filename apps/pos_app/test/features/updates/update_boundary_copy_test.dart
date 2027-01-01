import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('平台边界文案与 Manifest 静态断言（BR-017 / AC-015 / BR-018 / AC-016）', () {
    test('更新页文案如实包含系统安装确认，不承诺完全静默安装', () {
      final String source = File(
        'lib/features/updates/update_page.dart',
      ).readAsStringSync();
      expect(source.contains('Android 系统会弹一次安装确认，普通应用无法完全静默安装'), isTrue);
      expect(source.contains('无需确认'), isFalse);
      expect(source.contains('完全静默安装的承诺'), isFalse);
      for (final RegExpMatch match in RegExp('完全静默安装').allMatches(source)) {
        final bool precededByUnable =
            match.start >= 2 &&
            source.substring(match.start - 2, match.start) == '无法';
        expect(
          precededByUnable,
          isTrue,
          reason: '「完全静默安装」只能以「无法完全静默安装」的否定句式出现',
        );
      }
    });

    test('文案与代码不引入 Device Owner 等企业托管实现', () {
      final String source = File(
        'lib/features/updates/update_page.dart',
      ).readAsStringSync();
      expect(source.contains('DevicePolicyManager'), isFalse);
      expect(source.contains('device_owner'), isFalse);
      final String controllerSource = File(
        'lib/features/updates/application/update_install_controller.dart',
      ).readAsStringSync();
      expect(controllerSource.contains('DevicePolicyManager'), isFalse);
    });

    test('AndroidManifest 含 REQUEST_INSTALL_PACKAGES 与 FileProvider 配置', () {
      final String manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(
        manifest.contains('android.permission.REQUEST_INSTALL_PACKAGES'),
        isTrue,
      );
      expect(manifest.contains('androidx.core.content.FileProvider'), isTrue);
      expect(
        manifest.contains(
          'android:authorities="dev.wangputong.pos_app.fileprovider"',
        ),
        isTrue,
      );
      expect(manifest.contains('android.support.FILE_PROVIDER_PATHS'), isTrue);
      expect(manifest.contains('@xml/file_paths'), isTrue);

      final File filePaths = File(
        'android/app/src/main/res/xml/file_paths.xml',
      );
      expect(filePaths.existsSync(), isTrue);
      final String paths = filePaths.readAsStringSync();
      expect(paths.contains('files-path'), isTrue);
      expect(paths.contains('cache-path'), isTrue);
    });

    test('pubspec 未新增第三方安装插件依赖', () {
      final String pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec.contains('permission_handler'), isFalse);
      expect(pubspec.contains('install_plugin'), isFalse);
      expect(pubspec.contains('ota_update'), isFalse);
    });
  });
}
