import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../models/tracker_metric.dart';
import '../models/tracker_entry.dart';
import '../repositories/tracker_repository.dart';
import '../sync/sync_service.dart';
import 'supabase_provider.dart';

part 'tracker_providers.g.dart';

@riverpod
class TrackerMetrics extends _$TrackerMetrics {
  TrackerRepository _repo() =>
      TrackerRepository(ref.read(supabaseClientProvider));

  @override
  Future<List<TrackerMetric>> build() async {
    ref.watch(supabaseClientProvider);
    final syncSubscription = SyncService.instance.changes.listen(
      (_) => ref.invalidateSelf(),
    );
    ref.onDispose(syncSubscription.cancel);

    return _repo().fetchMetrics();
  }

  Future<TrackerMetric> create({
    required String name,
    String? unit,
    TrackerMetricKind kind = TrackerMetricKind.number,
    List<String> fieldNames = const [],
    TrackerAggregation aggregation = TrackerAggregation.sum,
  }) async {
    final m = await _repo().createMetric(
      name: name,
      unit: unit,
      kind: kind,
      fieldNames: fieldNames,
      aggregation: aggregation,
    );
    ref.invalidateSelf();
    return m;
  }

  Future<void> editMetric(
    String id, {
    String? name,
    String? unit,
    bool clearUnit = false,
    List<String>? fieldNames,
    TrackerAggregation? aggregation,
  }) async {
    await _repo().updateMetric(
      id,
      name: name,
      unit: unit,
      clearUnit: clearUnit,
      fieldNames: fieldNames,
      aggregation: aggregation,
    );
    ref.invalidateSelf();
  }

  Future<void> delete(String id) async {
    await _repo().deleteMetric(id);
    ref.invalidateSelf();
  }
}

@riverpod
class TrackerEntries extends _$TrackerEntries {
  TrackerRepository _repo() =>
      TrackerRepository(ref.read(supabaseClientProvider));

  @override
  Future<List<TrackerEntry>> build(String metricId) async {
    ref.watch(supabaseClientProvider);
    final syncSubscription = SyncService.instance.changes.listen(
      (_) => ref.invalidateSelf(),
    );
    ref.onDispose(syncSubscription.cancel);

    return _repo().fetchEntries(metricId);
  }

  Future<void> add({
    required double value,
    List<double?> extraValues = const [],
    String? note,
    DateTime? recordedAt,
  }) async {
    await _repo().addEntry(
      metricId: metricId,
      value: value,
      extraValues: extraValues,
      note: note,
      recordedAt: recordedAt,
    );
    ref.invalidateSelf();
  }

  Future<void> editEntry(
    String id, {
    double? value,
    List<double?>? extraValues,
    String? note,
    bool clearNote = false,
    DateTime? recordedAt,
  }) async {
    await _repo().updateEntry(
      id,
      value: value,
      extraValues: extraValues,
      note: note,
      clearNote: clearNote,
      recordedAt: recordedAt,
    );
    ref.invalidateSelf();
  }

  Future<void> delete(String id) async {
    await _repo().deleteEntry(id);
    ref.invalidateSelf();
  }

  /// Yes/no metrics: marks [date] done or not done.
  Future<void> setDone(DateTime date, bool done) async {
    await _repo().setDone(metricId, date, done);
    ref.invalidateSelf();
  }
}
