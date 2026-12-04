import 'package:flutter_test/flutter_test.dart';
import 'package:slate/local/local_database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('migration adds recurrence columns to an older tasks table', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    db.execute('''
      CREATE TABLE tasks (
        id TEXT PRIMARY KEY, user_id TEXT, title TEXT NOT NULL,
        due_date TEXT NOT NULL, notes TEXT,
        is_done INTEGER NOT NULL DEFAULT 0,
        recurrence TEXT NOT NULL DEFAULT 'none', due_time TEXT,
        series_id TEXT, created_at TEXT NOT NULL, completed_at TEXT,
        updated_at TEXT NOT NULL, sync_deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced', last_synced_at TEXT,
        client_modified_at TEXT NOT NULL,
        pending_delete INTEGER NOT NULL DEFAULT 0, server_version INTEGER
      );
    ''');
    db.execute(
      "INSERT INTO tasks (id, title, due_date, created_at, updated_at, "
      "client_modified_at) VALUES ('t1', 'Old', '2026-12-04', 'x', 'x', 'x')",
    );

    final local = LocalDatabase.fromDatabase(db);
    final row = local.selectOne('SELECT * FROM tasks WHERE id = ?', ['t1'])!;
    expect(row['occurrence_index'], 1);
    expect(row.containsKey('recurrence_rule'), isTrue);
    expect(row['recurrence_until'], isNull);
    expect(row['recurrence_count'], isNull);
  });

  test('clearCachedData removes every local row and sync cursor', () {
    final local = LocalDatabase.inMemory();
    addTearDown(local.db.dispose);
    const timestamp = '2026-09-04T00:00:00.000Z';

    local.execute(
      '''
      INSERT INTO tasks (
        id, user_id, title, due_date, created_at, updated_at,
        client_modified_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        'task-1',
        'user-1',
        'Private task',
        '2026-09-04',
        timestamp,
        timestamp,
        timestamp,
      ],
    );
    local.execute(
      '''
      INSERT INTO notes (
        id, user_id, title, content, created_at, updated_at,
        client_modified_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        'note-1',
        'user-1',
        'Private note',
        'content',
        timestamp,
        timestamp,
        timestamp,
      ],
    );
    local.execute(
      '''
      INSERT INTO simple_list (user_id, content, updated_at, client_modified_at)
      VALUES (?, ?, ?, ?)
      ''',
      ['user-1', 'Private list', timestamp, timestamp],
    );
    local.execute(
      '''
      INSERT INTO tracker_metrics (
        id, user_id, name, created_at, updated_at, client_modified_at
      ) VALUES (?, ?, ?, ?, ?, ?)
      ''',
      ['metric-1', 'user-1', 'Private metric', timestamp, timestamp, timestamp],
    );
    local.execute(
      '''
      INSERT INTO tracker_entries (
        id, metric_id, user_id, value, recorded_at, updated_at,
        client_modified_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      ['entry-1', 'metric-1', 'user-1', 1.0, timestamp, timestamp, timestamp],
    );
    local.execute(
      '''
      INSERT INTO task_alerts (task_id, due_at, dismissed_at)
      VALUES (?, ?, ?)
      ''',
      ['task-1', '2026-09-04T08:00:00.000', timestamp],
    );
    local.setMeta('pull_hwm_tasks', timestamp);

    local.clearCachedData();

    for (final table in const [
      'tasks',
      'notes',
      'simple_list',
      'tracker_metrics',
      'tracker_entries',
      'task_alerts',
    ]) {
      expect(local.select('SELECT * FROM $table'), isEmpty);
    }
    expect(local.select('SELECT * FROM sync_meta'), isEmpty);
  });
}
