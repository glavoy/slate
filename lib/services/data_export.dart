import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:intl/intl.dart';

import '../local/local_database.dart';
import '../utils/note_tags.dart';
import '../widgets/rich_text_editor.dart';

/// Builds the "Export all data" zip. Everything here is pure (no Flutter UI,
/// no file system): [readExportTables] reads local SQLite, [buildExportZip]
/// turns those rows into zip bytes. Saving/sharing lives in the Settings UI.

/// Synced tables included in the export, in dependency order.
const exportedTables = [
  'tasks',
  'notes',
  'simple_list',
  'tracker_metrics',
  'tracker_entries',
];

/// Local sync bookkeeping plus `user_id` (Postgres fills that from the JWT on
/// insert) — none of it belongs in a portable backup.
const _excludedColumns = {
  'user_id',
  'sync_status',
  'client_modified_at',
  'last_synced_at',
  'sync_deleted_at',
  'pending_delete',
  'server_version',
};

const _boolColumns = {
  'tasks': {'is_done'},
  'notes': {'pinned'},
};

/// Columns holding JSON text, written to the backup as real JSON lists.
const _jsonListColumns = {
  'tracker_metrics': {'field_names'},
  'tracker_entries': {'extra_values'},
};

List<Object?> _decodeJsonList(Object? value) {
  if (value is List) return value;
  if (value is! String || value.isEmpty) return const [];
  try {
    final decoded = jsonDecode(value);
    return decoded is List ? decoded : const [];
  } on FormatException {
    return const [];
  }
}

const _orderBy = {
  'tasks': 'due_date, due_time, created_at',
  'notes': 'created_at',
  'simple_list': 'updated_at',
  'tracker_metrics': 'created_at',
  'tracker_entries': 'metric_id, recorded_at',
};

const backupFileName = 'slate-backup.json';
const backupFormatVersion = 1;

typedef ExportTables = Map<String, List<Map<String, Object?>>>;

/// Reads every live row (no tombstones, no pending deletes) of each synced
/// table, minus the sync bookkeeping columns. Booleans come back as bools.
ExportTables readExportTables(LocalDatabase db) {
  return {
    for (final table in exportedTables)
      table: [
        for (final row in db.select(
          'SELECT * FROM $table '
          'WHERE pending_delete = 0 AND sync_deleted_at IS NULL '
          'ORDER BY ${_orderBy[table]}',
        ))
          {
            for (final entry in row.entries)
              if (!_excludedColumns.contains(entry.key))
                entry.key: (_boolColumns[table]?.contains(entry.key) ?? false)
                    ? sqlToBool(entry.value)
                    : (table == 'notes' && entry.key == 'tags')
                    ? decodeTags(entry.value)
                    : (_jsonListColumns[table]?.contains(entry.key) ?? false)
                    ? _decodeJsonList(entry.value)
                    : entry.value,
          },
      ],
  };
}

/// Suggested file name for the zip, e.g. `slate-export-2026-12-04.zip`.
String exportZipFileName(DateTime now) =>
    'slate-export-${DateFormat('yyyy-MM-dd').format(now)}.zip';

/// Builds the export zip:
/// - `slate-backup.json`: all tables, for a future Import
/// - `tasks.csv`, `todo.csv`, `tracker/<metric>.csv`: spreadsheet-friendly
/// - `notes/<title>.md` (trashed notes under `notes/Trash/`): Markdown
Uint8List buildExportZip(ExportTables tables, {required DateTime exportedAt}) {
  final archive = Archive();
  void add(String name, String content) =>
      archive.addFile(ArchiveFile.string(name, content));

  add(backupFileName, buildBackupJson(tables, exportedAt: exportedAt));
  add('tasks.csv', buildTasksCsv(tables['tasks'] ?? const []));
  add('todo.csv', buildTodoCsv(tables['simple_list'] ?? const []));

  final noteNames = <String>{};
  for (final note in tables['notes'] ?? const <Map<String, Object?>>[]) {
    final title = (note['title'] as String? ?? '').trim();
    final trashed = note['deleted_at'] != null;
    final folder = trashed ? 'notes/Trash' : 'notes';
    final base = uniqueFileName(sanitizeFileName(title), noteNames, folder);
    final body = documentToMarkdown(
      documentFromStoredContent(note['content'] as String? ?? ''),
    );
    final heading = title.isEmpty ? 'Untitled' : title;
    final tags = decodeTags(note['tags']);
    final tagLine = tags.isEmpty
        ? ''
        : 'Tags: ${tags.map((t) => _escapeInline('#$t')).join(' ')}\n\n';
    add('$folder/$base.md', '# ${_escapeInline(heading)}\n\n$tagLine$body');
  }

  final entriesByMetric = <Object?, List<Map<String, Object?>>>{};
  for (final e in tables['tracker_entries'] ?? const []) {
    entriesByMetric.putIfAbsent(e['metric_id'], () => []).add(e);
  }
  final metricNames = <String>{};
  for (final metric in tables['tracker_metrics'] ?? const []) {
    final base = uniqueFileName(
      sanitizeFileName(metric['name'] as String? ?? ''),
      metricNames,
      'tracker',
    );
    add(
      'tracker/$base.csv',
      buildTrackerCsv(metric, entriesByMetric[metric['id']] ?? const []),
    );
  }

  return ZipEncoder().encodeBytes(archive);
}

