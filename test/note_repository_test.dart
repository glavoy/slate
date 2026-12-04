import 'package:flutter_test/flutter_test.dart';
import 'package:slate/local/local_database.dart';
import 'package:slate/models/note_format.dart';
import 'package:slate/repositories/note_repository.dart';
import 'package:slate/repositories/note_view_state_repository.dart';
import 'package:slate/utils/markdown_conversion.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late LocalDatabase local;
  late NoteRepository repo;

  setUp(() {
    local = LocalDatabase.inMemory();
    repo = NoteRepository(
      SupabaseClient('http://localhost', 'test-key'),
      local: local,
      currentUserId: () => 'user-1',
    );
  });
  tearDown(() => local.db.dispose());

  List<Map<String, Object?>> notes() =>
      local.select('SELECT * FROM notes ORDER BY created_at, title');

  test('convertFormat queues the old state and switches content and format '
      'together', () async {
    final note = await repo.create(
      title: 'Plan',
      content:
          '[{"insert":"Hello","attributes":{"bold":true}},'
          '{"insert":"\\n"}]',
    );

    final converted = await repo.convertFormat(
      note.id,
      NoteFormat.markdown,
      (c) => convertNoteContent(c, NoteFormat.markdown),
    );

    expect(converted, isTrue);
    final row = notes().single;
    expect(row['format'], 'markdown');
    expect(row['content'], '**Hello**\n');
    expect(row['sync_status'], 'pending');
    final queued = local.select('SELECT * FROM note_version_outbox').single;
    expect(queued['note_id'], note.id);
    expect(queued['format'], 'rich');
    expect(queued['kind'], 'conversion');
    expect(queued['content'], contains('"bold":true'));

    // Already Markdown: nothing changes, nothing more is queued.
    expect(
      await repo.convertFormat(note.id, NoteFormat.markdown, (c) => c),
      isFalse,
    );
    expect(local.select('SELECT * FROM note_version_outbox'), hasLength(1));
  });

  test(
    'a failed conversion leaves the note and history queue untouched',
    () async {
      final note = await repo.create(title: 'Plan', content: 'x');
      await expectLater(
        repo.convertFormat(
          note.id,
          NoteFormat.markdown,
          (_) => throw StateError('boom'),
        ),
        throwsStateError,
      );
      expect(notes().single['format'], 'rich');
      expect(notes().single['content'], 'x');
      expect(local.select('SELECT * FROM note_version_outbox'), isEmpty);
    },
  );

  test('converting an empty note queues no history version', () async {
    final note = await repo.create();
    await repo.convertFormat(note.id, NoteFormat.markdown, (c) => '');
    expect(notes().single['format'], 'markdown');
    expect(local.select('SELECT * FROM note_version_outbox'), isEmpty);
  });

  test('an edit made in the old format after a conversion becomes a '
      'conflicted copy', () async {
    final note = await repo.create(title: 'Plan', content: '');
    await repo.convertFormat(note.id, NoteFormat.markdown, (c) => '# Hi\n');

    final saved = await repo.update(
      note.id,
      title: 'Plan',
      content: '[{"insert":"stale rich edit\\n"}]',
      editedAs: NoteFormat.rich,
    );

    expect(saved, isFalse);
    final rows = notes();
    expect(rows, hasLength(2));
    final original = rows.firstWhere((r) => r['id'] == note.id);
    expect(original['content'], '# Hi\n');
    expect(original['format'], 'markdown');
    final copy = rows.firstWhere((r) => r['id'] != note.id);
    expect(copy['title'], startsWith('Plan (conflicted copy '));
    expect(copy['format'], 'rich');
    expect(copy['content'], '[{"insert":"stale rich edit\\n"}]');
  });

  test('an edit in the current format saves normally', () async {
    final note = await repo.create(title: 'Plan', format: NoteFormat.markdown);
    final saved = await repo.update(
      note.id,
      content: '- item',
      editedAs: NoteFormat.markdown,
    );
    expect(saved, isTrue);
    expect(notes().single['content'], '- item');
  });

  test('restoreVersion sets title, content and format', () async {
    final note = await repo.create(title: 'Now', format: NoteFormat.markdown);
    await repo.restoreVersion(
      note.id,
      title: 'Then',
      content: '[{"insert":"old\\n"}]',
      format: NoteFormat.rich,
    );
    final row = notes().single;
    expect(row['title'], 'Then');
    expect(row['format'], 'rich');
  });

  test('the Write / Preview choice is remembered per note', () {
    final views = NoteViewStateRepository(local);
    expect(views.viewFor('n1'), isNull);
    views.setView('n1', NoteView.preview);
    views.setView('n2', NoteView.write);
    expect(views.viewFor('n1'), NoteView.preview);
    views.setView('n1', NoteView.write);
    expect(views.viewFor('n1'), NoteView.write);
  });
}
