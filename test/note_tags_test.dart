import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/models/note.dart';
import 'package:slate/utils/note_tags.dart';

void main() {
  group('decodeTags', () {
    test('reads a JSON array', () {
      expect(decodeTags('["work","Ideas"]'), ['work', 'Ideas']);
    });

    test('treats null, empty and malformed values as no tags', () {
      expect(decodeTags(null), isEmpty);
      expect(decodeTags(''), isEmpty);
      expect(decodeTags('not json'), isEmpty);
      expect(decodeTags('{"a":1}'), isEmpty);
    });
  });

  test('normalizeTags trims, strips #, dedupes case-insensitively', () {
    expect(normalizeTags([' Work ', '#ideas', 'work', '', 'big   plan']), [
      'Work',
      'ideas',
      'big plan',
    ]);
    expect(normalizeTags(['x' * 50]).single.length, maxTagLength);
  });

  test('encodeTags round-trips through decodeTags', () {
    expect(decodeTags(encodeTags(['a', 'B', 'a'])), ['a', 'B']);
  });

  test('allTags merges spellings and sorts case-insensitively', () {
    expect(
      allTags([
        ['work', 'Zed'],
        ['Work', 'apple'],
      ]),
      ['apple', 'work', 'Zed'],
    );
  });

  test('tag colour is stable and case-insensitive', () {
    expect(tagColorIndex('Work'), tagColorIndex('work'));
    expect(tagColorIndex('work'), tagColorIndex('work'));
    final light = tagColors('work', Brightness.light);
    final dark = tagColors('work', Brightness.dark);
    expect(light.background, isNot(dark.background));
  });

  test('Note.fromJson reads tags from the SQLite text column', () {
    final note = Note.fromJson({
      'id': 'n1',
      'user_id': 'u1',
      'tags': '["work"]',
      'created_at': '2026-12-05T00:00:00Z',
      'updated_at': '2026-12-05T00:00:00Z',
    });
    expect(note.tags, ['work']);
    expect(note.toJson()['tags'], '["work"]');
  });
}
