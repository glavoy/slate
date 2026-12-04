import 'package:flutter_test/flutter_test.dart';
import 'package:slate/providers/settings_providers.dart';
import 'package:slate/utils/date_utils.dart';

void main() {
  final now = DateTime(2026, 12, 4, 10);
  final thisYear = DateTime(2026, 1, 5);
  final lastYear = DateTime(2025, 11, 9);

  group('formatDateAs', () {
    test('new day-first medium style', () {
      expect(formatDateAs(thisYear, DateFormatStyle.dmyMedium), '5 Jan 2026');
    });
  });

  group('formatShortDateAs', () {
    const expectedThisYear = {
      DateFormatStyle.dayMonthShort: 'Jan 5',
      DateFormatStyle.medium: 'Jan 5',
      DateFormatStyle.dmyMedium: '5 Jan',
      DateFormatStyle.dmy: '5/1',
      DateFormatStyle.mdy: '1/5',
      DateFormatStyle.iso: '01-05',
    };
    const expectedOtherYear = {
      DateFormatStyle.dayMonthShort: 'Nov 9, 2025',
      DateFormatStyle.medium: 'Nov 9, 2025',
      DateFormatStyle.dmyMedium: '9 Nov 2025',
      DateFormatStyle.dmy: '9/11/2025',
      DateFormatStyle.mdy: '11/9/2025',
      DateFormatStyle.iso: '2025-11-09',
    };

    for (final style in DateFormatStyle.values) {
      test('${style.name} omits the current year only', () {
        expect(
          formatShortDateAs(thisYear, style, now: now),
          expectedThisYear[style],
        );
        expect(
          formatShortDateAs(lastYear, style, now: now),
          expectedOtherYear[style],
        );
      });
    }

    test('omitYear drops the year for other years too', () {
      expect(
        formatShortDateAs(
          lastYear,
          DateFormatStyle.dmyMedium,
          omitYear: true,
          now: now,
        ),
        '9 Nov',
      );
    });
  });

  group('formatDateGroupHeaderAs', () {
    test('relative names for nearby days', () {
      expect(
        formatDateGroupHeaderAs(now, DateFormatStyle.iso, now: now),
        'Today',
      );
      expect(
        formatDateGroupHeaderAs(
          DateTime(2026, 12, 5),
          DateFormatStyle.iso,
          now: now,
        ),
        'Tomorrow',
      );
      expect(
        formatDateGroupHeaderAs(
          DateTime(2026, 12, 3),
          DateFormatStyle.iso,
          now: now,
        ),
        'Yesterday',
      );
    });

    test('weekday plus the chosen date format', () {
      final d = DateTime(2026, 12, 10); // Thursday
      expect(
        formatDateGroupHeaderAs(d, DateFormatStyle.dmyMedium, now: now),
        'Thursday, 10 Dec 2026',
      );
      expect(
        formatDateGroupHeaderAs(d, DateFormatStyle.mdy, now: now),
        'Thursday, 12/10/2026',
      );
      // The default style already includes a weekday; don't repeat it.
      expect(
        formatDateGroupHeaderAs(d, DateFormatStyle.dayMonthShort, now: now),
        'Thursday, Dec 10, 2026',
      );
    });
  });
}
