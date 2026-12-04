import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/models/tracker_entry.dart';
import 'package:slate/models/tracker_metric.dart';
import 'package:slate/providers/tracker_providers.dart';
import 'package:slate/screens/tracker_metric_screen.dart';
import 'package:slate/screens/tracker_screen.dart';
import 'package:slate/widgets/tracker_metric_dialog.dart';

final _today = DateTime.now();
DateTime _daysAgo(int n) =>
    DateTime.utc(_today.year, _today.month, _today.day - n);

final _water = TrackerMetric(
  id: 'water',
  userId: 'u',
  name: 'Water',
  unit: 'L',
  createdAt: DateTime.utc(2026),
);
final _bp = TrackerMetric(
  id: 'bp',
  userId: 'u',
  name: 'Blood pressure',
  createdAt: DateTime.utc(2026),
  kind: TrackerMetricKind.multi,
  fieldNames: const ['Systolic', 'Diastolic', 'Pulse'],
  aggregation: TrackerAggregation.average,
);
final _habit = TrackerMetric(
  id: 'habit',
  userId: 'u',
  name: 'Meditated',
  createdAt: DateTime.utc(2026),
  kind: TrackerMetricKind.yesNo,
);

TrackerEntry _entry(
  String metricId,
  int daysAgo,
  double value, [
  List<double?> extra = const [],
]) => TrackerEntry(
  id: '$metricId-$daysAgo-$value',
  metricId: metricId,
  userId: 'u',
  value: value,
  recordedAt: _daysAgo(daysAgo),
  extraValues: extra,
);

final _entries = {
  'water': [_entry('water', 0, 2), _entry('water', 3, 1.5)],
  'bp': [
    _entry('bp', 0, 128, [82, 64]),
    _entry('bp', 2, 124, [80, null]),
    _entry('bp', 9, 135, [88, 70]),
  ],
  'habit': [_entry('habit', 1, 1), _entry('habit', 2, 1)],
};

class _FakeMetrics extends TrackerMetrics {
  @override
  Future<List<TrackerMetric>> build() async => [_water, _bp, _habit];
}

final _doneCalls = <(String, bool)>[];

class _FakeEntries extends TrackerEntries {
  @override
  Future<List<TrackerEntry>> build(String metricId) async =>
      _entries[metricId] ?? const [];

  @override
  Future<void> setDone(DateTime date, bool done) async {
    _doneCalls.add((metricId, done));
  }
}

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        trackerMetricsProvider.overrideWith(_FakeMetrics.new),
        trackerEntriesProvider.overrideWith(_FakeEntries.new),
      ],
      child: MaterialApp(home: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(_doneCalls.clear);

  testWidgets('tiles show stats for each kind, and habits tick off today', (
    tester,
  ) async {
    await _pump(tester, const TrackerScreen());

    expect(find.text('Today (2 L)'), findsOneWidget);
    expect(find.text('Latest'), findsOneWidget);
    expect(find.text('128 / 82 / 64'), findsOneWidget);
    expect(find.text('Last done'), findsOneWidget);
    expect(find.text('Streak'), findsOneWidget);
    expect(find.text('2 days'), findsWidgets);

    await tester.tap(find.byTooltip('Mark done today'));
    await tester.pump();
    expect(_doneCalls, [('habit', true)]);
  });

  testWidgets('multi metric screen: legend, averages and per-field dialog', (
    tester,
  ) async {
    await _pump(tester, TrackerMetricScreen(metric: _bp));

    for (final name in ['Systolic', 'Diastolic', 'Pulse']) {
      expect(find.text(name), findsOneWidget, reason: 'legend $name');
    }
    expect(find.textContaining('Daily averages'), findsOneWidget);
    expect(find.text('128 / 82 / 64'), findsOneWidget);
    expect(find.text('124 / 80 / –'), findsOneWidget);

    // Bar view draws one rod per field without errors.
    await tester.tap(find.text('Bar'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Log a value'));
    await tester.pumpAndSettle();
    expect(find.text('Systolic'), findsNWidgets(2));
    expect(find.text('Diastolic (optional)'), findsOneWidget);
    expect(find.text('Pulse (optional)'), findsOneWidget);
  });

  testWidgets('yes/no metric screen counts days done and has no value field', (
    tester,
  ) async {
    await _pump(tester, TrackerMetricScreen(metric: _habit));

    expect(find.textContaining('Days done'), findsOneWidget);
    expect(find.text('Done'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Mark a day done'));
    await tester.pumpAndSettle();
    expect(find.text('Meditated: mark a day done'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Value'), findsNothing);
  });

  testWidgets('metric dialog: the blood pressure preset fills the form', (
    tester,
  ) async {
    TrackerMetricDraft? draft;
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            draft = await showDialog<TrackerMetricDraft>(
              context: context,
              builder: (_) => const TrackerMetricDialog(),
            );
          },
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ActionChip, 'Blood pressure'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, 'Systolic'), findsOneWidget);

    // Remove Pulse, then create.
    await tester.tap(find.byTooltip('Remove field').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(draft!.name, 'Blood pressure');
    expect(draft!.kind, TrackerMetricKind.multi);
    expect(draft!.fieldNames, ['Systolic', 'Diastolic']);
    expect(draft!.aggregation, TrackerAggregation.average);
  });

  testWidgets('editing keeps the kind and existing fields', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<TrackerMetricDraft>(
            context: context,
            builder: (_) => TrackerMetricDialog(existing: _bp),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.textContaining("can't be changed"), findsOneWidget);
    expect(find.byType(SegmentedButton<TrackerMetricKind>), findsNothing);
    // Fields that hold data can't be removed.
    expect(find.byTooltip('Remove field'), findsNothing);
    expect(find.text('Add field'), findsOneWidget);
  });
}
