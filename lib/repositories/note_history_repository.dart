import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/note_version.dart';

/// Reads and writes note history directly on the server. Unlike every other
/// repository this is online-only: `note_versions` is never synced into
/// local SQLite. The server snapshots notes itself (a trigger on `notes`);
/// the app only inserts a snapshot of the current text just before a restore.
class NoteHistoryRepository {
  NoteHistoryRepository(this._client);

  final SupabaseClient _client;

  static const _table = 'note_versions';
  static const maxVersions = 100; // matches the server-side cap per note

  /// Versions of [noteId], oldest first.
  Future<List<NoteVersion>> fetchVersions(String noteId) async {
    final rows = await _client
        .from(_table)
        .select('id, note_id, title, content, edited_at')
        .eq('note_id', noteId)
        .order('edited_at', ascending: false)
        .limit(maxVersions);
    return rows.map(NoteVersion.fromJson).toList().reversed.toList();
  }

  /// Saves [title]/[content] as a version of [noteId] (RLS fills user_id).
  Future<void> saveSnapshot({
    required String noteId,
    required String title,
    required String content,
    DateTime? editedAt,
  }) async {
    await _client.from(_table).insert({
      'note_id': noteId,
      'title': title,
      'content': content,
      'edited_at': (editedAt ?? DateTime.now()).toUtc().toIso8601String(),
    });
  }
}
