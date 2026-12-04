import 'package:flutter_test/flutter_test.dart';
import 'package:slate/models/tracker_entry.dart';
import 'package:slate/models/tracker_metric.dart';
import 'package:slate/services/data_export.dart';

void main() {
  // CSV rows end in CRLF; the BOM is added when files go into the zip, not
  // here. Timestamps are local time, so check columns after the first.
  List<List<String>> rows(String csv) => csv
      .replaceFirst('﻿', '')
      .trim()
      .split('\r\n')
      .map((line) => line.split(','))
      .toList();

  TrackerMetric metric(
    TrackerMetricKind kind, {
    List<String> fields = const [],
    String? unit,
  }) => TrackerMetric(
    id: 'm',
    userId: 'u',
    name: 'M',
    unit: unit,
    createdAt: DateTime.utc(2026),
    kind: kind,
    fieldNames: fields,
  );

  TrackerEntry entry(double value, [List<double?> extra = const []]) =>
      TrackerEntry(
        id: 'e$value',
        metricId: 'm',
        userId: 'u',
        value: value,
        recordedAt: DateTime.utc(2026, 5, 1),
        extraValues: extra,
      );

  String csv(TrackerMetric m, List<TrackerEntry> entries) =>
      buildTrackerCsv(m.toJson(), [for (final e in entries) e.toJson()]);

  test('multi metrics get one column per field', () {
    final out = rows(
      csv(
        metric(
          TrackerMetricKind.multi,
          fields: ['Systolic', 'Diastolic', 'Pulse'],
          unit: 'mmHg',
        ),
        [
          entry(128, [82, 64]),
          entry(120, [80]),
        ],
      ),
    );
    expect(out[0], [
      'recorded_at',
      'Systolic (mmHg)',
      'Diastolic (mmHg)',
      'Pulse (mmHg)',
      'note',
    ]);
    expect(out[1].skip(1), ['128', '82', '64', '']);
    expect(out[2].skip(1), ['120', '80', '', '']);
  });

  test('yes/no metrics list the days done', () {
    final out = rows(csv(metric(TrackerMetricKind.yesNo), [entry(1)]));
    expect(out[0], ['recorded_at', 'done', 'note']);
    expect(out[1].skip(1), ['yes', '']);
  });

  test('number metrics keep the single value column', () {
    final out = rows(
      csv(metric(TrackerMetricKind.number, unit: 'kg'), [entry(72.5)]),
    );
    expect(out[0], ['recorded_at', 'value (kg)', 'note']);
    expect(out[1].skip(1), ['72.5', '']);
  });
}
