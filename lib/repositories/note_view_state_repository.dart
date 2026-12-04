import '../local/local_database.dart';
import '../models/note_format.dart';

/// Remembers each Markdown note's last Write / Preview choice on this device.
/// Local-only (`note_view_state`): never synced, wiped on sign-out.
class NoteViewStateRepository {
  NoteViewStateRepository([LocalDatabase? local])
    : _local = local ?? LocalDatabase.instance;

  final LocalDatabase _local;

  /// The saved view for [noteId], or null if none was saved.
  NoteView? viewFor(String noteId) {
    final row = _local.selectOne(
      'SELECT view FROM note_view_state WHERE note_id = ?',
      [noteId],
    );
    return switch (row?['view']) {
      'preview' => NoteView.preview,
      'write' => NoteView.write,
      _ => null,
    };
  }

  void setView(String noteId, NoteView view) {
    _local.execute(
      '''
      INSERT INTO note_view_state (note_id, view) VALUES (?, ?)
      ON CONFLICT(note_id) DO UPDATE SET view = excluded.view
      ''',
      [noteId, view.name],
    );
  }
}
