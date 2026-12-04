import 'package:uuid/uuid.dart';

import 'local_database.dart';

const _uuid = Uuid();

/// Saves [source] (a notes row, or the same fields) as a new pending
/// "(conflicted copy …)" note, keeping its content, format and tags. Used
/// wherever an edit would otherwise be discarded: the sync engine's losing
/// side of a conflict, and an editor save that arrives after the note's
/// format changed underneath it. Returns the new note's id.
String insertConflictedNoteCopy(
  LocalDatabase local,
  Map<String, Object?> source,
  String userId, {
  DateTime? now,
}) {
  final timestamp = nowIso();
  final stamp = conflictStamp(now ?? DateTime.now());
  final baseTitle = (source['title'] ?? '').toString();
  final title = baseTitle.isEmpty
      ? '(conflicted copy $stamp)'
      : '$baseTitle (conflicted copy $stamp)';
  final id = _uuid.v4();
  local.execute(
    '''
    INSERT INTO notes (
      id, user_id, title, content, format, tags, pinned, deleted_at,
      created_at, updated_at, sync_status, client_modified_at, pending_delete,
      server_version
    ) VALUES (?, ?, ?, ?, ?, ?, 0, NULL, ?, ?, 'pending', ?, 0, NULL)
    ''',
    [
      id,
      userId,
      title,
      (source['content'] ?? '').toString(),
      (source['format'] ?? 'rich').toString(),
      (source['tags'] ?? '[]').toString(),
      timestamp,
      timestamp,
      timestamp,
    ],
  );
  return id;
}

String conflictStamp(DateTime dt) {
  final local = dt.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
