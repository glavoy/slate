import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../models/todo_list.dart';
import '../repositories/todo_list_repository.dart';
import '../sync/sync_service.dart';
import 'supabase_provider.dart';

part 'todo_list_providers.g.dart';

@Riverpod(keepAlive: true)
class TodoListNotifier extends _$TodoListNotifier {
  TodoListRepository _repo() =>
      TodoListRepository(ref.read(supabaseClientProvider));

  @override
  Future<TodoList> build() async {
    ref.watch(supabaseClientProvider);
    final syncSubscription = SyncService.instance.changes.listen(
      (_) => ref.invalidateSelf(),
    );
    ref.onDispose(syncSubscription.cancel);

    return _repo().fetch();
  }

  Future<void> save(String content) async {
    await _repo().save(content);
  }
}
