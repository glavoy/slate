import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../models/tracker_entry.dart';
import '../models/tracker_metric.dart';
import '../sync/sync_service.dart';

class TrackerRepository {
  TrackerRepository(this._client);

  final SupabaseClient _client;
  final _local = LocalDatabase.instance;
  static const _uuid = Uuid();

  Future<List<TrackerMetric>> fetchMetrics() async {
    final userId = _client.auth.currentUser!.id;
    final rows = _local.select(
      '''
      SELECT * FROM tracker_metrics
      WHERE user_id = ? AND pending_delete = 0
      ORDER BY created_at ASC
      ''',
      [userId],
    );
    return rows.map((r) => TrackerMetric.fromJson(r)).toList();
  }

  Future<TrackerMetric> createMetric({
    required String name,
    String? unit,
    TrackerMetricKind kind = TrackerMetricKind.number,
    List<String> fieldNames = const [],
    TrackerAggregation aggregation = TrackerAggregation.sum,
  }) async {
    final id = _uuid.v4();
    final now = nowIso();
    _local.execute(
      '''
      INSERT INTO tracker_metrics (
        id, user_id, name, unit, kind, field_names, aggregation, created_at,
        updated_at, sync_status, client_modified_at, pending_delete
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, 0)
      ''',
      [
        id,
        _client.auth.currentUser!.id,
        name,
        unit,
        kind.dbValue,
        jsonEncode(kind == TrackerMetricKind.multi ? fieldNames : const []),
        aggregation.dbValue,
        now,
        now,
        now,
      ],
    );
    SyncService.instance.schedulePush();
    return TrackerMetric.fromJson(
      _local.selectOne('SELECT * FROM tracker_metrics WHERE id = ?', [id])!,
    );
  }

  /// Edits a metric. Its kind is fixed once created: converting entries
  /// between kinds would have to guess what they meant.
  Future<void> updateMetric(
    String id, {
    String? name,
    String? unit,
    bool clearUnit = false,
    List<String>? fieldNames,
    TrackerAggregation? aggregation,
  }) async {
    final now = nowIso();
    final parts = <String>[];
    final args = <dynamic>[];

    if (name != null) {
      parts.add('name = ?');
      args.add(name);
    }
    if (clearUnit) {
      parts.add('unit = NULL');
    } else if (unit != null) {
      parts.add('unit = ?');
      args.add(unit);
    }
    if (fieldNames != null) {
      parts.add('field_names = ?');
      args.add(jsonEncode(fieldNames));
    }
    if (aggregation != null) {
      parts.add('aggregation = ?');
      args.add(aggregation.dbValue);
    }
    if (parts.isEmpty) return;

    parts.addAll([
      "updated_at = ?",
      "client_modified_at = ?",
      "sync_status = 'pending'",
    ]);
    args.addAll([now, now, id]);

    _local.execute(
      'UPDATE tracker_metrics SET ${parts.join(', ')} WHERE id = ?',
      args,
    );
    SyncService.instance.schedulePush();
  }

  Future<void> deleteMetric(String id) async {
    final now = nowIso();
    _local.transaction(() {
      _local.execute(
        '''
        UPDATE tracker_entries
        SET pending_delete = 1,
            sync_deleted_at = ?,
            updated_at = ?,
            client_modified_at = ?,
            sync_status = 'pending'
        WHERE metric_id = ?
        ''',
        [now, now, now, id],
      );
      _local.execute(
        '''
        UPDATE tracker_metrics
        SET pending_delete = 1,
            sync_deleted_at = ?,
            updated_at = ?,
            client_modified_at = ?,
            sync_status = 'pending'
        WHERE id = ?
        ''',
        [now, now, now, id],
      );
    });
    SyncService.instance.schedulePush();
  }

  Future<List<TrackerEntry>> fetchEntries(String metricId, {int? limit}) async {
    final userId = _client.auth.currentUser!.id;
    final rows = _local.select('''
      SELECT * FROM tracker_entries
      WHERE user_id = ? AND metric_id = ? AND pending_delete = 0
      ORDER BY recorded_at DESC
      ${limit == null ? '' : 'LIMIT ?'}
      ''', limit == null ? [userId, metricId] : [userId, metricId, limit]);
    return rows.map((r) => TrackerEntry.fromJson(r)).toList();
  }

