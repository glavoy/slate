import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../local/local_database.dart';
import '../local/note_conflict_copy.dart';
import '../models/note.dart';
import '../models/note_format.dart';
import '../sync/sync_service.dart';
import '../utils/note_tags.dart';

class NoteRepository {
  NoteRepository(
    SupabaseClient client, {
    LocalDatabase? local,
    String Function()? currentUserId,
  }) : _local = local ?? LocalDatabase.instance,
       _currentUserId = currentUserId ?? (() => client.auth.currentUser!.id);

  final LocalDatabase _local;
  final String Function() _currentUserId;
  static const _uuid = Uuid();

  Future<List<Note>> fetchAll() async {
    final userId = _currentUserId();
    final rows = _local.select(
      '''
      SELECT * FROM notes
      WHERE user_id = ? AND deleted_at IS NULL AND pending_delete = 0
      ORDER BY pinned DESC, updated_at DESC
      ''',
      [userId],
    );
    return rows.map(_noteFromRow).toList();
  }

  Future<List<Note>> fetchDeleted() async {
    final userId = _currentUserId();
    final rows = _local.select(
      '''
      SELECT * FROM notes
      WHERE user_id = ? AND deleted_at IS NOT NULL AND pending_delete = 0
      ORDER BY deleted_at DESC
      ''',
      [userId],
    );
    return rows.map(_noteFromRow).toList();
  }

  Future<Note> create({
    String title = '',
    String content = '',
    NoteFormat format = NoteFormat.rich,
    List<String> tags = const [],
  }) async {
    final now = nowIso();
    final id = _uuid.v4();
    _local.execute(
      '''
      INSERT INTO notes (
        id, user_id, title, content, format, tags, pinned, deleted_at,
        created_at, updated_at, sync_status, client_modified_at, pending_delete
      ) VALUES (?, ?, ?, ?, ?, ?, 0, NULL, ?, ?, 'pending', ?, 0)
      ''',
      [
        id,
        _currentUserId(),
        title,
        content,
        format.db,
        encodeTags(tags),
        now,
        now,
        now,
      ],
    );
    SyncService.instance.schedulePush();
    return _noteFromRow(
      _local.selectOne('SELECT * FROM notes WHERE id = ?', [id])!,
    );
  }

  /// Saves an editor's title/content. [editedAs] is the format the editor
  /// had the note open in: if the note has since changed format (converted
  /// on another device, or restored to a version in the other format), the
  /// edit can't be written into it, so it is kept as a "(conflicted copy …)"
  /// note instead. Returns false in that case, so the editor reloads.
  Future<bool> update(
    String id, {
    String? title,
    String? content,
    required NoteFormat editedAs,
  }) async {
    final now = nowIso();
    final fields = <String>['updated_at = ?', 'client_modified_at = ?'];
    final values = <Object?>[now, now];
    if (title != null) {
      fields.add('title = ?');
      values.add(title);
    }
    if (content != null) {
      fields.add('content = ?');
      values.add(content);
    }
    values
      ..add(id)
      ..add(editedAs.db);
    final saved = _local.transaction(() {
      _local.execute('''
        UPDATE notes
        SET ${fields.join(', ')}, sync_status = 'pending'
        WHERE id = ? AND format = ?
        ''', values);
      if (_local.db.updatedRows > 0) return true;
      final current = _local.selectOne('SELECT * FROM notes WHERE id = ?', [
        id,
      ]);
      if (current == null) return true; // deleted: nothing to keep it in
      insertConflictedNoteCopy(_local, {
        ...current,
        'title': title ?? current['title'],
        'content': content ?? current['content'],
        'format': editedAs.db,
      }, _currentUserId());
      return false;
    });
    SyncService.instance.schedulePush();
    return saved;
  }

  /// Converts note [id] to format [to] with [convert] (old content → new
  /// content). In one transaction: the current title/content/format are
  /// queued as a 'conversion' history version (uploaded at the next sync,
  /// so this works offline), then content and format change together. If
  /// anything throws, nothing changes. Returns false if the note was
  /// already in [to] (or is gone).
  Future<bool> convertFormat(
    String id,
    NoteFormat to,
    String Function(String content) convert,
  ) async {
    final converted = _local.transaction(() {
      final row = _local.selectOne('SELECT * FROM notes WHERE id = ?', [id]);
      if (row == null || NoteFormat.fromDb(row['format']) == to) return false;
      final content = (row['content'] ?? '').toString();
      final title = (row['title'] ?? '').toString();
      if (!isBlankNoteContent(content) || title.isNotEmpty) {
        final queuedAt = nowIso();
        _local.execute(
          '''
          INSERT INTO note_version_outbox (
            id, note_id, title, content, format, kind, edited_at, created_at
          ) VALUES (?, ?, ?, ?, ?, 'conversion', ?, ?)
          ''',
          [
            _uuid.v4(),
            id,
            title,
            content,
            NoteFormat.fromDb(row['format']).db,
            (row['client_modified_at'] ?? queuedAt).toString(),
            queuedAt,
          ],
        );
      }
      final now = nowIso();
      _local.execute(
        '''
        UPDATE notes
        SET content = ?, format = ?, updated_at = ?, client_modified_at = ?,
            sync_status = 'pending'
        WHERE id = ?
        ''',
        [convert(content), to.db, now, now, id],
      );
      return true;
    });
    if (converted) SyncService.instance.schedulePush();
    return converted;
  }

  /// Replaces the note's title, content and format with a version from its
  /// history. The text it replaces was already saved as a version.
  Future<void> restoreVersion(
    String id, {
    required String title,
    required String content,
    required NoteFormat format,
  }) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE notes
      SET title = ?, content = ?, format = ?, updated_at = ?,
          client_modified_at = ?, sync_status = 'pending'
      WHERE id = ?
      ''',
      [title, content, format.db, now, now, id],
    );
    SyncService.instance.schedulePush();
  }

  Future<void> setTags(String id, List<String> tags) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE notes
      SET tags = ?,
          updated_at = ?,
          client_modified_at = ?,
          sync_status = 'pending'
      WHERE id = ?
      ''',
      [encodeTags(tags), now, now, id],
    );
    SyncService.instance.schedulePush();
  }

  Future<void> setPin(String id, {required bool pinned}) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE notes
      SET pinned = ?,
          updated_at = ?,
          client_modified_at = ?,
          sync_status = 'pending'
      WHERE id = ?
      ''',
      [boolToSql(pinned), now, now, id],
    );
    SyncService.instance.schedulePush();
  }

  Future<void> softDelete(String id) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE notes
      SET deleted_at = ?,
          updated_at = ?,
          client_modified_at = ?,
          sync_status = 'pending'
      WHERE id = ?
      ''',
      [now, now, now, id],
    );
    SyncService.instance.schedulePush();
  }

  Future<void> restore(String id) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE notes
      SET deleted_at = NULL,
          updated_at = ?,
          client_modified_at = ?,
          sync_status = 'pending'
      WHERE id = ?
      ''',
      [now, now, id],
    );
    SyncService.instance.schedulePush();
  }

  Future<void> permanentlyDelete(String id) async {
    final now = nowIso();
    _local.execute(
      '''
      UPDATE notes
      SET pending_delete = 1,
          sync_deleted_at = ?,
          updated_at = ?,
          client_modified_at = ?,
          sync_status = 'pending'
      WHERE id = ?
      ''',
      [now, now, now, id],
    );
    SyncService.instance.schedulePush();
  }

  Note _noteFromRow(Map<String, Object?> row) {
    return Note.fromJson({...row, 'pinned': sqlToBool(row['pinned'])});
  }
}
