import '../models/tracker_entry.dart';
import '../models/tracker_metric.dart';
import 'tracker_overview_stats.dart';

/// One labelled figure on a tracker tile.
class TrackerStat {
  const TrackerStat(this.label, this.value);

  final String label;
  final String value;

  @override
  String toString() => '$label: $value';
}

/// Whole numbers without decimals, otherwise up to two places.
String formatTrackerNumber(double v) {
  if (v == v.roundToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '');
}

/// A multi entry's numbers as "128 / 82 / 64"; blanks show as "–".
String formatTrackerValues(List<double?> values) =>
    values.map((v) => v == null ? '–' : formatTrackerNumber(v)).join(' / ');

String _withUnit(String text, String? unit) =>
    unit == null || unit.isEmpty ? text : '$text $unit';

/// How an entry reads in lists and dialogs: "72.5 kg", "128 / 82 / 64",
/// or "Done".
String formatTrackerEntry(TrackerMetric metric, TrackerEntry entry) =>
    switch (metric.kind) {
      TrackerMetricKind.yesNo => 'Done',
      TrackerMetricKind.multi => _withUnit(
        formatTrackerValues(entry.valuesFor(metric.seriesCount)),
        metric.unit,
      ),
      TrackerMetricKind.number => _withUnit(
        formatTrackerNumber(entry.value),
        metric.unit,
      ),
    };

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The four figures on a metric's tile, chosen by its kind and aggregation.
///
/// Entries are dated by their stored (UTC) date: date-only entries sit at
/// UTC midnight of the day the user picked. "Today" is [now]'s own date.
/// [formatDay] turns such a date into "Today", "Yesterday" or a date.
List<TrackerStat> buildTrackerTileStats({
  required TrackerMetric metric,
  required List<TrackerEntry> entries,
  required DateTime now,
  required String Function(DateTime date) formatDay,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final monthLabel = '${_monthNames[now.month - 1]} ${now.year}';

  switch (metric.kind) {
    case TrackerMetricKind.yesNo:
      return _yesNoStats(entries, today, monthLabel, formatDay);
    case TrackerMetricKind.multi:
      return _averageStats(
        metric,
        entries,
        today,
        monthLabel,
        formatDay,
        multi: true,
      );
    case TrackerMetricKind.number:
      if (metric.aggregation == TrackerAggregation.average) {
        return _averageStats(metric, entries, today, monthLabel, formatDay);
      }
      final stats = buildTrackerOverviewStats(entries: entries, now: now);
      String fmt(double v) => _withUnit(formatTrackerNumber(v), metric.unit);
      final last = stats.lastLoggedAt;
      return [
        TrackerStat(
          'Last logged',
          last == null
              ? '-'
              : '${formatDay(_entryDate(last))}'
                    '${stats.lastLoggedDayTotal == null ? '' : ' (${fmt(stats.lastLoggedDayTotal!)})'}',
        ),
        TrackerStat('Last 7 days', fmt(stats.lastSevenDaysTotal)),
        TrackerStat(monthLabel, fmt(stats.currentMonthTotal)),
        TrackerStat('30d avg', fmt(stats.thirtyDayAverage)),
      ];
  }
}

DateTime _entryDate(DateTime recordedAt) {
  final utc = recordedAt.toUtc();
  return DateTime(utc.year, utc.month, utc.day);
}

TrackerEntry? _latest(List<TrackerEntry> entries) {
  TrackerEntry? latest;
  for (final e in entries) {
    if (latest == null || e.recordedAt.isAfter(latest.recordedAt)) latest = e;
  }
  return latest;
}

List<TrackerStat> _yesNoStats(
  List<TrackerEntry> entries,
  DateTime today,
  String monthLabel,
  String Function(DateTime date) formatDay,
) {
  final done = {for (final e in entries) _entryDate(e.recordedAt)};
  bool doneOn(int daysAgo) =>
      done.contains(DateTime(today.year, today.month, today.day - daysAgo));

  final lastSeven = [for (var i = 0; i < 7; i++) i].where(doneOn).length;
  final thisMonth = [for (var i = 0; i < today.day; i++) i]
      .where(doneOn)
      .length;

  // A streak still counts until today ends, so start from yesterday when
  // today isn't done yet.
  var streak = 0;
  for (var i = doneOn(0) ? 0 : 1; doneOn(i); i++) {
    streak++;
  }

  final latest = done.isEmpty
      ? null
      : done.reduce((a, b) => a.isAfter(b) ? a : b);
  String days(int n) => n == 1 ? '1 day' : '$n days';
  return [
    TrackerStat('Last done', latest == null ? '-' : formatDay(latest)),
    TrackerStat('Last 7 days', '$lastSeven of 7'),
    TrackerStat(monthLabel, days(thisMonth)),
    TrackerStat('Streak', days(streak)),
  ];
}

List<TrackerStat> _averageStats(
  TrackerMetric metric,
  List<TrackerEntry> entries,
  DateTime today,
  String monthLabel,
  String Function(DateTime date) formatDay, {
  bool multi = false,
}) {
  final series = metric.seriesCount;

  String average(DateTime from) {
    final sums = List<double>.filled(series, 0);
    final counts = List<int>.filled(series, 0);
    for (final e in entries) {
      final date = _entryDate(e.recordedAt);
      if (date.isBefore(from) || date.isAfter(today)) continue;
      final values = e.valuesFor(series);
      for (var i = 0; i < series; i++) {
        final v = values[i];
        if (v == null) continue;
        sums[i] += v;
        counts[i]++;
      }
    }
    if (counts.every((c) => c == 0)) return '-';
    final averages = [
      for (var i = 0; i < series; i++)
        counts[i] == 0 ? null : sums[i] / counts[i],
    ];
    // Averages read better rounded: one decimal at most.
    final rounded = [
      for (final a in averages) a == null ? null : (a * 10).round() / 10,
    ];
    return _withUnit(formatTrackerValues(rounded), metric.unit);
  }

  final latest = _latest(entries);
  final sevenDayStart = DateTime(today.year, today.month, today.day - 6);
  final thirtyDayStart = DateTime(today.year, today.month, today.day - 29);
  final monthStart = DateTime(today.year, today.month);

  if (multi) {
    return [
      TrackerStat(
        'Latest',
        latest == null
            ? '-'
            : _withUnit(
                formatTrackerValues(latest.valuesFor(series)),
                metric.unit,
              ),
      ),
      TrackerStat(
        'Last logged',
        latest == null ? '-' : formatDay(_entryDate(latest.recordedAt)),
      ),
      TrackerStat('7-day avg', average(sevenDayStart)),
      TrackerStat('30-day avg', average(thirtyDayStart)),
    ];
  }
  return [
    TrackerStat(
      'Last logged',
      latest == null
          ? '-'
          : '${formatDay(_entryDate(latest.recordedAt))} '
                '(${_withUnit(formatTrackerNumber(latest.value), metric.unit)})',
    ),
    TrackerStat('7-day avg', average(sevenDayStart)),
    TrackerStat('$monthLabel avg', average(monthStart)),
    TrackerStat('30-day avg', average(thirtyDayStart)),
  ];
}
