import 'dart:convert';

import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:markdown/markdown.dart' as md;

import '../models/note_format.dart';
import '../widgets/rich_text_editor.dart';

/// Converts between the two note formats: Quill Delta (rich text) and raw
/// Markdown source. Pure functions, no Flutter UI, so they're unit-testable.
///
/// Markdown → rich text maps headings, emphasis, strikethrough, inline code,
/// links, nested bullet / numbered / task lists, quotes and fenced code onto
/// Quill attributes. What rich text can't show (tables, images, raw HTML)
/// is kept as literal Markdown text, and [documentToMarkdown] with
/// `forConversion: true` writes those lines back unescaped, so a table
/// survives a round trip.

// ---------------------------------------------------------------------------
// Quill Delta → Markdown

/// One line of a Quill document: its inline runs and its block attributes.
class DocumentLine {
  final List<({String text, Map<String, dynamic> attrs})> ops;
  final Map<String, dynamic> attributes;
  const DocumentLine(this.ops, this.attributes);
}

/// Splits a document's Delta into lines: the inline runs and the block
/// attributes carried by each line's trailing newline.
List<DocumentLine> documentLines(Document doc) {
  final lines = <DocumentLine>[];
  var current = <({String text, Map<String, dynamic> attrs})>[];
  for (final op in doc.toDelta().toList()) {
    if (!op.isInsert) continue;
    final data = op.data;
    final attrs = Map<String, dynamic>.from(op.attributes ?? const {});
    if (data is! String) continue; // embeds (images etc.) have no Markdown
    final parts = data.split('\n');
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].isNotEmpty) current.add((text: parts[i], attrs: attrs));
      if (i < parts.length - 1) {
        lines.add(DocumentLine(current, attrs));
        current = [];
      }
    }
  }
  if (current.isNotEmpty) lines.add(DocumentLine(current, const {}));
  return lines;
}

final _tableLine = RegExp(r'^\s*\|.*\|\s*$');
final _htmlLine = RegExp(r'^\s*</?[a-zA-Z!]');

/// A plain, unformatted line that is literal Markdown kept by
/// [markdownToDelta] (a table row or an HTML block line).
bool _isLiteralLine(DocumentLine line) {
  if (line.attributes.isNotEmpty) return false;
  if (line.ops.any((o) => o.attrs.isNotEmpty)) return false;
  final text = line.ops.map((o) => o.text).join();
  return _tableLine.hasMatch(text) || _htmlLine.hasMatch(text);
}

