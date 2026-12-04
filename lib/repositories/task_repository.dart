import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../models/recurrence.dart';
import '../models/task.dart';
import '../sync/sync_service.dart';
import '../utils/date_utils.dart';
import '../utils/recurrence_utils.dart';
import '../utils/search_utils.dart';

class TaskRepository {
  TaskRepository(this._client);

  final SupabaseClient _client;
  final _local = LocalDatabase.instance;
  static const _uuid = Uuid();

  Future<List<Task>> fetchActiveTasks() async {
    final userId = _client.auth.currentUser!.id;
    final rows = _local.select(
      '''
      SELECT * FROM tasks
      WHERE user_id = ? AND is_done = 0 AND pending_delete = 0
      ORDER BY due_date ASC, due_time ASC
      ''',
      [userId],
    );
    return rows.map(_taskFromRow).toList();
  }

  Future<List<Task>> fetchCompleted({bool showAll = false}) async {
    final userId = _client.auth.currentUser!.id;
    final params = <Object?>[userId];
    var where = 'user_id = ? AND is_done = 1 AND pending_delete = 0';
    if (!showAll) {
      final weekAgo = DateTime.now()
          .subtract(const Duration(days: 7))
          .toUtc()
          .toIso8601String();
      where += ' AND completed_at >= ?';
      params.add(weekAgo);
    }
    final rows = _local.select('''
      SELECT * FROM tasks
      WHERE $where
      ORDER BY completed_at DESC
      LIMIT 100
      ''', params);
    return rows.map(_taskFromRow).toList();
  }

  /// Completed tasks whose title or notes contain every term of [query],
  /// newest first. Searches all completed tasks, not just the recent page
  /// that [fetchCompleted] returns.
  Future<List<Task>> searchCompleted(String query, {int limit = 100}) async {
    final terms = searchTerms(query);
    if (terms.isEmpty) return const [];
    final userId = _client.auth.currentUser!.id;
    final params = <Object?>[userId];
    final clauses = <String>[];
    for (final term in terms) {
      final pattern = '%${escapeLike(term)}%';
      clauses.add(
        "(LOWER(title) LIKE ? ESCAPE '\\' "
        "OR LOWER(COALESCE(notes, '')) LIKE ? ESCAPE '\\')",
      );
      params
        ..add(pattern)
        ..add(pattern);
    }
    params.add(limit);
    final rows = _local.select('''
      SELECT * FROM tasks
      WHERE user_id = ? AND is_done = 1 AND pending_delete = 0
        AND ${clauses.join(' AND ')}
      ORDER BY completed_at DESC
      LIMIT ?
      ''', params);
    return rows.map(_taskFromRow).toList();
  }

  Future<void> markDone(Task task) async {
    final userId = _client.auth.currentUser!.id;
    final now = nowIso();
    _local.transaction(() {
      var seriesId = task.seriesId;
      if (task.recurrence != RecurrenceType.none) {
        seriesId ??= task.id;
      }
      _local.execute(
        '''
        UPDATE tasks
        SET is_done = 1,
            completed_at = ?,
            series_id = ?,
            updated_at = ?,
            client_modified_at = ?,
            sync_status = 'pending'
        WHERE id = ?
        ''',
        [now, seriesId, now, now, task.id],
      );

      final nextDue = nextOccurrenceForTask(task);
      if (nextDue != null) {
        _local.execute(
          '''
          INSERT INTO tasks (
            id, user_id, title, due_date, notes, is_done, recurrence,
            recurrence_rule, recurrence_until, recurrence_count,
            occurrence_index, due_time, series_id, created_at, completed_at,
            updated_at, sync_status, client_modified_at, pending_delete
          ) VALUES (?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?,
            'pending', ?, 0)
          ''',
          [
            _uuid.v4(),
            userId,
            task.title,
            _dateColumn(nextDue),
            task.notes,
            task.recurrence.toJson(),
            task.recurrenceSettings.ruleColumn,
            task.recurrenceSettings.untilColumn,
            task.recurrenceSettings.countColumn,
            task.occurrenceIndex + 1,
            task.dueTime,
            seriesId,
            now,
            now,
            now,
          ],
        );
      }
    });
    SyncService.instance.schedulePush();
  }

  Future<void> undoComplete(Task task) async {
    final now = nowIso();
    _local.transaction(() {
      _local.execute(
        '''
        UPDATE tasks
        SET is_done = 0,
            completed_at = NULL,
            updated_at = ?,
            client_modified_at = ?,
            sync_status = 'pending'
        WHERE id = ?
        ''',
        [now, now, task.id],
      );

      final nextDue = nextOccurrenceForTask(task);
      if (task.seriesId != null && nextDue != null) {
        _local.execute(
          '''
          UPDATE tasks
          SET pending_delete = 1,
              sync_status = 'pending',
              client_modified_at = ?,
              updated_at = ?
          WHERE series_id = ?
            AND due_date = ?
            AND is_done = 0
          ''',
          [now, now, task.seriesId, _dateColumn(nextDue)],
        );
      }
    });
    SyncService.instance.schedulePush();
  }