String buildBackupJson(ExportTables tables, {required DateTime exportedAt}) {
  return const JsonEncoder.withIndent('  ').convert({
    'format': 'slate-backup',
    'version': backupFormatVersion,
    'exported_at': exportedAt.toUtc().toIso8601String(),
    'tables': {for (final t in exportedTables) t: tables[t] ?? const []},
  });
}

// ---------------------------------------------------------------------------
// CSV

/// RFC 4180 CSV with CRLF line endings and a UTF-8 BOM so Excel detects the
/// encoding; Numbers and LibreOffice ignore the BOM.
String toCsv(List<String> header, Iterable<List<Object?>> rows) {
  final buffer = StringBuffer('\u{FEFF}');
  void writeRow(List<Object?> cells) {
    buffer
      ..write(cells.map(_csvCell).join(','))
      ..write('\r\n');
  }

  writeRow(header);
  rows.forEach(writeRow);
  return buffer.toString();
}

String _csvCell(Object? value) {
  final s = value?.toString() ?? '';
  if (s.contains(RegExp(r'[",\r\n]'))) return '"${s.replaceAll('"', '""')}"';
  return s;
}

String buildTasksCsv(List<Map<String, Object?>> tasks) {
  return toCsv(
    [
      'title',
      'due_date',
      'due_time',
      'done',
      'completed_at',
      'recurrence',
      'recurrence_rule',
      'notes',
      'created_at',
    ],
    tasks.map(
      (t) => [
        t['title'],
        t['due_date'],
        t['due_time'],
        t['is_done'] == true ? 'yes' : 'no',
        _localTimestamp(t['completed_at']),
        t['recurrence'],
        t['recurrence_rule'],
        t['notes'],
        _localTimestamp(t['created_at']),
      ],
    ),
  );
}

/// One row per non-empty line of the To Do document.
String buildTodoCsv(List<Map<String, Object?>> simpleListRows) {
  final rows = <List<Object?>>[];
  for (final row in simpleListRows) {
    final doc = documentFromStoredContent(row['content'] as String? ?? '');
    for (final line in _lines(doc)) {
      final text = line.ops.map((op) => op.text).join().trim();
      if (text.isEmpty) continue;
      final list = line.attributes[Attribute.list.key];
      rows.add([text, list == Attribute.checked.value ? 'yes' : 'no']);
    }
  }
  return toCsv(['item', 'done'], rows);
}

String buildTrackerCsv(
  Map<String, Object?> metric,
  List<Map<String, Object?>> entries,
) {
  final unit = (metric['unit'] as String? ?? '').trim();
  String withUnit(String header) => unit.isEmpty ? header : '$header ($unit)';

  switch (metric['kind']) {
    case 'yes_no':
      return toCsv(
        ['recorded_at', 'done', 'note'],
        entries.map(
          (e) => [_localTimestamp(e['recorded_at']), 'yes', e['note']],
        ),
      );
    case 'multi':
      final fields = [
        for (final f in _decodeJsonList(metric['field_names'])) '$f',
      ];
      if (fields.isEmpty) break;
      return toCsv(
        ['recorded_at', ...fields.map(withUnit), 'note'],
        entries.map((e) {
          final extra = _decodeJsonList(e['extra_values']);
          return [
            _localTimestamp(e['recorded_at']),
            _number(e['value']),
            for (var i = 1; i < fields.length; i++)
              i - 1 < extra.length ? _number(extra[i - 1]) : '',
            e['note'],
          ];
        }),
      );
  }
  return toCsv(
    ['recorded_at', withUnit('value'), 'note'],
    entries.map(
      (e) => [
        _localTimestamp(e['recorded_at']),
        _number(e['value']),
        e['note'],
      ],
    ),
  );
}

