import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import '../providers/settings_providers.dart';
import '../models/task.dart';
import '../providers/task_providers.dart';
import '../utils/search_utils.dart';
import '../widgets/add_edit_task_sheet.dart';
import '../widgets/calendar_view.dart';
import '../widgets/completed_task_card.dart';
import '../widgets/task_section.dart';

enum _TasksView { list, calendar }

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  _TasksView _view = _TasksView.list;
  bool _overdueExpanded = true;
  bool _upcomingExpanded = true;
  bool _completedExpanded = false;
  DateTime _selectedCalendarDay = DateTime.now();
  bool _searching = false;
  String _searchQuery = '';
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _openSearch() {
    setState(() => _searching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchController.clear();
    setState(() {
      _searching = false;
      _searchQuery = '';
    });
  }

  PreferredSizeWidget _buildSearchBar(ColorScheme colorScheme) {
    return PreferredSize(
      preferredSize: const Size.fromHeight(52),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
          },
          child: TextField(
            controller: _searchController,
            focusNode: _searchFocus,
            onChanged: (v) => setState(() => _searchQuery = v),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search tasks…',
              prefixIcon: const Icon(Icons.search, size: 18),
              suffixIcon: IconButton(
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Close search',
                onPressed: _closeSearch,
              ),
              isDense: true,
              filled: true,
              fillColor: colorScheme.surfaceContainerHigh,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(
                vertical: 8,
                horizontal: 12,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchResults(ThemeData theme, ColorScheme colorScheme) {
    final query = _searchQuery.trim();
    bool matches(Task t) => matchesQuery(query, [t.title, t.notes]);
    final overdue = ref.watch(overdueTasksProvider).where(matches).toList();
    final upcoming = ref.watch(upcomingTasksProvider).where(matches).toList();
    final completed =
        ref.watch(completedTaskSearchProvider(query)).value ?? const <Task>[];

    if (overdue.isEmpty && upcoming.isEmpty && completed.isEmpty) {
      return Center(
        child: Text(
          'No matching tasks',
          style: TextStyle(
            color: colorScheme.onSurface.withValues(alpha: 0.5),
            fontSize: 14,
          ),
        ),
      );
    }

    Widget header(String title, [Color? color]) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(
          title,
          style: theme.textTheme.labelLarge?.copyWith(
            color: color ?? colorScheme.onSurface.withValues(alpha: 0.6),
            letterSpacing: 0.8,
          ),
        ),
      ),
    );

    return SlidableAutoCloseBehavior(
      child: CustomScrollView(
        slivers: [
          if (overdue.isNotEmpty) ...[
            header('OVERDUE', Colors.red.shade400),
            TaskSection(tasks: overdue, isOverdueSection: true),
          ],
          if (upcoming.isNotEmpty) ...[
            header('UPCOMING'),
            TaskSection(tasks: upcoming),
          ],
          if (completed.isNotEmpty) ...[
            header('COMPLETED'),
            SliverList.builder(
              itemCount: completed.length,
              itemBuilder: (_, i) => CompletedTaskCard(task: completed[i]),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 80)),
        ],
      ),
    );
  }

  void _openAdd(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AddEditTaskSheet(
        initialDate: _view == _TasksView.calendar ? _selectedCalendarDay : null,
      ),
    );
  }

  Widget _buildListView(ThemeData theme, ColorScheme colorScheme) {
    final showCompletedTasks = ref.watch(showCompletedTasksNotifierProvider);
    final taskListAsync = ref.watch(taskListProvider);
    final overdue = ref.watch(overdueTasksProvider);
    final upcoming = ref.watch(upcomingTasksProvider);
    final completedAsync = ref.watch(completedTaskListProvider);
    final showAllCompleted = ref.watch(showAllCompletedProvider);

    final activeTasks = taskListAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (_) {
        return SlidableAutoCloseBehavior(
          child: CustomScrollView(
            slivers: [
              if (overdue.isNotEmpty) ...[
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _SectionHeader(
                    title: 'OVERDUE',
                    color: Colors.red.shade400,
                    theme: theme,
                    isExpanded: _overdueExpanded,
                    onTap: () =>
                        setState(() => _overdueExpanded = !_overdueExpanded),
                  ),
                ),
                if (_overdueExpanded)
                  TaskSection(tasks: overdue, isOverdueSection: true),
              ],
              if (upcoming.isNotEmpty) ...[
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _SectionHeader(
                    title: 'UPCOMING',
                    theme: theme,
                    isExpanded: _upcomingExpanded,
                    onTap: () =>
                        setState(() => _upcomingExpanded = !_upcomingExpanded),
                  ),
                ),
                if (_upcomingExpanded) TaskSection(tasks: upcoming),
              ],
              if (overdue.isEmpty && upcoming.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: EdgeInsets.only(top: 32),
                    child: Center(
                      child: Text(
                        'All clear',
                        style: TextStyle(fontSize: 18, color: Colors.grey),
                      ),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
        );
      },
    );

    final completedHeader = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: () =>
                  setState(() => _completedExpanded = !_completedExpanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Text(
                      'COMPLETED',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.6),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _completedExpanded
                          ? Icons.expand_more
                          : Icons.chevron_right,
                      size: 18,
                      color: colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_completedExpanded)
            completedAsync.maybeWhen(
              data: (completed) => completed.isNotEmpty
                  ? TextButton(
                      onPressed: () =>
                          ref.read(showAllCompletedProvider.notifier).toggle(),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(showAllCompleted ? 'Show less' : 'Show more'),
                    )
                  : const SizedBox.shrink(),
              orElse: () => const SizedBox.shrink(),
            ),
        ],
      ),
    );

    return Column(
      children: [
        Expanded(child: activeTasks),
        if (showCompletedTasks) ...[
          const Divider(height: 1),
          if (_completedExpanded)
            Flexible(
              flex: 0,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.3,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    completedHeader,
                    Expanded(
                      child: completedAsync.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (_, _) => const SizedBox.shrink(),
                        data: (completed) => completed.isEmpty
                            ? Center(
                                child: Text(
                                  'No completed tasks',
                                  style: TextStyle(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: 0.35,
                                    ),
                                  ),
                                ),
                              )
                            : ListView.builder(
                                itemCount: completed.length,
                                itemBuilder: (_, i) =>
                                    CompletedTaskCard(task: completed[i]),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            completedHeader,
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final body = _searching && _searchQuery.trim().isNotEmpty
        ? _buildSearchResults(theme, colorScheme)
        : _view == _TasksView.list
        ? _buildListView(theme, colorScheme)
        : SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CalendarView(
                  initialSelectedDay: _selectedCalendarDay,
                  onDaySelected: (day) =>
                      setState(() => _selectedCalendarDay = day),
                ),
              ],
            ),
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _openSearch,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _openSearch,
      },
      child: Scaffold(
        appBar: AppBar(
          centerTitle: false,
          title: const Text(
            'Tasks',
            style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2),
          ),
          bottom: _searching ? _buildSearchBar(colorScheme) : null,
          actions: [
            IconButton(
              icon: Icon(_searching ? Icons.search_off : Icons.search),
              tooltip: _searching ? 'Close search' : 'Search tasks',
              onPressed: _searching ? _closeSearch : _openSearch,
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: SegmentedButton<_TasksView>(
                segments: const [
                  ButtonSegment(
                    value: _TasksView.list,
                    label: Text('List'),
                    icon: Icon(Icons.view_list_outlined, size: 16),
                  ),
                  ButtonSegment(
                    value: _TasksView.calendar,
                    label: Text('Calendar'),
                    icon: Icon(Icons.calendar_month_outlined, size: 16),
                  ),
                ],
                selected: {_view},
                onSelectionChanged: (s) => setState(() => _view = s.first),
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
              ),
            ),
          ],
        ),
        body: body,
        floatingActionButton: FloatingActionButton(
          heroTag: 'fab_tasks',
          onPressed: () => _openAdd(context),
          child: const Icon(Icons.add),
        ),
      ),
    );
  }
}

class _SectionHeader extends SliverPersistentHeaderDelegate {
  final String title;
  final Color? color;
  final ThemeData theme;
  final bool isExpanded;
  final VoidCallback onTap;

  const _SectionHeader({
    required this.title,
    this.color,
    required this.theme,
    required this.isExpanded,
    required this.onTap,
  });

  @override
  double get minExtent => 36;
  @override
  double get maxExtent => 36;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final labelColor =
        color ?? theme.colorScheme.onSurface.withValues(alpha: 0.6);

    return Material(
      color: theme.scaffoldBackgroundColor,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(
            children: [
              Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: labelColor,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                isExpanded ? Icons.expand_more : Icons.chevron_right,
                size: 18,
                color: labelColor,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_SectionHeader old) =>
      old.title != title ||
      old.color != color ||
      old.isExpanded != isExpanded ||
      old.onTap != onTap ||
      old.theme.brightness != theme.brightness ||
      old.theme.colorScheme != theme.colorScheme;
}