/// Converts a Quill document to Markdown: bold, italic, underline (as
/// `<u>`), strikethrough, inline code, links, headings, bullet / numbered /
/// checkbox lists (with indent), quotes and code blocks.
///
/// With [forConversion] (turning a rich note into a Markdown note) underline
/// is dropped rather than written as HTML, and literal Markdown kept by
/// [markdownToDelta] (tables, HTML, images) is written back unescaped.
String documentToMarkdown(Document doc, {bool forConversion = false}) {
  final out = StringBuffer();
  final orderedCounters = <int, int>{};
  String? previousKind;

  for (final line in documentLines(doc)) {
    final block = line.attributes;
    final list = block[Attribute.list.key] as String?;
    final indent = (block[Attribute.indent.key] as num?)?.toInt() ?? 0;
    final isCode = block[Attribute.codeBlock.key] == true;

    // Numbered list counters restart whenever the run is broken.
    if (list == Attribute.ol.value) {
      orderedCounters.removeWhere((level, _) => level > indent);
      orderedCounters[indent] = (orderedCounters[indent] ?? 0) + 1;
    } else if (list != null) {
      orderedCounters.removeWhere((level, _) => level >= indent);
    } else {
      orderedCounters.clear();
    }

    if (isCode) {
      final code = line.ops.map((o) => o.text).join();
      if (previousKind != 'code') {
        if (previousKind != null) out.write('\n\n');
        out.write('```\n');
      } else {
        out.write('\n');
      }
      out.write(code);
      previousKind = 'code';
      continue;
    }
    if (previousKind == 'code') out.write('\n```');

    if (forConversion && _isLiteralLine(line)) {
      // Rows of one table (or lines of one HTML block) stay together.
      if (previousKind != null) {
        out.write(previousKind == 'literal' ? '\n' : '\n\n');
      }
      out.write(line.ops.map((o) => o.text).join());
      previousKind = 'literal';
      continue;
    }

    final text = line.ops
        .map((o) => _inline(o.text, o.attrs, forConversion: forConversion))
        .join();
    final kind = list != null ? 'list' : 'block';
    // Skip blank paragraphs: Markdown separates blocks with blank lines anyway.
    if (list == null && text.trim().isEmpty) {
      if (previousKind == 'list' || previousKind == 'literal') {
        previousKind = 'block';
      }
      continue;
    }

    if (previousKind != null) {
      out.write(previousKind == 'list' && kind == 'list' ? '\n' : '\n\n');
    }

    final pad = '    ' * indent;
    final header = block[Attribute.header.key] as int?;
    if (list == Attribute.ol.value) {
      out.write('$pad${orderedCounters[indent]}. $text');
    } else if (list == Attribute.checked.value) {
      out.write('$pad- [x] $text');
    } else if (list == Attribute.unchecked.value) {
      out.write('$pad- [ ] $text');
    } else if (list != null) {
      out.write('$pad- $text');
    } else if (header != null) {
      out.write('${'#' * header.clamp(1, 6)} $text');
    } else if (block[Attribute.blockQuote.key] == true) {
      out.write('> $text');
    } else {
      out.write(_escapeLineStart(text));
    }
    previousKind = kind;
  }
  if (previousKind == 'code') out.write('\n```');
  final result = out.toString();
  return result.isEmpty ? '' : '$result\n';
}

final _imageSyntax = RegExp(r'!\[[^\]\n]*\]\([^)\n]*\)');

String _inline(
  String raw,
  Map<String, dynamic> attrs, {
  bool forConversion = false,
}) {
  if (attrs[Attribute.inlineCode.key] == true) {
    return raw.contains('`') ? '`` $raw ``' : '`$raw`';
  }
  // Emphasis markers can't sit next to whitespace, so keep it outside them.
  final match = RegExp(r'^(\s*)(.*?)(\s*)$', dotAll: true).firstMatch(raw)!;
  final lead = match.group(1)!;
  final trail = match.group(3)!;
  final core = match.group(2)!;
  var s = forConversion && attrs.isEmpty
      ? _escapeKeepingImages(core)
      : escapeMarkdownInline(core);
  if (s.isEmpty) return raw;

  if (attrs[Attribute.strikeThrough.key] == true) s = '~~$s~~';
  if (!forConversion && attrs[Attribute.underline.key] == true) {
    s = '<u>$s</u>';
  }
  if (attrs[Attribute.italic.key] == true) s = '*$s*';
  if (attrs[Attribute.bold.key] == true) s = '**$s**';
  final link = attrs[Attribute.link.key];
  if (link is String && link.isNotEmpty) {
    s = '[$s](${link.replaceAll(' ', '%20').replaceAll(')', '%29')})';
  }
  return '$lead$s$trail';
}

/// Escapes plain text but leaves `![alt](src)` image syntax (kept as
/// literal text by [markdownToDelta]) intact, so images round-trip.
String _escapeKeepingImages(String s) {
  final out = StringBuffer();
  var last = 0;
  for (final m in _imageSyntax.allMatches(s)) {
    out
      ..write(escapeMarkdownInline(s.substring(last, m.start)))
      ..write(m[0]);
    last = m.end;
  }
  out.write(escapeMarkdownInline(s.substring(last)));
  return out.toString();
}

/// Escapes characters that Markdown would read as inline syntax.
String escapeMarkdownInline(String s) =>
    s.replaceAllMapped(RegExp(r'[\\`*_\[\]<]'), (m) => '\\${m[0]}');

/// Stops a plain paragraph that happens to start like Markdown syntax
/// (`# `, `- `, `1. `, `> `) from being read as a heading/list/quote.
String _escapeLineStart(String s) {
  final m = RegExp(r'^(#{1,6} |[-+] |>|\d+[.)] )').firstMatch(s);
  if (m == null) return s;
  final first = m[0]!;
  if (RegExp(r'^\d').hasMatch(first)) {
    final digits = RegExp(r'^\d+').firstMatch(first)![0]!;
    return '$digits\\${s.substring(digits.length)}';
  }
  return '\\$s';
}

