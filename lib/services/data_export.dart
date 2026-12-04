import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:intl/intl.dart';

import '../local/local_database.dart';
import '../utils/markdown_conversion.dart';
import '../utils/note_tags.dart';
import '../widgets/rich_text_editor.dart';

/// Builds the "Export all data" zip. Everything here is pure (no Flutter UI,
/// no file system): [readExportTables] reads local SQLite, [buildExportZip]
/// turns those rows into zip bytes. Saving/sharing lives in the Settings UI.

/// Synced tables included in the export, in dependency order.
const exportedTables = [
  'tasks',
  'notes',
  'todo_list',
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
  'todo_list': 'updated_at',
  'tracker_metrics': 'created_at',
  'tracker_entries': 'metric_id, recorded_at',
};

const backupFileName = 'slate-backup.json';

/// v2 renamed the To Do table key from `simple_list` to `todo_list`; an
/// importer should accept `simple_list` from v1 backups.
const backupFormatVersion = 2;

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
  add('todo.csv', buildTodoCsv(tables['todo_list'] ?? const []));

  final noteNames = <String>{};
  for (final note in tables['notes'] ?? const <Map<String, Object?>>[]) {
    final title = (note['title'] as String? ?? '').trim();
    final trashed = note['deleted_at'] != null;
    final folder = trashed ? 'notes/Trash' : 'notes';
    final base = uniqueFileName(sanitizeFileName(title), noteNames, folder);
    final content = note['content'] as String? ?? '';
    // Markdown notes are exported as written; rich notes are converted.
    final body = note['format'] == 'markdown'
        ? (content.isEmpty || content.endsWith('\n') ? content : '$content\n')
        : documentToMarkdown(documentFromStoredContent(content));
    final heading = title.isEmpty ? 'Untitled' : title;
    final tags = decodeTags(note['tags']);
    final tagLine = tags.isEmpty
        ? ''
        : 'Tags: ${tags.map((t) => escapeMarkdownInline('#$t')).join(' ')}\n\n';
    add(
      '$folder/$base.md',
      '# ${escapeMarkdownInline(heading)}\n\n$tagLine$body',
    );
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
String buildTodoCsv(List<Map<String, Object?>> todoRows) {
  final rows = <List<Object?>>[];
  for (final row in todoRows) {
    final doc = documentFromStoredContent(row['content'] as String? ?? '');
    for (final line in documentLines(doc)) {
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
