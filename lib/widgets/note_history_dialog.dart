import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/note_format.dart';
import '../models/note_version.dart';
import '../providers/note_history_providers.dart';
import '../providers/settings_providers.dart';
import '../utils/date_utils.dart';
import 'rich_text_editor.dart';

/// Opens the note history browser. Resolves to the version the user chose to
/// restore (after the current text has been saved as a version), or null.
Future<NoteVersion?> showNoteHistoryDialog(
  BuildContext context, {
  required String noteId,
  required String currentTitle,
  required String currentContent,
  NoteFormat currentFormat = NoteFormat.rich,
}) {
  return showDialog<NoteVersion>(
    context: context,
    builder: (_) => NoteHistoryDialog(
      noteId: noteId,
      currentTitle: currentTitle,
      currentContent: currentContent,
      currentFormat: currentFormat,
    ),
  );
}

/// Slider across a note's saved versions (oldest on the left, the current
/// text on the right) with a read-only preview and a Restore button.
class NoteHistoryDialog extends ConsumerStatefulWidget {
  const NoteHistoryDialog({
    super.key,
    required this.noteId,
    required this.currentTitle,
    required this.currentContent,
    this.currentFormat = NoteFormat.rich,
  });

  final String noteId;
  final String currentTitle;
  final String currentContent;
  final NoteFormat currentFormat;

  @override
  ConsumerState<NoteHistoryDialog> createState() => _NoteHistoryDialogState();
}

class _NoteHistoryDialogState extends ConsumerState<NoteHistoryDialog> {
  QuillController? _preview;
  final _previewFocus = FocusNode();
  final _previewScroll = ScrollController();
  final _markdownScroll = ScrollController();

  /// Index into versions + [current]; null until versions load.
  int? _selected;
  String? _previewContent;
  bool _restoring = false;
  String? _restoreError;

  @override
  void dispose() {
    _preview?.dispose();
    _previewFocus.dispose();
    _previewScroll.dispose();
    _markdownScroll.dispose();
    super.dispose();
  }

  /// A read-only controller for [content]. Built fresh per version rather
  /// than swapping the document, which would notify listeners mid-build.
  QuillController _previewFor(String content) {
    final existing = _preview;
    if (existing != null && _previewContent == content) return existing;
    final next = QuillController(
      document: documentFromStoredContent(content),
      selection: const TextSelection.collapsed(offset: 0),
      readOnly: true,
    );
    _preview = next;
    _previewContent = content;
    if (existing != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => existing.dispose());
    }
    return next;
  }

  Future<void> _restore(List<NoteVersion> versions, NoteVersion version) async {
    setState(() {
      _restoring = true;
      _restoreError = null;
    });
    try {
      // Keep the current text as a version first, so restoring never loses
      // work — unless it is already the newest saved version.
      final latest = versions.isEmpty ? null : versions.last;
      final currentAlreadySaved =
          latest != null &&
          latest.title == widget.currentTitle &&
          latest.content == widget.currentContent &&
          latest.format == widget.currentFormat;
      if (!currentAlreadySaved) {
        await ref
            .read(noteHistoryRepositoryProvider)
            .saveSnapshot(
              noteId: widget.noteId,
              title: widget.currentTitle,
              content: widget.currentContent,
              format: widget.currentFormat,
            );
      }
      if (mounted) Navigator.of(context).pop(version);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _restoring = false;
        _restoreError =
            "Couldn't save the current text first, so nothing was restored. "
            'Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final asyncVersions = ref.watch(noteVersionsProvider(widget.noteId));

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 680,
          maxHeight: size.height * 0.85,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: asyncVersions.when(
            loading: () => const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (_, _) => _Message(
              icon: Icons.cloud_off_outlined,
              text: 'Note history needs an internet connection.',
              action: TextButton(
                onPressed: () =>
                    ref.invalidate(noteVersionsProvider(widget.noteId)),
                child: const Text('Try again'),
              ),
            ),
            data: (versions) => versions.isEmpty
                ? const _Message(
                    icon: Icons.history,
                    text:
                        'No earlier versions yet. A version is saved as you '
                        'edit, at most every 10 minutes.',
                  )
                : _buildBrowser(theme, versions),
          ),
        ),
      ),
    );
  }

  Widget _buildBrowser(ThemeData theme, List<NoteVersion> versions) {
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    final timeStyle = ref.watch(timeFormatNotifierProvider);
    final currentIndex = versions.length;
    final selected = (_selected ?? versions.length - 1).clamp(0, currentIndex);
    final version = selected == currentIndex ? null : versions[selected];
    final title = version?.title ?? widget.currentTitle;
    final content = version?.content ?? widget.currentContent;
    final format = version?.format ?? widget.currentFormat;
    final isMarkdown = format == NoteFormat.markdown;
    final preview = isMarkdown ? null : _previewFor(content);

    String label() {
      final formatLabel = isMarkdown ? ' · Markdown' : '';
      if (version == null) return 'Current version$formatLabel';
      final at = version.editedAt.toLocal();
      final before = version.kind == 'conversion'
          ? ' (before converting to '
                '${isMarkdown ? 'rich text' : 'Markdown'})'
          : '';
      return 'Version: ${formatDateAs(at, dateStyle)} at '
          '${formatTimeAs(TimeOfDay.fromDateTime(at), timeStyle)}'
          '$before$formatLabel';
    }

    void select(int i) => setState(() => _selected = i.clamp(0, currentIndex));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.history, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Text('Note history', style: theme.textTheme.titleMedium),
            const Spacer(),
            Text(
              '${selected + 1} of ${currentIndex + 1}',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          label(),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleSmall,
        ),
        Row(
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: 'Older',
              onPressed: selected > 0 ? () => select(selected - 1) : null,
            ),
            Expanded(
              child: Slider(
                value: selected.toDouble(),
                max: currentIndex.toDouble(),
                divisions: currentIndex,
                onChanged: _restoring ? null : (v) => select(v.round()),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: 'Newer',
              onPressed: selected < currentIndex
                  ? () => select(selected + 1)
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Flexible(
          child: Container(
            constraints: const BoxConstraints(minHeight: 160, maxHeight: 420),
            decoration: BoxDecoration(
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    title.isEmpty ? 'Untitled' : title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Flexible(
                  child: preview == null
                      ? Markdown(
                          key: ValueKey(content),
                          data: content,
                          shrinkWrap: true,
                          controller: _markdownScroll,
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                          styleSheet: MarkdownStyleSheet.fromTheme(theme),
                          onTapLink: (_, href, _) {
                            if (href != null) launchEditorLink(href);
                          },
                        )
                      : QuillPointerFocus(
                          controller: preview,
                          focusNode: _previewFocus,
                          child: QuillEditor(
                            key: ObjectKey(preview),
                            controller: preview,
                            focusNode: _previewFocus,
                            scrollController: _previewScroll,
                            config: QuillEditorConfig(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                              scrollable: true,
                              showCursor: false,
                              onLaunchUrl: launchEditorLink,
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
        if (_restoreError != null) ...[
          const SizedBox(height: 8),
          Text(
            _restoreError!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                'Older versions are thinned to one per day, week, then month.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ),
            TextButton(
              onPressed: _restoring ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: version == null || _restoring
                  ? null
                  : () => _restore(versions, version),
              child: _restoring
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Restore'),
            ),
          ],
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 12),
        Icon(icon, size: 32, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(height: 12),
        Text(text, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            ?action,
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      ],
    );
  }
}
