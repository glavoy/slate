import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/local/local_database.dart';
import 'package:slate/services/data_export.dart';
import 'package:slate/utils/markdown_conversion.dart';

String md(List<Map<String, dynamic>> ops) =>
    documentToMarkdown(Document.fromJson(ops));

void main() {
  group('documentToMarkdown', () {
    test('empty document is empty', () {
      expect(documentToMarkdown(Document()), '');
    });

    test('inline bold, italic, underline and links', () {
      expect(
        md([
          {
            'insert': 'bold',
            'attributes': {'bold': true},
          },
          {'insert': ' and '},
          {
            'insert': 'italic',
            'attributes': {'italic': true},
          },
          {'insert': ', '},
          {
            'insert': 'under',
            'attributes': {'underline': true},
          },
          {'insert': ' '},
          {
            'insert': 'site',
            'attributes': {'link': 'https://example.com'},
          },
          {'insert': '\n'},
        ]),
        '**bold** and *italic*, <u>under</u> [site](https://example.com)\n',
      );
    });

    test('keeps whitespace outside emphasis markers', () {
      expect(
        md([
          {
            'insert': 'hi ',
            'attributes': {'bold': true},
          },
          {'insert': 'there\n'},
        ]),
        '**hi** there\n',
      );
    });

    test('heading, paragraphs and blank lines', () {
      expect(
        md([
          {'insert': 'Title'},
          {
            'insert': '\n',
            'attributes': {'header': 2},
          },
          {'insert': 'First\n\nSecond\n'},
        ]),
        '## Title\n\nFirst\n\nSecond\n',
      );
    });

    test('bullet, numbered and checkbox lists with nesting', () {
      expect(
        md([
          {'insert': 'a'},
          {
            'insert': '\n',
            'attributes': {'list': 'bullet'},
          },
          {'insert': 'b'},
          {
            'insert': '\n',
            'attributes': {'list': 'bullet', 'indent': 1},
          },
          {'insert': 'Steps\none'},
          {
            'insert': '\n',
            'attributes': {'list': 'ordered'},
          },
          {'insert': 'two'},
          {
            'insert': '\n',
            'attributes': {'list': 'ordered'},
          },
          {'insert': 'nested'},
          {
            'insert': '\n',
            'attributes': {'list': 'ordered', 'indent': 1},
          },
          {'insert': 'three'},
          {
            'insert': '\n',
            'attributes': {'list': 'ordered'},
          },
          {'insert': 'done'},
          {
            'insert': '\n',
            'attributes': {'list': 'checked'},
          },
          {'insert': 'todo'},
          {
            'insert': '\n',
            'attributes': {'list': 'unchecked'},
          },
        ]),
        '- a\n'
        '    - b\n'
        '\n'
        'Steps\n'
        '\n'
        '1. one\n'
        '2. two\n'
        '    1. nested\n'
        '3. three\n'
        '- [x] done\n'
        '- [ ] todo\n',
      );
    });

    test('numbering restarts after a paragraph', () {
      expect(
        md([
          {'insert': 'x'},
          {
            'insert': '\n',
            'attributes': {'list': 'ordered'},
          },
          {'insert': 'break\ny'},
          {
            'insert': '\n',
            'attributes': {'list': 'ordered'},
          },
        ]),
        '1. x\n\nbreak\n\n1. y\n',
      );
    });

    test('escapes Markdown syntax in plain text', () {
      expect(
        md([
          {'insert': '# not a heading *or* [link]\n2. not a list\n'},
        ]),
        '\\# not a heading \\*or\\* \\[link\\]\n\n2\\. not a list\n',
      );
    });
  });

  group('file names', () {
    test('sanitizeFileName strips unsafe characters', () {
      expect(sanitizeFileName('a/b:c*?"<>|d'), 'a_b_c______d');
      expect(sanitizeFileName('  ..hidden.  '), 'hidden');
      expect(sanitizeFileName(''), 'Untitled');
      expect(sanitizeFileName('CON'), 'CON_');
      expect(sanitizeFileName('x' * 200).length, 80);
    });

    test('uniqueFileName de-duplicates case-insensitively per folder', () {
      final used = <String>{};
      expect(uniqueFileName('Note', used, 'notes'), 'Note');
      expect(uniqueFileName('note', used, 'notes'), 'note (2)');
      expect(uniqueFileName('Note', used, 'notes'), 'Note (3)');
      expect(uniqueFileName('Note', used, 'notes/Trash'), 'Note');
    });
  });

  group('export zip', () {
    late LocalDatabase db;

    setUp(() {
      db = LocalDatabase.inMemory();
      const ts = '2026-01-02T03:04:05.000Z';
      void task(String id, String title, {int pendingDelete = 0}) {
        db.execute(
          '''INSERT INTO tasks (id, user_id, title, due_date, notes, is_done,
             created_at, updated_at, client_modified_at, sync_status,
             pending_delete, server_version)
             VALUES (?, 'u1', ?, '2026-01-05', 'says "hi", ok', 1, ?, ?, ?,
             'pending', ?, 3)''',
          [id, title, ts, ts, ts, pendingDelete],
        );
      }

      task('t1', 'Buy milk');
      task('t2', 'Gone', pendingDelete: 1);
      db.execute(
        '''INSERT INTO tasks (id, title, due_date, created_at, updated_at,
           client_modified_at, sync_deleted_at)
           VALUES ('t3', 'Tombstone', '2026-01-05', ?, ?, ?, ?)''',
        [ts, ts, ts, ts],
      );

      void note(
        String id,
        String title,
        String content, {
        String? deleted,
        String format = 'rich',
      }) {
        db.execute(
          '''INSERT INTO notes (id, user_id, title, content, format, pinned,
             deleted_at, created_at, updated_at, client_modified_at)
             VALUES (?, 'u1', ?, ?, ?, 1, ?, ?, ?, ?)''',
          [id, title, content, format, deleted, ts, ts, ts],
        );
      }

      note(
        'n1',
        'Ideas/Plans',
        jsonEncode([
          {
            'insert': 'Big',
            'attributes': {'bold': true},
          },
          {'insert': '\n'},
        ]),
      );
      note('n2', 'ideas_plans', 'legacy plain text');
      note('n3', 'Old', 'bye', deleted: ts);
      note('n4', 'Raw', '| a_b |\n|---|\n*kept*', format: 'markdown');

      db.execute(
        '''INSERT INTO simple_list (user_id, content, updated_at,
           client_modified_at) VALUES ('u1', ?, ?, ?)''',
        [
          jsonEncode([
            {'insert': 'Eggs'},
            {
              'insert': '\n',
              'attributes': {'list': 'checked'},
            },
            {'insert': 'Bread, rye'},
            {
              'insert': '\n',
              'attributes': {'list': 'unchecked'},
            },
          ]),
          ts,
          ts,
        ],
      );

      db.execute(
        '''INSERT INTO tracker_metrics (id, user_id, name, unit, created_at,
           updated_at, client_modified_at)
           VALUES ('m1', 'u1', 'Weight', 'kg', ?, ?, ?)''',
        [ts, ts, ts],
      );
      db.execute(
        '''INSERT INTO tracker_entries (id, metric_id, user_id, value,
           recorded_at, note, updated_at, client_modified_at)
           VALUES ('e1', 'm1', 'u1', 72.5, ?, 'after run', ?, ?),
                  ('e2', 'm1', 'u1', 72, '2026-01-03T03:04:05.000Z', NULL, ?, ?)''',
        [ts, ts, ts, ts, ts],
      );
    });

    Map<String, List<int>> unzipBytes() {
      final bytes = buildExportZip(
        readExportTables(db),
        exportedAt: DateTime.utc(2026, 12, 4),
      );
      return {
        for (final f in ZipDecoder().decodeBytes(bytes).files)
          if (f.isFile) f.name: f.content,
      };
    }

    // Note: utf8.decode drops a leading BOM, so CSV text compares without it.
    Map<String, String> unzip() =>
        unzipBytes().map((name, b) => MapEntry(name, utf8.decode(b)));

    test('CSV files start with a UTF-8 BOM for Excel', () {
      final files = unzipBytes();
      for (final name in ['tasks.csv', 'todo.csv', 'tracker/Weight.csv']) {
        expect(files[name]!.take(3), [0xEF, 0xBB, 0xBF], reason: name);
      }
      expect(files['slate-backup.json']!.first, '{'.codeUnitAt(0));
    });

    test('contains the expected files', () {
      expect(unzip().keys.toSet(), {
        'slate-backup.json',
        'tasks.csv',
        'todo.csv',
        'notes/Ideas_Plans.md',
        'notes/ideas_plans (2).md',
        'notes/Raw.md',
        'notes/Trash/Old.md',
        'tracker/Weight.csv',
      });
    });

    test('backup JSON drops deleted rows and sync bookkeeping', () {
      final json = jsonDecode(unzip()['slate-backup.json']!) as Map;
      expect(json['format'], 'slate-backup');
      expect(json['version'], 1);
      expect(json['exported_at'], '2026-12-04T00:00:00.000Z');
      final tables = json['tables'] as Map;
      expect(tables.keys, exportedTables);

      final tasks = tables['tasks'] as List;
      expect(tasks.map((t) => t['id']), ['t1']);
      final task = tasks.single as Map;
      expect(task['is_done'], true);
      for (final col in [
        'user_id',
        'sync_status',
        'client_modified_at',
        'last_synced_at',
        'sync_deleted_at',
        'pending_delete',
        'server_version',
      ]) {
        expect(task.containsKey(col), isFalse, reason: col);
      }
      expect((tables['notes'] as List).length, 4);
      expect((tables['notes'] as List).last['format'], 'markdown');
      expect((tables['notes'] as List).first['pinned'], true);
      expect((tables['tracker_entries'] as List).length, 2);
      expect((tables['simple_list'] as List).single['content'], isNotEmpty);
    });

    test('CSV and Markdown contents', () {
      final files = unzip();
      final tasksCsv = files['tasks.csv']!;
      expect(tasksCsv.startsWith('title,due_date,'), isTrue);
      expect(tasksCsv, contains('Buy milk,2026-01-05,,yes,'));
      expect(tasksCsv, contains('"says ""hi"", ok"'));
      expect(tasksCsv.split('\r\n').where((l) => l.isNotEmpty).length, 2);

      expect(files['todo.csv'], 'item,done\r\nEggs,yes\r\n"Bread, rye",no\r\n');

      final tracker = files['tracker/Weight.csv']!;
      expect(tracker, startsWith('recorded_at,value (kg),note\r\n'));
      expect(tracker, contains(',72.5,after run\r\n'));
      expect(tracker, contains(',72,\r\n'));

      expect(files['notes/Ideas_Plans.md'], '# Ideas/Plans\n\n**Big**\n');
      expect(
        files['notes/ideas_plans (2).md'],
        '# ideas\\_plans\n\nlegacy plain text\n',
      );
      // Markdown notes are exported exactly as written.
      expect(files['notes/Raw.md'], '# Raw\n\n| a_b |\n|---|\n*kept*\n');
    });
  });
}
