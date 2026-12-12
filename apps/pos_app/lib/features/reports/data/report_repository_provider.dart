import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/ledger/ledger_providers.dart';
import 'report_repository.dart';

/// 报表数据源：复用应用共享账本连接。
final reportDataSourceProvider = FutureProvider<ReportDataSource>((
  Ref ref,
) async {
  final eventStore = await ref.watch(eventStoreProvider.future);
  return ReportRepository(eventStore: eventStore);
});