// ---------------------------------------------------------------------------
// Markdown → Quill Delta

final _fence = RegExp(r'^\s{0,3}(`{3,}|~{3,})');
final _tableDelimiter = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');
const _placeholderPrefix = 'zzslateliteral';
final _placeholder = RegExp('^$_placeholderPrefix(\\d+)zz\$');

/// Swaps each top-level GFM table for a placeholder paragraph, so the table
/// can be kept as its literal source lines (rich text has no tables).
({List<String> lines, List<List<String>> literals}) _extractTables(
  String source,
) {
  final input = source.split('\n');
  final lines = <String>[];
  final literals = <List<String>>[];
  String? fence;
  for (var i = 0; i < input.length; i++) {
    final line = input[i];
    final fenceMatch = _fence.firstMatch(line);
    if (fence != null) {
      if (fenceMatch != null && fenceMatch[1]!.startsWith(fence)) fence = null;
      lines.add(line);
      continue;
    }
    if (fenceMatch != null) {
      fence = fenceMatch[1]!.substring(0, 3);
      lines.add(line);
      continue;
    }
    final startsTable =
        !line.startsWith(RegExp(r'\s{4}|>')) &&
        line.contains('|') &&
        i + 1 < input.length &&
        input[i + 1].contains('-') &&
        _tableDelimiter.hasMatch(input[i + 1]);
    if (!startsTable) {
      lines.add(line);
      continue;
    }
    final table = <String>[line, input[i + 1]];
    var j = i + 2;
    while (j < input.length &&
        input[j].trim().isNotEmpty &&
        input[j].contains('|')) {
      table.add(input[j]);
      j++;
    }
    lines
      ..add('')
      ..add('$_placeholderPrefix${literals.length}zz')
      ..add('');
    literals.add(table);
    i = j - 1;
  }
  return (lines: lines, literals: literals);
}

/// Parses Markdown [source] into a Quill Delta. Never throws on odd input:
/// anything it doesn't map is kept as plain text.
Delta markdownToDelta(String source) {
  final normalized = source.replaceAll('\r\n', '\n');
  final extracted = _extractTables(normalized);
  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  final nodes = document.parseLines(extracted.lines);
  final builder = _DeltaBuilder(extracted.literals);
  builder.blocks(nodes, const {}, 0, topLevel: true);
  return builder.finish();
}

class _DeltaBuilder {
  _DeltaBuilder(this.literals);

  final List<List<String>> literals;
  final Delta delta = Delta();
  bool _lineHasText = false;
  int _topLevelBlocks = 0;

  void _text(String s, Map<String, dynamic> attrs) {
    if (s.isEmpty) return;
    delta.insert(s, attrs.isEmpty ? null : Map<String, dynamic>.from(attrs));
    _lineHasText = true;
  }

  void _newline(Map<String, dynamic> block) {
    delta.insert('\n', block.isEmpty ? null : Map<String, dynamic>.from(block));
    _lineHasText = false;
  }

  Delta finish() {
    if (_lineHasText) _newline(const {});
    if (delta.isEmpty) delta.insert('\n');
    return delta;
  }

  void _plainLines(Iterable<String> lines) {
    for (final line in lines) {
      _text(line, const {});
      _newline(const {});
    }
  }

  /// Emits block-level [nodes]. [block] is the line attribute context
  /// (quote, list) and [indent] the list nesting depth.
  void blocks(
    List<md.Node> nodes,
    Map<String, dynamic> block,
    int indent, {
    bool topLevel = false,
  }) {
    for (final node in nodes) {
      if (topLevel) {
        // A blank paragraph between top-level blocks, as a rich note would
        // be typed; Markdown export skips blank paragraphs again.
        if (_topLevelBlocks > 0) _newline(const {});
        _topLevelBlocks++;
      }
      _block(node, block, indent);
    }
  }

