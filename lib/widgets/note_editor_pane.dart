import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/note.dart';
import '../models/note_format.dart';
import '../providers/note_history_providers.dart';
import '../providers/note_providers.dart';
import '../providers/settings_providers.dart';
import '../providers/supabase_provider.dart';
import '../repositories/note_repository.dart';
import '../repositories/note_view_state_repository.dart';
import '../utils/date_utils.dart';
import '../utils/markdown_conversion.dart';
import '../utils/note_tags.dart';
import 'note_history_dialog.dart';
import 'note_tag_bar.dart';
import 'rich_text_editor.dart';

/// Plain-text preview for a note body. Supports both the new Quill Delta JSON
/// format and legacy plain-text content (older notes from before the editor
/// rewrite — those render as-is). Markdown notes show their text without the
/// Markdown syntax.
String noteBodyPreview(String content, {NoteFormat format = NoteFormat.rich}) {
  if (content.isEmpty) return '';
  if (format == NoteFormat.markdown) return markdownToPlainText(content);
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
  final bodyLines = noteBodyPreview(note.content, format: note.format)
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
  Future<void> Function(BuildContext)? _convertFn;
  NoteFormat? Function()? _formatFn;

  int _register({
    required VoidCallback focusTitle,
    required Future<void> Function(BuildContext) delete,
    required Future<void> Function(BuildContext) history,
    required Future<void> Function(BuildContext) convert,
    required NoteFormat? Function() format,
  }) {
    _focusTitleFn = focusTitle;
    _deleteFn = delete;
    _historyFn = history;
    _convertFn = convert;
    _formatFn = format;
    return ++_generation;
  }

  void _unregister(int gen) {
    if (_generation == gen) {
      _focusTitleFn = null;
      _deleteFn = null;
      _historyFn = null;
      _convertFn = null;
      _formatFn = null;
    }
  }

  /// The format of the note in the registered pane, or null before it loads.
  NoteFormat? get format => _formatFn?.call();

  /// Converts the note in the registered pane to the other format (after a
  /// confirmation when it has content).
  Future<void> convertFormat(BuildContext context) =>
      _convertFn?.call(context) ?? Future.value();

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
  final _markdownController = TextEditingController();
  final _editorFocusNode = FocusNode();
  final _markdownFocusNode = FocusNode();
  final _titleFocusNode = FocusNode();
  final _scrollController = ScrollController();
  final _previewScrollController = ScrollController();
  final _viewState = NoteViewStateRepository();
  Timer? _debounce;

  /// The format the editor has the note open in; every save carries it.
  NoteFormat _format = NoteFormat.rich;
  NoteView _view = NoteView.write;
  bool _converting = false;

  /// Reseed from the stored note at the next build even while focused (after
  /// a conversion, a restore, or a save that turned into a conflicted copy).
  bool _forceReseed = false;

  late final Map<Type, Action<Intent>> _deleteOverrides;

  String _lastSavedTitle = '';
  String _lastSavedContent = '';
  bool _initialized = false;
  bool _applyingRemote = false;
  bool _autoFocusRequested = false;
  bool _hasUnsavedEditorChanges = false;
  int _controllerGeneration = 0;
  DateTime? _lastAppliedRemoteUpdate;
  Future<bool> Function(
    String, {
    String? title,
    String? content,
    required NoteFormat editedAs,
  })?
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
    _markdownController.addListener(_onMarkdownChanged);
    _editorFocusNode.addListener(_handleFocusChanged);
    _markdownFocusNode.addListener(_handleFocusChanged);
    _titleFocusNode.addListener(_handleFocusChanged);
    // Capture a repository-backed save closure once, up front, so the dispose
    // flush can always persist the final edit even when the widget tree (and
    // its providers) are being torn down.
    final client = ref.read(supabaseClientProvider);
    _saveWithoutProviderRefresh =
        (id, {String? title, String? content, required NoteFormat editedAs}) =>
            NoteRepository(client)
                .update(id, title: title, content: content, editedAs: editedAs);
    if (widget.controller != null) {
      _controllerGeneration = widget.controller!._register(
        focusTitle: _focusTitle,
        delete: _confirmDelete,
        history: _showHistory,
        convert: _convertFormat,
        format: () => _initialized ? _format : null,
      );
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _flushIfDirty(updateUi: false, refreshProvider: false);
    _titleController.removeListener(_onTitleChanged);
    _quill.removeListener(_onQuillChanged);
    _markdownController.removeListener(_onMarkdownChanged);
    _editorFocusNode.removeListener(_handleFocusChanged);
    _markdownFocusNode.removeListener(_handleFocusChanged);
    _titleFocusNode.removeListener(_handleFocusChanged);
    widget.controller?._unregister(_controllerGeneration);
    _quill.dispose();
    _titleController.dispose();
    _markdownController.dispose();
    _editorFocusNode.dispose();
    _markdownFocusNode.dispose();
    _titleFocusNode.dispose();
    _scrollController.dispose();
    _previewScrollController.dispose();
    super.dispose();
  }

  String get _serializedContent => _format == NoteFormat.markdown
      ? _markdownController.text
      : serializeDocument(_quill);

  bool get _isDirty =>
      _initialized &&
      (_titleController.text != _lastSavedTitle ||
          _serializedContent != _lastSavedContent);

  bool get _hasFocus =>
      _editorFocusNode.hasFocus ||
      _markdownFocusNode.hasFocus ||
      _titleFocusNode.hasFocus;

  void _onTitleChanged() {
    if (_applyingRemote) return;
    _scheduleSave();
  }

  void _onQuillChanged() {
    if (!_initialized || _applyingRemote || _format != NoteFormat.rich) return;
    // QuillController fires on selection changes too; gate on dirty.
    if (_isDirty) _scheduleSave();
  }

  void _onMarkdownChanged() {
    if (!_initialized || _applyingRemote || _format != NoteFormat.markdown) {
      return;
    }
    // Fires on selection changes too; gate on dirty.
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
          .edit(
            widget.noteId,
            title: title,
            content: content,
            editedAs: _format,
          )
          .then(_handleSaveResult);
    } else {
      _saveWithoutProviderRefresh?.call(
        widget.noteId,
        title: title,
        content: content,
        editedAs: _format,
      );
    }
  }

  /// A save that couldn't go into the note (its format changed underneath
  /// the editor) was kept as a conflicted copy: show the note as it is now.
  void _handleSaveResult(bool saved) {
    if (saved || !mounted) return;
    setState(() => _forceReseed = true);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text(
          'This note changed format on another device. Your edit was '
          'saved as a conflicted copy.',
        ),
      ),
    );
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
      currentFormat: _format,
    );
    ref.invalidate(noteVersionsProvider(widget.noteId));
    if (restored == null || !mounted) return;

    // Apply as a local edit of title, content and format together: it syncs
    // like typing would, and the text it replaces is already kept as a
    // version (see the dialog).
    _debounce?.cancel();
    _forceReseed = true;
    if (restored.format == NoteFormat.markdown && restored.format != _format) {
      _view = NoteView.write;
    }
    await ref
        .read(noteListProvider.notifier)
        .restoreVersion(
          widget.noteId,
          title: restored.title,
          content: restored.content,
          format: restored.format,
        );
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Version restored. The replaced text is in history.'),
        ),
      );
    }
  }

  Future<void> _convertFormat(BuildContext context) async {
    if (!_initialized || _converting) return;
    // Persist any pending edit first, so the conversion (and the history
    // version saved before it) sees what's on screen, and no stale autosave
    // can land on the converted note afterwards.
    _debounce?.cancel();
    _flushIfDirty();
    final to = _format.other;
    final content = _serializedContent;
    if (!isBlankNoteContent(content) || _titleController.text.isNotEmpty) {
      final confirmed = await _confirmConversion(context, content, to);
      if (confirmed != true || !mounted) return;
      // Anything typed while the dialog was open.
      _debounce?.cancel();
      _flushIfDirty();
    }

    setState(() => _converting = true);
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      final converted = await ref
          .read(noteListProvider.notifier)
          .convert(widget.noteId, to, (c) => convertNoteContent(c, to));
      if (!mounted) return;
      if (to == NoteFormat.markdown) {
        _view = NoteView.write;
        _viewState.setView(widget.noteId, NoteView.write);
      }
      setState(() => _forceReseed = true);
      if (converted && context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              to == NoteFormat.markdown
                  ? 'Converted to Markdown. The previous version is in history.'
                  : 'Converted to rich text. The previous version is in '
                        'history.',
            ),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text("Couldn't convert the note. Nothing was changed."),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _converting = false);
    }
  }

  Future<bool?> _confirmConversion(
    BuildContext context,
    String content,
    NoteFormat to,
  ) {
    final losses = conversionLosses(content, to);
    final target = to == NoteFormat.markdown ? 'Markdown' : 'rich text';
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Convert to $target?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              to == NoteFormat.markdown
                  ? 'The note becomes Markdown text. Formatting is written as '
                        'Markdown syntax.'
                  : 'The Markdown is turned into formatted text.',
            ),
            for (final loss in losses) ...[
              const SizedBox(height: 8),
              Text('• $loss'),
            ],
            const SizedBox(height: 12),
            const Text(
              'The current version is saved in note history first, so you '
              'can restore it.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Convert'),
          ),
        ],
      ),
    );
  }

  void _setView(NoteView view) {
    if (view == _view) return;
    if (view == NoteView.preview) {
      _markdownFocusNode.unfocus();
    }
    setState(() => _view = view);
    _viewState.setView(widget.noteId, view);
    if (view == NoteView.write) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _markdownFocusNode.requestFocus();
      });
    }
  }

  /// Loads [note] into the editor: title, format and content.
  void _seed(Note note) {
    final previousOffset = _format == NoteFormat.markdown
        ? _markdownController.selection.baseOffset
        : _quill.selection.baseOffset;
    final formatChanged = _format != note.format;
    _format = note.format;
    _titleController.text = note.title;
    if (note.format == NoteFormat.markdown) {
      _markdownController.text = note.content;
      final max = _markdownController.text.length;
      _markdownController.selection = TextSelection.collapsed(
        offset: formatChanged ? 0 : previousOffset.clamp(0, max),
      );
      if (_quill.document.length > 1) _quill.document = Document();
    } else {
      _markdownController.clear();
      _quill.document = documentFromStoredContent(note.content);
      final maxOffset = _quill.document.length - 1;
      _quill.updateSelection(
        TextSelection.collapsed(
          offset: formatChanged
              ? 0
              : previousOffset.clamp(0, maxOffset < 0 ? 0 : maxOffset),
        ),
        ChangeSource.local,
      );
    }
    _lastSavedTitle = note.title;
    _lastSavedContent = _serializedContent;
    _lastAppliedRemoteUpdate = note.updatedAt;
  }

  Note? _findNote(List<Note> notes) {
    for (final n in notes) {
      if (n.id == widget.noteId) return n;
    }
    return null;
  }

  void _applyRemoteNoteIfClean(Note note) {
    if (!_initialized) {
      _applyingRemote = true;
      try {
        _seed(note);
      } finally {
        _applyingRemote = false;
      }
      if (note.format == NoteFormat.markdown) {
        _view = _viewState.viewFor(note.id) ?? NoteView.write;
      }
      _initialized = true;
      return;
    }

    if (_forceReseed) {
      _forceReseed = false;
      _applyingRemote = true;
      try {
        _seed(note);
      } finally {
        _applyingRemote = false;
      }
      return;
    }

    // While the user is editing (focused) or has unsaved edits, never touch the
    // saved baseline or the document. Doing so on a rebuild that fires mid-edit
    // (e.g. after a single delete/paste) wrongly marks the live content as saved,
    // and the pending debounce then skips persisting it. The one exception is a
    // format change with nothing unsaved: the editor can't keep showing the
    // old format, and the next keystroke would be saved into the wrong one.
    if (_isDirty) return;
    if (_hasFocus && note.format == _format) return;

    // Editor is clean: the persisted note is the source of truth.
    if (note.title == _lastSavedTitle &&
        note.content == _lastSavedContent &&
        note.format == _format) {
      _lastAppliedRemoteUpdate = note.updatedAt;
      return;
    }
    if (note.format == _format &&
        _lastAppliedRemoteUpdate != null &&
        !note.updatedAt.isAfter(_lastAppliedRemoteUpdate!)) {
      return;
    }

    // Reseeding replaces the document. _seed preserves the caret (clamped to
    // the new length) so a remote refresh doesn't yank the cursor away, and
    // the change listeners are suppressed so applying remote content is
    // never mistaken for a local edit.
    if (note.format != _format && note.format == NoteFormat.markdown) {
      _view = _viewState.viewFor(note.id) ?? NoteView.write;
    }
    _applyingRemote = true;
    try {
      _seed(note);
    } finally {
      _applyingRemote = false;
    }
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
            if (_format == NoteFormat.markdown)
              Expanded(
                child: _view == NoteView.preview
                    ? _buildMarkdownPreview(theme)
                    : _buildMarkdownWriter(theme),
              )
            else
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
            if (_format == NoteFormat.markdown)
              _MarkdownViewBar(view: _view, onChanged: _setView)
            else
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

/// The note editor's "Convert to Markdown / rich text" action, in an overflow
/// menu so a lossy conversion is never one stray tap away.
class NoteFormatMenuButton extends StatelessWidget {
  const NoteFormatMenuButton({super.key, required this.controller});

  final NoteEditorController controller;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'More',
      iconSize: 20,
      onSelected: (_) => controller.convertFormat(context),
      itemBuilder: (_) {
        final format = controller.format;
        if (format == null) return const [];
        return [
          PopupMenuItem(
            value: 'convert',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                format == NoteFormat.markdown ? Icons.text_fields : Icons.code,
              ),
              title: Text(
                format == NoteFormat.markdown
                    ? 'Convert to rich text…'
                    : 'Convert to Markdown…',
              ),
            ),
          ),
        ];
      },
    );
  }
}

