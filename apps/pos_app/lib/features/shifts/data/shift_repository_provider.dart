import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import 'shift_repository.dart';

/// 应用账本上的班次仓储。
final shiftRepositoryProvider = FutureProvider<ShiftRepository>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return ShiftRepository.open(eventStore);
});
