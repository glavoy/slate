import 'package:flutter_test/flutter_test.dart';
import 'package:slate/utils/search_utils.dart';

void main() {
  group('matchesQuery', () {
    test('empty query matches everything', () {
      expect(matchesQuery('  ', ['anything']), isTrue);
    });

    test('is case-insensitive', () {
      expect(matchesQuery('DENTIST', ['Book dentist']), isTrue);
    });

    test('every term must match, but may match different fields', () {
      expect(matchesQuery('call mum', ['Call', 'ring mum on sunday']), isTrue);
      expect(matchesQuery('call dad', ['Call', 'ring mum on sunday']), isFalse);
    });

    test('ignores null and empty fields', () {
      expect(matchesQuery('x', [null, '']), isFalse);
    });
  });

  test('escapeLike escapes LIKE wildcards and the escape char', () {
    expect(escapeLike(r'50%_off\x'), r'50\%\_off\\x');
  });
}
