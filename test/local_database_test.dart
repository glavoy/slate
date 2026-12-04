import 'package:flutter_test/flutter_test.dart';
import 'package:slate/local/local_database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('migration renames simple_list to todo_list, keeping sync state', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    db.execute(
      'CREATE TABLE sync_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    db.execute('''
      CREATE TABLE simple_list (
        user_id TEXT PRIMARY KEY,
        content TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL,
        sync_deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        last_synced_at TEXT,
        client_modified_at TEXT NOT NULL,
        pending_delete INTEGER NOT NULL DEFAULT 0,
        server_version INTEGER
      );
    ''');
    db.execute(
      "INSERT INTO simple_list (user_id, content, updated_at, sync_status, "
      "client_modified_at, server_version) "
      "VALUES ('u1', 'Buy milk', 'x', 'pending', 'x', 7)",
    );
    db.execute(
      "INSERT INTO sync_meta (key, value) "
      "VALUES ('pull_hwm_simple_list', '2026-12-01T00:00:00Z')",
    );

    var local = LocalDatabase.fromDatabase(db);

    bool tableExists(String name) =>
        local.selectOne(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          [name],
        ) !=
        null;

    expect(tableExists('simple_list'), isFalse);
    final row = local.selectOne('SELECT * FROM todo_list')!;
    expect(row['user_id'], 'u1');
    expect(row['content'], 'Buy milk');
    expect(row['sync_status'], 'pending');
    expect(row['server_version'], 7);
    expect(local.getMeta('pull_hwm_todo_list'), '2026-12-01T00:00:00Z');
    expect(local.getMeta('pull_hwm_simple_list'), isNull);

    // Opening again is a no-op.
    local = LocalDatabase.fromDatabase(db);
    expect(tableExists('simple_list'), isFalse);
    expect(local.select('SELECT * FROM todo_list'), hasLength(1));
    expect(local.getMeta('pull_hwm_todo_list'), '2026-12-01T00:00:00Z');
  });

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

  test('migration adds format to an older notes table', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    db.execute('''
      CREATE TABLE notes (
        id TEXT PRIMARY KEY, user_id TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '', content TEXT NOT NULL DEFAULT '',
        tags TEXT NOT NULL DEFAULT '[]', pinned INTEGER NOT NULL DEFAULT 0,
        deleted_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        sync_deleted_at TEXT, sync_status TEXT NOT NULL DEFAULT 'synced',
        last_synced_at TEXT, client_modified_at TEXT NOT NULL,
        pending_delete INTEGER NOT NULL DEFAULT 0, server_version INTEGER
      );
    ''');
    db.execute(
      "INSERT INTO notes (id, user_id, created_at, updated_at, "
      "client_modified_at) VALUES ('n1', 'u1', 'x', 'x', 'x')",
    );

    final local = LocalDatabase.fromDatabase(db);
    final row = local.selectOne('SELECT * FROM notes WHERE id = ?', ['n1'])!;
    expect(row['format'], 'rich');
    expect(local.select('SELECT * FROM note_version_outbox'), isEmpty);
    expect(local.select('SELECT * FROM note_view_state'), isEmpty);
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
      INSERT INTO todo_list (user_id, content, updated_at, client_modified_at)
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
    local.execute(
      '''
      INSERT INTO note_version_outbox (
        id, note_id, title, content, format, kind, edited_at, created_at
      ) VALUES ('v1', 'note-1', 'Private note', 'content', 'rich',
        'conversion', ?, ?)
      ''',
      [timestamp, timestamp],
    );
    local.execute(
      "INSERT INTO note_view_state (note_id, view) VALUES ('note-1', 'preview')",
    );
    local.setMeta('pull_hwm_tasks', timestamp);

    local.clearCachedData();

    for (final table in const [
      'tasks',
      'notes',
      'todo_list',
      'tracker_metrics',
      'tracker_entries',
      'task_alerts',
      'note_version_outbox',
      'note_view_state',
    ]) {
      expect(local.select('SELECT * FROM $table'), isEmpty);
    }
    expect(local.select('SELECT * FROM sync_meta'), isEmpty);
  });
}
