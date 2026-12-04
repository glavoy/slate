import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/models/note_version.dart';
import 'package:slate/providers/note_history_providers.dart';
import 'package:slate/repositories/note_history_repository.dart';
import 'package:slate/widgets/note_history_dialog.dart';

class FakeNoteHistoryRepository implements NoteHistoryRepository {
  FakeNoteHistoryRepository(this.versions, {this.failLoad = false});

  final List<NoteVersion> versions;
  final bool failLoad;
  bool failSnapshot = false;
  final snapshots = <({String title, String content})>[];

  @override
  Future<List<NoteVersion>> fetchVersions(String noteId) async {
    if (failLoad) throw Exception('offline');
    return versions;
  }

  @override
  Future<void> saveSnapshot({
    required String noteId,
    required String title,
    required String content,
    DateTime? editedAt,
  }) async {
    if (failSnapshot) throw Exception('offline');
    snapshots.add((title: title, content: content));
  }
}

String delta(String text) => '[{"insert":"$text\\n"}]';

NoteVersion version(String id, String text, DateTime at) => NoteVersion(
  id: id,
  noteId: 'n1',
  title: 'Plan',
  content: delta(text),
  editedAt: at,
);

/// Pumps a button that opens the dialog and records what it returns.
Future<List<NoteVersion?>> pumpHistory(
  WidgetTester tester,
  FakeNoteHistoryRepository repo, {
  String currentContent = '',
}) async {
  final results = <NoteVersion?>[];
  await tester.binding.setSurfaceSize(const Size(900, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [noteHistoryRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        localizationsDelegates:
            FlutterQuillLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => results.add(
                await showNoteHistoryDialog(
                  context,
                  noteId: 'n1',
                  currentTitle: 'Plan',
                  currentContent: currentContent.isEmpty
                      ? delta('current text')
                      : currentContent,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return results;
}

/// Plain text of the read-only preview editor.
String previewText(WidgetTester tester) => tester
    .widget<QuillEditor>(find.byType(QuillEditor))
    .controller
    .document
    .toPlainText()
    .trim();

void main() {
  final v1 = version('v1', 'first draft', DateTime(2026, 4, 2, 11, 56));
  final v2 = version('v2', 'second draft', DateTime(2026, 4, 3, 9, 5));

  testWidgets('opens on the newest saved version and restores it after '
      'saving the current text', (tester) async {
    final repo = FakeNoteHistoryRepository([v1, v2]);
    final results = await pumpHistory(tester, repo);

    expect(find.textContaining('Version: '), findsOneWidget);
    expect(previewText(tester), 'second draft');
    expect(find.text('2 of 3'), findsOneWidget);

    await tester.tap(find.byTooltip('Older'));
    await tester.pumpAndSettle();
    expect(previewText(tester), 'first draft');

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(repo.snapshots.single.content, delta('current text'));
    expect(results.single, v1);
  });

  testWidgets('Restore is disabled on the current version', (tester) async {
    final repo = FakeNoteHistoryRepository([v1]);
    await pumpHistory(tester, repo);

    await tester.tap(find.byTooltip('Newer'));
    await tester.pumpAndSettle();
    expect(find.text('Current version'), findsOneWidget);
    final restore = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Restore'),
    );
    expect(restore.onPressed, isNull);
  });

  testWidgets('does not duplicate a current text that is already saved', (
    tester,
  ) async {
    final repo = FakeNoteHistoryRepository([v1, v2]);
    final results = await pumpHistory(tester, repo, currentContent: v2.content);

    await tester.tap(find.byTooltip('Older'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(repo.snapshots, isEmpty);
    expect(results.single, v1);
  });

  testWidgets('restores nothing when the current text cannot be saved', (
    tester,
  ) async {
    final repo = FakeNoteHistoryRepository([v1])..failSnapshot = true;
    final results = await pumpHistory(tester, repo);

    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();

    expect(find.textContaining("Couldn't save the current text"), findsOne);
    expect(results, isEmpty);
  });

  testWidgets('explains when offline or when there is no history yet', (
    tester,
  ) async {
    await pumpHistory(tester, FakeNoteHistoryRepository([], failLoad: true));
    expect(find.textContaining('needs an internet connection'), findsOne);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await pumpHistory(tester, FakeNoteHistoryRepository([]));
    expect(find.textContaining('No earlier versions yet'), findsOne);
  });
}
