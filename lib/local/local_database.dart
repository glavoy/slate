import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

class LocalDatabase {
  LocalDatabase._();

  static final instance = LocalDatabase._();

  /// Isolated in-memory database for tests (bypasses the singleton).
  factory LocalDatabase.inMemory() {
    final local = LocalDatabase._();
    local._db = sqlite3.openInMemory();
    local.db.execute('PRAGMA foreign_keys = ON;');
    local._createSchema();
    return local;
  }

  /// Wraps an already-open database (tests: e.g. one holding an older schema
  /// to exercise the migration).
  factory LocalDatabase.fromDatabase(Database database) {
    final local = LocalDatabase._();
    local._db = database;
    local._createSchema();
    return local;
  }

  Database? _db;

  Database get db {
    final database = _db;
    if (database == null) {
      throw StateError('LocalDatabase.open() must be called before use.');
    }
    return database;
  }

  Future<void> open() async {
    if (_db != null) return;
    final dir = await getApplicationSupportDirectory();
    await Directory(dir.path).create(recursive: true);
    _db = sqlite3.open(p.join(dir.path, 'slate.sqlite'));
    db.execute('PRAGMA foreign_keys = ON;');
    db.execute('PRAGMA journal_mode = WAL;');
    _createSchema();
  }

  void _createSchema() {
    db.execute('''
      CREATE TABLE IF NOT EXISTS sync_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');

    // Must run before the CREATE TABLE IF NOT EXISTS statements below, or an
    // empty todo_list would be created first and the rename would fail.
    _renameLegacyTables();

    db.execute('''
      CREATE TABLE IF NOT EXISTS tasks (
        id TEXT PRIMARY KEY,
        user_id TEXT,
        title TEXT NOT NULL,
        due_date TEXT NOT NULL,
        notes TEXT,
        is_done INTEGER NOT NULL DEFAULT 0,
        recurrence TEXT NOT NULL DEFAULT 'none',
        due_time TEXT,
        series_id TEXT,
        recurrence_rule TEXT,
        recurrence_until TEXT,
        recurrence_count INTEGER,
        occurrence_index INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        completed_at TEXT,
        updated_at TEXT NOT NULL,
        sync_deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        last_synced_at TEXT,
        client_modified_at TEXT NOT NULL,
        pending_delete INTEGER NOT NULL DEFAULT 0,
        server_version INTEGER
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS notes (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        content TEXT NOT NULL DEFAULT '',
        format TEXT NOT NULL DEFAULT 'rich',
        tags TEXT NOT NULL DEFAULT '[]',
        pinned INTEGER NOT NULL DEFAULT 0,
        deleted_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        last_synced_at TEXT,
        client_modified_at TEXT NOT NULL,
        pending_delete INTEGER NOT NULL DEFAULT 0,
        server_version INTEGER
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS todo_list (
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

    db.execute('''
      CREATE TABLE IF NOT EXISTS tracker_metrics (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        name TEXT NOT NULL,
        unit TEXT,
        kind TEXT NOT NULL DEFAULT 'number',
        field_names TEXT NOT NULL DEFAULT '[]',
        aggregation TEXT NOT NULL DEFAULT 'sum',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        sync_deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        last_synced_at TEXT,
        client_modified_at TEXT NOT NULL,
        pending_delete INTEGER NOT NULL DEFAULT 0,
        server_version INTEGER
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS tracker_entries (
        id TEXT PRIMARY KEY,
        metric_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        value REAL NOT NULL,
        recorded_at TEXT NOT NULL,
        note TEXT,
        extra_values TEXT NOT NULL DEFAULT '[]',
        updated_at TEXT NOT NULL,
        sync_deleted_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced',
        last_synced_at TEXT,
        client_modified_at TEXT NOT NULL,
        pending_delete INTEGER NOT NULL DEFAULT 0,
        server_version INTEGER,
        UNIQUE(metric_id, user_id, recorded_at)
      );
    ''');

    // Local-only: in-app due alert state never leaves this device, so this
    // table is deliberately absent from _syncedTables.
    db.execute('''
      CREATE TABLE IF NOT EXISTS task_alerts (
        task_id TEXT PRIMARY KEY,
        due_at TEXT NOT NULL,
        snoozed_until TEXT,
        dismissed_at TEXT
      );
    ''');

    // Local-only: note versions waiting to be uploaded to the server-only
    // note_versions table (a snapshot taken just before an offline format
    // conversion). Flushed by SyncService; never pulled.
    db.execute('''
      CREATE TABLE IF NOT EXISTS note_version_outbox (
        id TEXT PRIMARY KEY,
        note_id TEXT NOT NULL,
        title TEXT NOT NULL,
        content TEXT NOT NULL,
        format TEXT NOT NULL,
        kind TEXT NOT NULL,
        edited_at TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');

    // Local-only: each Markdown note's last Write / Preview choice on this
    // device. Deliberately not synced.
    db.execute('''
      CREATE TABLE IF NOT EXISTS note_view_state (
        note_id TEXT PRIMARY KEY,
        view TEXT NOT NULL
      );
    ''');

    _migrateSchema();
  }

  static const _syncedTables = [
    'tasks',
    'notes',
    'todo_list',
    'tracker_metrics',
    'tracker_entries',
  ];

  /// Renames local tables whose server counterpart was renamed, carrying
  /// their pull high-water mark along so no re-pull is needed. Rows keep
  /// their sync_status and server_version, so pending edits still push.
  void _renameLegacyTables() {
    const renames = {'simple_list': 'todo_list'};
    bool exists(String table) =>
        selectOne(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          [table],
        ) !=
        null;

    for (final entry in renames.entries) {
      final from = entry.key;
      final to = entry.value;
      if (!exists(from)) continue;
      transaction(() {
        if (exists(to)) {
          final columns = select('PRAGMA table_info($from)')
              .map((row) => row['name'] as String)
              .join(', ');
          execute(
            'INSERT OR IGNORE INTO $to ($columns) SELECT $columns FROM $from',
          );
          execute('DROP TABLE $from');
        } else {
          execute('ALTER TABLE $from RENAME TO $to');
        }
        final hwm = getMeta('pull_hwm_$from');
        if (hwm != null && getMeta('pull_hwm_$to') == null) {
          setMeta('pull_hwm_$to', hwm);
        }
        deleteMeta('pull_hwm_$from');
      });
    }
  }

  /// Adds columns that CREATE TABLE IF NOT EXISTS won't add to pre-existing
  /// tables. Detection is by PRAGMA so the migration is idempotent. When
  /// server_version is first added, the pull high-water marks are cleared to
  /// force one full re-pull that backfills it from the server.
  void _migrateSchema() {
    const journalCleanupKey = 'local_cleanup_journal_entries_v1';
    if (getMeta(journalCleanupKey) == null) {
      db.execute('DROP TABLE IF EXISTS journal_entries');
      deleteMeta('pull_hwm_journal_entries');
      setMeta(journalCleanupKey, 'complete');
    }

    var addedServerVersion = false;
    for (final table in _syncedTables) {
      final columns = select('PRAGMA table_info($table)')
          .map((row) => row['name'] as String)
          .toSet();
      if (!columns.contains('server_version')) {
        execute('ALTER TABLE $table ADD COLUMN server_version INTEGER');
        addedServerVersion = true;
      }
    }
    if (addedServerVersion) {
      for (final table in _syncedTables) {
        deleteMeta('pull_hwm_$table');
      }
    }

    // Recurrence rule + end-condition columns. Server defaults match these,
    // so no re-pull is needed.
    final taskColumns = select('PRAGMA table_info(tasks)')
        .map((row) => row['name'] as String)
        .toSet();
    const recurrenceColumns = {
      'recurrence_rule': 'TEXT',
      'recurrence_until': 'TEXT',
      'recurrence_count': 'INTEGER',
      'occurrence_index': 'INTEGER NOT NULL DEFAULT 1',
    };
    for (final entry in recurrenceColumns.entries) {
      if (!taskColumns.contains(entry.key)) {
        execute('ALTER TABLE tasks ADD COLUMN ${entry.key} ${entry.value}');
      }
    }
    // Note tags (JSON text array). The server default matches, so existing
    // synced notes need no re-pull.
    final noteColumns = select('PRAGMA table_info(notes)')
        .map((row) => row['name'] as String)
        .toSet();
    if (!noteColumns.contains('tags')) {
      execute("ALTER TABLE notes ADD COLUMN tags TEXT NOT NULL DEFAULT '[]'");
    }
    // Note format (rich / markdown). The server default matches, so no
    // re-pull is needed.
    if (!noteColumns.contains('format')) {
      execute(
        "ALTER TABLE notes ADD COLUMN format TEXT NOT NULL DEFAULT 'rich'",
      );
    }
    // Tracker metric kinds. Server defaults match these (every existing
    // metric is number + sum), so no re-pull is needed.
    const trackerColumns = {
      'tracker_metrics': {
        'kind': "TEXT NOT NULL DEFAULT 'number'",
        'field_names': "TEXT NOT NULL DEFAULT '[]'",
        'aggregation': "TEXT NOT NULL DEFAULT 'sum'",
      },
      'tracker_entries': {'extra_values': "TEXT NOT NULL DEFAULT '[]'"},
    };
    for (final table in trackerColumns.entries) {
      final existing = select('PRAGMA table_info(${table.key})')
          .map((row) => row['name'] as String)
          .toSet();
      for (final column in table.value.entries) {
        if (!existing.contains(column.key)) {
          execute(
            'ALTER TABLE ${table.key} ADD COLUMN ${column.key} ${column.value}',
          );
        }
      }
    }
  }

  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    final result = db.select(sql, parameters);
    return result.map((row) => Map<String, Object?>.from(row)).toList();
  }

  Map<String, Object?>? selectOne(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    final rows = select(sql, parameters);
    return rows.isEmpty ? null : rows.first;
  }

  void execute(String sql, [List<Object?> parameters = const []]) {
    db.execute(sql, parameters);
  }

  T transaction<T>(T Function() action) {
    db.execute('BEGIN IMMEDIATE;');
    try {
      final result = action();
      db.execute('COMMIT;');
      return result;
    } catch (_) {
      db.execute('ROLLBACK;');
      rethrow;
    }
  }

  String? getMeta(String key) {
    final row = selectOne('SELECT value FROM sync_meta WHERE key = ?', [key]);
    return row?['value'] as String?;
  }

  void setMeta(String key, String value) {
    execute(
      '''
      INSERT INTO sync_meta (key, value)
      VALUES (?, ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value
      ''',
      [key, value],
    );
  }

  void deleteMeta(String key) {
    execute('DELETE FROM sync_meta WHERE key = ?', [key]);
  }

  /// Removes every locally cached user row and sync cursor after sign-out.
  void clearCachedData() {
    transaction(() {
      // Entries reference metrics, so delete in reverse dependency order.
      for (final table in _syncedTables.reversed) {
        execute('DELETE FROM $table');
      }
      execute('DELETE FROM task_alerts');
      execute('DELETE FROM note_version_outbox');
      execute('DELETE FROM note_view_state');
      execute('DELETE FROM sync_meta');
    });
  }
}

String nowIso() => DateTime.now().toUtc().toIso8601String();

int boolToSql(bool value) => value ? 1 : 0;

bool sqlToBool(Object? value) => value == 1 || value == true;
