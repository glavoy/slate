import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/providers/settings_providers.dart';
import 'package:slate/widgets/tracker_entry_date_picker.dart';

final _today = DateTime(2026, 8, 30);

class _DatePickerHarness extends StatefulWidget {
  final DateTime initialDate;
  final double? width;

  const _DatePickerHarness({required this.initialDate, this.width});

  @override
  State<_DatePickerHarness> createState() => _DatePickerHarnessState();
}

class _DatePickerHarnessState extends State<_DatePickerHarness> {
  late DateTime _selectedDate;

  @override
  void initState() {
    super.initState();
    _selectedDate = widget.initialDate;
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: widget.width,
          child: TrackerEntryDatePicker(
            selectedDate: _selectedDate,
            today: _today,
            dateStyle: DateFormatStyle.medium,
            onDateChanged: (date) => setState(() => _selectedDate = date),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('moves a tracker entry date to yesterday and back to today', (
    tester,
  ) async {
    await tester.pumpWidget(_DatePickerHarness(initialDate: _today));

    final next = tester.widget<IconButton>(
      find.byKey(const Key('tracker_entry_next_date')),
    );
    expect(next.onPressed, isNull);

    await tester.tap(find.byKey(const Key('tracker_entry_previous_date')));
    await tester.pump();
    expect(find.text('Yesterday'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tracker_entry_next_date')));
    await tester.pump();
    expect(find.text('Today'), findsNWidgets(2));
  });

  testWidgets('calendar selection and Today reset update the chosen date', (
    tester,
  ) async {
    await tester.pumpWidget(_DatePickerHarness(initialDate: _today));

    await tester.tap(find.byKey(const Key('tracker_entry_calendar_date')));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarDatePicker), findsOneWidget);

    await tester.tap(find.text('29').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tracker_entry_today_date')));
    await tester.pump();
    expect(find.text('Today'), findsNWidgets(2));
  });

  testWidgets('does not navigate before the earliest allowed date', (
    tester,
  ) async {
    await tester.pumpWidget(_DatePickerHarness(initialDate: DateTime(2000)));

    final previous = tester.widget<IconButton>(
      find.byKey(const Key('tracker_entry_previous_date')),
    );
    expect(previous.onPressed, isNull);
  });

  testWidgets('phone-width layout keeps the date label on one line', (
    tester,
  ) async {
    // A phone whose dialog leaves the picker 230px wide.
    tester.view.physicalSize = const Size(358, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _DatePickerHarness(initialDate: _today, width: 230),
    );

    final today = tester.widget<IconButton>(
      find.byKey(const Key('tracker_entry_today_date')),
    );
    expect(today.tooltip, 'Today');
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('tracker_entry_previous_date')));
    await tester.pump();
    final label = find.text('Yesterday');
    expect(label, findsOneWidget);
    final fontSize =
        tester.widget<Text>(label).style?.fontSize ??
        DefaultTextStyle.of(tester.element(label)).style.fontSize!;
    expect(tester.getSize(label).height, lessThan(fontSize * 2));

    await tester.tap(find.byKey(const Key('tracker_entry_today_date')));
    await tester.pump();
    expect(find.text('Today'), findsOneWidget);
  });
}
