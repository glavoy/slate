import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../models/note.dart';
import '../models/note_format.dart';
import '../repositories/note_repository.dart';
import '../sync/sync_service.dart';
import 'supabase_provider.dart';

part 'note_providers.g.dart';

@riverpod
class NoteList extends _$NoteList {
  NoteRepository _repo() => NoteRepository(ref.read(supabaseClientProvider));

  @override
  Future<List<Note>> build() async {
    ref.watch(supabaseClientProvider);
    final syncSubscription = SyncService.instance.changes.listen(
      (_) => ref.invalidateSelf(),
    );
    ref.onDispose(syncSubscription.cancel);
    return _repo().fetchAll();
  }

  Future<Note> create({List<String> tags = const []}) async {
    final note = await _repo().create(tags: tags);
    ref.invalidateSelf();
    return note;
  }

  /// Returns false when the note changed format underneath the editor and
  /// the edit was kept as a conflicted copy instead (see
  /// [NoteRepository.update]).
  Future<bool> edit(
    String id, {
    String? title,
    String? content,
    required NoteFormat editedAs,
  }) async {
    final saved = await _repo().update(
      id,
      title: title,
      content: content,
      editedAs: editedAs,
    );
    ref.invalidateSelf();
    return saved;
  }

  /// Converts the note to format [to], queuing its current state as a
  /// history version first. Returns false if it was already in [to].
  Future<bool> convert(
    String id,
    NoteFormat to,
    String Function(String content) convert,
  ) async {
    final converted = await _repo().convertFormat(id, to, convert);
    ref.invalidateSelf();
    return converted;
  }

  Future<void> restoreVersion(
    String id, {
    required String title,
    required String content,
    required NoteFormat format,
  }) async {
    await _repo().restoreVersion(
      id,
      title: title,
      content: content,
      format: format,
    );
    ref.invalidateSelf();
  }

  Future<void> setTags(String id, List<String> tags) async {
    await _repo().setTags(id, tags);
    ref.invalidateSelf();
  }

  Future<void> pin(String id, {required bool value}) async {
    await _repo().setPin(id, pinned: value);
    ref.invalidateSelf();
  }

  // Soft-delete: sets deleted_at rather than removing the row.
  Future<void> delete(String id) async {
    await _repo().softDelete(id);
    ref.invalidateSelf();
    ref.invalidate(deletedNoteListProvider);
  }
}

@riverpod
class DeletedNoteList extends _$DeletedNoteList {
  NoteRepository _repo() => NoteRepository(ref.read(supabaseClientProvider));

  @override
  Future<List<Note>> build() async {
    ref.watch(supabaseClientProvider);
    final syncSubscription = SyncService.instance.changes.listen(
      (_) => ref.invalidateSelf(),
    );
    ref.onDispose(syncSubscription.cancel);
    return _repo().fetchDeleted();
  }

  Future<void> restore(String id) async {
    await _repo().restore(id);
    ref.invalidateSelf();
    ref.invalidate(noteListProvider);
  }

  Future<void> permanentlyDelete(String id) async {
    await _repo().permanentlyDelete(id);
    ref.invalidateSelf();
  }
}