  void _block(md.Node node, Map<String, dynamic> block, int indent) {
    if (node is md.Text) {
      // Raw HTML block: keep the source lines as literal text.
      _plainLines(node.text.replaceAll(RegExp(r'\n+$'), '').split('\n'));
      return;
    }
    if (node is! md.Element) {
      _plainLines([node.textContent]);
      return;
    }
    final tag = node.tag;
    switch (tag) {
      case 'p':
        final literal = _placeholder.firstMatch(node.textContent.trim());
        if (literal != null) {
          _plainLines(literals[int.parse(literal[1]!)]);
          return;
        }
        _inlines(node.children ?? const [], const {}, block);
        _newline(block);
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final header = {...block, Attribute.header.key: int.parse(tag[1])}
          ..remove(Attribute.list.key)
          ..remove(Attribute.indent.key);
        _inlines(node.children ?? const [], const {}, header);
        _newline(header);
      case 'blockquote':
        blocks(node.children ?? const [], {
          Attribute.blockQuote.key: true,
        }, indent);
      case 'ul' || 'ol':
        for (final item in node.children ?? const <md.Node>[]) {
          if (item is md.Element && item.tag == 'li') {
            _listItem(item, ordered: tag == 'ol', indent: indent);
          }
        }
      case 'pre':
        var code = node.textContent;
        if (code.endsWith('\n')) code = code.substring(0, code.length - 1);
        for (final line in code.split('\n')) {
          _text(line, const {});
          _newline({Attribute.codeBlock.key: true});
        }
      case 'hr':
        _plainLines(['---']);
      case 'table':
        // Only reached for tables nested in lists or quotes; the top-level
        // ones were swapped for their literal source before parsing.
        for (final row in _tableRows(node)) {
          _text('| ${row.join(' | ')} |', const {});
          _newline(block);
        }
      default:
        _inlines([node], const {}, block);
        _newline(block);
    }
  }

  void _listItem(
    md.Element item, {
    required bool ordered,
    required int indent,
  }) {
    final checkbox = _findCheckbox(item);
    final listValue = checkbox != null
        ? (checkbox.attributes['checked'] == 'true'
              ? Attribute.checked.value
              : Attribute.unchecked.value)
        : ordered
        ? Attribute.ol.value
        : Attribute.ul.value;
    final block = <String, dynamic>{
      Attribute.list.key: listValue,
      if (indent > 0) Attribute.indent.key: indent,
    };

    final pendingInline = <md.Node>[];
    var emittedLine = false;
    void flushInline() {
      if (pendingInline.isEmpty) return;
      _inlines(pendingInline, const {}, block);
      _newline(block);
      pendingInline.clear();
      emittedLine = true;
    }

    for (final child in item.children ?? const <md.Node>[]) {
      if (child is md.Element && (child.tag == 'ul' || child.tag == 'ol')) {
        flushInline();
        if (!emittedLine) {
          _newline(block);
          emittedLine = true;
        }
        for (final nested in child.children ?? const <md.Node>[]) {
          if (nested is md.Element && nested.tag == 'li') {
            _listItem(nested, ordered: child.tag == 'ol', indent: indent + 1);
          }
        }
      } else if (child is md.Element && child.tag == 'p') {
        flushInline();
        _inlines(child.children ?? const [], const {}, block);
        _newline(block);
        emittedLine = true;
      } else if (child is md.Element &&
          const {
            'pre',
            'blockquote',
            'table',
            'h1',
            'h2',
            'h3',
            'h4',
            'h5',
            'h6',
            'hr',
          }.contains(child.tag)) {
        flushInline();
        _block(child, block, indent);
        emittedLine = true;
      } else {
        pendingInline.add(child);
      }
    }
    flushInline();
    if (!emittedLine) _newline(block);
  }

  md.Element? _findCheckbox(md.Element item) {
    for (final child in item.children ?? const <md.Node>[]) {
      if (child is md.Element) {
        if (child.tag == 'input') return child;
        if (child.tag == 'p') {
          for (final c in child.children ?? const <md.Node>[]) {
            if (c is md.Element && c.tag == 'input') return c;
          }
        }
      }
    }
    return null;
  }

