import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/feedback_draft_store.dart';

final feedbackDraftStoreProvider = Provider<FeedbackDraftStore>(
  (Ref ref) => FileFeedbackDraftStore(),
);