// ── Markdown ─────────────────────────────────────────────────────────────────

extension on _NoteEditorPaneState {
  Widget _buildMarkdownWriter(ThemeData theme) {
    final base = theme.textTheme.bodyLarge ?? const TextStyle(fontSize: 16);
    return TextField(
      key: const ValueKey('markdown_writer'),
      controller: _markdownController,
      focusNode: _markdownFocusNode,
      expands: true,
      maxLines: null,
      minLines: null,
      keyboardType: TextInputType.multiline,
      textAlignVertical: TextAlignVertical.top,
      style: base.copyWith(
        fontSize: (base.fontSize ?? 16) - 1,
        height: 1.35,
        fontFamily: 'Menlo',
        fontFamilyFallback: const ['monospace', 'Roboto Mono', 'Courier New'],
      ),
      decoration: InputDecoration(
        hintText: 'Write Markdown…',
        hintStyle: TextStyle(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.3),
        ),
        border: InputBorder.none,
        contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      ),
    );
  }

  Widget _buildMarkdownPreview(ThemeData theme) {
    final text = _markdownController.text;
    if (text.trim().isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Align(
          alignment: Alignment.topLeft,
          child: Text(
            'Nothing to preview yet.',
            style: theme.textTheme.bodyLarge?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ),
      );
    }
    final base = theme.textTheme.bodyLarge ?? const TextStyle(fontSize: 16);
    final codeStyle = base.copyWith(
      fontSize: (base.fontSize ?? 16) - 2,
      fontFamily: 'Menlo',
      fontFamilyFallback: const ['monospace', 'Roboto Mono', 'Courier New'],
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
    );
    return Markdown(
      key: const ValueKey('markdown_preview'),
      data: text,
      selectable: true,
      controller: _previewScrollController,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      onTapLink: (_, href, _) {
        if (href != null && href.isNotEmpty) launchEditorLink(href);
      },
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: base.copyWith(height: 1.35),
        code: codeStyle,
        codeblockDecoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        blockquoteDecoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: theme.colorScheme.outlineVariant, width: 3),
          ),
        ),
      ),
    );
  }
}

/// The in-body Write / Preview switch that replaces the formatting toolbar
/// for Markdown notes.
class _MarkdownViewBar extends StatelessWidget {
  const _MarkdownViewBar({required this.view, required this.onChanged});

  final NoteView view;
  final ValueChanged<NoteView> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<NoteView>(
          segments: const [
            ButtonSegment(
              value: NoteView.write,
              icon: Icon(Icons.edit_outlined, size: 18),
              label: Text('Write'),
            ),
            ButtonSegment(
              value: NoteView.preview,
              icon: Icon(Icons.visibility_outlined, size: 18),
              label: Text('Preview'),
            ),
          ],
          selected: {view},
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          onSelectionChanged: (selection) => onChanged(selection.first),
        ),
      ),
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