  void _inlines(
    List<md.Node> nodes,
    Map<String, dynamic> attrs,
    Map<String, dynamic> block,
  ) {
    for (final node in nodes) {
      if (node is md.Text) {
        final parts = node.text.split('\n');
        for (var i = 0; i < parts.length; i++) {
          _text(parts[i], attrs);
          if (i < parts.length - 1) _newline(block);
        }
        continue;
      }
      if (node is! md.Element) {
        _text(node.textContent, attrs);
        continue;
      }
      switch (node.tag) {
        case 'strong':
          _inlines(node.children ?? const [], {
            ...attrs,
            Attribute.bold.key: true,
          }, block);
        case 'em':
          _inlines(node.children ?? const [], {
            ...attrs,
            Attribute.italic.key: true,
          }, block);
        case 'del':
          _inlines(node.children ?? const [], {
            ...attrs,
            Attribute.strikeThrough.key: true,
          }, block);
        case 'code':
          _text(node.textContent, {...attrs, Attribute.inlineCode.key: true});
        case 'a':
          final href = node.attributes['href'];
          _inlines(node.children ?? const [], {
            ...attrs,
            if (href != null && href.isNotEmpty) Attribute.link.key: href,
          }, block);
        case 'img':
          final alt = node.attributes['alt'] ?? '';
          final src = node.attributes['src'] ?? '';
          _text('![$alt]($src)', attrs);
        case 'br':
          _newline(block);
        case 'input':
          break; // task-list checkbox, carried by the line's list attribute
        default:
          _inlines(node.children ?? const [], attrs, block);
      }
    }
  }

  List<List<String>> _tableRows(md.Element table) {
    final rows = <List<String>>[];
    void visit(md.Node node) {
      if (node is! md.Element) return;
      if (node.tag == 'tr') {
        rows.add([
          for (final cell in node.children ?? const <md.Node>[])
            cell.textContent.trim(),
        ]);
        return;
      }
      for (final child in node.children ?? const <md.Node>[]) {
        visit(child);
      }
    }

    visit(table);
    return rows;
  }
}

// ---------------------------------------------------------------------------
// Plain text (list previews and search)

final _plainTextCache = <String, String>{}; // insertion-ordered (LRU)
const _plainTextCacheSize = 500;

/// The readable text of Markdown [source], without syntax, one block per
/// line. Cached, since the notes list calls it for every note on rebuild.
String markdownToPlainText(String source) {
  if (source.trim().isEmpty) return '';
  final cached = _plainTextCache.remove(source);
  if (cached != null) {
    _plainTextCache[source] = cached;
    return cached;
  }
  final buffer = StringBuffer();
  for (final op in markdownToDelta(source).toList()) {
    final data = op.data;
    if (data is String) buffer.write(data);
  }
  final text = buffer.toString();
  _plainTextCache[source] = text;
  if (_plainTextCache.length > _plainTextCacheSize) {
    _plainTextCache.remove(_plainTextCache.keys.first);
  }
  return text;
}

// ---------------------------------------------------------------------------
// Note conversion

/// Converts a note body stored in the other format into format [to]:
/// a Quill Delta's JSON into Markdown source, or Markdown into Delta JSON.
String convertNoteContent(String content, NoteFormat to) {
  switch (to) {
    case NoteFormat.markdown:
      return documentToMarkdown(
        documentFromStoredContent(content),
        forConversion: true,
      );
    case NoteFormat.rich:
      if (content.trim().isEmpty) return '';
      return jsonEncode(markdownToDelta(content).toJson());
  }
}

/// What a conversion to [to] will change, for the confirm dialog. Empty
/// when nothing is lost.
List<String> conversionLosses(String content, NoteFormat to) {
  final losses = <String>[];
  switch (to) {
    case NoteFormat.markdown:
      final ops = documentFromStoredContent(content).toDelta().toList();
      if (ops.any((op) => op.attributes?[Attribute.underline.key] == true)) {
        losses.add('Underline will be removed.');
      }
      if (ops.any((op) => op.data is! String)) {
        losses.add('Embedded objects will be removed.');
      }
    case NoteFormat.rich:
      final extracted = _extractTables(content.replaceAll('\r\n', '\n'));
      if (extracted.literals.isNotEmpty) {
        losses.add('Tables will stay as Markdown text.');
      }
      if (_imageSyntax.hasMatch(content)) {
        losses.add('Images will stay as Markdown text.');
      }
      if (RegExp(r'^\s*</?[a-zA-Z!]', multiLine: true).hasMatch(content)) {
        losses.add('HTML will stay as Markdown text.');
      }
  }
  return losses;
}
