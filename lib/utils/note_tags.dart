import 'dart:convert';

import 'package:flutter/material.dart';

/// Longest tag name accepted, after trimming.
const maxTagLength = 32;

/// Parses the `notes.tags` column (a JSON text array). Tolerates null,
/// empty and malformed values, which all read as "no tags".
List<String> decodeTags(Object? stored) {
  if (stored is List) return normalizeTags(stored.whereType<String>());
  if (stored is! String || stored.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(stored);
    if (decoded is List) return normalizeTags(decoded.whereType<String>());
  } on FormatException {
    // Fall through: treat as untagged.
  }
  return const [];
}

String encodeTags(Iterable<String> tags) => jsonEncode(normalizeTags(tags));

/// Trims, collapses inner whitespace, drops empties, caps the length, and
/// removes case-insensitive duplicates (keeping the first spelling).
List<String> normalizeTags(Iterable<String> tags) {
  final seen = <String>{};
  final result = <String>[];
  for (final raw in tags) {
    var tag = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (tag.startsWith('#')) tag = tag.substring(1).trim();
    if (tag.isEmpty) continue;
    if (tag.length > maxTagLength) tag = tag.substring(0, maxTagLength).trim();
    if (seen.add(tag.toLowerCase())) result.add(tag);
  }
  return result;
}

/// Every distinct tag across [tagLists], sorted case-insensitively.
List<String> allTags(Iterable<List<String>> tagLists) {
  final byKey = <String, String>{};
  for (final tags in tagLists) {
    for (final tag in tags) {
      byKey.putIfAbsent(tag.toLowerCase(), () => tag);
    }
  }
  final result = byKey.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  return result;
}

bool hasTag(List<String> tags, String tag) {
  final key = tag.toLowerCase();
  return tags.any((t) => t.toLowerCase() == key);
}

/// Hues for tag colours. A tag always gets the same one, on every device,
/// because the index comes from a stable hash of its lower-cased name.
const _tagHues = <double>[4, 28, 45, 95, 150, 185, 210, 255, 285, 325];

int tagColorIndex(String tag) {
  // FNV-1a: String.hashCode isn't guaranteed stable across runs/platforms.
  var hash = 0x811c9dc5;
  for (final unit in tag.toLowerCase().codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash % _tagHues.length;
}

/// Background and foreground colours for a tag chip, tuned for [brightness].
({Color background, Color foreground, Color dot}) tagColors(
  String tag,
  Brightness brightness,
) {
  final hue = _tagHues[tagColorIndex(tag)];
  final dark = brightness == Brightness.dark;
  return (
    background: HSLColor.fromAHSL(1, hue, 0.55, dark ? 0.28 : 0.88).toColor(),
    foreground: HSLColor.fromAHSL(1, hue, 0.6, dark ? 0.86 : 0.25).toColor(),
    dot: HSLColor.fromAHSL(1, hue, 0.6, dark ? 0.62 : 0.5).toColor(),
  );
}
