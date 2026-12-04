import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/note_tags.dart';

/// A small coloured tag label. Tapping it calls [onTap]; with [onDeleted] it
/// shows a remove "x".
class TagChip extends StatelessWidget {
  const TagChip({
    super.key,
    required this.tag,
    this.selected = false,
    this.onTap,
    this.onDeleted,
  });

  final String tag;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = tagColors(tag, theme.brightness);
    final textStyle = theme.textTheme.labelMedium?.copyWith(
      color: colors.foreground,
      fontWeight: FontWeight.w600,
    );
    return Material(
      color: colors.background,
      shape: StadiumBorder(
        side: selected
            ? BorderSide(color: colors.foreground, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(10, 3, onDeleted == null ? 10 : 4, 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tag, style: textStyle),
              if (onDeleted != null) ...[
                const SizedBox(width: 2),
                InkResponse(
                  radius: 12,
                  onTap: onDeleted,
                  child: Tooltip(
                    message: 'Remove tag',
                    child: Icon(
                      Icons.close,
                      size: 14,
                      color: colors.foreground,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The tags row under a note's title: the note's tags as removable chips,
/// plus an "Add tag" control that suggests tags used on other notes.
class NoteTagBar extends StatefulWidget {
  const NoteTagBar({
    super.key,
    required this.tags,
    required this.suggestions,
    required this.onChanged,
  });

  final List<String> tags;

  /// Every tag in use, offered while typing.
  final List<String> suggestions;
  final ValueChanged<List<String>> onChanged;

  @override
  State<NoteTagBar> createState() => _NoteTagBarState();
}

class _NoteTagBarState extends State<NoteTagBar> {
  bool _adding = false;
  final _focusNode = FocusNode();
  TextEditingController? _fieldController;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(() {
      // Clicking away commits whatever was typed, then closes the field.
      if (!_focusNode.hasFocus && _adding) _commit(close: true);
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _startAdding() {
    setState(() => _adding = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _commit({bool close = false, String? value}) {
    final text = (value ?? _fieldController?.text ?? '').trim();
    _fieldController?.clear();
    if (text.isNotEmpty) {
      // Reuse an existing tag's spelling ("Work", not a new "work").
      final typed = text.split(',').map((t) {
        final key = t.trim().toLowerCase();
        return widget.suggestions.firstWhere(
          (s) => s.toLowerCase() == key,
          orElse: () => t,
        );
      });
      final next = normalizeTags([...widget.tags, ...typed]);
      if (next.length != widget.tags.length) widget.onChanged(next);
    }
    if (close && mounted) setState(() => _adding = false);
  }

  void _cancel() {
    _fieldController?.clear();
    setState(() => _adding = false);
  }

  void _remove(String tag) {
    widget.onChanged(widget.tags.where((t) => t != tag).toList());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final tag in widget.tags)
          TagChip(tag: tag, onDeleted: () => _remove(tag)),
        if (_adding)
          SizedBox(width: 180, child: _buildField(theme))
        else
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _startAdding,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.sell_outlined,
                    size: 14,
                    color: cs.onSurface.withValues(alpha: 0.45),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    widget.tags.isEmpty ? 'Add tag' : 'Tag',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: cs.onSurface.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildField(ThemeData theme) {
    return RawAutocomplete<String>(
      focusNode: _focusNode,
      textEditingController: _fieldController ??= TextEditingController(),
      optionsBuilder: (value) {
        final q = value.text.trim().toLowerCase();
        return widget.suggestions
            .where((s) => !hasTag(widget.tags, s))
            .where((s) => q.isEmpty || s.toLowerCase().contains(q))
            .take(8);
      },
      onSelected: (tag) => _commit(value: tag),
      fieldViewBuilder: (context, controller, focusNode, onSubmitted) {
        return CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            style: theme.textTheme.labelLarge,
            textCapitalization: TextCapitalization.none,
            inputFormatters: [LengthLimitingTextInputFormatter(maxTagLength)],
            decoration: const InputDecoration(
              hintText: 'Tag name',
              isDense: true,
              border: InputBorder.none,
              prefixIcon: Icon(Icons.sell_outlined, size: 14),
              prefixIconConstraints: BoxConstraints(minWidth: 24),
              contentPadding: EdgeInsets.symmetric(vertical: 4),
            ),
            onChanged: (v) {
              // A comma finishes a tag, so several can be typed in a row.
              if (v.endsWith(',')) _commit();
            },
            onSubmitted: (_) {
              // Enter adds what was typed. With nothing typed it picks the
              // suggestion highlighted with the arrow keys. Keep the field
              // open for the next tag either way.
              if (controller.text.trim().isEmpty) {
                onSubmitted();
              } else {
                _commit();
              }
              focusNode.requestFocus();
            },
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final list = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220, maxHeight: 240),
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 4),
                shrinkWrap: true,
                itemCount: list.length,
                itemBuilder: (context, i) {
                  final highlighted =
                      AutocompleteHighlightedOption.of(context) == i;
                  final tag = list[i];
                  return InkWell(
                    onTap: () => onSelected(tag),
                    child: Container(
                      color: highlighted
                          ? theme.colorScheme.secondaryContainer
                          : null,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: TagChip(tag: tag),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
