import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/note.dart';
import '../providers/note_providers.dart';
import '../providers/settings_providers.dart';
import '../utils/date_utils.dart' as du;
import '../utils/note_tags.dart';
import '../utils/search_utils.dart';
import '../widgets/note_tag_bar.dart';
import '../widgets/note_editor_pane.dart';
import 'note_editor_screen.dart';

class NotesScreen extends ConsumerStatefulWidget {
  const NotesScreen({super.key});

  @override
  ConsumerState<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends ConsumerState<NotesScreen> {
  final _searchController = TextEditingController();
  final _editorController = NoteEditorController();
  String _searchQuery = '';
  String? _selectedNoteId;

  /// Tag the list is filtered to, or null for all notes.
  String? _tagFilter;
  final _pendingCreatedNoteIds = <String>{};
  bool _autoFocusTitle = false;
  bool _isWide = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // Clear selection when the selected note no longer exists (e.g. deleted on
  // another device via realtime).
  void _clearSelectionIfGone(List<Note> notes) {
    final selectedId = _selectedNoteId;
    if (selectedId == null) return;

    if (notes.any((n) => n.id == selectedId)) {
      _pendingCreatedNoteIds.remove(selectedId);
      return;
    }

    if (_pendingCreatedNoteIds.contains(selectedId)) return;

    if (_selectedNoteId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _selectedNoteId = null);
      });
    }
  }

  List<Note> _filtered(List<Note> notes) {
    final tag = _tagFilter;
    return notes
        .where((n) => tag == null || hasTag(n.tags, tag))
        .where(
          (n) =>
              _searchQuery.trim().isEmpty ||
              matchesQuery(_searchQuery, [
                n.title,
                noteBodyPreview(n.content, format: n.format),
                ...n.tags,
              ]),
        )
        .toList();
  }

  Future<void> _createNote(BuildContext context, bool isWide) async {
    // A note created while filtering by a tag gets that tag, so it doesn't
    // vanish from the filtered list.
    final note = await ref
        .read(noteListProvider.notifier)
        .create(tags: [?_tagFilter]);
    if (!context.mounted) return;
    if (isWide) {
      setState(() {
        _searchQuery = '';
        _searchController.clear();
        _pendingCreatedNoteIds.add(note.id);
        _selectedNoteId = note.id;
        _autoFocusTitle = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _editorController.focusTitle();
      });
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              NoteEditorScreen(noteId: note.id, autoFocusTitle: true),
        ),
      );
    }
  }

  void _selectNote(BuildContext context, Note note, bool isWide) {
    if (isWide) {
      setState(() {
        _selectedNoteId = note.id;
        _autoFocusTitle = false;
      });
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => NoteEditorScreen(noteId: note.id)),
      );
    }
  }

  Future<void> _deleteNoteWithUndo(BuildContext context, Note note) async {
    await ref.read(noteListProvider.notifier).delete(note.id);
    if (!context.mounted) return;
    final theme = Theme.of(context);

    if (_selectedNoteId == note.id) {
      setState(() {
        _selectedNoteId = null;
        _autoFocusTitle = false;
      });
    }

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        content: Row(
          children: [
            const Expanded(child: Text('Note moved to trash')),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.inversePrimary,
              ),
              onPressed: () {
                messenger.hideCurrentSnackBar();
                ref.read(deletedNoteListProvider.notifier).restore(note.id);
              },
              child: const Text('Undo'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoteList(
    BuildContext context,
    List<Note> notes,
    bool isWide,
    ThemeData theme,
    ColorScheme cs,
  ) {
    final tags = allTags(notes.map((n) => n.tags));
    if (_tagFilter != null && !hasTag(tags, _tagFilter!)) {
      // The last note with this tag lost it or was deleted.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _tagFilter = null);
      });
    }
    final filtered = _filtered(notes);
    final filtering = _searchQuery.trim().isNotEmpty || _tagFilter != null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _searchQuery = v),
                  style: theme.textTheme.bodyMedium,
                  decoration: InputDecoration(
                    hintText: 'Search notes…',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: _searchQuery.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            tooltip: 'Clear search',
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          ),
                    isDense: true,
                    filled: true,
                    fillColor: cs.surfaceContainerHigh,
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
              if (isWide)
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'New note',
                  onPressed: () => _createNote(context, true),
                ),
            ],
          ),
        ),
        if (tags.isNotEmpty)
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(10, 3, 10, 5),
              children: [
                for (final tag in tags)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: TagChip(
                      tag: tag,
                      selected: _tagFilter?.toLowerCase() == tag.toLowerCase(),
                      onTap: () => setState(
                        () => _tagFilter =
                            _tagFilter?.toLowerCase() == tag.toLowerCase()
                            ? null
                            : tag,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    filtering ? 'No matching notes' : 'No notes yet',
                    style: TextStyle(
                      color: cs.onSurface.withValues(alpha: 0.5),
                      fontSize: 14,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) {
                    final note = filtered[i];
                    return _NoteListTile(
                      note: note,
                      isSelected: isWide && note.id == _selectedNoteId,
                      onTap: () => _selectNote(context, note, isWide),
                      onPin: () => ref
                          .read(noteListProvider.notifier)
                          .pin(note.id, value: !note.pinned),
                      onDelete: () => _deleteNoteWithUndo(context, note),
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final asyncNotes = ref.watch(noteListProvider);
    final sidebarCollapsed = ref.watch(notesSidebarCollapsedProvider);
    void toggleSidebar() =>
        ref.read(notesSidebarCollapsedProvider.notifier).toggle();
    final shortcutLabel = Theme.of(context).platform == TargetPlatform.macOS
        ? '⌘\\'
        : 'Ctrl+\\';

    return CallbackShortcuts(
      bindings: {
        if (_isWide) ...{
          const SingleActivator(LogicalKeyboardKey.backslash, meta: true):
              toggleSidebar,
          const SingleActivator(LogicalKeyboardKey.backslash, control: true):
              toggleSidebar,
        },
      },
      child: Scaffold(
        appBar: AppBar(
          centerTitle: false,
          leading: _isWide
              ? IconButton(
                  // Mirrored so the panel in the icon sits on the left, where
                  // the notes list is.
                  icon: Transform.flip(
                    flipX: true,
                    child: Icon(
                      sidebarCollapsed
                          ? Icons.view_sidebar_outlined
                          : Icons.view_sidebar,
                    ),
                  ),
                  tooltip:
                      '${sidebarCollapsed ? 'Show' : 'Hide'} notes list ($shortcutLabel)',
                  onPressed: toggleSidebar,
                )
              : null,
          title: const Text(
            'Notes',
            style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2),
          ),
          actions: [
            if (_isWide && _selectedNoteId != null)
              IconButton(
                icon: const Icon(Icons.history),
                iconSize: 20,
                tooltip: 'Note history',
                onPressed: () => _editorController.showHistory(context),
              ),
            if (_isWide && _selectedNoteId != null)
              NoteFormatMenuButton(controller: _editorController),
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              iconSize: 20,
              tooltip: 'Trash',
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const _TrashScreen())),
            ),
          ],
        ),
        floatingActionButton: _isWide
            ? null
            : FloatingActionButton(
                heroTag: 'fab_notes',
                onPressed: () => _createNote(context, false),
                child: const Icon(Icons.add),
              ),
        body: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 600;
                  if (isWide != _isWide) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) setState(() => _isWide = isWide);
                    });
                  }

                  return asyncNotes.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Center(child: Text('Error: $e')),
                    data: (notes) {
                      _clearSelectionIfGone(notes);
                      if (isWide) {
                        return Row(
                          children: [
                            // The list keeps its full width while the outer
                            // box animates, so it slides out instead of
                            // reflowing.
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeInOut,
                              width: sidebarCollapsed ? 0 : 281,
                              child: ClipRect(
                                child: OverflowBox(
                                  alignment: Alignment.centerRight,
                                  minWidth: 281,
                                  maxWidth: 281,
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 280,
                                        child: _buildNoteList(
                                          context,
                                          notes,
                                          true,
                                          theme,
                                          cs,
                                        ),
                                      ),
                                      const VerticalDivider(width: 1),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: _selectedNoteId != null
                                  ? NoteEditorPane(
                                      key: ValueKey(_selectedNoteId),
                                      noteId: _selectedNoteId!,
                                      autoFocusTitle: _autoFocusTitle,
                                      controller: _editorController,
                                      onDelete: () => setState(() {
                                        _selectedNoteId = null;
                                        _autoFocusTitle = false;
                                      }),
                                    )
                                  : Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            'Select a note',
                                            style: TextStyle(
                                              color: cs.onSurface.withValues(
                                                alpha: 0.4,
                                              ),
                                              fontSize: 16,
                                            ),
                                          ),
                                          if (sidebarCollapsed) ...[
                                            const SizedBox(height: 12),
                                            TextButton.icon(
                                              icon: const Icon(
                                                Icons.view_sidebar_outlined,
                                              ),
                                              label: const Text('Show notes'),
                                              onPressed: toggleSidebar,
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                            ),
                          ],
                        );
                      }

                      return _buildNoteList(context, notes, false, theme, cs);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoteListTile extends ConsumerWidget {
  final Note note;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onPin;
  final VoidCallback onDelete;

  const _NoteListTile({
    required this.note,
    required this.isSelected,
    required this.onTap,
    required this.onPin,
    required this.onDelete,
  });

  String _relativeDate(
    DateTime dt,
    DateFormatStyle dateStyle,
    TimeFormatStyle timeStyle,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(DateTime(dt.year, dt.month, dt.day)).inDays;
    if (diff == 0) {
      return du.formatTimeAs(TimeOfDay.fromDateTime(dt), timeStyle);
    }
    if (diff == 1) return 'Yesterday';
    if (diff < 7) return '${diff}d ago';
    return du.formatShortDateAs(dt, dateStyle);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    final timeStyle = ref.watch(timeFormatNotifierProvider);
    final displayText = noteListDisplayText(note);
    final onSurface = isSelected ? cs.onPrimaryContainer : cs.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: isSelected
            ? cs.primaryContainer
            : (theme.brightness == Brightness.dark
                  ? cs.surfaceContainerHigh
                  : cs.surfaceContainerHighest),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    displayText.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: onSurface,
                    ),
                  ),
                ),
                for (final tag in note.tags.take(3))
                  Padding(
                    padding: const EdgeInsets.only(left: 3),
                    child: Tooltip(
                      message: tag,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: tagColors(tag, theme.brightness).dot,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(width: 6),
                Text(
                  _relativeDate(note.updatedAt, dateStyle, timeStyle),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: onSurface.withValues(alpha: 0.6),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.push_pin),
                  iconSize: 16,
                  color: note.pinned
                      ? (isSelected ? cs.onPrimaryContainer : cs.primary)
                      : onSurface.withValues(alpha: 0.25),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  tooltip: note.pinned ? 'Unpin' : 'Pin',
                  onPressed: onPin,
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  iconSize: 16,
                  color: onSurface.withValues(alpha: 0.3),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  tooltip: 'Delete',
                  onPressed: onDelete,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Trash screen ─────────────────────────────────────────────────────────────

class _TrashScreen extends ConsumerWidget {
  const _TrashScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncDeleted = ref.watch(deletedNoteListProvider);
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Trash',
          style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2),
        ),
      ),
      body: asyncDeleted.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (notes) => notes.isEmpty
            ? Center(
                child: Text(
                  'Trash is empty',
                  style: TextStyle(
                    color: cs.onSurface.withValues(alpha: 0.5),
                    fontSize: 16,
                  ),
                ),
              )
            : ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: notes.length,
                itemBuilder: (_, i) => _TrashNoteTile(note: notes[i]),
              ),
      ),
    );
  }
}

class _TrashNoteTile extends ConsumerWidget {
  final Note note;
  const _TrashNoteTile({required this.note});

  String _deletedAgo(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final m = months[dt.month - 1];
    return dt.year != now.year ? '$m ${dt.day}, ${dt.year}' : '$m ${dt.day}';
  }

  Future<void> _confirmPermanentDelete(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete forever?'),
        content: const Text('This note will be gone and cannot be recovered.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await ref
          .read(deletedNoteListProvider.notifier)
          .permanentlyDelete(note.id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final title = noteListDisplayText(note).title;
    final deletedAt = note.deletedAt ?? DateTime.now();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Material(
        color: theme.brightness == Brightness.dark
            ? cs.surfaceContainerHigh
            : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Deleted ${_deletedAgo(deletedAt)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.restore),
                iconSize: 20,
                tooltip: 'Restore',
                onPressed: () =>
                    ref.read(deletedNoteListProvider.notifier).restore(note.id),
              ),
              IconButton(
                icon: const Icon(Icons.delete_forever_outlined),
                iconSize: 20,
                tooltip: 'Delete permanently',
                color: cs.error,
                onPressed: () => _confirmPermanentDelete(context, ref),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
