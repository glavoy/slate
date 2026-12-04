import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:url_launcher/url_launcher.dart';

/// Adds `https://` to a bare address like "example.com", so links typed or
/// pasted without a scheme still open. Leaves mailto:, tel: etc. alone.
String normalizeLinkUrl(String raw) {
  final url = raw.trim();
  if (url.isEmpty) return url;
  if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(url)) return url;
  return 'https://$url';
}

/// Opens [url] in the system browser (or mail/phone app). Shared by every
/// QuillEditor's `onLaunchUrl`. On desktop flutter_quill launches links on
/// Cmd/Ctrl+click while editing; on mobile, long-press shows Open/Copy/Remove.
Future<void> launchEditorLink(String url) async {
  final uri = Uri.tryParse(normalizeLinkUrl(url));
  if (uri == null) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Creates a Quill document from the app's stored rich-text representation.
/// Non-Delta values are shown as ordinary text without any transformation.
Document documentFromStoredContent(String content) {
  if (content.trim().isEmpty) return Document();
  try {
    final decoded = jsonDecode(content);
    if (decoded is List) return Document.fromJson(decoded);
  } catch (_) {
    // The content is plain text, not a rich-text Delta.
  }
  return Document()..insert(0, content);
}

String serializeDocument(QuillController controller) =>
    jsonEncode(controller.document.toDelta().toJson());

void focusQuillEditor(QuillController controller, FocusNode editorFocusNode) {
  if (!editorFocusNode.canRequestFocus) return;

  final selection = controller.selection;
  final maxOffset = controller.document.length - 1;
  final safeMaxOffset = maxOffset < 0 ? 0 : maxOffset;
  final safeSelection = selection.isValid
      ? selection.copyWith(
          baseOffset: selection.baseOffset.clamp(0, safeMaxOffset),
          extentOffset: selection.extentOffset.clamp(0, safeMaxOffset),
        )
      : const TextSelection.collapsed(offset: 0);
  if (safeSelection != selection) {
    controller.updateSelection(safeSelection, ChangeSource.local);
  }
  editorFocusNode.requestFocus();
}

bool deleteExpandedQuillSelection(QuillController controller) {
  final selection = controller.selection;
  if (!selection.isValid || selection.isCollapsed) return false;

  controller.replaceText(
    selection.start,
    selection.end - selection.start,
    '',
    TextSelection.collapsed(offset: selection.start),
  );
  return true;
}

/// Markdown-style list shortcut: typing a space right after a lone "-" at
/// the start of a plain line turns the line into a bullet list item and
/// removes the "-". Returns the line's start offset when it converted it,
/// otherwise null.
///
/// Works from inside `onReplaceText`, so it covers physical keyboards and
/// mobile on-screen keyboards alike (flutter_quill's own space shortcuts only
/// see hardware key events).
int? applyBulletShortcut(
  QuillController controller,
  int index,
  int length,
  Object? replacement,
) {
  if (replacement != ' ' || length != 0 || index < 1) return null;
  final child = controller.document.queryChild(index);
  final line = child.node;
  if (line is! Line || child.offset != 1) return null;
  if (!line.toPlainText().startsWith('-')) return null;
  // Leave existing list items (and checkboxes) alone.
  if (line.style.attributes.containsKey(Attribute.list.key)) return null;

  final lineStart = index - 1;
  controller.replaceText(
    lineStart,
    1,
    '',
    TextSelection.collapsed(offset: lineStart),
  );
  controller.formatText(lineStart, 0, Attribute.ul);
  return lineStart;
}

/// Lets Backspace immediately after an auto-bullet undo it into a plain "- ".
///
/// Backspace on a fresh, empty bullet reaches the document in one of two
/// ways depending on the line: on the first line it just removes the list
/// style; on a later line it also deletes the line break before it, merging
/// into the previous line. Either way, if it is the very next document
/// change, the bullet line is rebuilt as literal "- " text (restoring the
/// previous line exactly), with the caret after the space. Any other edit
/// first makes it an ordinary bullet.
class _BulletShortcutUndo {
  _BulletShortcutUndo(this.controller) {
    controller.addListener(_onChanged);
  }

  final QuillController controller;
  Delta? _bullet;
  int _lineStart = 0;

  void armed(int lineStart) {
    _lineStart = lineStart;
    _bullet = controller.document.toDelta();
  }

  void _onChanged() {
    final bullet = _bullet;
    if (bullet == null) return;
    final now = controller.document.toDelta();
    if (now == bullet) return; // A selection change; keep waiting.
    _bullet = null;

    final lineStart = _lineStart;
    final removedStyle = Delta()
      ..retain(lineStart)
      ..retain(1, {Attribute.list.key: null});
    final mergedUp = lineStart == 0
        ? null
        : (Delta()
            ..retain(lineStart - 1)
            ..delete(1)
            ..retain(1, {Attribute.list.key: null}));
    final Delta backspace;
    if (now == bullet.compose(removedStyle)) {
      backspace = removedStyle;
    } else if (mergedUp != null && now == bullet.compose(mergedUp)) {
      backspace = mergedUp;
    } else {
      return; // Some other edit: it stays an ordinary bullet.
    }

    // Undo the Backspace exactly (restoring the previous line, styles and
    // all), then make the line plain text starting with "- ".
    final change = backspace
        .invert(bullet)
        .compose(
          Delta()
            ..retain(lineStart)
            ..insert('- ')
            ..retain(1, {Attribute.list.key: null}),
        );
    // Apply after the editor finishes handling the key press.
    scheduleMicrotask(() {
      if (controller.document.toDelta() != now) return;
      controller.compose(
        change,
        TextSelection.collapsed(offset: lineStart + 2),
        ChangeSource.local,
      );
      // compose() only shifts the existing caret; put it after the "- ".
      controller.updateSelection(
        TextSelection.collapsed(offset: lineStart + 2),
        ChangeSource.local,
      );
    });
  }
}

QuillController createSelectionSafeQuillController({
  Document? document,
  TextSelection selection = const TextSelection.collapsed(offset: 0),
  bool bulletShortcut = false,
}) {
  late final QuillController controller;
  late final _BulletShortcutUndo bulletUndo;
  controller = QuillController(
    document: document ?? Document(),
    selection: selection,
    onReplaceText: (index, length, replacement) {
      if (bulletShortcut) {
        final lineStart = applyBulletShortcut(
          controller,
          index,
          length,
          replacement,
        );
        if (lineStart != null) {
          bulletUndo.armed(lineStart);
          return false;
        }
      }
      final currentSelection = controller.selection;
      final isSelectionDelete =
          replacement is String &&
          replacement.isEmpty &&
          length > 0 &&
          currentSelection.isValid &&
          !currentSelection.isCollapsed &&
          index == currentSelection.start &&
          length == currentSelection.end - currentSelection.start;
      if (!isSelectionDelete) return true;

      controller.document.delete(index, length);
      controller.updateSelection(
        TextSelection.collapsed(offset: index),
        ChangeSource.local,
      );
      return false;
    },
  );
  if (bulletShortcut) bulletUndo = _BulletShortcutUndo(controller);
  return controller;
}

KeyEventResult? handleSelectionSafeDeleteKey(
  QuillController controller,
  KeyEvent event,
) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) return null;
  if (event.logicalKey != LogicalKeyboardKey.backspace &&
      event.logicalKey != LogicalKeyboardKey.delete) {
    return null;
  }
  return deleteExpandedQuillSelection(controller)
      ? KeyEventResult.handled
      : null;
}

