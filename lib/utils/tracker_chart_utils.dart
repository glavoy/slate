import '../models/tracker_entry.dart';
import '../models/tracker_metric.dart';

enum TrackerChartPeriod { daily, weekly, monthly, yearly }

/// How entries in one chart bucket (day, week, month, year) combine.
enum TrackerChartMode {
  /// Add values up; empty buckets are zero (water, steps).
  sum,

  /// Average each series; empty buckets have no value (weight, BP).
  average,

  /// Count the distinct days with an entry (yes/no habits).
  daysDone,
}

TrackerChartMode trackerChartModeFor(TrackerMetric metric) =>
    switch (metric.kind) {
      TrackerMetricKind.yesNo => TrackerChartMode.daysDone,
      TrackerMetricKind.multi => TrackerChartMode.average,
      TrackerMetricKind.number =>
        metric.aggregation == TrackerAggregation.average
            ? TrackerChartMode.average
            : TrackerChartMode.sum,
    };

class TrackerChartPoint {
  final DateTime start;
  final DateTime end;

  /// One value per series (one series unless the metric is multi-number).
  /// Null where a bucket has no data to average.
  final List<double?> values;

  /// How many entries fell in this bucket.
  final int entryCount;

  const TrackerChartPoint({
    required this.start,
    required this.end,
    required this.values,
    this.entryCount = 0,
  });

  /// The first series' value, with no data as zero.
  double get value => values.first ?? 0;

  bool get hasData => entryCount > 0;
}

List<TrackerChartPoint> buildTrackerChartPoints({
  required List<TrackerEntry> entries,
  required DateTime startDate,
  required DateTime endDate,
  required TrackerChartPeriod period,
  TrackerChartMode mode = TrackerChartMode.sum,
  int seriesCount = 1,
}) {
  final normalizedStart = _dateOnly(startDate);
  final normalizedEnd = _dateOnly(endDate);
  final rangeStart = normalizedStart.isAfter(normalizedEnd)
      ? normalizedEnd
      : normalizedStart;
  final rangeEnd = normalizedStart.isAfter(normalizedEnd)
      ? normalizedStart
      : normalizedEnd;

  final bucketStarts = <DateTime>[];
  var cursor = _bucketStart(rangeStart, period);
  while (!cursor.isAfter(rangeEnd)) {
    bucketStarts.add(cursor);
    cursor = _nextBucketStart(cursor, period);
  }

  final buckets = <DateTime, _Bucket>{
    for (final start in bucketStarts) start: _Bucket(seriesCount),
  };

  for (final entry in entries) {
    final recorded = _dateOnly(entry.recordedAt);
    if (recorded.isBefore(rangeStart) || recorded.isAfter(rangeEnd)) {
      continue;
    }

    final bucket = buckets[_bucketStart(recorded, period)];
    if (bucket == null) continue;
    bucket.entryCount++;
    bucket.days.add(recorded);
    final values = entry.valuesFor(seriesCount);
    for (var i = 0; i < seriesCount; i++) {
      final v = values[i];
      if (v == null) continue;
      bucket.sums[i] += v;
      bucket.counts[i]++;
    }
  }

  return bucketStarts.map((start) {
    final naturalEnd = _nextBucketStart(
      start,
      period,
    ).subtract(const Duration(days: 1));
    final bucket = buckets[start]!;
    final List<double?> values = switch (mode) {
      TrackerChartMode.sum => bucket.sums,
      TrackerChartMode.average => [
        for (var i = 0; i < seriesCount; i++)
          bucket.counts[i] == 0 ? null : bucket.sums[i] / bucket.counts[i],
      ],
      TrackerChartMode.daysDone => [bucket.days.length.toDouble()],
    };
    return TrackerChartPoint(
      start: start.isBefore(rangeStart) ? rangeStart : start,
      end: naturalEnd.isAfter(rangeEnd) ? rangeEnd : naturalEnd,
      values: values,
      entryCount: bucket.entryCount,
    );
  }).toList();
}

class _Bucket {
  _Bucket(int seriesCount)
    : sums = List.filled(seriesCount, 0),
      counts = List.filled(seriesCount, 0);

  final List<double> sums;
  final List<int> counts;
  final days = <DateTime>{};
  int entryCount = 0;
}

DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

DateTime _bucketStart(DateTime date, TrackerChartPeriod period) {
  switch (period) {
    case TrackerChartPeriod.daily:
      return _dateOnly(date);
    case TrackerChartPeriod.weekly:
      return DateTime(date.year, date.month, date.day - date.weekday + 1);
    case TrackerChartPeriod.monthly:
      return DateTime(date.year, date.month);
    case TrackerChartPeriod.yearly:
      return DateTime(date.year);
  }
}

DateTime _nextBucketStart(DateTime start, TrackerChartPeriod period) {
  switch (period) {
    case TrackerChartPeriod.daily:
      return DateTime(start.year, start.month, start.day + 1);
    case TrackerChartPeriod.weekly:
      return DateTime(start.year, start.month, start.day + 7);
    case TrackerChartPeriod.monthly:
      return DateTime(start.year, start.month + 1);
    case TrackerChartPeriod.yearly:
      return DateTime(start.year + 1);
  }
}
