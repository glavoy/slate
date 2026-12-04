/// Splits a free-text search query into lower-case terms.
List<String> searchTerms(String query) => query
    .toLowerCase()
    .split(RegExp(r'\s+'))
    .where((t) => t.isNotEmpty)
    .toList();

/// True when every term of [query] appears (case-insensitively) in at least
/// one of [fields]. An empty query matches everything, so "notes meeting"
/// finds an item whose title says "meeting" and whose body says "notes".
bool matchesQuery(String query, Iterable<String?> fields) {
  final terms = searchTerms(query);
  if (terms.isEmpty) return true;
  final haystacks = [
    for (final f in fields)
      if (f != null && f.isNotEmpty) f.toLowerCase(),
  ];
  return terms.every((t) => haystacks.any((h) => h.contains(t)));
}

/// Escapes `%`, `_` and `\` for a SQL `LIKE ... ESCAPE '\'` pattern.
String escapeLike(String term) =>
    term.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}');
