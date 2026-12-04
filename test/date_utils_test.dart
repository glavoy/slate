import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/utils/date_utils.dart';

void main() {
  group('nextHourDefaultDueTime', () {
    test('rounds up to the next full hour', () {
      final result = nextHourDefaultDueTime(DateTime(2026, 9, 18, 9, 20));
      expect(result, const TimeOfDay(hour: 10, minute: 0));
    });

    test('advances even when already on the hour', () {
      final result = nextHourDefaultDueTime(DateTime(2026, 9, 18, 9, 0));
      expect(result, const TimeOfDay(hour: 10, minute: 0));
    });

    test('wraps past midnight', () {
      final result = nextHourDefaultDueTime(DateTime(2026, 9, 18, 23, 45));
      expect(result, const TimeOfDay(hour: 0, minute: 0));
    });
  });

  group('newTaskDueTime', () {
    test('uses the next hour for a task due today', () {
      final result = newTaskDueTime(
        DateTime(2026, 12, 4),
        DateTime(2026, 12, 4, 14, 10),
      );
      expect(result, const TimeOfDay(hour: 15, minute: 0));
    });

    test('uses 8:00 AM for a task due on a future day', () {
      final result = newTaskDueTime(
        DateTime(2026, 12, 9),
        DateTime(2026, 12, 4, 14, 10),
      );
      expect(result, const TimeOfDay(hour: 8, minute: 0));
    });

    test('uses 8:00 AM for tomorrow before 11 PM', () {
      final result = newTaskDueTime(
        DateTime(2026, 12, 5),
        DateTime(2026, 12, 4, 22, 30),
      );
      expect(result, const TimeOfDay(hour: 8, minute: 0));
    });

    test('after 11 PM, tomorrow keeps the next hour (midnight)', () {
      final result = newTaskDueTime(
        DateTime(2026, 12, 5),
        DateTime(2026, 12, 4, 23, 30),
      );
      expect(result, const TimeOfDay(hour: 0, minute: 0));
    });
  });
}