  Future<void> deleteTask(String taskId) async {
    await _markDeleted('id = ?', [taskId]);
  }

  Future<void> deleteAllInSeries(String seriesId) async {
    await _markDeleted('series_id = ? AND is_done = 0', [seriesId]);
  }

  Future<Task> createTask({
    required String title,
    required DateTime dueDate,
    required TimeOfDay dueTime,
    String? notes,
    RecurrenceSettings recurrence = RecurrenceSettings.none,
  }) async {
    final now = nowIso();
    final id = _uuid.v4();
    final seriesId = recurrence.repeats ? _uuid.v4() : null;
    _local.execute(
      '''
      INSERT INTO tasks (
        id, user_id, title, due_date, notes, is_done, recurrence,
        recurrence_rule, recurrence_until, recurrence_count, occurrence_index,
        due_time, series_id, created_at, completed_at, updated_at,
        sync_status, client_modified_at, pending_delete
      ) VALUES (?, ?, ?, ?, ?, 0, ?, ?, ?, ?, 1, ?, ?, ?, NULL, ?,
        'pending', ?, 0)
      ''',
      [
        id,
        _client.auth.currentUser!.id,
        title,
        _dateColumn(firstOccurrenceOnOrAfter(dueDate, recurrence)),
        notes,
        recurrence.type.toJson(),
        recurrence.ruleColumn,
        recurrence.untilColumn,
        recurrence.countColumn,
        timeOfDayToString(dueTime),
        seriesId,
        now,
        now,
        now,
      ],
    );
    SyncService.instance.schedulePush();
    return _taskFromRow(
      _local.selectOne('SELECT * FROM tasks WHERE id = ?', [id])!,
    );
  }

  Future<Task> updateTask({
    required String taskId,
    required String title,
    required DateTime dueDate,
    required TimeOfDay dueTime,
    String? notes,
    required RecurrenceSettings recurrence,
  }) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE tasks
      SET title = ?,
          due_date = ?,
          due_time = ?,
          notes = ?,
          recurrence = ?,
          recurrence_rule = ?,
          recurrence_until = ?,
          recurrence_count = ?,
          updated_at = ?,
          client_modified_at = ?,
          sync_status = 'pending'
      WHERE id = ?
      ''',
      [
        title,
        _dateColumn(firstOccurrenceOnOrAfter(dueDate, recurrence)),
        timeOfDayToString(dueTime),
        notes,
        recurrence.type.toJson(),
        recurrence.ruleColumn,
        recurrence.untilColumn,
        recurrence.countColumn,
        now,
        now,
        taskId,
      ],
    );
    SyncService.instance.schedulePush();
    return _taskFromRow(
      _local.selectOne('SELECT * FROM tasks WHERE id = ?', [taskId])!,
    );
  }

  /// Updates every remaining (not done) task in the series. Each row keeps its
  /// own due date and occurrence index; a monthly-by-weekday rule change moves
  /// each date forward to the first date matching the new rule.
  Future<void> updateAllInSeries({
    required String seriesId,
    required String title,
    required TimeOfDay dueTime,
    String? notes,
    required RecurrenceSettings recurrence,
  }) async {
    final now = nowIso();
    _local.transaction(() {
      final rows = _local.select(
        '''
        SELECT id, due_date FROM tasks
        WHERE series_id = ? AND is_done = 0 AND pending_delete = 0
        ''',
        [seriesId],
      );
      for (final row in rows) {
        final due = DateTime.parse(row['due_date'] as String);
        _local.execute(
          '''
          UPDATE tasks
          SET title = ?,
              due_date = ?,
              due_time = ?,
              notes = ?,
              recurrence = ?,
              recurrence_rule = ?,
              recurrence_until = ?,
              recurrence_count = ?,
              updated_at = ?,
              client_modified_at = ?,
              sync_status = 'pending'
          WHERE id = ?
          ''',
          [
            title,
            _dateColumn(firstOccurrenceOnOrAfter(due, recurrence)),
            timeOfDayToString(dueTime),
            notes,
            recurrence.type.toJson(),
            recurrence.ruleColumn,
            recurrence.untilColumn,
            recurrence.countColumn,
            now,
            now,
            row['id'],
          ],
        );
      }
    });
    SyncService.instance.schedulePush();
  }

  Future<void> _markDeleted(String where, List<Object?> params) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE tasks
      SET pending_delete = 1,
          sync_status = 'pending',
          sync_deleted_at = ?,
          updated_at = ?,
          client_modified_at = ?
      WHERE $where
      ''',
      [now, now, now, ...params],
    );
    SyncService.instance.schedulePush();
  }

  static String _dateColumn(DateTime d) => d.toIso8601String().substring(0, 10);

  Task _taskFromRow(Map<String, Object?> row) {
    return Task.fromJson({...row, 'is_done': sqlToBool(row['is_done'])});
  }
}
