import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/note.dart';
import '../providers/note_history_providers.dart';
import '../providers/note_providers.dart';
import '../providers/settings_providers.dart';
import '../providers/supabase_provider.dart';
import '../repositories/note_repository.dart';
import '../utils/date_utils.dart';
import '../utils/note_tags.dart';
import 'note_history_dialog.dart';
import 'note_tag_bar.dart';
import 'rich_text_editor.dart';

/// Plain-text preview for a note body. Supports both the new Quill Delta JSON
/// format and legacy plain-text content (older notes from before the editor
/// rewrite — those render as-is).
String noteBodyPreview(String content) {
  if (content.isEmpty) return '';
  try {
    final decoded = jsonDecode(content);
    if (decoded is List) {
      final buf = StringBuffer();
      for (final op in decoded) {
        if (op is Map && op['insert'] is String) {
          buf.write(op['insert'] as String);
        }
      }
      return buf.toString();
    }
  } catch (_) {
    /* fall through to legacy */
  }
  return content;
}

({String title, String preview}) noteListDisplayText(Note note) {
  final explicitTitle = note.title.trim();
  final bodyLines = noteBodyPreview(note.content)
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  final usesBodyTitle = explicitTitle.isEmpty && bodyLines.isNotEmpty;
  final title = explicitTitle.isNotEmpty
      ? explicitTitle
      : usesBodyTitle
      ? bodyLines.first
      : '(Untitled)';
  final previewIndex = usesBodyTitle ? 1 : 0;
  final preview = bodyLines.length > previewIndex
      ? bodyLines[previewIndex]
      : 'No content';

  return (
    title: title,
    preview: preview.length > 80 ? '${preview.substring(0, 80)}…' : preview,
  );
}

/// Bridge so the AppBar can invoke pane-level actions (focus title, confirm
/// delete) without holding a GlobalKey. A generation counter prevents a newly
/// registered pane from being accidentally unregistered by an outgoing pane.
class NoteEditorController {
  int _generation = 0;
  VoidCallback? _focusTitleFn;
  Future<void> Function(BuildContext)? _deleteFn;
  Future<void> Function(BuildContext)? _historyFn;

  int _register({
    required VoidCallback focusTitle,
    required Future<void> Function(BuildContext) delete,
    required Future<void> Function(BuildContext) history,
  }) {
    _focusTitleFn = focusTitle;
    _deleteFn = delete;
    _historyFn = history;
    return ++_generation;
  }

  void _unregister(int gen) {
    if (_generation == gen) {
      _focusTitleFn = null;
      _deleteFn = null;
      _historyFn = null;
    }
  }

  /// Opens the history browser for the note in the registered pane.
  Future<void> showHistory(BuildContext context) =>
      _historyFn?.call(context) ?? Future.value();

  void focusTitle() => _focusTitleFn?.call();
  Future<void> confirmDelete(BuildContext context) =>
      _deleteFn?.call(context) ?? Future.value();
}

class NoteEditorPane extends ConsumerStatefulWidget {
  final String noteId;
  final bool autoFocusTitle;
  final VoidCallback? onDelete;
  final NoteEditorController? controller;

  const NoteEditorPane({
    super.key,
    required this.noteId,
    this.autoFocusTitle = false,
    this.onDelete,
    this.controller,
  });

  @override
  ConsumerState<NoteEditorPane> createState() => _NoteEditorPaneState();
}

class _NoteEditorPaneState extends ConsumerState<NoteEditorPane> {
  late final QuillController _quill;
  late final TextEditingController _titleController;
  final _editorFocusNode = FocusNode();
  final _titleFocusNode = FocusNode();
  final _scrollController = ScrollController();
  Timer? _debounce;

  late final Map<Type, Action<Intent>> _deleteOverrides;