  /// Locally, entries of one metric must have distinct recorded_at values.
  /// Two readings on the same date with no time (both at UTC midnight) are
  /// told apart by a millisecond, which never shows and keeps the date.
  String _freeRecordedAt(String metricId, DateTime recordedAt, {String? id}) {
    var candidate = recordedAt.toUtc();
    while (_local.selectOne(
          '''
          SELECT 1 FROM tracker_entries
          WHERE metric_id = ? AND user_id = ? AND recorded_at = ? AND id != ?
          ''',
          [
            metricId,
            _client.auth.currentUser!.id,
            candidate.toIso8601String(),
            id ?? '',
          ],
        ) !=
        null) {
      candidate = candidate.add(const Duration(milliseconds: 1));
    }
    return candidate.toIso8601String();
  }

  Future<TrackerEntry> addEntry({
    required String metricId,
    required double value,
    List<double?> extraValues = const [],
    String? note,
    DateTime? recordedAt,
  }) async {
    final id = _uuid.v4();
    final now = nowIso();
    _local.execute(
      '''
      INSERT INTO tracker_entries (
        id, metric_id, user_id, value, extra_values, recorded_at, note,
        updated_at, sync_status, client_modified_at, pending_delete
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, 0)
      ''',
      [
        id,
        metricId,
        _client.auth.currentUser!.id,
        value,
        encodeExtraValues(extraValues),
        _freeRecordedAt(metricId, recordedAt ?? DateTime.now()),
        note,
        now,
        now,
      ],
    );
    SyncService.instance.schedulePush();
    return TrackerEntry.fromJson(
      _local.selectOne('SELECT * FROM tracker_entries WHERE id = ?', [id])!,
    );
  }

  Future<void> updateEntry(
    String id, {
    double? value,
    List<double?>? extraValues,
    String? note,
    bool clearNote = false,
    DateTime? recordedAt,
  }) async {
    final now = nowIso();
    final parts = <String>[];
    final args = <dynamic>[];

    if (value != null) {
      parts.add('value = ?');
      args.add(value);
    }
    if (extraValues != null) {
      parts.add('extra_values = ?');
      args.add(encodeExtraValues(extraValues));
    }
    if (clearNote) {
      parts.add('note = NULL');
    } else if (note != null) {
      parts.add('note = ?');
      args.add(note);
    }
    if (recordedAt != null) {
      final row = _local.selectOne(
        'SELECT metric_id FROM tracker_entries WHERE id = ?',
        [id],
      );
      parts.add('recorded_at = ?');
      args.add(
        row == null
            ? recordedAt.toUtc().toIso8601String()
            : _freeRecordedAt(row['metric_id'] as String, recordedAt, id: id),
      );
    }
    if (parts.isEmpty) return;

    parts.addAll([
      "updated_at = ?",
      "client_modified_at = ?",
      "sync_status = 'pending'",
    ]);
    args.addAll([now, now, id]);

    _local.execute(
      'UPDATE tracker_entries SET ${parts.join(', ')} WHERE id = ?',
      args,
    );
    SyncService.instance.schedulePush();
  }

  /// Marks a yes/no metric done (or not) on [date]'s calendar day. Done days
  /// are stored like other date-only entries: at UTC midnight of that date.
  Future<void> setDone(String metricId, DateTime date, bool done) async {
    final day = DateTime.utc(date.year, date.month, date.day);
    // Compare parsed dates: server rows and local rows spell timestamps
    // differently ("+00:00" vs "Z"), so string ranges are unreliable.
    final existing = (await fetchEntries(metricId)).where((e) {
      final at = e.recordedAt.toUtc();
      return DateTime.utc(at.year, at.month, at.day) == day;
    }).toList();
    if (done && existing.isEmpty) {
      await addEntry(metricId: metricId, value: 1, recordedAt: day);
    } else if (!done) {
      for (final entry in existing) {
        await deleteEntry(entry.id);
      }
    }
  }

  Future<void> deleteEntry(String id) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE tracker_entries
      SET pending_delete = 1,
          sync_deleted_at = ?,
          updated_at = ?,
          client_modified_at = ?,
          sync_status = 'pending'
      WHERE id = ?
      ''',
      [now, now, now, id],
    );
    SyncService.instance.schedulePush();
  }
}
