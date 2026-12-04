import 'package:flutter_test/flutter_test.dart';
import 'package:slate/models/recurrence.dart';
import 'package:slate/models/task.dart';
import 'package:slate/utils/calendar_utils.dart';
import 'package:slate/utils/date_utils.dart';
import 'package:slate/utils/recurrence_utils.dart';

Task _task({
  required DateTime due,
  required RecurrenceType type,
  MonthlyWeekdayRule? rule,
  DateTime? until,
  int? count,
  int index = 1,
}) => Task(
  id: 't1',
  title: 'T',
  dueDate: due,
  recurrence: type,
  recurrenceRule: rule?.encode(),
  recurrenceUntil: until,
  recurrenceCount: count,
  occurrenceIndex: index,
  createdAt: DateTime(2026, 1, 1),
);

void main() {
  group('nextOccurrence', () {
    test('weekdays skips the weekend', () {
      // 2026-12-04 is a Friday.
      expect(
        nextOccurrence(DateTime(2026, 12, 4), RecurrenceType.weekdays),
        DateTime(2026, 12, 7),
      );
      expect(
        nextOccurrence(DateTime(2026, 12, 7), RecurrenceType.weekdays),
        DateTime(2026, 12, 8),
      );
      // Starting on a Saturday still lands on Monday.
      expect(
        nextOccurrence(DateTime(2026, 12, 5), RecurrenceType.weekdays),
        DateTime(2026, 12, 7),
      );
    });

    test('biweekly adds 14 days', () {
      expect(
        nextOccurrence(DateTime(2026, 12, 25), RecurrenceType.biweekly),
        DateTime(2027, 1, 8),
      );
    });

    test('monthly clamps to the end of a shorter month', () {
      expect(
        nextOccurrence(DateTime(2027, 1, 31), RecurrenceType.monthly),
        DateTime(2027, 2, 28),
      );
      expect(
        nextOccurrence(DateTime(2028, 2, 29), RecurrenceType.yearly),
        DateTime(2029, 2, 28),
      );
    });

    test('monthly weekday: last Tuesday', () {
      final rule = MonthlyWeekdayRule(
        weekday: DateTime.tuesday,
        ordinals: [MonthlyWeekdayRule.last],
      );
      // Last Tuesday of Dec 2026 is the 29th, of Jan 2027 the 26th.
      expect(
        nextOccurrence(
          DateTime(2026, 12, 29),
          RecurrenceType.monthlyWeekday,
          rule: rule,
        ),
        DateTime(2027, 1, 26),
      );
    });

    test('monthly weekday: 2nd & 4th Tuesday, including rollover', () {
      final rule = MonthlyWeekdayRule(
        weekday: DateTime.tuesday,
        ordinals: [4, 2],
      );
      // Dec 2026 Tuesdays: 1, 8, 15, 22, 29.
      expect(
        nextOccurrence(
          DateTime(2026, 12, 8),
          RecurrenceType.monthlyWeekday,
          rule: rule,
        ),
        DateTime(2026, 12, 22),
      );
      // The 5th Tuesday (29th) is skipped; Jan 2027 Tuesdays: 5, 12, 19, 26.
      expect(
        nextOccurrence(
          DateTime(2026, 12, 22),
          RecurrenceType.monthlyWeekday,
          rule: rule,
        ),
        DateTime(2027, 1, 12),
      );
    });

    test('monthly weekday: 1st Monday', () {
      final rule = MonthlyWeekdayRule(weekday: DateTime.monday, ordinals: [1]);
      expect(
        nextOccurrence(
          DateTime(2026, 12, 7),
          RecurrenceType.monthlyWeekday,
          rule: rule,
        ),
        DateTime(2027, 1, 4),
      );
    });

    test('4th and last coincide in a month with four of that weekday', () {
      // Feb 2027 Tuesdays: 2, 9, 16, 23 — the 4th is also the last.
      final rule = MonthlyWeekdayRule(
        weekday: DateTime.tuesday,
        ordinals: [4, MonthlyWeekdayRule.last],
      );
      expect(
        nextOccurrence(
          DateTime(2027, 2, 23),
          RecurrenceType.monthlyWeekday,
          rule: rule,
        ),
        DateTime(2027, 3, 23),
      );
    });
  });

  group('MonthlyWeekdayRule', () {
    test('fromDate picks weekday and ordinal, last for a 5th', () {
      final second = MonthlyWeekdayRule.fromDate(DateTime(2026, 12, 8));
      expect(second.weekday, DateTime.tuesday);
      expect(second.ordinals, [2]);
      final fifth = MonthlyWeekdayRule.fromDate(DateTime(2026, 12, 29));
      expect(fifth.ordinals, [MonthlyWeekdayRule.last]);
    });

    test('round-trips through its column encoding', () {
      final rule = MonthlyWeekdayRule(
        weekday: 2,
        ordinals: [MonthlyWeekdayRule.last, 2],
      );
      expect(MonthlyWeekdayRule.tryParse(rule.encode()), rule);
      expect(rule.ordinals, [2, MonthlyWeekdayRule.last]);
      expect(MonthlyWeekdayRule.tryParse('garbage'), isNull);
    });
  });

  test('unknown recurrence values parse as none', () {
    expect(RecurrenceTypeX.fromJson('fortnightly-ish'), RecurrenceType.none);
    expect(
      RecurrenceTypeX.fromJson('monthly_weekday'),
      RecurrenceType.monthlyWeekday,
    );
    expect(RecurrenceType.monthlyWeekday.toJson(), 'monthly_weekday');
  });

  group('end conditions', () {
    test('series ends after the count', () {
      final t = _task(
        due: DateTime(2026, 12, 4),
        type: RecurrenceType.daily,
        count: 3,
        index: 2,
      );
      expect(nextOccurrenceForTask(t), DateTime(2026, 12, 5));
      expect(nextOccurrenceForTask(t.copyWith(occurrenceIndex: 3)), isNull);
    });

    test('series ends after the end date', () {
      final t = _task(
        due: DateTime(2026, 12, 4),
        type: RecurrenceType.weekly,
        until: DateTime(2026, 12, 11),
      );
      expect(nextOccurrenceForTask(t), DateTime(2026, 12, 11));
      expect(
        nextOccurrenceForTask(t.copyWith(dueDate: DateTime(2026, 12, 11))),
        isNull,
      );
    });

    test('calendar projection stops at the count', () {
      final t = _task(
        due: DateTime(2026, 12, 1),
        type: RecurrenceType.daily,
        count: 4,
      );
      final map = buildOccurrenceMap(
        [t],
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 31),
      );
      expect(map.keys.toList()..sort(), [
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 2),
        DateTime(2026, 12, 3),
        DateTime(2026, 12, 4),
      ]);
    });
  });

  test('first occurrence snaps forward to the rule', () {
    final settings = RecurrenceSettings(
      type: RecurrenceType.monthlyWeekday,
      rule: MonthlyWeekdayRule(weekday: DateTime.tuesday, ordinals: [2, 4]),
    );
    expect(
      firstOccurrenceOnOrAfter(DateTime(2026, 12, 9), settings),
      DateTime(2026, 12, 22),
    );
    expect(
      firstOccurrenceOnOrAfter(DateTime(2026, 12, 8), settings),
      DateTime(2026, 12, 8),
    );
  });

  test('describeRecurrence', () {
    expect(
      describeRecurrence(
        _task(due: DateTime(2026, 12, 8), type: RecurrenceType.biweekly),
      ),
      'Every 2 weeks',
    );
    expect(
      describeRecurrence(
        _task(
          due: DateTime(2026, 12, 8),
          type: RecurrenceType.monthlyWeekday,
          rule: MonthlyWeekdayRule(weekday: DateTime.tuesday, ordinals: [2, 4]),
        ),
      ),
      '2nd & 4th Tue monthly',
    );
    expect(
      describeRecurrence(
        _task(
          due: DateTime(2026, 12, 8),
          type: RecurrenceType.daily,
          count: 10,
          index: 3,
        ),
      ),
      'Daily · 3 of 10',
    );
  });
}
