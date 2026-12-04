import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../models/note_version.dart';
import '../repositories/note_history_repository.dart';
import 'supabase_provider.dart';

part 'note_history_providers.g.dart';

@riverpod
NoteHistoryRepository noteHistoryRepository(Ref ref) =>
    NoteHistoryRepository(ref.watch(supabaseClientProvider));

/// A note's earlier versions, oldest first. Fetched from the server each time
/// the history view opens (auto-disposed when it closes); fails offline.
@riverpod
Future<List<NoteVersion>> noteVersions(Ref ref, String noteId) =>
    ref.watch(noteHistoryRepositoryProvider).fetchVersions(noteId);