  String _lastSavedTitle = '';
  String _lastSavedContent = '';
  bool _initialized = false;
  bool _applyingRemote = false;
  bool _autoFocusRequested = false;
  bool _hasUnsavedEditorChanges = false;
  int _controllerGeneration = 0;
  DateTime? _lastAppliedRemoteUpdate;
  Future<void> Function(String, {String? title, String? content})?
  _saveWithoutProviderRefresh;

  static const _debounceDuration = Duration(milliseconds: 1000);

  @override
  void initState() {
    super.initState();
    _quill = createSelectionSafeQuillController(bulletShortcut: true);
    _deleteOverrides = {
      DeleteCharacterIntent: SelectionSafeDeleteAction<DeleteCharacterIntent>(
        _quill,
      ),
      DeleteToNextWordBoundaryIntent:
          SelectionSafeDeleteAction<DeleteToNextWordBoundaryIntent>(_quill),
      DeleteToLineBreakIntent:
          SelectionSafeDeleteAction<DeleteToLineBreakIntent>(_quill),
    };
    _titleController = TextEditingController();
    _titleController.addListener(_onTitleChanged);
    _quill.addListener(_onQuillChanged);
    _editorFocusNode.addListener(_handleFocusChanged);
    _titleFocusNode.addListener(_handleFocusChanged);
    // Capture a repository-backed save closure once, up front, so the dispose
    // flush can always persist the final edit even when the widget tree (and
    // its providers) are being torn down.
    final client = ref.read(supabaseClientProvider);
    _saveWithoutProviderRefresh = (id, {String? title, String? content}) =>
        NoteRepository(client).update(id, title: title, content: content);
    if (widget.controller != null) {
      _controllerGeneration = widget.controller!._register(
        focusTitle: _focusTitle,
        delete: _confirmDelete,
        history: _showHistory,
      );
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _flushIfDirty(updateUi: false, refreshProvider: false);
    _titleController.removeListener(_onTitleChanged);
    _quill.removeListener(_onQuillChanged);
    _editorFocusNode.removeListener(_handleFocusChanged);
    _titleFocusNode.removeListener(_handleFocusChanged);
    widget.controller?._unregister(_controllerGeneration);
    _quill.dispose();
    _titleController.dispose();
    _editorFocusNode.dispose();
    _titleFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String get _serializedContent => serializeDocument(_quill);

  bool get _isDirty =>
      _initialized &&
      (_titleController.text != _lastSavedTitle ||
          _serializedContent != _lastSavedContent);

  bool get _hasFocus => _editorFocusNode.hasFocus || _titleFocusNode.hasFocus;

  void _onTitleChanged() {
    if (_applyingRemote) return;
    _scheduleSave();
  }

  void _onQuillChanged() {
    if (!_initialized || _applyingRemote) return;
    // QuillController fires on selection changes too; gate on dirty.
    if (_isDirty) _scheduleSave();
  }

  void _handleFocusChanged() {
    if (!_hasFocus && mounted) setState(() {});
  }

  void _scheduleSave() {
    if (!_initialized) return;
    if (!_hasUnsavedEditorChanges) {
      setState(() => _hasUnsavedEditorChanges = true);
    }
    _debounce?.cancel();
    _debounce = Timer(_debounceDuration, _flushIfDirty);
  }

  void _flushIfDirty({bool updateUi = true, bool refreshProvider = true}) {
    if (!_initialized) return;
    final title = _titleController.text;
    final content = _serializedContent;
    if (title == _lastSavedTitle && content == _lastSavedContent) {
      if (_hasUnsavedEditorChanges) {
        if (updateUi && mounted) {
          setState(() => _hasUnsavedEditorChanges = false);
        } else {
          _hasUnsavedEditorChanges = false;
        }
      }
      return;
    }
    _lastSavedTitle = title;
    _lastSavedContent = content;
    if (updateUi && mounted) {
      setState(() => _hasUnsavedEditorChanges = false);
    } else {
      _hasUnsavedEditorChanges = false;
    }
    if (refreshProvider) {
      ref
          .read(noteListProvider.notifier)
          .edit(widget.noteId, title: title, content: content);
    } else {
      _saveWithoutProviderRefresh?.call(
        widget.noteId,
        title: title,
        content: content,
      );
    }
  }

  void _requestTitleFocus() {
    if (!widget.autoFocusTitle || _autoFocusRequested) return;
    _autoFocusRequested = true;
    _focusTitle();
  }

  void _focusTitle() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _titleFocusNode.requestFocus();
      _titleController.selection = TextSelection.collapsed(
        offset: _titleController.text.length,
      );
    });
  }

  void _focusEditorFromTitle() {
    focusQuillEditor(_quill, _editorFocusNode);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      focusQuillEditor(_quill, _editorFocusNode);
    });
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete note?'),
        content: const Text('This note will be moved to Trash.'),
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
      _debounce?.cancel();
      _initialized = false;
      await ref.read(noteListProvider.notifier).delete(widget.noteId);
      if (context.mounted) widget.onDelete?.call();
    }
  }

  Future<void> _showHistory(BuildContext context) async {
    if (!_initialized) return;
    // Persist any pending edit first, so "current" is what's on screen.
    _debounce?.cancel();
    _flushIfDirty();
    final restored = await showNoteHistoryDialog(
      context,
      noteId: widget.noteId,
      currentTitle: _titleController.text,
      currentContent: _serializedContent,
    );
    ref.invalidate(noteVersionsProvider(widget.noteId));
    if (restored == null || !mounted) return;

    // Apply as a local edit: it saves and syncs like typing would, and the
    // text it replaces is already kept as a version (see the dialog).
    _applyingRemote = true;
    try {
      _titleController.text = restored.title;
      _quill.document = documentFromStoredContent(restored.content);
      _quill.updateSelection(
        const TextSelection.collapsed(offset: 0),
        ChangeSource.local,
      );
    } finally {
      _applyingRemote = false;
    }
    _flushIfDirty();
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Version restored. The replaced text is in history.'),
        ),
      );
    }
  }

  Note? _findNote(List<Note> notes) {
    for (final n in notes) {
      if (n.id == widget.noteId) return n;
    }
    return null;
  }

  void _applyRemoteNoteIfClean(Note note) {
    if (!_initialized) {
      _titleController.text = note.title;
      _quill.document = documentFromStoredContent(note.content);
      _lastSavedTitle = note.title;
      _lastSavedContent = _serializedContent;
      _lastAppliedRemoteUpdate = note.updatedAt;
      _initialized = true;
      return;
    }

    // While the user is editing (focused) or has unsaved edits, never touch the
    // saved baseline or the document. Doing so on a rebuild that fires mid-edit
    // (e.g. after a single delete/paste) wrongly marks the live content as saved,
    // and the pending debounce then skips persisting it.
    if (_isDirty || _hasFocus) return;

    // Editor is clean: the persisted note is the source of truth.
    if (note.title == _lastSavedTitle && note.content == _lastSavedContent) {
      _lastAppliedRemoteUpdate = note.updatedAt;
      return;
    }
    if (_lastAppliedRemoteUpdate != null &&
        !note.updatedAt.isAfter(_lastAppliedRemoteUpdate!)) {
      return;
    }

    // Reseeding replaces the document, which resets the controller selection
    // to offset 0. Preserve the caret (clamped to the new length) so a remote
    // refresh doesn't yank the cursor away, and suppress the change listeners
    // so applying remote content is never mistaken for a local edit.
    _applyingRemote = true;
    try {
      final previousOffset = _quill.selection.baseOffset;
      _titleController.text = note.title;
      _quill.document = documentFromStoredContent(note.content);
      final maxOffset = _quill.document.length - 1;
      _quill.updateSelection(
        TextSelection.collapsed(
          offset: previousOffset.clamp(0, maxOffset < 0 ? 0 : maxOffset),
        ),
        ChangeSource.local,
      );
    } finally {
      _applyingRemote = false;
    }
    _lastSavedTitle = note.title;
    _lastSavedContent = _serializedContent;
    _lastAppliedRemoteUpdate = note.updatedAt;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final asyncNotes = ref.watch(noteListProvider);

    return asyncNotes.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (notes) {
        final note = _findNote(notes);
        if (note == null) return const Center(child: Text('Note not found'));

        _applyRemoteNoteIfClean(note);
        _requestTitleFocus();

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
              child: TextField(
                controller: _titleController,
                focusNode: _titleFocusNode,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                decoration: InputDecoration(
                  hintText: 'Title',
                  hintStyle: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface.withValues(alpha: 0.3),
                  ),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => _focusEditorFromTitle(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: NoteTagBar(
                  tags: note.tags,
                  suggestions: allTags(notes.map((n) => n.tags)),
                  onChanged: (tags) => ref
                      .read(noteListProvider.notifier)
                      .setTags(note.id, tags),
                ),
              ),
            ),
            Expanded(
              // flutter_quill's keyboard actions are Action.overridable and
              // look up the tree for same-typed intents, so this hands every
              // delete path (Shortcuts and macOS performSelector) to
              // SelectionSafeDeleteAction.
              child: Actions(
                actions: _deleteOverrides,
                child: QuillPointerFocus(
                  controller: _quill,
                  focusNode: _editorFocusNode,
                  child: QuillEditor(
                    controller: _quill,
                    focusNode: _editorFocusNode,
                    scrollController: _scrollController,
                    config: QuillEditorConfig(
                      placeholder: 'Start writing…',
                      onLaunchUrl: launchEditorLink,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      expands: true,
                      scrollable: true,
                      autoFocus: false,
                      // flutter_quill exposes this as its desktop hardware-key
                      // interception point, but still marks the API experimental.
                      // ignore: experimental_member_use
                      onKeyPressed: (event, _) =>
                          handleSelectionSafeDeleteKey(_quill, event),
                      customStyles: DefaultStyles(
                        paragraph: DefaultTextBlockStyle(
                          (theme.textTheme.bodyLarge ??
                                  const TextStyle(fontSize: 16))
                              .copyWith(height: 1.25),
                          const HorizontalSpacing(0, 0),
                          const VerticalSpacing(0, 0),
                          const VerticalSpacing(0, 0),
                          null,
                        ),
                        h2: DefaultTextBlockStyle(
                          (theme.textTheme.bodyLarge ??
                                  const TextStyle(fontSize: 16))
                              .copyWith(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                height: 1.25,
                              ),
                          const HorizontalSpacing(0, 0),
                          const VerticalSpacing(6, 0),
                          const VerticalSpacing(0, 0),
                          null,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            RichTextFormatToolbar(
              controller: _quill,
              editorFocusNode: _editorFocusNode,
            ),
            _NoteSyncFooter(
              note: note,
              hasUnsavedEditorChanges: _hasUnsavedEditorChanges,
            ),
          ],
        );
      },
    );
  }
}

// ── Sync footer ──────────────────────────────────────────────────────────────

class _NoteSyncFooter extends ConsumerWidget {
  const _NoteSyncFooter({
    required this.note,
    required this.hasUnsavedEditorChanges,
  });

  final Note note;
  final bool hasUnsavedEditorChanges;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    final timeStyle = ref.watch(timeFormatNotifierProvider);
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurface.withValues(alpha: 0.5);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            _syncText(dateStyle, timeStyle),
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ),
    );
  }

  String _syncText(DateFormatStyle dateStyle, TimeFormatStyle timeStyle) {
    if (hasUnsavedEditorChanges) return 'Editing...';
    if (note.syncStatus == 'pending') return 'Pending sync';
    final lastSyncedAt = note.lastSyncedAt;
    if (lastSyncedAt == null) return 'Not synced yet';
    final local = lastSyncedAt.toLocal();
    return 'Synced ${formatShortDateAs(local, dateStyle)} '
        '${formatTimeAs(TimeOfDay.fromDateTime(local), timeStyle)}';
  }
}
