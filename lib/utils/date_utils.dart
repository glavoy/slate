import 'package:flutter/material.dart';

import '../models/recurrence.dart';
import '../providers/settings_providers.dart';

bool isOverdue(DateTime dueDate, [String? dueTime]) {
  final now = DateTime.now();
  if (dueTime != null) {
    final t = parseTime(dueTime);
    final due = DateTime(
      dueDate.year,
      dueDate.month,
      dueDate.day,
      t.hour,
      t.minute,
    );
    return due.isBefore(now);
  }
  final todayMidnight = DateTime(now.year, now.month, now.day);
  final dueMidnight = DateTime(dueDate.year, dueDate.month, dueDate.day);
  return dueMidnight.isBefore(todayMidnight);
}

// Combines a date-only due date with its due time, falling back to [dayStart]
// for all-day tasks. Returns a local wall-clock instant.
DateTime resolveDueAt(DateTime dueDate, String? dueTime, TimeOfDay dayStart) {
  final t = dueTime != null ? parseTime(dueTime) : dayStart;
  return DateTime(dueDate.year, dueDate.month, dueDate.day, t.hour, t.minute);
}

/// Next date after [from] for a series repeating by [recurrence]. Does not
/// know about end conditions — see `nextOccurrenceForTask`.
DateTime nextOccurrence(
  DateTime from,
  RecurrenceType recurrence, {
  MonthlyWeekdayRule? rule,
}) {
  final day = DateTime(from.year, from.month, from.day);
  switch (recurrence) {
    case RecurrenceType.none:
      return day;
    case RecurrenceType.daily:
      return DateTime(day.year, day.month, day.day + 1);
    case RecurrenceType.weekdays:
      var next = DateTime(day.year, day.month, day.day + 1);
      while (next.weekday == DateTime.saturday ||
          next.weekday == DateTime.sunday) {
        next = DateTime(next.year, next.month, next.day + 1);
      }
      return next;
    case RecurrenceType.weekly:
      return DateTime(day.year, day.month, day.day + 7);
    case RecurrenceType.biweekly:
      return DateTime(day.year, day.month, day.day + 14);
    case RecurrenceType.monthly:
      return _addMonthsClamped(day, 1);
    case RecurrenceType.yearly:
      return _addMonthsClamped(day, 12);
    case RecurrenceType.monthlyWeekday:
      final r = rule ?? MonthlyWeekdayRule.fromDate(day);
      return firstMonthlyWeekdayAfter(
        DateTime(day.year, day.month, day.day + 1),
        r,
      );
  }
}

// Same day-of-month N months later, clamped to the month's last day
// (Jan 31 + 1 month = Feb 28/29, not Mar 3).
DateTime _addMonthsClamped(DateTime d, int months) {
  final lastDay = DateTime(d.year, d.month + months + 1, 0).day;
  return DateTime(d.year, d.month + months, d.day > lastDay ? lastDay : d.day);
}

/// The [ordinal]-th [weekday] of [year]/[month] (ordinal -1 = last), or null
/// when that month has no such day (never for 1..4 or last).
DateTime? nthWeekdayOfMonth(int year, int month, int weekday, int ordinal) {
  if (ordinal == MonthlyWeekdayRule.last) {
    final lastDay = DateTime(year, month + 1, 0);
    final back = (lastDay.weekday - weekday + 7) % 7;
    return DateTime(year, month, lastDay.day - back);
  }
  final first = DateTime(year, month, 1);
  final offset = (weekday - first.weekday + 7) % 7;
  final day = 1 + offset + (ordinal - 1) * 7;
  if (day > DateTime(year, month + 1, 0).day) return null;
  return DateTime(year, month, day);
}

/// Earliest date on or after [from] that matches [rule].
DateTime firstMonthlyWeekdayAfter(DateTime from, MonthlyWeekdayRule rule) {
  final start = DateTime(from.year, from.month, from.day);
  // A match always exists within the current or next month.
  for (var m = 0; m < 2; m++) {
    final candidates =
        rule.ordinals
            .map(
              (o) => nthWeekdayOfMonth(
                start.year,
                start.month + m,
                rule.weekday,
                o,
              ),
            )
            .whereType<DateTime>()
            .where((d) => !d.isBefore(start))
            .toList()
          ..sort();
    if (candidates.isNotEmpty) return candidates.first;
  }
  throw StateError('unreachable: no monthly weekday match');
}

const _ordinalNames = {1: '1st', 2: '2nd', 3: '3rd', 4: '4th', -1: 'last'};

String ordinalName(int ordinal) => _ordinalNames[ordinal] ?? '$ordinal';

String weekdayShortName(int weekday) => _dayAbbr[weekday - 1];

String weekdayFullName(int weekday) => _dayFull[weekday - 1];

/// "2nd & 4th Tue", "last Fri", "1st, 3rd & last Mon".
String describeMonthlyWeekdayRule(
  MonthlyWeekdayRule rule, {
  bool full = false,
}) {
  final names = rule.ordinals.map(ordinalName).toList();
  final joined = names.length == 1
      ? names.first
      : '${names.sublist(0, names.length - 1).join(', ')} & ${names.last}';
  final day = full
      ? weekdayFullName(rule.weekday)
      : weekdayShortName(rule.weekday);
  return '$joined $day';
}

/// "Mar 4" (or "Mar 4, 2028" outside the current year).
String formatShortDate(DateTime date) {
  final month = _monthAbbr[date.month - 1];
  final yearSuffix = date.year == DateTime.now().year ? '' : ', ${date.year}';
  return '$month ${date.day}$yearSuffix';
}

