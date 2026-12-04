import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/tracker_entry.dart';
import '../models/tracker_metric.dart';
import '../providers/settings_providers.dart';
import '../providers/tracker_providers.dart';
import '../services/data_export.dart' show buildTrackerCsv;
import '../utils/tracker_chart_utils.dart';
import '../utils/tracker_tile_stats.dart';
import '../utils/date_utils.dart' as du;
import '../widgets/tracker_entry_date_picker.dart';
import '../widgets/tracker_metric_dialog.dart';

class TrackerMetricScreen extends ConsumerStatefulWidget {
  final TrackerMetric metric;
  const TrackerMetricScreen({super.key, required this.metric});

  @override
  ConsumerState<TrackerMetricScreen> createState() =>
      _TrackerMetricScreenState();
}

class _TrackerMetricScreenState extends ConsumerState<TrackerMetricScreen> {
  /// The live metric, so edits (name, unit, fields, Sum/Average) show
  /// straight away. Falls back to the one this screen was opened with.
  TrackerMetric get metric {
    final metrics = ref.read(trackerMetricsProvider).value;
    if (metrics == null) return widget.metric;
    for (final m in metrics) {
      if (m.id == widget.metric.id) return m;
    }
    return widget.metric;
  }

  TrackerChartMode get _chartMode => trackerChartModeFor(metric);

  late TrackerChartType _chartType;
  TrackerChartPeriod _chartPeriod = TrackerChartPeriod.daily;
  late DateTime _chartStartDate;
  late DateTime _chartEndDate;
  bool _chartExpanded = true;

  @override
  void initState() {
    super.initState();
    // Averages (weight, BP) read best as lines; totals and habits as bars.
    _chartType = trackerChartModeFor(widget.metric) == TrackerChartMode.average
        ? TrackerChartType.line
        : TrackerChartType.bar;
    final today = DateTime.now();
    _chartEndDate = DateTime(today.year, today.month, today.day);
    _chartStartDate = _chartEndDate.subtract(const Duration(days: 29));
  }

  String _formatValue(double v) => formatTrackerNumber(v);

  String _formatDate(DateTime date, DateFormatStyle dateStyle) =>
      du.formatDateAs(date, dateStyle);

  void _setChartPeriod(TrackerChartPeriod period, List<TrackerEntry> entries) {
    setState(() {
      _chartPeriod = period;
      final range = _defaultRangeForPeriod(period, entries);
      _chartStartDate = range.start;
      _chartEndDate = range.end;
    });
  }

  _ChartDateRange _defaultRangeForPeriod(
    TrackerChartPeriod period,
    List<TrackerEntry> entries,
  ) {
    final today = _dateOnly(DateTime.now());
    final entryDates = entries.map((entry) => _dateOnly(entry.recordedAt));
    final earliestEntry = entryDates.isEmpty
        ? today
        : entryDates.reduce((a, b) => a.isBefore(b) ? a : b);

    switch (period) {
      case TrackerChartPeriod.daily:
        return _ChartDateRange(
          start: today.subtract(const Duration(days: 29)),
          end: today,
        );
      case TrackerChartPeriod.weekly:
        return _ChartDateRange(
          start: _weekStart(today).subtract(const Duration(days: 7 * 11)),
          end: _weekEnd(today),
        );
      case TrackerChartPeriod.monthly:
        return _ChartDateRange(
          start: DateTime(today.year - 1, today.month),
          end: _monthEnd(today),
        );
      case TrackerChartPeriod.yearly:
        return _ChartDateRange(
          start: DateTime(earliestEntry.year),
          end: DateTime(today.year, 12, 31),
        );
    }
  }

