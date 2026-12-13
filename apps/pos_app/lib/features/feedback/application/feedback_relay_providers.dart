import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/feedback_relay_client.dart';

/// 在线提交客户端；测试中可注入 fake。
final feedbackRelayClientProvider = Provider<FeedbackRelayClient>(
  (Ref ref) => HttpFeedbackRelayClient.fromEnvironment(),
);

/// 中继是否可用；未配置端点时为 false，反馈页隐藏「在线提交」。
final feedbackRelayAvailableProvider = Provider<bool>(
  (Ref ref) => ref.watch(feedbackRelayClientProvider).isAvailable,
);