class SelectionSafeDeleteAction<T extends DirectionalTextEditingIntent>
    extends Action<T> {
  SelectionSafeDeleteAction(this.controller);

  final QuillController controller;

  @override
  Object? invoke(T intent) {
    if (deleteExpandedQuillSelection(controller)) return null;
    return callingAction?.invoke(intent);
  }

  @override
  bool get isActionEnabled => true;
}

/// flutter_quill only focuses the editor on tap; on desktop a mouse drag
/// selection never requests focus, so keys pressed after drag-highlighting go
/// to whatever was focused before (e.g. the note title). Focus the editor when
/// a pointer interaction inside it ends. Pointer up rather than down so the
/// focus-gain scroll targets the end of the new selection, not the old caret.
class QuillPointerFocus extends StatelessWidget {
  const QuillPointerFocus({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.child,
  });

  final QuillController controller;
  final FocusNode focusNode;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerUp: (_) {
        if (!focusNode.hasFocus) focusQuillEditor(controller, focusNode);
      },
      child: child,
    );
  }
}

class RichTextFormatToolbar extends StatelessWidget {
  const RichTextFormatToolbar({
    super.key,
    required this.controller,
    required this.editorFocusNode,
  });

  final QuillController controller;
  final FocusNode editorFocusNode;

  void _withFocus(VoidCallback action) {
    action();
    editorFocusNode.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (editorFocusNode.canRequestFocus) editorFocusNode.requestFocus();
    });
  }

  void _toggleInline(Attribute attr) {
    final style = controller.getSelectionStyle();
    final isActive = style.attributes.containsKey(attr.key);
    controller.formatSelection(isActive ? Attribute.clone(attr, null) : attr);
  }

  void _toggleBlock(Attribute attr) {
    final current = controller.getSelectionStyle().attributes[attr.key];
    controller.formatSelection(
      current != null && current.value == attr.value
          ? Attribute.clone(attr, null)
          : attr,
    );
  }

  void _toggleCheckbox() {
    final current = controller
        .getSelectionStyle()
        .attributes[Attribute.list.key];
    final isCheckbox =
        current?.value == Attribute.unchecked.value ||
        current?.value == Attribute.checked.value;
    controller.formatSelection(
      isCheckbox
          ? Attribute.clone(Attribute.unchecked, null)
          : Attribute.unchecked,
    );
  }

  /// Range of the link under the caret/selection start, if any.
  TextRange? _linkRangeAtSelection() {
    final selection = controller.selection;
    for (final offset in {selection.start, selection.start - 1}) {
      if (offset < 0) continue;
      final leaf = controller.document.querySegmentLeafNode(offset).leaf;
      if (leaf != null &&
          leaf.style.attributes.containsKey(Attribute.link.key)) {
        return getLinkRange(leaf);
      }
    }
    return null;
  }

  Future<void> _editLink(BuildContext context) async {
    final selection = controller.selection;
    final existing =
        controller.getSelectionStyle().attributes[Attribute.link.key]?.value
            as String?;
    final linkRange = selection.isCollapsed ? _linkRangeAtSelection() : null;
    final start = linkRange?.start ?? selection.start;
    final length = linkRange != null
        ? linkRange.end - linkRange.start
        : selection.end - selection.start;
    final selectedText = length > 0
        ? controller.document.getPlainText(start, length)
        : '';

    final result = await showDialog<_LinkDialogResult>(
      context: context,
      builder: (_) => _LinkDialog(
        initialUrl: existing ?? '',
        initialText: selectedText,
        canRemove: existing != null,
        // Text can only be typed when there is nothing selected to link.
        showTextField: length == 0,
      ),
    );
    if (result == null) {
      editorFocusNode.requestFocus();
      return;
    }

    if (result.remove) {
      if (length > 0) {
        controller.formatText(
          start,
          length,
          Attribute.clone(Attribute.link, null),
        );
      }
    } else if (length > 0) {
      controller.formatText(start, length, LinkAttribute(result.url));
    } else {
      final text = result.text.isEmpty ? result.url : result.text;
      controller.replaceText(
        start,
        0,
        text,
        TextSelection.collapsed(offset: start + text.length),
      );
      controller.formatText(start, text.length, LinkAttribute(result.url));
      // No need to stop the link style continuing into what is typed next:
      // Quill's PreserveInlineStylesRule already keeps typing at a link's end
      // out of the link. Do NOT "clear" it with formatSelection(link: null)
      // here — with a collapsed caret, FormatLinkAtCaretPositionRule applies
      // that to the whole link run touching the caret, i.e. it unlinks the
      // text just inserted.
    }
    _withFocus(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final border = BorderSide(
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
    );
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          border: Border(top: border),
        ),
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final attrs = controller.getSelectionStyle().attributes;
            final isLarge =
                attrs[Attribute.header.key]?.value == 1 ||
                attrs[Attribute.header.key]?.value == 2;
            final listValue = attrs[Attribute.list.key]?.value;
            final isCheckbox =
                listValue == Attribute.unchecked.value ||
                listValue == Attribute.checked.value;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _ToggleTextButton(
                    label: 'B',
                    tooltip: 'Bold',
                    active: attrs.containsKey(Attribute.bold.key),
                    textStyle: const TextStyle(fontWeight: FontWeight.bold),
                    onPressed: () =>
                        _withFocus(() => _toggleInline(Attribute.bold)),
                  ),
                  _ToggleTextButton(
                    label: 'I',
                    tooltip: 'Italic',
                    active: attrs.containsKey(Attribute.italic.key),
                    textStyle: const TextStyle(fontStyle: FontStyle.italic),
                    onPressed: () =>
                        _withFocus(() => _toggleInline(Attribute.italic)),
                  ),
                  _ToggleTextButton(
                    label: 'U',
                    tooltip: 'Underline',
                    active: attrs.containsKey(Attribute.underline.key),
                    textStyle: const TextStyle(
                      decoration: TextDecoration.underline,
                    ),
                    onPressed: () =>
                        _withFocus(() => _toggleInline(Attribute.underline)),
                  ),
                  const SizedBox(width: 8),
                  _ToggleTextButton(
                    label: 'A−',
                    tooltip: 'Normal text',
                    active: !isLarge,
                    onPressed: () => _withFocus(
                      () => controller.formatSelection(Attribute.header),
                    ),
                  ),
                  _ToggleTextButton(
                    label: 'A+',
                    tooltip: 'Large text',
                    active: isLarge,
                    onPressed: () => _withFocus(
                      () => controller.formatSelection(Attribute.h2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _ToggleIconButton(
                    icon: Icons.format_list_bulleted,
                    tooltip: 'Bullet list',
                    active: listValue == Attribute.ul.value,
                    onPressed: () =>
                        _withFocus(() => _toggleBlock(Attribute.ul)),
                  ),
                  _ToggleIconButton(
                    icon: Icons.format_list_numbered,
                    tooltip: 'Numbered list',
                    active: listValue == Attribute.ol.value,
                    onPressed: () =>
                        _withFocus(() => _toggleBlock(Attribute.ol)),
                  ),
                  _ToggleIconButton(
                    icon: Icons.check_box_outlined,
                    tooltip: 'Checkbox',
                    active: isCheckbox,
                    onPressed: () => _withFocus(_toggleCheckbox),
                  ),
                  const SizedBox(width: 8),
                  _ToggleIconButton(
                    icon: Icons.link,
                    tooltip: _isDesktop(context)
                        ? 'Link (${_modifierName(context)}-click a link to open it)'
                        : 'Link (long-press a link to open it)',
                    active: attrs.containsKey(Attribute.link.key),
                    onPressed: () => _editLink(context),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ToggleTextButton extends StatelessWidget {
  const _ToggleTextButton({
    required this.label,
    required this.tooltip,
    required this.active,
    required this.onPressed,
    this.textStyle,
  });
  final String label;
  final String tooltip;
  final bool active;
  final VoidCallback onPressed;
  final TextStyle? textStyle;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(40, 36),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          backgroundColor: active ? cs.secondaryContainer : null,
          foregroundColor: active ? cs.onSecondaryContainer : cs.onSurface,
          visualDensity: VisualDensity.compact,
        ),
        onPressed: onPressed,
        child: Text(label, style: textStyle),
      ),
    );
  }
}

class _ToggleIconButton extends StatelessWidget {
  const _ToggleIconButton({
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onPressed,
  });
  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      icon: Icon(icon),
      iconSize: 20,
      tooltip: tooltip,
      style: IconButton.styleFrom(
        backgroundColor: active ? cs.secondaryContainer : null,
        foregroundColor: active ? cs.onSecondaryContainer : cs.onSurface,
      ),
      onPressed: onPressed,
    );
  }
}

