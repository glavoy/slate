import '../models/recurrence.dart';
import '../models/task.dart';
import '../providers/settings_providers.dart';
import 'date_utils.dart';

/// First occurrence date for a new or edited series: a monthly-by-weekday
/// series starts on the first matching date on/after the picked date, so the
/// first task actually follows the rule. Other types start on [picked].
DateTime firstOccurrenceOnOrAfter(
  DateTime picked,
  RecurrenceSettings settings,
) {
  final day = DateTime(picked.year, picked.month, picked.day);
  if (settings.type == RecurrenceType.monthlyWeekday && settings.rule != null) {
    return firstMonthlyWeekdayAfter(day, settings.rule!);
  }
  return day;
}

/// Next occurrence after the given one, or null when the series has ended
/// (past its end date, or [index] was already the last of its count).
DateTime? nextOccurrenceAfter(
  DateTime from,
  int index,
  RecurrenceSettings settings,
) {
  if (!settings.repeats) return null;
  final count = settings.count;
  if (count != null && index + 1 > count) return null;
  final next = nextOccurrence(from, settings.type, rule: settings.rule);
  final until = settings.until;
  if (until != null &&
      next.isAfter(DateTime(until.year, until.month, until.day))) {
    return null;
  }
  return next;
}

/// The task's next occurrence date, or null when its series has ended.
DateTime? nextOccurrenceForTask(Task task) => nextOccurrenceAfter(
  task.dueDate,
  task.occurrenceIndex,
  task.recurrenceSettings,
);

/// Base label for a repeat type and rule: "Every 2 weeks", "2nd & 4th Tue
/// monthly".
String describeRepeat(RecurrenceSettings settings) {
  if (settings.type == RecurrenceType.monthlyWeekday) {
    final rule = settings.rule;
    return rule == null
        ? 'Monthly'
        : '${_capitalize(describeMonthlyWeekdayRule(rule))} monthly';
  }
  return settings.type.label;
}

/// Chip label for a task: the repeat plus its end, e.g. "Weekly · until
/// Mar 4" or "Daily · 3 of 10".
String describeRecurrence(
  Task task, [
  DateFormatStyle style = DateFormatStyle.dayMonthShort,
]) {
  final settings = task.recurrenceSettings;
  final base = describeRepeat(settings);
  if (settings.count != null) {
    return '$base · ${task.occurrenceIndex} of ${settings.count}';
  }
  if (settings.until != null) {
    return '$base · until ${formatShortDateAs(settings.until!, style)}';
  }
  return base;
}

String _capitalize(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
