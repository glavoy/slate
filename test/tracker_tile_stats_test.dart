import 'package:flutter_test/flutter_test.dart';
import 'package:slate/models/tracker_entry.dart';
import 'package:slate/models/tracker_metric.dart';
import 'package:slate/utils/tracker_chart_utils.dart';
import 'package:slate/utils/tracker_tile_stats.dart';

void main() {
  final now = DateTime(2026, 5, 25, 12);

  TrackerMetric metric({
    TrackerMetricKind kind = TrackerMetricKind.number,
    TrackerAggregation aggregation = TrackerAggregation.sum,
    List<String> fields = const [],
    String? unit,
  }) => TrackerMetric(
    id: 'm',
    userId: 'u',
    name: 'Metric',
    unit: unit,
    createdAt: DateTime.utc(2026),
    kind: kind,
    aggregation: aggregation,
    fieldNames: fields,
  );

  var nextId = 0;
  TrackerEntry entry(
    DateTime day,
    double value, [
    List<double?> extra = const [],
  ]) => TrackerEntry(
    id: '${nextId++}',
    metricId: 'm',
    userId: 'u',
    value: value,
    // Stored like the app stores date-only entries: UTC midnight.
    recordedAt: DateTime.utc(day.year, day.month, day.day),
    extraValues: extra,
  );

  String formatDay(DateTime d) {
    final today = DateTime(now.year, now.month, now.day);
    if (d == today) return 'Today';
    if (d == today.subtract(const Duration(days: 1))) return 'Yesterday';
    return '${d.month}/${d.day}';
  }

  List<String> stats(TrackerMetric m, List<TrackerEntry> entries) =>
      buildTrackerTileStats(
        metric: m,
        entries: entries,
        now: now,
        formatDay: formatDay,
      ).map((s) => s.toString()).toList();

  group('model JSON', () {
    test('metric reads kind, field names and aggregation from a DB row', () {
      final m = TrackerMetric.fromJson({
        'id': 'm',
        'user_id': 'u',
        'name': 'BP',
        'unit': null,
        'created_at': '2026-01-01T00:00:00Z',
        'kind': 'multi',
        'field_names': '["Systolic","Diastolic","Pulse"]',
        'aggregation': 'average',
      });
      expect(m.kind, TrackerMetricKind.multi);
      expect(m.fieldNames, ['Systolic', 'Diastolic', 'Pulse']);
      expect(m.seriesCount, 3);
      expect(m.toJson()['field_names'], '["Systolic","Diastolic","Pulse"]');
      expect(m.toJson()['kind'], 'multi');
    });

    test('rows from before metric kinds read as number + sum', () {
      final m = TrackerMetric.fromJson({
        'id': 'm',
        'user_id': 'u',
        'name': 'Water',
        'created_at': '2026-01-01T00:00:00Z',
      });
      expect(m.kind, TrackerMetricKind.number);
      expect(m.aggregation, TrackerAggregation.sum);
      expect(m.fieldNames, isEmpty);
      expect(m.seriesCount, 1);
    });

    test('unknown kind falls back to number', () {
      expect(TrackerMetricKind.fromDb('text'), TrackerMetricKind.number);
    });

    test('entry extra values round-trip, blanks as null', () {
      final e = TrackerEntry.fromJson({
        'id': 'e',
        'metric_id': 'm',
        'user_id': 'u',
        'value': 128,
        'recorded_at': '2026-05-25T00:00:00Z',
        'extra_values': '[82,null]',
      });
      expect(e.valuesFor(3), [128, 82, null]);
      expect(e.valuesFor(4), [128, 82, null, null]);
      expect(e.toJson()['extra_values'], '[82,null]');
      expect(encodeExtraValues([82.5, 70]), '[82.5,70]');
    });
  });

  group('tile stats', () {
    test('number + sum keeps the totals', () {
      expect(
        stats(metric(unit: 'L'), [
          entry(DateTime(2026, 5, 25), 1),
          entry(DateTime(2026, 5, 25), 0.5),
          entry(DateTime(2026, 5, 20), 2),
        ]),
        [
          'Last logged: Today (1.5 L)',
          'Last 7 days: 3.5 L',
          'May 2026: 3.5 L',
          '30d avg: 0.12 L',
        ],
      );
    });

    test('number + average shows the latest value and averages', () {
      expect(
        stats(metric(aggregation: TrackerAggregation.average, unit: 'kg'), [
          entry(DateTime(2026, 5, 24), 80),
          entry(DateTime(2026, 5, 20), 81),
          entry(DateTime(2026, 4, 30), 84),
        ]),
        [
          'Last logged: Yesterday (80 kg)',
          '7-day avg: 80.5 kg',
          'May 2026 avg: 80.5 kg',
          '30-day avg: 81.7 kg',
        ],
      );
    });

    test('multi shows the latest reading and per-field averages', () {
      final bp = metric(
        kind: TrackerMetricKind.multi,
        fields: ['Systolic', 'Diastolic', 'Pulse'],
      );
      expect(
        stats(bp, [
          entry(DateTime(2026, 5, 25), 130, [80, null]),
          entry(DateTime(2026, 5, 22), 120, [84, 60]),
        ]),
        [
          'Latest: 130 / 80 / –',
          'Last logged: Today',
          '7-day avg: 125 / 82 / 60',
          '30-day avg: 125 / 82 / 60',
        ],
      );
    });

    test('yes/no counts days, and a streak survives an unfinished today', () {
      final habit = metric(kind: TrackerMetricKind.yesNo);
      expect(
        stats(habit, [
          entry(DateTime(2026, 5, 24), 1),
          entry(DateTime(2026, 5, 23), 1),
          entry(DateTime(2026, 5, 22), 1),
          entry(DateTime(2026, 5, 20), 1),
          entry(DateTime(2026, 4, 30), 1),
        ]),
        [
          'Last done: Yesterday',
          'Last 7 days: 4 of 7',
          'May 2026: 4 days',
          'Streak: 3 days',
        ],
      );
      expect(stats(habit, [entry(DateTime(2026, 5, 25), 1)]), [
        'Last done: Today',
        'Last 7 days: 1 of 7',
        'May 2026: 1 day',
        'Streak: 1 day',
      ]);
      expect(stats(habit, const []).first, 'Last done: -');
    });

    test('entries read as kind-appropriate text', () {
      final bp = metric(
        kind: TrackerMetricKind.multi,
        fields: ['Sys', 'Dia'],
        unit: 'mmHg',
      );
      expect(
        formatTrackerEntry(bp, entry(DateTime(2026, 5, 1), 128, [82])),
        '128 / 82 mmHg',
      );
      expect(
        formatTrackerEntry(
          metric(kind: TrackerMetricKind.yesNo),
          entry(DateTime(2026, 5, 1), 1),
        ),
        'Done',
      );
      expect(formatTrackerNumber(72.5), '72.5');
      expect(formatTrackerNumber(72.25), '72.25');
    });
  });

  group('chart modes', () {
    final range = (
      startDate: DateTime(2026, 5, 1),
      endDate: DateTime(2026, 5, 3),
    );

    test('average leaves empty days without a value', () {
      final points = buildTrackerChartPoints(
        entries: [
          entry(DateTime(2026, 5, 1), 80),
          entry(DateTime(2026, 5, 1), 82),
          entry(DateTime(2026, 5, 3), 79),
        ],
        startDate: range.startDate,
        endDate: range.endDate,
        period: TrackerChartPeriod.daily,
        mode: TrackerChartMode.average,
      );
      expect(points.map((p) => p.values.first), [81, null, 79]);
      expect(points.map((p) => p.hasData), [true, false, true]);
    });

    test('multi averages each field separately', () {
      final points = buildTrackerChartPoints(
        entries: [
          entry(DateTime(2026, 5, 1), 120, [80, 60]),
          entry(DateTime(2026, 5, 2), 130, [90, null]),
        ],
        startDate: range.startDate,
        endDate: range.endDate,
        period: TrackerChartPeriod.weekly,
        mode: TrackerChartMode.average,
        seriesCount: 3,
      );
      expect(points.single.values, [125, 85, 60]);
    });

    test('days done counts distinct days, not entries', () {
      final points = buildTrackerChartPoints(
        entries: [
          entry(DateTime(2026, 5, 1), 1),
          entry(DateTime(2026, 5, 1), 1),
          entry(DateTime(2026, 5, 3), 1),
        ],
        startDate: range.startDate,
        endDate: range.endDate,
        period: TrackerChartPeriod.weekly,
        mode: TrackerChartMode.daysDone,
      );
      expect(points.single.values, [2]);
    });

    test('mode follows the metric', () {
      expect(trackerChartModeFor(metric()), TrackerChartMode.sum);
      expect(
        trackerChartModeFor(metric(aggregation: TrackerAggregation.average)),
        TrackerChartMode.average,
      );
      expect(
        trackerChartModeFor(metric(kind: TrackerMetricKind.multi)),
        TrackerChartMode.average,
      );
      expect(
        trackerChartModeFor(metric(kind: TrackerMetricKind.yesNo)),
        TrackerChartMode.daysDone,
      );
    });
  });
}
