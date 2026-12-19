import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ledger_core/ledger_core.dart';

import '../data/shift_repository.dart';
import '../data/shift_repository_provider.dart';

/// 班次列表状态与开班/关班写操作入口。
class ShiftController extends AsyncNotifier<List<ShiftRecord>> {
  @override
  Future<List<ShiftRecord>> build() async {
    final ShiftRepository repository = await ref.watch(
      shiftRepositoryProvider.future,
    );
    return repository.listShifts();
  }

  Future<ShiftRecord> openShift({
    required String operatorId,
    required Money openingCash,
  }) async {
    final ShiftRepository repository = await ref.read(
      shiftRepositoryProvider.future,
    );
    final ShiftRecord shift = repository.openShift(
      operatorId: operatorId,
      openingCash: openingCash,
    );
    state = AsyncData<List<ShiftRecord>>(repository.listShifts());
    return shift;
  }

  Future<ShiftRecord> closeShift({
    required String shiftId,
    required Money closingCash,
    String? varianceReason,
  }) async {
    final ShiftRepository repository = await ref.read(
      shiftRepositoryProvider.future,
    );
    final ShiftRecord shift = repository.closeShift(
      shiftId: shiftId,
      closingCash: closingCash,
      varianceReason: varianceReason,
    );
    state = AsyncData<List<ShiftRecord>>(repository.listShifts());
    return shift;
  }
}

final shiftsProvider =
    AsyncNotifierProvider<ShiftController, List<ShiftRecord>>(
      ShiftController.new,
      retry: (int retryCount, Object error) => null,
    );

/// 当前打开的班次；班次列表变化时自动重读。
final currentShiftProvider = FutureProvider<ShiftRecord?>((Ref ref) async {
  ref.watch(shiftsProvider);
  final ShiftRepository repository = await ref.watch(
    shiftRepositoryProvider.future,
  );
  return repository.currentOpenShift();
});

/// 指定班次的班结汇总（含销售汇总与应有现金）。
final shiftReportProvider = FutureProvider.family<ShiftReport?, String>((
  Ref ref,
  String shiftId,
) async {
  ref.watch(shiftsProvider);
  final ShiftRepository repository = await ref.watch(
    shiftRepositoryProvider.future,
  );
  return repository.shiftReportFor(shiftId);
});