  Future<void> _pickChartDate({required bool isStart}) async {
    final current = isStart ? _chartStartDate : _chartEndDate;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2000),
      lastDate: today,
    );
    if (picked == null) return;

    final normalized = DateTime(picked.year, picked.month, picked.day);
    setState(() {
      if (isStart) {
        _chartStartDate = normalized;
        if (_chartStartDate.isAfter(_chartEndDate)) {
          _chartEndDate = _chartStartDate;
        }
      } else {
        _chartEndDate = normalized;
        if (_chartEndDate.isBefore(_chartStartDate)) {
          _chartStartDate = _chartEndDate;
        }
      }
    });
  }

  String _formatRecorded(DateTime dt, DateFormatStyle dateStyle) {
    final recordedDate = DateTime(dt.year, dt.month, dt.day);
    return du.formatDateAs(recordedDate, dateStyle);
  }

  Future<void> _showEntryDialog(
    BuildContext context, {
    TrackerEntry? existing,
  }) async {
    final metric = this.metric;
    final isYesNo = metric.kind == TrackerMetricKind.yesNo;
    final fieldCount = isYesNo ? 0 : metric.seriesCount;
    final existingValues = existing?.valuesFor(fieldCount) ?? const [];
    final valueControllers = [
      for (var i = 0; i < fieldCount; i++)
        TextEditingController(
          text: i < existingValues.length && existingValues[i] != null
              ? _formatValue(existingValues[i]!)
              : '',
        ),
    ];
    final noteController = TextEditingController(text: existing?.note ?? '');
    final formKey = GlobalKey<FormState>();

    final now = DateTime.now();
    final existingDt = existing?.recordedAt.toLocal();
    final existingUtc = existing?.recordedAt;
    final hasExistingTime =
        existingDt != null && (existingDt.hour != 0 || existingDt.minute != 0);

    // Use UTC components for the date so it matches what _formatRecorded displays.
    DateTime selectedDate = existingUtc != null
        ? DateTime(existingUtc.year, existingUtc.month, existingUtc.day)
        : DateTime(now.year, now.month, now.day);
    TimeOfDay? selectedTime = hasExistingTime
        ? TimeOfDay.fromDateTime(existingDt)
        : null;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final dateStyle = ref.read(dateFormatNotifierProvider);

          return AlertDialog(
            title: Text(
              existing != null
                  ? 'Edit entry'
                  : isYesNo
                  ? '${metric.name}: mark a day done'
                  : 'Log ${metric.name}',
            ),
            // Value fields match the date control's width; scrollable so
            // a three-field entry still fits on a small phone.
            scrollable: true,
            content: SizedBox(
              width: trackerEntryDateControlWidth,
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < fieldCount; i++) ...[
                      if (i > 0) const SizedBox(height: 8),
                      TextFormField(
                        controller: valueControllers[i],
                        autofocus: existing == null && i == 0,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp(r'[0-9.\-]'),
                          ),
                        ],
                        decoration: InputDecoration(
                          labelText: metric.kind == TrackerMetricKind.multi
                              ? '${metric.fieldNames[i]}${i == 0 ? '' : ' (optional)'}'
                              : 'Value',
                          suffixText: metric.unit,
                        ),
                        validator: (v) {
                          if ((v ?? '').isEmpty)
                            return i == 0 ? 'Required' : null;
                          if (double.tryParse(v!) == null)
                            return 'Not a number';
                          return null;
                        },
                      ),
                    ],
                    if (fieldCount > 0) const SizedBox(height: 12),
                    TrackerEntryDatePicker(
                      selectedDate: selectedDate,
                      today: DateTime(now.year, now.month, now.day),
                      dateStyle: dateStyle,
                      onDateChanged: (date) =>
                          setState(() => selectedDate = date),
                    ),
                    const SizedBox(height: 4),
                    // Time toggle
                    Row(
                      children: [
                        Text(
                          'Add time',
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                        Switch(
                          value: selectedTime != null,
                          onChanged: (on) async {
                            if (on) {
                              final picked = await showTimePicker(
                                context: ctx,
                                initialTime: TimeOfDay.now(),
                              );
                              setState(() => selectedTime = picked);
                            } else {
                              setState(() => selectedTime = null);
                            }
                          },
                        ),
                        if (selectedTime != null)
                          TextButton(
                            onPressed: () async {
                              final picked = await showTimePicker(
                                context: ctx,
                                initialTime: selectedTime!,
                              );
                              if (picked != null) {
                                setState(() => selectedTime = picked);
                              }
                            },
                            child: Text(selectedTime!.format(ctx)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    TextFormField(
                      controller: noteController,
                      decoration: const InputDecoration(
                        labelText: 'Note (optional)',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (formKey.currentState!.validate()) {
                    Navigator.of(ctx).pop(true);
                  }
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true) {
      // For date-only entries store UTC midnight so that UTC date == the date
      // the user picked regardless of device timezone.  For entries with an
      // explicit time, convert the local datetime to UTC normally.
      final recordedAt = selectedTime == null
          ? DateTime.utc(
              selectedDate.year,
              selectedDate.month,
              selectedDate.day,
            )
          : DateTime(
              selectedDate.year,
              selectedDate.month,
              selectedDate.day,
              selectedTime!.hour,
              selectedTime!.minute,
            );
      final values = [
        for (final c in valueControllers)
          c.text.isEmpty ? null : double.parse(c.text),
      ];
      final value = isYesNo ? 1.0 : values.first!;
      final extraValues = values.skip(1).toList();
      final note = noteController.text.trim().isEmpty
          ? null
          : noteController.text.trim();
      final notifier = ref.read(trackerEntriesProvider(metric.id).notifier);

      if (existing != null) {
        await notifier.editEntry(
          existing.id,
          value: value,
          extraValues: extraValues,
          note: note,
          clearNote: note == null && existing.note != null,
          recordedAt: recordedAt,
        );
      } else {
        await notifier.add(
          value: value,
          extraValues: extraValues,
          note: note,
          recordedAt: recordedAt,
        );
      }
    }
  }

  Future<void> _deleteEntry(BuildContext context, TrackerEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete entry?'),
        content: Text(
          metric.kind == TrackerMetricKind.yesNo
              ? 'Remove the entry for ${_formatRecorded(entry.recordedAt, ref.read(dateFormatNotifierProvider))}?'
              : 'Remove ${formatTrackerEntry(metric, entry)}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref
          .read(trackerEntriesProvider(metric.id).notifier)
          .delete(entry.id);
    }
  }

  Future<void> _confirmDeleteMetric(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${metric.name}?'),
        content: const Text(
          'This will remove the metric and all its logged entries.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await ref.read(trackerMetricsProvider.notifier).delete(metric.id);
      if (context.mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _exportCsv(
    BuildContext context,
    List<TrackerEntry> entries,
  ) async {
    final csvContent = buildTrackerCsv(metric.toJson(), [
      for (final e in entries) e.toJson(),
    ]);
    final safeName = metric.name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');

    if (Platform.isMacOS) {
      final location = await getSaveLocation(
        suggestedName: '${safeName}_export.csv',
        acceptedTypeGroups: [
          const XTypeGroup(label: 'CSV', extensions: ['csv']),
        ],
      );
      if (location == null) return;
      await File(location.path).writeAsString(csvContent);
    } else {
      final dir = await getTemporaryDirectory();
      await dir.create(recursive: true);
      final file = File('${dir.path}/${safeName}_export.csv');
      await file.writeAsString(csvContent);
      if (!context.mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/csv')],
          subject: '${metric.name} export',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    ref.watch(trackerMetricsProvider);
    final metric = this.metric;
    final asyncEntries = ref.watch(trackerEntriesProvider(metric.id));
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    final seriesNames = metric.kind == TrackerMetricKind.multi
        ? metric.fieldNames
        : const <String>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(metric.name),
        actions: [
          asyncEntries.maybeWhen(
            data: (entries) => entries.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.download_outlined),
                    tooltip: 'Export CSV',
                    onPressed: () => _exportCsv(context, entries),
                  )
                : const SizedBox.shrink(),
            orElse: () => const SizedBox.shrink(),
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit metric',
            onPressed: () => editTrackerMetric(context, ref, metric),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete metric',
            onPressed: () => _confirmDeleteMetric(context),
          ),
        ],
      ),
      body: asyncEntries.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (entries) {
          final chartPoints = buildTrackerChartPoints(
            entries: entries,
            startDate: _chartStartDate,
            endDate: _chartEndDate,
            period: _chartPeriod,
            mode: _chartMode,
            seriesCount: metric.seriesCount,
          );

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: _TrackerChartPanel(
                  chartType: _chartType,
                  period: _chartPeriod,
                  points: chartPoints,
                  mode: _chartMode,
                  seriesNames: seriesNames,
                  unit: metric.kind == TrackerMetricKind.yesNo
                      ? null
                      : metric.unit,
                  startDate: _chartStartDate,
                  endDate: _chartEndDate,
                  formatValue: _formatValue,
                  formatDate: (date) => _formatDate(date, dateStyle),
                  onChartTypeChanged: (value) {
                    setState(() => _chartType = value);
                  },
                  onPeriodChanged: (value) => _setChartPeriod(value, entries),
                  onPickStart: () => _pickChartDate(isStart: true),
                  onPickEnd: () => _pickChartDate(isStart: false),
                  expanded: _chartExpanded,
                  onToggleExpanded: () =>
                      setState(() => _chartExpanded = !_chartExpanded),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Text(
                          metric.kind == TrackerMetricKind.yesNo
                              ? 'Nothing logged yet — tap + to mark a day done'
                              : 'No entries yet — tap + to log a value',
                          style: TextStyle(
                            color: colorScheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (_, i) {
                          final e = entries[i];
                          return _TrackerEntryRow(
                            entry: e,
                            valueText: formatTrackerEntry(metric, e),
                            formatRecorded: (date) =>
                                _formatRecorded(date, dateStyle),
                            onEdit: () =>
                                _showEntryDialog(context, existing: e),
                            onDelete: () => _deleteEntry(context, e),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'fab_tracker_metric',
        tooltip: metric.kind == TrackerMetricKind.yesNo
            ? 'Mark a day done'
            : 'Log a value',
        onPressed: () => _showEntryDialog(context),
        child: const Icon(Icons.add),
      ),
    );
  }
}

class _ChartDateRange {
  final DateTime start;
  final DateTime end;

  const _ChartDateRange({required this.start, required this.end});
}

class _TrackerEntryRow extends StatelessWidget {
  final TrackerEntry entry;
  final String valueText;
  final String Function(DateTime date) formatRecorded;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _TrackerEntryRow({
    required this.entry,
    required this.valueText,
    required this.formatRecorded,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
        child: Row(
          children: [
            Expanded(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    formatRecorded(entry.recordedAt),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.76),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    valueText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (entry.note != null && entry.note!.isNotEmpty) ...[
                    Text(
                      ' · ${entry.note!}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface.withValues(alpha: 0.55),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            PopupMenuButton<_EntryAction>(
              tooltip: 'Entry actions',
              onSelected: (action) {
                switch (action) {
                  case _EntryAction.edit:
                    onEdit();
                  case _EntryAction.delete:
                    onDelete();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: _EntryAction.edit,
                  child: ListTile(
                    leading: Icon(Icons.edit_outlined),
                    title: Text('Edit'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: _EntryAction.delete,
                  child: ListTile(
                    leading: Icon(Icons.delete_outline, color: Colors.red),
                    title: Text('Delete', style: TextStyle(color: Colors.red)),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum TrackerChartType { line, bar }

/// The minimum width needed to show every chart control on one line.
const double trackerChartSingleRowMinimumWidth = 820;

class _TrackerChartPanel extends StatelessWidget {
  final TrackerChartType chartType;
  final TrackerChartPeriod period;
  final List<TrackerChartPoint> points;
  final TrackerChartMode mode;

  /// Field names of a multi-number metric; empty for one series.
  final List<String> seriesNames;
  final String? unit;
  final DateTime startDate;
  final DateTime endDate;
  final String Function(double value) formatValue;
  final String Function(DateTime date) formatDate;
  final ValueChanged<TrackerChartType> onChartTypeChanged;
  final ValueChanged<TrackerChartPeriod> onPeriodChanged;
  final VoidCallback onPickStart;
  final VoidCallback onPickEnd;
  final bool expanded;
  final VoidCallback onToggleExpanded;

  const _TrackerChartPanel({
    required this.chartType,
    required this.period,
    required this.points,
    required this.mode,
    required this.seriesNames,
    required this.unit,
    required this.startDate,
    required this.endDate,
    required this.formatValue,
    required this.formatDate,
    required this.onChartTypeChanged,
    required this.onPeriodChanged,
    required this.onPickStart,
    required this.onPickEnd,
    required this.expanded,
    required this.onToggleExpanded,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasRangeValue = points.any((point) => point.hasData);
    final colors = _seriesColors(colorScheme);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.brightness == Brightness.dark
            ? colorScheme.surfaceContainerHigh
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TrackerChartControls(
            chartType: chartType,
            period: period,
            startDate: startDate,
            endDate: endDate,
            formatDate: formatDate,
            onChartTypeChanged: onChartTypeChanged,
            onPeriodChanged: onPeriodChanged,
            onPickStart: onPickStart,
            onPickEnd: onPickEnd,
            expanded: expanded,
            onToggleExpanded: onToggleExpanded,
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOut,
            child: expanded
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 260,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            // Per-point slot plus the 48px left axis and
                            // right padding, so bars keep their full slot.
                            final minimumChartWidth =
                                points.length *
                                    (chartType == TrackerChartType.bar
                                        ? 30
                                        : 36) +
                                56;
                            final chartWidth =
                                minimumChartWidth > constraints.maxWidth
                                ? minimumChartWidth.toDouble()
                                : constraints.maxWidth;

                            return Stack(
                              children: [
                                _HorizontalChartScroller(
                                  resetKey: Object.hash(
                                    chartType,
                                    period,
                                    startDate,
                                    endDate,
                                    points.length,
                                  ),
                                  child: SizedBox(
                                    width: chartWidth,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        top: 4,
                                        right: 4,
                                      ),
                                      child: chartType == TrackerChartType.line
                                          ? _TrackerLineChart(
                                              points: points,
                                              period: period,
                                              mode: mode,
                                              seriesNames: seriesNames,
                                              unit: unit,
                                              colors: colors,
                                              labelColor:
                                                  colorScheme.onSurfaceVariant,
                                              gridColor: colorScheme
                                                  .outlineVariant
                                                  .withValues(alpha: 0.7),
                                              tooltipColor:
                                                  colorScheme.inverseSurface,
                                              tooltipTextColor:
                                                  colorScheme.onInverseSurface,
                                              formatValue: formatValue,
                                              formatDate: formatDate,
                                            )
                                          : _TrackerBarChart(
                                              points: points,
                                              period: period,
                                              mode: mode,
                                              seriesNames: seriesNames,
                                              colors: colors,
                                              labelColor:
                                                  colorScheme.onSurfaceVariant,
                                              gridColor: colorScheme
                                                  .outlineVariant
                                                  .withValues(alpha: 0.7),
                                              formatValue: formatValue,
                                              formatDate: formatDate,
                                            ),
                                    ),
                                  ),
                                ),
                                if (!hasRangeValue)
                                  Center(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: colorScheme.surface.withValues(
                                          alpha: 0.92,
                                        ),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 10,
                                        ),
                                        child: Text(
                                          'No entries in this range',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                      if (seriesNames.length > 1) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 14,
                          runSpacing: 4,
                          children: [
                            for (var i = 0; i < seriesNames.length; i++)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: colors[i % colors.length],
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    seriesNames[i],
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        '${_summaryLabel(period, mode)} · ${formatDate(startDate)} to ${formatDate(endDate)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  String _summaryLabel(TrackerChartPeriod period, TrackerChartMode mode) {
    final (adjective, noun) = switch (period) {
      TrackerChartPeriod.daily => ('Daily', 'day'),
      TrackerChartPeriod.weekly => ('Weekly', 'week'),
      TrackerChartPeriod.monthly => ('Monthly', 'month'),
      TrackerChartPeriod.yearly => ('Yearly', 'year'),
    };
    return switch (mode) {
      TrackerChartMode.sum => '$adjective totals',
      TrackerChartMode.average => '$adjective averages',
      TrackerChartMode.daysDone =>
        period == TrackerChartPeriod.daily
            ? 'Days done'
            : 'Days done per $noun',
    };
  }
}

class TrackerChartControls extends StatelessWidget {
  final TrackerChartType chartType;
  final TrackerChartPeriod period;
  final DateTime startDate;
  final DateTime endDate;
  final String Function(DateTime date) formatDate;
  final ValueChanged<TrackerChartType> onChartTypeChanged;
  final ValueChanged<TrackerChartPeriod> onPeriodChanged;
  final VoidCallback onPickStart;
  final VoidCallback onPickEnd;
  final bool expanded;
  final VoidCallback onToggleExpanded;

  const TrackerChartControls({
    super.key,
    required this.chartType,
    required this.period,
    required this.startDate,
    required this.endDate,
    required this.formatDate,
    required this.onChartTypeChanged,
    required this.onPeriodChanged,
    required this.onPickStart,
    required this.onPickEnd,
    required this.expanded,
    required this.onToggleExpanded,
  });

  @override
  Widget build(BuildContext context) {
    if (!expanded) {
      return Align(
        key: const Key('tracker_chart_collapsed_toggle'),
        alignment: Alignment.centerRight,
        child: _expandButton(),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final useStackedControls =
            constraints.maxWidth < trackerChartSingleRowMinimumWidth;
        if (useStackedControls) return _mobileControls(context);
        return _desktopControls(context);
      },
    );
  }

  Widget _mobileControls(BuildContext context) {
    return Column(
      key: const Key('tracker_chart_mobile_controls'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: _chartTypeSelector(context)),
            const SizedBox(width: 4),
            _expandButton(),
          ],
        ),
        const SizedBox(height: 8),
        _periodSelector(context, expanded: true),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _ChartDateButton(
                key: const Key('tracker_chart_start_date'),
                label: 'Start',
                value: _mobileDate(startDate),
                onPressed: onPickStart,
                compact: true,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _ChartDateButton(
                key: const Key('tracker_chart_end_date'),
                label: 'End',
                value: _mobileDate(endDate),
                onPressed: onPickEnd,
                compact: true,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _desktopControls(BuildContext context) {
    return Row(
      key: const Key('tracker_chart_desktop_controls'),
      children: [
        _chartTypeSelector(context),
        const SizedBox(width: 8),
        _periodSelector(context),
        const SizedBox(width: 8),
        _ChartDateButton(
          key: const Key('tracker_chart_start_date'),
          label: 'Start',
          value: formatDate(startDate),
          onPressed: onPickStart,
        ),
        const SizedBox(width: 8),
        _ChartDateButton(
          key: const Key('tracker_chart_end_date'),
          label: 'End',
          value: formatDate(endDate),
          onPressed: onPickEnd,
        ),
        _expandButton(),
      ],
    );
  }

  Widget _chartTypeSelector(BuildContext context) {
    return SegmentedButton<TrackerChartType>(
      showSelectedIcon: false,
      style: _compactSegmentedStyle(context),
      segments: const [
        ButtonSegment(
          value: TrackerChartType.line,
          icon: Icon(Icons.show_chart, size: 18),
          label: Text('Line'),
        ),
        ButtonSegment(
          value: TrackerChartType.bar,
          icon: Icon(Icons.bar_chart, size: 18),
          label: Text('Bar'),
        ),
      ],
      selected: {chartType},
      onSelectionChanged: (selection) => onChartTypeChanged(selection.first),
    );
  }

  Widget _periodSelector(BuildContext context, {bool expanded = false}) {
    final selector = SegmentedButton<TrackerChartPeriod>(
      showSelectedIcon: false,
      style: _compactSegmentedStyle(context),
      segments: const [
        ButtonSegment(
          value: TrackerChartPeriod.daily,
          label: Text('Daily', maxLines: 1, softWrap: false),
        ),
        ButtonSegment(
          value: TrackerChartPeriod.weekly,
          label: Text('Weekly', maxLines: 1, softWrap: false),
        ),
        ButtonSegment(
          value: TrackerChartPeriod.monthly,
          label: Text('Monthly', maxLines: 1, softWrap: false),
        ),
        ButtonSegment(
          value: TrackerChartPeriod.yearly,
          label: Text('Yearly', maxLines: 1, softWrap: false),
        ),
      ],
      selected: {period},
      onSelectionChanged: (selection) => onPeriodChanged(selection.first),
    );
    return expanded
        ? SizedBox(width: double.infinity, child: selector)
        : selector;
  }

  Widget _expandButton() {
    return IconButton(
      icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
      tooltip: expanded ? 'Hide chart' : 'Show chart',
      visualDensity: VisualDensity.compact,
      onPressed: onToggleExpanded,
    );
  }

  ButtonStyle _compactSegmentedStyle(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ButtonStyle(
      visualDensity: VisualDensity.compact,
      padding: WidgetStateProperty.all(
        const EdgeInsets.symmetric(horizontal: 6),
      ),
      textStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12)),
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return colors.primaryContainer;
        }
        return colors.surfaceContainerHighest;
      }),
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return colors.onPrimaryContainer;
        }
        return colors.onSurface;
      }),
    );
  }

  String _mobileDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[date.month - 1]} ${date.day} ${date.year}';
  }
}

class _ChartDateButton extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onPressed;
  final bool compact;

  const _ChartDateButton({
    super.key,
    required this.label,
    required this.value,
    required this.onPressed,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final button = OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.calendar_today_outlined, size: 16),
      label: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$label: ',
              style: theme.textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontSize: compact ? 12 : null,
              ),
            ),
            Text(value),
          ],
        ),
      ),
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        textStyle: TextStyle(fontSize: compact ? 12 : 13),
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10),
        minimumSize: const Size(0, 36),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
    return button;
  }
}

/// Distinct colours for a multi-number metric's series.
List<Color> _seriesColors(ColorScheme scheme) => [
  scheme.primary,
  const Color(0xFFE8833A),
  const Color(0xFF2E9E6E),
  scheme.tertiary,
];

class _TrackerLineChart extends ConsumerWidget {
  final List<TrackerChartPoint> points;
  final TrackerChartPeriod period;
  final TrackerChartMode mode;
  final List<String> seriesNames;
  final String? unit;
  final List<Color> colors;
  final Color labelColor;
  final Color gridColor;
  final Color tooltipColor;
  final Color tooltipTextColor;
  final String Function(double value) formatValue;
  final String Function(DateTime date) formatDate;

  const _TrackerLineChart({
    required this.points,
    required this.period,
    required this.mode,
    required this.seriesNames,
    required this.unit,
    required this.colors,
    required this.labelColor,
    required this.gridColor,
    required this.tooltipColor,
    required this.tooltipTextColor,
    required this.formatValue,
    required this.formatDate,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    // Averages (weight, BP) zoom to their range; totals start at zero.
    final bounds = _chartBounds(
      points,
      zeroBased: mode != TrackerChartMode.average,
    );
    final seriesCount = points.isEmpty ? 1 : points.first.values.length;
    final single = seriesCount == 1;
    final unitSuffix = unit != null ? ' $unit' : '';

    return LineChart(
      LineChartData(
        minX: 0,
        maxX: (points.length - 1).clamp(0, points.length).toDouble(),
        minY: bounds.minY,
        maxY: bounds.maxY,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: bounds.interval,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: gridColor, strokeWidth: 1),
        ),
        borderData: FlBorderData(
          show: true,
          border: Border(
            left: BorderSide(color: gridColor),
            bottom: BorderSide(color: gridColor),
          ),
        ),
        titlesData: _titlesData(
          points: points,
          period: period,
          labelColor: labelColor,
          minY: bounds.minY,
          maxY: bounds.maxY,
          yInterval: bounds.interval,
          dateStyle: dateStyle,
        ),
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => tooltipColor,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItems: (spots) {
              // The date heads the first (lowest series) line only.
              final firstBar = spots.isEmpty
                  ? -1
                  : spots.map((s) => s.barIndex).reduce(math.min);
              return spots.map((spot) {
                final point = points[spot.x.round()];
                final value = formatValue(spot.y);
                final line = single
                    ? '$value$unitSuffix'
                    : '${seriesNames[spot.barIndex]}: $value';
                final header = spot.barIndex == firstBar
                    ? '${_pointLabel(point, period, formatDate)}\n'
                    : '';
                return LineTooltipItem(
                  '$header$line',
                  TextStyle(
                    color: tooltipTextColor,
                    fontWeight: FontWeight.w600,
                  ),
                );
              }).toList();
            },
          ),
        ),
        lineBarsData: [
          for (var s = 0; s < seriesCount; s++)
            LineChartBarData(
              spots: [
                for (var i = 0; i < points.length; i++)
                  points[i].values[s] == null
                      ? FlSpot.nullSpot
                      : FlSpot(i.toDouble(), points[i].values[s]!),
              ],
              isCurved: false,
              preventCurveOverShooting: true,
              color: colors[s % colors.length],
              barWidth: single ? 3 : 2.5,
              belowBarData: BarAreaData(
                show: single && mode != TrackerChartMode.average,
                color: colors[s % colors.length].withValues(alpha: 0.12),
              ),
              // With gaps, a lone reading is only visible as a dot.
              dotData: FlDotData(
                show: points.length <= 16 || mode == TrackerChartMode.average,
              ),
            ),
        ],
      ),
    );
  }
}

class _TrackerBarChart extends ConsumerWidget {
  final List<TrackerChartPoint> points;
  final TrackerChartPeriod period;
  final TrackerChartMode mode;
  final List<String> seriesNames;
  final List<Color> colors;
  final Color labelColor;
  final Color gridColor;
  final String Function(double value) formatValue;
  final String Function(DateTime date) formatDate;

  const _TrackerBarChart({
    required this.points,
    required this.period,
    required this.mode,
    required this.seriesNames,
    required this.colors,
    required this.labelColor,
    required this.gridColor,
    required this.formatValue,
    required this.formatDate,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    final bounds = _chartBounds(points, zeroBased: true);
    final seriesCount = points.isEmpty ? 1 : points.first.values.length;
    final single = seriesCount == 1;
    final barWidth = single
        ? _barWidth(points.length)
        : math.max(3.0, _barWidth(points.length) * 0.6);
    // A daily yes/no bar is always 1, so a label adds nothing.
    final showTopLabels =
        single &&
        points.length <= 40 &&
        !(mode == TrackerChartMode.daysDone &&
            period == TrackerChartPeriod.daily);

    return BarChart(
      BarChartData(
        minY: 0,
        maxY: bounds.maxY,
        alignment: BarChartAlignment.spaceEvenly,
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: bounds.interval,
          getDrawingHorizontalLine: (_) =>
              FlLine(color: gridColor, strokeWidth: 1),
        ),
        borderData: FlBorderData(
          show: true,
          border: Border(
            left: BorderSide(color: gridColor),
            bottom: BorderSide(color: gridColor),
          ),
        ),
        titlesData: _titlesData(
          points: points,
          period: period,
          labelColor: labelColor,
          minY: 0,
          maxY: bounds.maxY,
          yInterval: bounds.interval,
          dateStyle: dateStyle,
          topLabelGetter: showTopLabels
              ? (index) {
                  final v = points[index].values.first;
                  return v != null && v > 0 ? formatValue(v) : '';
                }
              : null,
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => Colors.transparent,
            tooltipPadding: const EdgeInsets.symmetric(
              horizontal: 2,
              vertical: 0,
            ),
            tooltipMargin: 2,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItem: (group, groupIndex, rod, rodIndex) {
              if (group.x < 0 || group.x >= points.length) return null;
              final values = points[group.x].values;
              if (rodIndex >= values.length) return null;
              final v = values[rodIndex];
              if (v == null || v <= 0) return null;
              return BarTooltipItem(
                formatValue(v),
                TextStyle(
                  color: single ? labelColor : colors[rodIndex % colors.length],
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              );
            },
          ),
        ),
        barGroups: [
          for (var i = 0; i < points.length; i++)
            BarChartGroupData(
              x: i,
              barsSpace: 1,
              showingTooltipIndicators: const [],
              barRods: [
                for (var s = 0; s < seriesCount; s++)
                  BarChartRodData(
                    toY: points[i].values[s] ?? 0,
                    width: barWidth,
                    color: colors[s % colors.length],
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(4),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

FlTitlesData _titlesData({
  required List<TrackerChartPoint> points,
  required TrackerChartPeriod period,
  required Color labelColor,
  required double minY,
  required double maxY,
  required double yInterval,
  required DateFormatStyle dateStyle,
  String Function(int index)? topLabelGetter,
}) {
  final labelStyle = TextStyle(
    color: labelColor,
    fontSize: 11,
    fontWeight: FontWeight.w500,
  );

  return FlTitlesData(
    topTitles: topLabelGetter == null
        ? const AxisTitles()
        : AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 42,
              getTitlesWidget: (value, meta) {
                final index = value.round();
                if (index < 0 ||
                    index >= points.length ||
                    value != index.toDouble()) {
                  return const SizedBox.shrink();
                }
                final text = topLabelGetter(index);
                if (text.isEmpty) return const SizedBox.shrink();
                return SideTitleWidget(
                  meta: meta,
                  // Always rotated, so short and long totals line up.
                  angle: -math.pi / 4,
                  space: 2,
                  fitInside: SideTitleFitInsideData.fromTitleMeta(
                    meta,
                    enabled: false,
                  ),
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: labelColor,
                    ),
                  ),
                );
              },
            ),
          ),
    rightTitles: const AxisTitles(),
    leftTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 48,
        interval: yInterval,
        getTitlesWidget: (value, meta) {
          if (value == 0 || value < minY || value > maxY) {
            return const SizedBox.shrink();
          }
          return Text(formatTrackerNumber(value), style: labelStyle);
        },
      ),
    ),
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: _bottomLabelReservedSize,
        interval: 1,
        getTitlesWidget: (value, meta) {
          final index = value.round();
          if (index < 0 || index >= points.length || value != index) {
            return const SizedBox.shrink();
          }
          return _RotatedAxisLabel(
            text: _shortPointLabel(points[index], period, dateStyle),
            style: labelStyle,
          );
        },
      ),
    ),
  );
}

const double _bottomLabelReservedSize = 64;

/// A bottom-axis label rotated -45° whose *end* sits directly under its
/// bar/point.
///
/// fl_chart centres each title widget on its x position. fl_chart's own
/// `SideTitleWidget(angle:)` rotates the whole title box (margin included)
/// about its centre, so long labels straddle their bar and look shifted.
/// Here the widget is zero-width (so its centre *is* the tick), and the text
/// hangs to the left of it, pivoting about its top-right corner.
class _RotatedAxisLabel extends StatelessWidget {
  const _RotatedAxisLabel({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 0,
      height: _bottomLabelReservedSize,
      child: OverflowBox(
        alignment: Alignment.topRight,
        minWidth: 0,
        maxWidth: 160,
        minHeight: 0,
        maxHeight: _bottomLabelReservedSize,
        child: Padding(
          padding: const EdgeInsets.only(top: 8, right: 2),
          child: Transform.rotate(
            angle: -math.pi / 4,
            alignment: Alignment.topRight,
            child: Text(
              text,
              style: style,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
            ),
          ),
        ),
      ),
    );
  }
}

/// Y-axis range and grid step. [zeroBased] charts start at 0; otherwise
/// the axis hugs the data, so weight 80→81 isn't a flat line.
({double minY, double maxY, double interval}) _chartBounds(
  List<TrackerChartPoint> points, {
  required bool zeroBased,
}) {
  final values = points.expand((p) => p.values).whereType<double>().toList();
  if (values.isEmpty) return (minY: 0, maxY: 5, interval: 1);
  final hi = values.reduce(math.max);
  final lo = values.reduce(math.min);
  if (zeroBased || lo <= 0) {
    if (hi <= 0) return (minY: 0, maxY: 5, interval: 1);
    final interval = _niceInterval(hi * 1.1);
    return (
      minY: 0,
      maxY: ((hi * 1.1) / interval).ceil() * interval,
      interval: interval,
    );
  }
  final span = math.max(hi - lo, math.max(hi * 0.05, 1.0));
  final interval = _niceInterval(span * 1.2);
  final minY = math.max(0.0, ((lo - span * 0.1) / interval).floor() * interval);
  var maxY = ((hi + span * 0.1) / interval).ceil() * interval;
  if (maxY <= minY) maxY = minY + interval;
  return (minY: minY, maxY: maxY, interval: interval);
}

// Returns a "nice" grid interval for a given data range (targeting ~5 steps).
double _niceInterval(double range) {
  if (range <= 0) return 1;
  final raw = range / 5;
  if (raw < 1) return 1;
  final magnitude = math
      .pow(10, (math.log(raw) / math.ln10).floor())
      .toDouble();
  final residual = raw / magnitude;
  final double nice;
  if (residual <= 1) {
    nice = 1;
  } else if (residual <= 2) {
    nice = 2;
  } else if (residual <= 5) {
    nice = 5;
  } else {
    nice = 10;
  }
  return nice * magnitude;
}

double _barWidth(int pointCount) {
  if (pointCount > 40) return 5;
  if (pointCount > 24) return 8;
  return 10;
}

String _pointLabel(
  TrackerChartPoint point,
  TrackerChartPeriod period,
  String Function(DateTime date) formatDate,
) {
  if (period == TrackerChartPeriod.daily || point.start == point.end) {
    return formatDate(point.start);
  }
  return '${formatDate(point.start)} - ${formatDate(point.end)}';
}

String _shortPointLabel(
  TrackerChartPoint point,
  TrackerChartPeriod period,
  DateFormatStyle dateStyle,
) {
  final d = point.start;
  switch (period) {
    case TrackerChartPeriod.daily:
    case TrackerChartPeriod.weekly:
      return du.formatShortDateAs(d, dateStyle);
    case TrackerChartPeriod.monthly:
      if (dateStyle == DateFormatStyle.iso) {
        return '${d.year}-${d.month.toString().padLeft(2, '0')}';
      }
      return '${_monthAbbrs[d.month - 1]} ${d.year}';
    case TrackerChartPeriod.yearly:
      return d.year.toString();
  }
}

const _monthAbbrs = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

DateTime _weekStart(DateTime date) =>
    DateTime(date.year, date.month, date.day - date.weekday + 1);

DateTime _weekEnd(DateTime date) =>
    _weekStart(date).add(const Duration(days: 6));

DateTime _monthEnd(DateTime date) => DateTime(date.year, date.month + 1, 0);

enum _EntryAction { edit, delete }

/// Horizontal scroll area for the tracker chart. Opens scrolled to the
/// newest data (right end), shows a scrollbar on desktop, and accepts mouse
/// drag as well as touch/trackpad, so the latest days are reachable on macOS.
class _HorizontalChartScroller extends StatefulWidget {
  const _HorizontalChartScroller({required this.resetKey, required this.child});

  /// When this changes (range, period, chart type), jump back to the end.
  final Object resetKey;
  final Widget child;

  @override
  State<_HorizontalChartScroller> createState() =>
      _HorizontalChartScrollerState();
}

class _HorizontalChartScrollerState extends State<_HorizontalChartScroller> {
  final _controller = ScrollController();

  @override
  void initState() {
    super.initState();
    _jumpToEndAfterLayout();
  }

  @override
  void didUpdateWidget(covariant _HorizontalChartScroller oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetKey != widget.resetKey) _jumpToEndAfterLayout();
  }

  void _jumpToEndAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      _controller.jumpTo(_controller.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final isDesktop =
        platform == TargetPlatform.macOS ||
        platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux;
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
        scrollbars: false,
      ),
      child: Scrollbar(
        controller: _controller,
        thumbVisibility: isDesktop,
        child: Padding(
          // Room for the scrollbar under the axis labels.
          padding: EdgeInsets.only(bottom: isDesktop ? 10 : 0),
          child: SingleChildScrollView(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
