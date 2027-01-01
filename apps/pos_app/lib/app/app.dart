import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'app_info.dart';
import 'router.dart';
import 'theme/app_theme.dart';
import 'update_check_bootstrap.dart';

/// 旺铺通应用根组件。
class WangPuTongApp extends ConsumerWidget {
  const WangPuTongApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GoRouter router = ref.watch(appRouterProvider);

    return UpdateCheckBootstrap(
      child: MaterialApp.router(
        title: AppInfo.name,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: ThemeMode.system,
        routerConfig: router,
        builder: (BuildContext context, Widget? child) {
          // iOS 键盘动画期间 viewInsets 可瞬时为负，Dialog 会把它带入
          // AnimatedPadding 并触发 padding.isNonNegative 断言，根部统一钳到非负。
          final MediaQueryData mediaQuery = MediaQuery.of(context);
          final EdgeInsets viewInsets = mediaQuery.viewInsets;
          return MediaQuery(
            data: mediaQuery.copyWith(
              viewInsets: EdgeInsets.fromLTRB(
                math.max(0.0, viewInsets.left),
                math.max(0.0, viewInsets.top),
                math.max(0.0, viewInsets.right),
                math.max(0.0, viewInsets.bottom),
              ),
            ),
            child: child ?? const SizedBox.shrink(),
          );
        },
      ),
    );
  }
}
