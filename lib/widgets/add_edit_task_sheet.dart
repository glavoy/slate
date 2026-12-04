import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/task.dart';
import '../models/recurrence.dart';
import '../providers/settings_providers.dart';
import '../providers/task_providers.dart';
import '../utils/date_utils.dart' as du;
import '../utils/recurrence_utils.dart';

enum _EndMode { never, onDate, after }

class AddEditTaskSheet extends ConsumerStatefulWidget {
  final Task? task;
  final bool editAllInSeries;
  final DateTime? initialDate;

  const AddEditTaskSheet({
    super.key,
    this.task,
    this.editAllInSeries = false,
    this.initialDate,
  });

  @override
  ConsumerState<AddEditTaskSheet> createState() => _AddEditTaskSheetState();
}

class _AddEditTaskSheetState extends ConsumerState<AddEditTaskSheet> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _notesCtrl;
  late DateTime _dueDate;
  late TimeOfDay _dueTime;
  // Set once the user picks a time, so changing the date no longer replaces
  // it with the default for that day.
  bool _timePicked = false;
  late RecurrenceType _recurrence;
  // Custom (monthly by weekday) rule being edited.
  late int _ruleWeekday;
  late Set<int> _ruleOrdinals;
  // Series end condition.
  late _EndMode _endMode;
  late DateTime _until;
  late final TextEditingController _countCtrl;
  bool _saving = false;

  bool get _isNew => widget.task == null;
  bool get _isEditAll => widget.editAllInSeries;

  @override
  void initState() {
    super.initState();
    final t = widget.task;
    _titleCtrl = TextEditingController(text: t?.title ?? '');
    _notesCtrl = TextEditingController(text: t?.notes ?? '');
    final now = DateTime.now();
    _dueDate = t?.dueDate ?? widget.initialDate ?? now;
    // After 11 PM the next hour is midnight, which is tomorrow.
    if (_isNew && now.hour == 23 && DateUtils.isSameDay(_dueDate, now)) {
      _dueDate = DateUtils.addDaysToDate(_dueDate, 1);
    }
    _dueTime = t?.dueTime != null
        ? du.parseTime(t!.dueTime!)
        : du.newTaskDueTime(_dueDate, now);
    _recurrence = t?.recurrence ?? RecurrenceType.none;
    final rule = t?.monthlyWeekdayRule ?? MonthlyWeekdayRule.fromDate(_dueDate);
    _ruleWeekday = rule.weekday;
    _ruleOrdinals = rule.ordinals.toSet();
    _endMode = t?.recurrenceCount != null
        ? _EndMode.after
        : t?.recurrenceUntil != null
        ? _EndMode.onDate
        : _EndMode.never;
    _until =
        t?.recurrenceUntil ??
        DateTime(_dueDate.year, _dueDate.month + 3, _dueDate.day);
    _countCtrl = TextEditingController(text: '${t?.recurrenceCount ?? 10}');
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _notesCtrl.dispose();
    _countCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null) return;
    setState(() {
      _dueDate = picked;
      // A new task follows the default for its day until a time is chosen.
      if (_isNew && !_timePicked) _dueTime = du.newTaskDueTime(picked);
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _dueTime,
    );
    if (picked == null) return;
    setState(() {
      _dueTime = picked;
      _timePicked = true;
    });
  }

  Future<void> _pickUntil() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _until,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _until = picked);
  }

  void _onRecurrenceChanged(RecurrenceType? value) {
    if (value == null) return;
    setState(() {
      if (value == RecurrenceType.monthlyWeekday &&
          _recurrence != RecurrenceType.monthlyWeekday) {
        // Start from the due date's own weekday and week of the month.
        final rule = MonthlyWeekdayRule.fromDate(_dueDate);
        _ruleWeekday = rule.weekday;
        _ruleOrdinals = rule.ordinals.toSet();
      }
      _recurrence = value;
    });
  }

  int? get _parsedCount {
    final n = int.tryParse(_countCtrl.text.trim());
    return n != null && n >= 1 && n <= 999 ? n : null;
  }

  RecurrenceSettings get _settings {
    if (_recurrence == RecurrenceType.none) return RecurrenceSettings.none;
    return RecurrenceSettings(
      type: _recurrence,
      rule: _recurrence == RecurrenceType.monthlyWeekday
          ? MonthlyWeekdayRule(
              weekday: _ruleWeekday,
              ordinals: _ruleOrdinals.toList(),
            )
          : null,
      until: _endMode == _EndMode.onDate ? _until : null,
      count: _endMode == _EndMode.after ? _parsedCount : null,
    );
  }

  // The date the (first) occurrence will land on once the rule is applied.
  DateTime get _effectiveDueDate => firstOccurrenceOnOrAfter(
    _isEditAll ? widget.task!.dueDate : _dueDate,
    _settings,
  );

  String? get _endError {
    if (_recurrence == RecurrenceType.none) return null;
    if (_endMode == _EndMode.after && _parsedCount == null) {
      return 'Enter a number from 1 to 999';
    }
    if (_endMode == _EndMode.onDate &&
        DateUtils.dateOnly(_until).isBefore(_effectiveDueDate)) {
      return 'End date is before the first occurrence';
    }
    return null;
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty || _endError != null) return;
    final recurrence = _settings;
    final notes = _notesCtrl.text.trim().isEmpty
        ? null
        : _notesCtrl.text.trim();

    setState(() => _saving = true);
    try {
      final notifier = ref.read(taskListProvider.notifier);

      if (_isNew) {
        await notifier.add(
          title: title,
          dueDate: _dueDate,
          dueTime: _dueTime,
          notes: notes,
          recurrence: recurrence,
        );
      } else if (_isEditAll) {
        await notifier.editAllInSeries(
          seriesId: widget.task!.seriesId!,
          title: title,
          dueTime: _dueTime,
          notes: notes,
          recurrence: recurrence,
        );
      } else {
        await notifier.editTask(
          taskId: widget.task!.id,
          title: title,
          dueDate: _dueDate,
          dueTime: _dueTime,
          notes: notes,
          recurrence: recurrence,
        );
      }

      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    final timeStyle = ref.watch(timeFormatNotifierProvider);

    String sheetTitle;
    if (_isNew) {
      sheetTitle = 'New Task';
    } else if (_isEditAll) {
      sheetTitle = 'Edit All in Series';
    } else {
      sheetTitle = 'Edit Task';
    }

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 16,
        bottom:
            MediaQuery.of(context).viewInsets.bottom +
            MediaQuery.of(context).viewPadding.bottom +
            16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            sheetTitle,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          if (_isEditAll) ...[
            const SizedBox(height: 4),
            Text(
              'Updates title, time, notes, repeat, and end for all remaining tasks in this series.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _titleCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Title',
              border: OutlineInputBorder(),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
            onSubmitted: (_) => _save(),
          ),
          if (!_isEditAll) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today, size: 16),
                    label: Text(
                      du.formatDateAs(_dueDate, dateStyle),
                      style: const TextStyle(fontSize: 13),
                    ),
                    style: OutlinedButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: OutlinedButton.icon(
                    onPressed: _pickTime,
                    icon: const Icon(Icons.access_time, size: 16),
                    label: Text(
                      du.formatTimeAs(_dueTime, timeStyle),
                      style: const TextStyle(fontSize: 13),
                    ),
                    style: OutlinedButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (_isEditAll) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _pickTime,
              icon: const Icon(Icons.access_time, size: 16),
              label: Text(
                du.formatTimeAs(_dueTime, timeStyle),
                style: const TextStyle(fontSize: 13),
              ),
              style: OutlinedButton.styleFrom(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _notesCtrl,
            maxLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Notes (optional)',
              border: OutlineInputBorder(),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<RecurrenceType>(
            initialValue: _recurrence,
            decoration: const InputDecoration(
              labelText: 'Repeats',
              border: OutlineInputBorder(),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
            items: RecurrenceType.values
                .map((r) => DropdownMenuItem(value: r, child: Text(r.label)))
                .toList(),
            onChanged: _onRecurrenceChanged,
          ),
          if (_recurrence == RecurrenceType.monthlyWeekday) ...[
            const SizedBox(height: 10),
            _buildCustomRule(theme, dateStyle),
          ],
          if (_recurrence != RecurrenceType.none) ...[
            const SizedBox(height: 10),
            _buildEnds(theme, dateStyle),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _saving || _endError != null ? null : _save,
            child: _saving
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(_isNew ? 'Add Task' : 'Save Changes'),
          ),
        ],
      ),
    );
  }

  Widget _buildCustomRule(ThemeData theme, DateFormatStyle dateStyle) {
    final rule = MonthlyWeekdayRule(
      weekday: _ruleWeekday,
      ordinals: _ruleOrdinals.toList(),
    );
    final first = _effectiveDueDate;
    final picked = _isEditAll ? widget.task!.dueDate : _dueDate;
    final moved = !DateUtils.isSameDay(first, picked);
    final hintStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final ordinal in const [1, 2, 3, 4, MonthlyWeekdayRule.last])
              FilterChip(
                label: Text(
                  ordinal == MonthlyWeekdayRule.last
                      ? 'Last'
                      : du.ordinalName(ordinal),
                ),
                selected: _ruleOrdinals.contains(ordinal),
                visualDensity: VisualDensity.compact,
                onSelected: (selected) => setState(() {
                  if (selected) {
                    _ruleOrdinals.add(ordinal);
                  } else if (_ruleOrdinals.length > 1) {
                    _ruleOrdinals.remove(ordinal);
                  }
                }),
              ),
          ],
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          initialValue: _ruleWeekday,
          decoration: const InputDecoration(
            labelText: 'Day of the week',
            border: OutlineInputBorder(),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
          items: [
            for (var d = DateTime.monday; d <= DateTime.sunday; d++)
              DropdownMenuItem(value: d, child: Text(du.weekdayFullName(d))),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _ruleWeekday = v);
          },
        ),
        const SizedBox(height: 6),
        Text(
          'Repeats on the ${du.describeMonthlyWeekdayRule(rule, full: true)} '
          'of each month'
          '${moved ? '. ${_isEditAll ? 'Next' : 'First'}: ${du.formatDateAs(first, dateStyle)}' : ''}',
          style: hintStyle,
        ),
      ],
    );
  }

  Widget _buildEnds(ThemeData theme, DateFormatStyle dateStyle) {
    final error = _endError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Ends', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        SegmentedButton<_EndMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: _EndMode.never, label: Text('Never')),
            ButtonSegment(value: _EndMode.onDate, label: Text('On date')),
            ButtonSegment(value: _EndMode.after, label: Text('After')),
          ],
          selected: {_endMode},
          onSelectionChanged: (s) => setState(() => _endMode = s.first),
        ),
        if (_endMode == _EndMode.onDate) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _pickUntil,
            icon: const Icon(Icons.event, size: 16),
            label: Text(
              du.formatDateAs(_until, dateStyle),
              style: const TextStyle(fontSize: 13),
            ),
            style: OutlinedButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            ),
          ),
        ],
        if (_endMode == _EndMode.after) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _countCtrl,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Occurrences',
              helperText: _isNew
                  ? null
                  : 'Total in the series, counting this one as '
                        '#${widget.task!.occurrenceIndex}',
              border: OutlineInputBorder(),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        if (error != null) ...[
          const SizedBox(height: 6),
          Text(
            error,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }
}