String _number(Object? v) {
  if (v is num && v == v.roundToDouble()) return v.toInt().toString();
  return v?.toString() ?? '';
}

/// `yyyy-MM-dd HH:mm:ss` in local time — a form Excel and Numbers parse.
String _localTimestamp(Object? iso) {
  if (iso is! String || iso.isEmpty) return '';
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  return DateFormat('yyyy-MM-dd HH:mm:ss').format(parsed.toLocal());
}

// ---------------------------------------------------------------------------
// File names

const _maxFileNameLength = 80;
final _reservedWindowsNames = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$',
  caseSensitive: false,
);

/// Makes [name] safe as a file name on macOS, Windows, Linux and Android.
String sanitizeFileName(String name) {
  var s = name
      .replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1F\x7F]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  s = s.replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  if (s.length > _maxFileNameLength) {
    s = s.substring(0, _maxFileNameLength).trimRight();
  }
  if (s.isEmpty) return 'Untitled';
  if (_reservedWindowsNames.hasMatch(s)) return '${s}_';
  return s;
}

/// Returns [base], or `base (2)`, `base (3)`… — the first not yet used in
/// [folder]. Comparison ignores case (macOS and Windows file systems do).
/// Records the chosen name in [used].
String uniqueFileName(String base, Set<String> used, [String folder = '']) {
  var candidate = base;
  for (var n = 2; used.contains('$folder/$candidate'.toLowerCase()); n++) {
    candidate = '$base ($n)';
  }
  used.add('$folder/$candidate'.toLowerCase());
  return candidate;
}

// ---------------------------------------------------------------------------
// Quill Delta → Markdown

class _Line {
  final List<({String text, Map<String, dynamic> attrs})> ops;
  final Map<String, dynamic> attributes;
  _Line(this.ops, this.attributes);
}

/// Splits a document's Delta into lines: the inline runs and the block
/// attributes carried by each line's trailing newline.
List<_Line> _lines(Document doc) {
  final lines = <_Line>[];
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
        lines.add(_Line(current, attrs));
        current = [];
      }
    }
  }
  if (current.isNotEmpty) lines.add(_Line(current, const {}));
  return lines;
}

/// Converts a Quill document to Markdown: bold, italic, underline (as
/// `<u>`), strikethrough, inline code, links, headings, bullet / numbered /
/// checkbox lists (with indent), quotes and code blocks.
String documentToMarkdown(Document doc) {
  final out = StringBuffer();
  final orderedCounters = <int, int>{};
  String? previousKind;

  for (final line in _lines(doc)) {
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

    final text = line.ops.map((o) => _inline(o.text, o.attrs)).join();
    final kind = list != null ? 'list' : 'block';
    // Skip blank paragraphs: Markdown separates blocks with blank lines anyway.
    if (list == null && text.trim().isEmpty) {
      if (previousKind == 'list') previousKind = 'block';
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

String _inline(String raw, Map<String, dynamic> attrs) {
  if (attrs[Attribute.inlineCode.key] == true) {
    return raw.contains('`') ? '`` $raw ``' : '`$raw`';
  }
  // Emphasis markers can't sit next to whitespace, so keep it outside them.
  final match = RegExp(r'^(\s*)(.*?)(\s*)$', dotAll: true).firstMatch(raw)!;
  final lead = match.group(1)!;
  final trail = match.group(3)!;
  var s = _escapeInline(match.group(2)!);
  if (s.isEmpty) return raw;

  if (attrs[Attribute.strikeThrough.key] == true) s = '~~$s~~';
  if (attrs[Attribute.underline.key] == true) s = '<u>$s</u>';
  if (attrs[Attribute.italic.key] == true) s = '*$s*';
  if (attrs[Attribute.bold.key] == true) s = '**$s**';
  final link = attrs[Attribute.link.key];
  if (link is String && link.isNotEmpty) {
    s = '[$s](${link.replaceAll(' ', '%20').replaceAll(')', '%29')})';
  }
  return '$lead$s$trail';
}

String _escapeInline(String s) =>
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
