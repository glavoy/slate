import 'package:flutter/material.dart';

import '../providers/settings_providers.dart';
import '../utils/date_utils.dart' as du;

/// Change this value to tune the tracker entry dialog's fixed date-control width.
const double trackerEntryDateControlWidth = 300;

/// Horizontal space an AlertDialog takes around its content: 40px inset
/// padding and 24px content padding on each side.
const double _dialogChromeWidth = 128;

/// A compact date selector for tracker entries.
///
/// It keeps date navigation within the range from 1 January 2000 through
/// today, matching the tracker entry date picker rules.
class TrackerEntryDatePicker extends StatelessWidget {
  final DateTime selectedDate;
  final DateTime today;
  final DateFormatStyle dateStyle;
  final ValueChanged<DateTime> onDateChanged;

  const TrackerEntryDatePicker({
    super.key,
    required this.selectedDate,
    required this.today,
    required this.dateStyle,
    required this.onDateChanged,
  });

  String _displayDate() {
    final difference = today.difference(selectedDate).inDays;
    if (difference == 0) return 'Today';
    if (difference == 1) return 'Yesterday';
    return du.formatDateAs(selectedDate, dateStyle);
  }

  @override
  Widget build(BuildContext context) {
    final firstDate = DateTime(2000);
    final canMoveBackward = selectedDate.isAfter(firstDate);
    final canMoveForward = selectedDate.isBefore(today);

    void shiftDays(int days) => onDateChanged(
      DateTime(selectedDate.year, selectedDate.month, selectedDate.day + days),
    );

    Future<void> pickFromCalendar() async {
      final picked = await showDatePicker(
        context: context,
        initialDate: selectedDate,
        firstDate: firstDate,
        lastDate: today,
      );
      if (picked != null) {
        onDateChanged(DateTime(picked.year, picked.month, picked.day));
      }
    }

    // Phone-width dialogs clamp the control below its design width; tighten
    // the buttons so the date label keeps room for one line. Decided from
    // the screen width rather than a LayoutBuilder: AlertDialog measures its
    // content's intrinsic size, which a LayoutBuilder can't report.
    final compact =
        MediaQuery.sizeOf(context).width <
        trackerEntryDateControlWidth + _dialogChromeWidth;
    final density = compact ? VisualDensity.compact : null;

    return SizedBox(
      width: trackerEntryDateControlWidth,
      child: Builder(
        builder: (context) {
          return InputDecorator(
            decoration: const InputDecoration(labelText: 'Date'),
            child: Row(
              children: [
                IconButton(
                  key: const Key('tracker_entry_previous_date'),
                  tooltip: 'Previous day',
                  visualDensity: density,
                  onPressed: canMoveBackward ? () => shiftDays(-1) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: TextButton.icon(
                    key: const Key('tracker_entry_calendar_date'),
                    style: compact
                        ? TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                          )
                        : null,
                    onPressed: pickFromCalendar,
                    icon: const Icon(Icons.calendar_today, size: 18),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(_displayDate(), maxLines: 1, softWrap: false),
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('tracker_entry_next_date'),
                  tooltip: 'Next day',
                  visualDensity: density,
                  onPressed: canMoveForward ? () => shiftDays(1) : null,
                  icon: const Icon(Icons.chevron_right),
                ),
                if (compact)
                  IconButton(
                    key: const Key('tracker_entry_today_date'),
                    tooltip: 'Today',
                    visualDensity: density,
                    onPressed: canMoveForward
                        ? () => onDateChanged(today)
                        : null,
                    icon: const Icon(Icons.today),
                  )
                else
                  TextButton(
                    key: const Key('tracker_entry_today_date'),
                    onPressed: canMoveForward
                        ? () => onDateChanged(today)
                        : null,
                    child: const Text('Today'),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
