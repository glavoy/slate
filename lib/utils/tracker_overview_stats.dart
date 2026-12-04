import '../models/tracker_entry.dart';

class TrackerOverviewStats {
  final DateTime? lastLoggedAt;

  /// Sum of all entries on the (UTC) date of [lastLoggedAt], or null when
  /// there are no entries. Matches the per-day bars on the chart.
  final double? lastLoggedDayTotal;
  final double lastSevenDaysTotal;
  final double currentMonthTotal;
  final double thirtyDayAverage;

  const TrackerOverviewStats({
    required this.lastLoggedAt,
    this.lastLoggedDayTotal,
    required this.lastSevenDaysTotal,
    required this.currentMonthTotal,
    required this.thirtyDayAverage,
  });
}

TrackerOverviewStats buildTrackerOverviewStats({
  required List<TrackerEntry> entries,
  required DateTime now,
}) {
  // Entries are dated by their stored (UTC) date components: date-only
  // entries sit at UTC midnight of the day the user picked. "Today" is the
  // user's own calendar date, i.e. [now]'s components.
  final today = _dateOnly(now);
  final sevenDayStart = today.subtract(const Duration(days: 6));
  final thirtyDayStart = today.subtract(const Duration(days: 29));
  final monthStart = DateTime(today.year, today.month);

  DateTime? lastLoggedAt;
  var lastSevenDaysTotal = 0.0;
  var currentMonthTotal = 0.0;
  var thirtyDayTotal = 0.0;

  for (final entry in entries) {
    // entry.recordedAt is UTC; strip the time component to get the UTC date.
    final recordedDate = _dateOnly(entry.recordedAt);

    if (lastLoggedAt == null || entry.recordedAt.isAfter(lastLoggedAt)) {
      lastLoggedAt = entry.recordedAt;
    }

    if (!recordedDate.isBefore(sevenDayStart) && !recordedDate.isAfter(today)) {
      lastSevenDaysTotal += entry.value;
    }
    if (!recordedDate.isBefore(monthStart) && !recordedDate.isAfter(today)) {
      currentMonthTotal += entry.value;
    }
    if (!recordedDate.isBefore(thirtyDayStart) &&
        !recordedDate.isAfter(today)) {
      thirtyDayTotal += entry.value;
    }
  }

  double? lastLoggedDayTotal;
  if (lastLoggedAt != null) {
    final lastDate = _dateOnly(lastLoggedAt);
    lastLoggedDayTotal = 0;
    for (final entry in entries) {
      if (_dateOnly(entry.recordedAt) == lastDate) {
        lastLoggedDayTotal = lastLoggedDayTotal! + entry.value;
      }
    }
  }

  return TrackerOverviewStats(
    lastLoggedAt: lastLoggedAt,
    lastLoggedDayTotal: lastLoggedDayTotal,
    lastSevenDaysTotal: lastSevenDaysTotal,
    currentMonthTotal: currentMonthTotal,
    thirtyDayAverage: thirtyDayTotal / 30,
  );
}

DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);
