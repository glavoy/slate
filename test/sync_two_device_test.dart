import 'package:flutter_test/flutter_test.dart';
import 'package:slate/local/local_database.dart';
import 'package:slate/sync/sync_remote.dart';
import 'package:slate/sync/sync_service.dart';

const _userId = 'user-1';

/// In-memory stand-in for the Supabase server: stamps `updated_at` with its
/// own monotonic clock, bumps `version` on every update, and enforces the
/// same unique constraints as the real schema.
class FakeSyncRemote implements SyncRemote {
  final Map<String, List<RemoteRow>> _tables = {};
  final Map<String, int> _pullCalls = {};
  int _clock = 0;

  /// Test hook invoked immediately before the second tasks pull is evaluated.
  /// It models a remote row changing between pages of one reconciliation.
  void Function()? onSecondTasksPull;

  static const _keyColumns = {
    'tasks': 'id',
    'notes': 'id',
    'simple_list': 'user_id',
    'tracker_metrics': 'id',
    'tracker_entries': 'id',
    'note_versions': 'id',
  };

  static const _compositeKeys = {
    'tracker_entries': ['metric_id', 'user_id', 'recorded_at'],
  };

  List<RemoteRow> rows(String table) => _tables.putIfAbsent(table, () => []);

  String _stamp() {
    _clock++;
    return DateTime.utc(
      2026,
      1,
      1,
    ).add(Duration(seconds: _clock)).toIso8601String();
  }

  void seedTask(String id) {
    rows('tasks').add({
      'id': id,
      'user_id': _userId,
      'title': 'Task $id',
      'due_date': '2026-06-01',
      'notes': null,
      'is_done': false,
      'recurrence': 'none',
      'due_time': null,
      'series_id': null,
      'created_at': _stamp(),
      'completed_at': null,
      'updated_at': _stamp(),
      'sync_deleted_at': null,
      'client_modified_at': _stamp(),
      'version': 1,
    });
  }

  void updateTaskRemotely(String id) {
    final row = rows('tasks').firstWhere((row) => row['id'] == id);
    row['title'] = 'Updated $id';
    row['version'] = (row['version'] as int) + 1;
    row['updated_at'] = _stamp();
  }

  /// Inserts into note_versions so far (the server-only history table).
  int noteVersionInserts = 0;

  @override
  Future<RemoteRow> insert(String table, RemoteRow payload) async {
    if (table == 'note_versions') {
      noteVersionInserts++;
      // Foreign key to notes, as on the real server.
      if (!rows('notes').any((n) => n['id'] == payload['note_id'])) {
        throw StateError('note_versions_note_id_fkey');
      }
    }
    final keyColumn = _keyColumns[table]!;
    final key = payload[keyColumn];
    final existingByKey = rows(table)
        .where((r) => r[keyColumn] == key)
        .isNotEmpty;
    var existingByComposite = false;
    final composite = _compositeKeys[table];
    if (composite != null) {
      existingByComposite = rows(table)
          .where((r) => composite.every((c) => r[c] == payload[c]))
          .isNotEmpty;
    }
    if (existingByKey || existingByComposite) {
      throw RemoteUniqueViolation(table);
    }
    final stored = <String, dynamic>{
      ...payload,
      'version': 1,
      'updated_at': _stamp(),
    };
    rows(table).add(stored);
    return Map.of(stored);
  }

  @override
  Future<RemoteRow?> casUpdate(
    String table,
    String keyColumn,
    Object key,
    int expectedVersion,
    RemoteRow payload,
  ) async {
    for (final row in rows(table)) {
      if (row[keyColumn] == key) {
        if (row['version'] != expectedVersion) return null;
        row.addAll(payload);
        row['version'] = (row['version'] as int) + 1;
        row['updated_at'] = _stamp();
        return Map.of(row);
      }
    }
    return null;
  }

  @override
  Future<void> tombstone(
    String table,
    String keyColumn,
    Object key,
    String deletedAt,
  ) async {
    for (final row in rows(table)) {
      if (row[keyColumn] == key) {
        row['sync_deleted_at'] = deletedAt;
        row['version'] = (row['version'] as int) + 1;
        row['updated_at'] = _stamp();
        return;
      }
    }
  }