bool _isDesktop(BuildContext context) {
  final p = Theme.of(context).platform;
  return p == TargetPlatform.macOS ||
      p == TargetPlatform.windows ||
      p == TargetPlatform.linux;
}

String _modifierName(BuildContext context) =>
    Theme.of(context).platform == TargetPlatform.macOS ? '⌘' : 'Ctrl';

class _LinkDialogResult {
  const _LinkDialogResult({required this.url, required this.text})
    : remove = false;
  const _LinkDialogResult.remove() : url = '', text = '', remove = true;

  final String url;
  final String text;
  final bool remove;
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({
    required this.initialUrl,
    required this.initialText,
    required this.canRemove,
    required this.showTextField,
  });

  final String initialUrl;
  final String initialText;
  final bool canRemove;
  final bool showTextField;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  late final _url = TextEditingController(
    text: widget.initialUrl.isNotEmpty
        ? widget.initialUrl
        // Selecting a URL and pressing Link should just link it.
        : (widget.initialText.contains('.') && !widget.initialText.contains(' ')
              ? widget.initialText
              : ''),
  );
  late final _text = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _url.dispose();
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final url = normalizeLinkUrl(_url.text);
    if (url.isEmpty) return;
    Navigator.of(context)
        .pop(_LinkDialogResult(url: url, text: _text.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.canRemove ? 'Edit link' : 'Add link'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _url,
              autofocus: true,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'URL',
                hintText: 'https://example.com',
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (widget.showTextField) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                decoration: const InputDecoration(
                  labelText: 'Text to show (optional)',
                ),
                onSubmitted: (_) => _submit(),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.canRemove)
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(const _LinkDialogResult.remove()),
            child: const Text('Remove link'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}