const _monthAbbr = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _dayAbbr = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _dayFull = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String formatDate(DateTime date) {
  final dayName = _dayAbbr[date.weekday - 1];
  final month = _monthAbbr[date.month - 1];
  final yearSuffix = date.year == DateTime.now().year ? '' : ', ${date.year}';
  return '$dayName $month ${date.day}$yearSuffix';
}

String _twoDigit(int n) => n.toString().padLeft(2, '0');

String formatDateAs(DateTime date, DateFormatStyle style) {
  switch (style) {
    case DateFormatStyle.dayMonthShort:
      return formatDate(date);
    case DateFormatStyle.medium:
      final month = _monthAbbr[date.month - 1];
      return '$month ${date.day}, ${date.year}';
    case DateFormatStyle.dmyMedium:
      final month = _monthAbbr[date.month - 1];
      return '${date.day} $month ${date.year}';
    case DateFormatStyle.dmy:
      return '${date.day}/${date.month}/${date.year}';
    case DateFormatStyle.mdy:
      return '${date.month}/${date.day}/${date.year}';
    case DateFormatStyle.iso:
      return '${date.year}-${_twoDigit(date.month)}-${_twoDigit(date.day)}';
  }
}

/// Compact date in the user's chosen [style], without the year when [date]
/// falls in the current year (or always, with [omitYear]): "Jan 5" /
/// "5 Jan" / "5/1" / "1/5" / "01-05". Used where space is tight (chart
/// axes, list rows, recurrence summaries).
String formatShortDateAs(
  DateTime date,
  DateFormatStyle style, {
  bool omitYear = false,
  DateTime? now,
}) {
  final sameYear = omitYear || date.year == (now ?? DateTime.now()).year;
  final month = _monthAbbr[date.month - 1];
  switch (style) {
    case DateFormatStyle.dayMonthShort:
    case DateFormatStyle.medium:
      return sameYear
          ? '$month ${date.day}'
          : '$month ${date.day}, ${date.year}';
    case DateFormatStyle.dmyMedium:
      return sameYear
          ? '${date.day} $month'
          : '${date.day} $month ${date.year}';
    case DateFormatStyle.dmy:
      return sameYear
          ? '${date.day}/${date.month}'
          : '${date.day}/${date.month}/${date.year}';
    case DateFormatStyle.mdy:
      return sameYear
          ? '${date.month}/${date.day}'
          : '${date.month}/${date.day}/${date.year}';
    case DateFormatStyle.iso:
      return sameYear
          ? '${_twoDigit(date.month)}-${_twoDigit(date.day)}'
          : '${date.year}-${_twoDigit(date.month)}-${_twoDigit(date.day)}';
  }
}

/// Section header for a day: "Today" / "Tomorrow" / "Yesterday", otherwise
/// the full weekday plus the date in the user's chosen [style].
String formatDateGroupHeaderAs(
  DateTime date,
  DateFormatStyle style, {
  DateTime? now,
}) {
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final target = DateTime(date.year, date.month, date.day);
  final diff = target.difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff == -1) return 'Yesterday';

  final dayName = _dayFull[date.weekday - 1];
  final dateText = style == DateFormatStyle.dayMonthShort
      ? formatDateAs(date, DateFormatStyle.medium)
      : formatDateAs(date, style);
  return '$dayName, $dateText';
}

String formatDateGroupHeader(DateTime date) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(date.year, date.month, date.day);
  final diff = target.difference(today).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Tomorrow';
  if (diff == -1) return 'Yesterday';

  final dayName = _dayFull[date.weekday - 1];
  final month = _monthAbbr[date.month - 1];
  return '$dayName, ${date.day} $month ${date.year}';
}

// Parses "HH:MM:SS" or "HH:MM" from PostgreSQL time column
TimeOfDay parseTime(String raw) {
  final parts = raw.split(':');
  return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
}

// Formats TimeOfDay to "HH:MM:00" for PostgreSQL
String timeOfDayToString(TimeOfDay t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:00';

// Formats TimeOfDay for display: "8:00 AM"
String formatTime(TimeOfDay t) {
  final hour = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
  final minute = t.minute.toString().padLeft(2, '0');
  final period = t.period == DayPeriod.am ? 'AM' : 'PM';
  return '$hour:$minute $period';
}

String formatTimeAs(TimeOfDay t, TimeFormatStyle style) {
  switch (style) {
    case TimeFormatStyle.h12:
      return formatTime(t);
    case TimeFormatStyle.h24:
      return '${_twoDigit(t.hour)}:${_twoDigit(t.minute)}';
  }
}

const defaultDueTime = TimeOfDay(hour: 8, minute: 0);

/// Default due time for a newly-created task: the next full hour after
/// `now` (e.g. 9:20am -> 10:00am, 9:00am -> 10:00am).
TimeOfDay nextHourDefaultDueTime([DateTime? now]) {
  final n = now ?? DateTime.now();
  return TimeOfDay(hour: (n.hour + 1) % 24, minute: 0);
}

/// Default time for a new task due on [dueDate]: the next full hour when it
/// is due today, otherwise 8:00 AM. After 11 PM the next hour is midnight,
/// which falls on the following day, so a task due tomorrow then defaults to
/// midnight rather than 8:00 AM.
TimeOfDay newTaskDueTime(DateTime dueDate, [DateTime? now]) {
  final n = now ?? DateTime.now();
  final today = DateUtils.dateOnly(n);
  final due = DateUtils.dateOnly(dueDate);
  if (due == today) return nextHourDefaultDueTime(n);
  if (n.hour == 23 && due == DateUtils.addDaysToDate(today, 1)) {
    return nextHourDefaultDueTime(n);
  }
  return defaultDueTime;
}