  @override
  Future<RemoteRow?> fetchWhere(
    String table,
    Map<String, Object?> filters,
  ) async {
    for (final row in rows(table)) {
      if (filters.entries.every((e) => row[e.key] == e.value)) {
        return Map.of(row);
      }
    }
    return null;
  }

  @override
  Future<List<RemoteRow>> pullSince(
    String table, {
    required String userId,
    required String keyColumn,
    required SyncPullCursor cursor,
    required int limit,
  }) async {
    final pullCall = (_pullCalls[table] ?? 0) + 1;
    _pullCalls[table] = pullCall;
    if (table == 'tasks' && pullCall == 2) {
      onSecondTasksPull?.call();
    }
    final matched =
        rows(table)
            .where((r) => r['user_id'] == userId)
            .where(
              (r) =>
                  cursor.since == null ||
                  (r['updated_at'] as String).compareTo(cursor.since!) >= 0,
            )
            .map(Map<String, dynamic>.of)
            .toList()
          ..sort((a, b) {
            final byTime = (a['updated_at'] as String).compareTo(
              b['updated_at'] as String,
            );
            if (byTime != 0) return byTime;
            return a[keyColumn].toString().compareTo(b[keyColumn].toString());
          });
    final page = cursor.hasPosition
        ? matched.where((row) {
            final time = row['updated_at'] as String;
            final key = row[keyColumn].toString();
            return time.compareTo(cursor.afterUpdatedAt!) > 0 ||
                (time == cursor.afterUpdatedAt &&
                    key.compareTo(cursor.afterKey.toString()) > 0);
          }).toList()
        : matched;
    return page.take(limit).toList();
  }
}

/// One simulated device: its own local SQLite database and sync engine,
/// sharing the fake server with the other device.
class TestDevice {
  TestDevice(FakeSyncRemote remote)
    : local = LocalDatabase.inMemory(),
      _remote = remote {
    service = SyncService.forTest(
      remote: remote,
      local: local,
      userId: _userId,
    );
  }

  final LocalDatabase local;
  final FakeSyncRemote _remote;
  late final SyncService service;

  Future<void> sync() => service.syncNow();

  // Mirrors NoteRepository.create / update / permanentlyDelete SQL.
  void createNote({
    required String id,
    required String title,
    required String content,
    required String clientTime,
  }) {
    local.execute(
      '''
      INSERT INTO notes (
        id, user_id, title, content, pinned, deleted_at, created_at,
        updated_at, sync_status, client_modified_at, pending_delete
      ) VALUES (?, ?, ?, ?, 0, NULL, ?, ?, 'pending', ?, 0)
      ''',
      [id, _userId, title, content, clientTime, clientTime, clientTime],
    );
  }

  void editNote(
    String id, {
    String? title,
    String? content,
    String? tags,
    required String clientTime,
  }) {
    final fields = <String>[
      'updated_at = ?',
      'client_modified_at = ?',
      "sync_status = 'pending'",
    ];
    final values = <Object?>[clientTime, clientTime];
    if (title != null) {
      fields.add('title = ?');
      values.add(title);
    }
    if (content != null) {
      fields.add('content = ?');
      values.add(content);
    }
    if (tags != null) {
      fields.add('tags = ?');
      values.add(tags);
    }
    values.add(id);
    local.execute('UPDATE notes SET ${fields.join(', ')} WHERE id = ?', values);
  }

  // Mirrors NoteRepository.convertFormat: the current state is queued as a
  // 'conversion' version, then content and format change together.
  void convertNote(
    String id, {
    required String format,
    required String content,
    required String clientTime,
  }) {
    local.transaction(() {
      final row = note(id)!;
      local.execute(
        '''
        INSERT INTO note_version_outbox (
          id, note_id, title, content, format, kind, edited_at, created_at
        ) VALUES (?, ?, ?, ?, ?, 'conversion', ?, ?)
        ''',
        [
          'version-$id-$clientTime',
          id,
          row['title'],
          row['content'],
          row['format'],
          row['client_modified_at'],
          clientTime,
        ],
      );
      local.execute(
        '''
        UPDATE notes
        SET content = ?, format = ?, updated_at = ?, client_modified_at = ?,
            sync_status = 'pending'
        WHERE id = ?
        ''',
        [content, format, clientTime, clientTime, id],
      );
    });
  }

  List<Map<String, Object?>> outbox() =>
      local.select('SELECT * FROM note_version_outbox');

  void deleteNote(String id, {required String clientTime}) {
    local.execute(
      '''
      UPDATE notes
      SET pending_delete = 1,
          sync_deleted_at = ?,
          updated_at = ?,
          client_modified_at = ?,
          sync_status = 'pending'
      WHERE id = ?
      ''',
      [clientTime, clientTime, clientTime, id],
    );
  }

  Map<String, Object?>? note(String id) =>
      local.selectOne('SELECT * FROM notes WHERE id = ?', [id]);

  List<Map<String, Object?>> allNotes() =>
      local.select('SELECT * FROM notes ORDER BY created_at, id');

  List<RemoteRow> serverNotes() => _remote.rows('notes');
}

String t(int seconds) =>
    DateTime.utc(2026, 6, 1).add(Duration(seconds: seconds)).toIso8601String();

void main() {
  late FakeSyncRemote remote;
  late TestDevice phone;
  late TestDevice laptop;

  setUp(() {
    remote = FakeSyncRemote();
    phone = TestDevice(remote);
    laptop = TestDevice(remote);
  });

  test(
    'recurrence rule and end condition round-trip between devices',
    () async {
      phone.local.execute(
        '''
      INSERT INTO tasks (
        id, user_id, title, due_date, is_done, recurrence, recurrence_rule,
        recurrence_until, recurrence_count, occurrence_index, series_id,
        created_at, updated_at, sync_status, client_modified_at, pending_delete
      ) VALUES ('r1', ?, 'Team sync', '2026-12-08', 0, 'monthly_weekday', ?,
        '2027-06-30', 6, 2, 's1', ?, ?, 'pending', ?, 0)
      ''',
        [_userId, '{"weekday":2,"ordinals":[2,4]}', t(0), t(0), t(0)],
      );
      await phone.sync();

      final server = remote.rows('tasks').firstWhere((r) => r['id'] == 'r1');
      expect(server['recurrence'], 'monthly_weekday');
      expect(server['recurrence_count'], 6);
      expect(server['occurrence_index'], 2);

      await laptop.sync();
      final row = laptop.local.selectOne('SELECT * FROM tasks WHERE id = ?', [
        'r1',
      ])!;
      expect(row['recurrence'], 'monthly_weekday');
      expect(row['recurrence_rule'], '{"weekday":2,"ordinals":[2,4]}');
      expect(row['recurrence_until'], '2027-06-30');
      expect(row['recurrence_count'], 6);
      expect(row['occurrence_index'], 2);
    },
  );

  test('note tags round-trip between devices', () async {
    phone.createNote(id: 'n1', title: 'Plan', content: 'x', clientTime: t(0));
    phone.editNote('n1', tags: '["work","Ideas"]', clientTime: t(1));
    await phone.sync();
    await laptop.sync();

    expect(remote.rows('notes').single['tags'], '["work","Ideas"]');
    expect(laptop.note('n1')!['tags'], '["work","Ideas"]');
  });

  test('tracker metric kinds and multi-number values round-trip', () async {
    phone.local.execute(
      '''
      INSERT INTO tracker_metrics (
        id, user_id, name, unit, kind, field_names, aggregation, created_at,
        updated_at, sync_status, client_modified_at, pending_delete
      ) VALUES ('m1', ?, 'Blood pressure', NULL, 'multi', ?, 'average', ?, ?,
        'pending', ?, 0)
      ''',
      [_userId, '["Systolic","Diastolic","Pulse"]', t(0), t(0), t(0)],
    );
    phone.local.execute(
      '''
      INSERT INTO tracker_entries (
        id, metric_id, user_id, value, extra_values, recorded_at, updated_at,
        sync_status, client_modified_at, pending_delete
      ) VALUES ('e1', 'm1', ?, 128, '[82,null]', ?, ?, 'pending', ?, 0)
      ''',
      [_userId, t(0), t(0), t(0)],
    );
    await phone.sync();

    final server = remote.rows('tracker_metrics').single;
    expect(server['kind'], 'multi');
    expect(server['field_names'], '["Systolic","Diastolic","Pulse"]');
    expect(remote.rows('tracker_entries').single['extra_values'], '[82,null]');

    await laptop.sync();
    final metric = laptop.local.selectOne(
      'SELECT * FROM tracker_metrics WHERE id = ?',
      ['m1'],
    )!;
    expect(metric['kind'], 'multi');
    expect(metric['field_names'], '["Systolic","Diastolic","Pulse"]');
    expect(metric['aggregation'], 'average');
    final entry = laptop.local.selectOne(
      'SELECT * FROM tracker_entries WHERE id = ?',
      ['e1'],
    )!;
    expect(entry['value'], 128);
    expect(entry['extra_values'], '[82,null]');
  });

  test('a conflicted copy keeps the losing side\'s tags', () async {
    phone.createNote(id: 'n1', title: 'Plan', content: 'v1', clientTime: t(0));
    await phone.sync();
    await laptop.sync();

    laptop.editNote(
      'n1',
      content: 'laptop edit',
      tags: '["laptop"]',
      clientTime: t(10),
    );
    phone.editNote('n1', content: 'phone edit', clientTime: t(20));
    await phone.sync();
    await laptop.sync();

    final copy = laptop.allNotes().singleWhere(
      (n) => (n['title'] as String).contains('conflicted copy'),
    );
    expect(copy['content'], 'laptop edit');
    expect(copy['tags'], '["laptop"]');
  });

  test('a tag-only conflict resolves without a conflicted copy', () async {
    phone.createNote(id: 'n1', title: 'Plan', content: 'v1', clientTime: t(0));
    await phone.sync();
    await laptop.sync();

    laptop.editNote('n1', tags: '["old"]', clientTime: t(10));
    phone.editNote('n1', tags: '["new"]', clientTime: t(20));
    await phone.sync();
    await laptop.sync();

    expect(laptop.allNotes(), hasLength(1));
    expect(laptop.note('n1')!['tags'], '["new"]');
    expect(remote.rows('notes').single['tags'], '["new"]');
  });

  test('the reported bug: a stale pending edit cannot destroy a newer remote '
      'edit — it becomes a conflicted copy instead', () async {
    phone.createNote(
      id: 'n1',
      title: 'Groceries',
      content: 'v1',
      clientTime: t(0),
    );
    await phone.sync();
    await laptop.sync();
    expect(laptop.note('n1')!['content'], 'v1');

    // Laptop makes an edit but doesn't sync (e.g. backgrounded)…
    laptop.editNote('n1', content: 'laptop edit', clientTime: t(10));
    // …then the phone makes a NEWER edit and syncs it.
    phone.editNote('n1', content: 'phone edit', clientTime: t(20));
    await phone.sync();

    // Laptop resumes. Old engine: blind upsert wipes out the phone edit.
    await laptop.sync();

    // The phone's newer edit survives everywhere.
    expect(laptop.note('n1')!['content'], 'phone edit');
    expect(laptop.note('n1')!['sync_status'], 'synced');
    final serverN1 = remote.rows('notes').firstWhere((r) => r['id'] == 'n1');
    expect(serverN1['content'], 'phone edit');

    // The laptop's edit is preserved as a conflicted copy and synced out.
    final copies = laptop
        .allNotes()
        .where((n) => (n['title'] as String).contains('conflicted copy'))
        .toList();
    expect(copies, hasLength(1));
    expect(copies.first['content'], 'laptop edit');
    expect(remote.rows('notes'), hasLength(2));

    // The phone converges to the same two notes.
    await phone.sync();
    expect(phone.allNotes(), hasLength(2));
  });

  test('clock skew does not decide ordering: a later edit from a device with '
      'a slow clock still applies', () async {
    phone.createNote(id: 'n1', title: 'Note', content: 'v1', clientTime: t(0));
    await phone.sync();
    await laptop.sync();

    // Laptop's clock is 10 minutes fast; it edits and syncs first.
    laptop.editNote('n1', content: 'laptop (fast clock)', clientTime: t(600));
    await laptop.sync();
    await phone.sync();
    expect(phone.note('n1')!['content'], 'laptop (fast clock)');

    // The phone now edits sequentially — its wall clock reads EARLIER than the
    // laptop's previous edit. Versions, not clocks, order the writes.
    phone.editNote(
      'n1',
      content: 'phone (later, slow clock)',
      clientTime: t(60),
    );
    await phone.sync();
    await laptop.sync();

    expect(laptop.note('n1')!['content'], 'phone (later, slow clock)');
    // Sequential edits are not conflicts: no copies appear.
    expect(remote.rows('notes'), hasLength(1));
  });

  test('push echo: a synced row adopts the server version and timestamp, and '
      're-pulling is a no-op', () async {
    phone.createNote(id: 'n1', title: 'Note', content: 'v1', clientTime: t(0));
    await phone.sync();

    var row = phone.note('n1')!;
    expect(row['sync_status'], 'synced');
    expect(row['server_version'], 1);
    final serverRow = remote.rows('notes').single;
    expect(row['updated_at'], serverRow['updated_at']);

    await phone.sync();
    expect(phone.allNotes(), hasLength(1));

    phone.editNote('n1', content: 'v2', clientTime: t(5));
    await phone.sync();
    row = phone.note('n1')!;
    expect(row['server_version'], 2);
    expect(row['content'], 'v2');
    expect(remote.rows('notes'), hasLength(1));
  });

  test('a pending note edit wins over a remote permanent delete and '
      'resurrects the note', () async {
    phone.createNote(id: 'n1', title: 'Note', content: 'v1', clientTime: t(0));
    await phone.sync();
    await laptop.sync();

    laptop.editNote('n1', content: 'laptop edit', clientTime: t(10));
    phone.deleteNote('n1', clientTime: t(5));
    await phone.sync();
    expect(phone.note('n1'), isNull);
    expect(remote.rows('notes').single['sync_deleted_at'], isNotNull);

    await laptop.sync();
    final serverRow = remote.rows('notes').single;
    expect(serverRow['sync_deleted_at'], isNull);
    expect(serverRow['content'], 'laptop edit');
    expect(laptop.note('n1')!['sync_status'], 'synced');

    await phone.sync();
    expect(phone.note('n1')!['content'], 'laptop edit');
  });

  test(
    'identical concurrent content produces no conflicted-copy noise',
    () async {
      phone.createNote(
        id: 'n1',
        title: 'Note',
        content: 'v1',
        clientTime: t(0),
      );
      await phone.sync();
      await laptop.sync();

      laptop.editNote('n1', content: 'same words', clientTime: t(10));
      phone.editNote('n1', content: 'same words', clientTime: t(20));
      await phone.sync();
      await laptop.sync();
      await phone.sync();

      expect(remote.rows('notes'), hasLength(1));
      expect(phone.allNotes(), hasLength(1));
      expect(laptop.allNotes(), hasLength(1));
      expect(laptop.note('n1')!['content'], 'same words');
    },
  );

  test('keyset pagination does not skip a row when an earlier page row '
      'reorders during a multi-page pull', () async {
    // SyncService pulls 1,000 rows per page. Moving one of the first-page
    // rows to the end used to make an offset-based second page skip task 1000.
    for (var index = 0; index <= 1000; index++) {
      remote.seedTask('task-${index.toString().padLeft(4, '0')}');
    }
    remote.onSecondTasksPull = () => remote.updateTaskRemotely('task-0000');

    await phone.sync();

    final localTasks = phone.local.select('SELECT id FROM tasks');
    expect(localTasks, hasLength(1001));
    expect(
      localTasks.map((row) => row['id']),
      contains('task-1000'),
      reason: 'The row immediately after the old offset boundary is retained.',
    );
    expect(
      phone.local.selectOne('SELECT title FROM tasks WHERE id = ?', [
        'task-0000',
      ])!['title'],
      'Updated task-0000',
    );
  });

  group('note format', () {
    const rich = '[{"insert":"Hello\\n"}]';

    test('a conversion syncs content and format together and uploads the '
        'pre-conversion version', () async {
      phone.createNote(
        id: 'n1',
        title: 'Plan',
        content: rich,
        clientTime: t(0),
      );
      await phone.sync();
      await laptop.sync();

      // Converted offline: nothing reaches the server until the next sync.
      phone.convertNote(
        'n1',
        format: 'markdown',
        content: 'Hello\n',
        clientTime: t(5),
      );
      expect(remote.rows('note_versions'), isEmpty);

      await phone.sync();
      final versions = remote.rows('note_versions');
      expect(versions, hasLength(1));
      expect(versions.single['content'], rich);
      expect(versions.single['format'], 'rich');
      expect(versions.single['kind'], 'conversion');
      expect(phone.outbox(), isEmpty);
      final server = phone.serverNotes().single;
      expect(server['format'], 'markdown');
      expect(server['content'], 'Hello\n');

      await laptop.sync();
      expect(laptop.note('n1')!['format'], 'markdown');
      expect(laptop.note('n1')!['content'], 'Hello\n');

      // Uploaded once only.
      await phone.sync();
      expect(remote.noteVersionInserts, 1);
    });

    test(
      'a version queued for a never-synced note goes up after the note',
      () async {
        phone.createNote(
          id: 'n1',
          title: 'New',
          content: rich,
          clientTime: t(0),
        );
        phone.convertNote(
          'n1',
          format: 'markdown',
          content: 'Hello\n',
          clientTime: t(1),
        );

        await phone.sync();

        expect(phone.serverNotes().single['format'], 'markdown');
        expect(remote.rows('note_versions').single['note_id'], 'n1');
        expect(phone.outbox(), isEmpty);
      },
    );

    test('a queued version is kept while its note cannot be pushed and '
        'dropped once the note is deleted', () async {
      phone.createNote(id: 'n1', title: 'New', content: rich, clientTime: t(0));
      phone.convertNote(
        'n1',
        format: 'markdown',
        content: 'Hello\n',
        clientTime: t(1),
      );
      phone.deleteNote('n1', clientTime: t(2));

      await phone.sync();

      expect(phone.outbox(), isEmpty);
      expect(remote.rows('note_versions'), isEmpty);
    });

    test('convert on one device vs a newer rich edit on the other: the '
        'converted note survives as a conflicted copy in Markdown', () async {
      phone.createNote(
        id: 'n1',
        title: 'Plan',
        content: rich,
        clientTime: t(0),
      );
      await phone.sync();
      await laptop.sync();

      phone.convertNote(
        'n1',
        format: 'markdown',
        content: 'Hello\n',
        clientTime: t(5),
      );
      await phone.sync();

      laptop.editNote(
        'n1',
        content: '[{"insert":"Hello there\\n"}]',
        clientTime: t(10),
      );
      await laptop.sync();

      final notes = laptop.allNotes();
      final original = notes.firstWhere((n) => n['id'] == 'n1');
      expect(original['format'], 'rich');
      expect(original['content'], '[{"insert":"Hello there\\n"}]');
      final copy = notes.firstWhere(
        (n) => (n['title'] as String).contains('conflicted copy'),
      );
      expect(copy['format'], 'markdown');
      expect(copy['content'], 'Hello\n');

      await phone.sync();
      expect(phone.note('n1')!['format'], 'rich');
    });

    test(
      'a format-only difference still counts as a content conflict',
      () async {
        phone.createNote(
          id: 'n1',
          title: 'Plan',
          content: '',
          clientTime: t(0),
        );
        await phone.sync();
        await laptop.sync();

        phone.convertNote(
          'n1',
          format: 'markdown',
          content: '',
          clientTime: t(5),
        );
        await phone.sync();
        laptop.editNote('n1', title: 'Plan', clientTime: t(10));
        await laptop.sync();

        expect(
          laptop.allNotes().where(
            (n) => (n['title'] as String).contains('conflicted copy'),
          ),
          hasLength(1),
        );
      },
    );
  });
}
