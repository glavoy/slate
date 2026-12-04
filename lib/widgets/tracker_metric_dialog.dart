import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/tracker_metric.dart';
import '../providers/tracker_providers.dart';

/// Most fields a multi-number metric can have.
const maxTrackerFields = 4;

/// What the metric dialog returns.
class TrackerMetricDraft {
  const TrackerMetricDraft({
    required this.name,
    required this.unit,
    required this.kind,
    required this.fieldNames,
    required this.aggregation,
  });

  final String name;
  final String? unit;
  final TrackerMetricKind kind;
  final List<String> fieldNames;
  final TrackerAggregation aggregation;
}

/// Opens the dialog for a new metric and saves it.
Future<void> createTrackerMetric(BuildContext context, WidgetRef ref) async {
  final draft = await showDialog<TrackerMetricDraft>(
    context: context,
    builder: (_) => const TrackerMetricDialog(),
  );
  if (draft == null) return;
  await ref
      .read(trackerMetricsProvider.notifier)
      .create(
        name: draft.name,
        unit: draft.unit,
        kind: draft.kind,
        fieldNames: draft.fieldNames,
        aggregation: draft.aggregation,
      );
}

/// Opens the dialog for an existing metric and saves the changes.
Future<void> editTrackerMetric(
  BuildContext context,
  WidgetRef ref,
  TrackerMetric metric,
) async {
  final draft = await showDialog<TrackerMetricDraft>(
    context: context,
    builder: (_) => TrackerMetricDialog(existing: metric),
  );
  if (draft == null) return;
  await ref
      .read(trackerMetricsProvider.notifier)
      .editMetric(
        metric.id,
        name: draft.name,
        unit: draft.unit,
        clearUnit: draft.unit == null && metric.unit != null,
        fieldNames: metric.kind == TrackerMetricKind.multi
            ? draft.fieldNames
            : null,
        aggregation: draft.aggregation,
      );
}

class _Preset {
  const _Preset(
    this.label,
    this.icon, {
    required this.name,
    required this.kind,
    this.unit = '',
    this.fields = const [],
    this.aggregation = TrackerAggregation.sum,
  });

  final String label;
  final IconData icon;
  final String name;
  final TrackerMetricKind kind;
  final String unit;
  final List<String> fields;
  final TrackerAggregation aggregation;
}

const _presets = [
  _Preset(
    'Blood pressure',
    Icons.favorite_border,
    name: 'Blood pressure',
    kind: TrackerMetricKind.multi,
    fields: ['Systolic', 'Diastolic', 'Pulse'],
    aggregation: TrackerAggregation.average,
  ),
  _Preset(
    'Weight',
    Icons.monitor_weight_outlined,
    name: 'Weight',
    kind: TrackerMetricKind.number,
    unit: 'kg',
    aggregation: TrackerAggregation.average,
  ),
  _Preset(
    'Daily habit',
    Icons.check_circle_outline,
    name: '',
    kind: TrackerMetricKind.yesNo,
  ),
];

String trackerKindLabel(TrackerMetricKind kind) => switch (kind) {
  TrackerMetricKind.number => 'Number',
  TrackerMetricKind.yesNo => 'Yes/No',
  TrackerMetricKind.multi => 'Multiple numbers',
};

/// Create or edit a tracker metric. A metric's kind is chosen when it is
/// created and cannot change afterwards; for multi metrics, existing fields
/// can be renamed and new ones added, but not removed.
class TrackerMetricDialog extends StatefulWidget {
  const TrackerMetricDialog({super.key, this.existing});

  final TrackerMetric? existing;

  @override
  State<TrackerMetricDialog> createState() => _TrackerMetricDialogState();
}

class _TrackerMetricDialogState extends State<TrackerMetricDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _unit;
  final _nameFocus = FocusNode();
  late TrackerMetricKind _kind;
  late TrackerAggregation _aggregation;
  late List<TextEditingController> _fields;

  /// Fields that already hold data and so can't be removed.
  late final int _lockedFields;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final m = widget.existing;
    _name = TextEditingController(text: m?.name ?? '');
    _unit = TextEditingController(text: m?.unit ?? '');
    _kind = m?.kind ?? TrackerMetricKind.number;
    _aggregation = m?.aggregation ?? TrackerAggregation.sum;
    final names = m?.kind == TrackerMetricKind.multi
        ? m!.fieldNames
        : const ['', ''];
    _fields = [for (final n in names) TextEditingController(text: n)];
    _lockedFields = m?.kind == TrackerMetricKind.multi
        ? m!.fieldNames.length
        : 0;
  }

  @override
  void dispose() {
    _name.dispose();
    _unit.dispose();
    _nameFocus.dispose();
    for (final c in _fields) {
      c.dispose();
    }
    super.dispose();
  }

  void _applyPreset(_Preset p) {
    final old = _fields;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in old) {
        c.dispose();
      }
    });
    setState(() {
      _name.text = p.name;
      _unit.text = p.unit;
      _kind = p.kind;
      _aggregation = p.aggregation;
      _fields = [
        for (final f in p.fields.isEmpty ? const ['', ''] : p.fields)
          TextEditingController(text: f),
      ];
    });
    if (p.name.isEmpty) _nameFocus.requestFocus();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final unit = _unit.text.trim();
    Navigator.of(context).pop(
      TrackerMetricDraft(
        name: _name.text.trim(),
        unit: _kind == TrackerMetricKind.yesNo || unit.isEmpty ? null : unit,
        kind: _kind,
        fieldNames: _kind == TrackerMetricKind.multi
            ? [for (final c in _fields) c.text.trim()]
            : const [],
        aggregation: _kind == TrackerMetricKind.multi
            ? TrackerAggregation.average
            : _aggregation,
      ),
    );
  }

  String? _validateField(int index, String? value) {
    final v = (value ?? '').trim();
    if (v.isEmpty) return 'Required';
    final lower = v.toLowerCase();
    for (var i = 0; i < index; i++) {
      if (_fields[i].text.trim().toLowerCase() == lower) return 'Duplicate';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hintStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return AlertDialog(
      title: Text(_editing ? 'Edit metric' : 'New metric'),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!_editing) ...[
                  Text('Start from', style: hintStyle),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in _presets)
                        ActionChip(
                          avatar: Icon(p.icon, size: 16),
                          label: Text(p.label),
                          onPressed: () => _applyPreset(p),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  controller: _name,
                  focusNode: _nameFocus,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: 'Name',
                    hintText: switch (_kind) {
                      TrackerMetricKind.number => 'e.g. Weight, Steps',
                      TrackerMetricKind.yesNo => 'e.g. Meditated, No alcohol',
                      TrackerMetricKind.multi => 'e.g. Blood pressure',
                    },
                  ),
                  validator: (v) =>
                      (v ?? '').trim().isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 16),
                if (_editing)
                  Text(
                    'Type: ${trackerKindLabel(_kind)} '
                    "(can't be changed after creating a metric)",
                    style: hintStyle,
                  )
                else ...[
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<TrackerMetricKind>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: TrackerMetricKind.number,
                          label: Text('Number'),
                        ),
                        ButtonSegment(
                          value: TrackerMetricKind.yesNo,
                          label: Text('Yes/No'),
                        ),
                        ButtonSegment(
                          value: TrackerMetricKind.multi,
                          label: Text('Multiple'),
                        ),
                      ],
                      selected: {_kind},
                      onSelectionChanged: (s) =>
                          setState(() => _kind = s.first),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(switch (_kind) {
                    TrackerMetricKind.number =>
                      'One value per entry, like weight or glasses of water.',
                    TrackerMetricKind.yesNo =>
                      'Tick off a habit each day: tap the circle on its tile '
                          'to mark today done.',
                    TrackerMetricKind.multi =>
                      'Several numbers per entry, like blood pressure. '
                          'Charts show the average of each.',
                  }, style: hintStyle),
                ],
                if (_kind == TrackerMetricKind.multi) ..._fieldEditors(),
                if (_kind != TrackerMetricKind.yesNo) ...[
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _unit,
                    decoration: InputDecoration(
                      labelText: 'Unit (optional)',
                      hintText: _kind == TrackerMetricKind.multi
                          ? 'Shared by all fields, e.g. mmHg'
                          : 'e.g. kg, glasses',
                    ),
                  ),
                ],
                if (_kind == TrackerMetricKind.number) ...[
                  const SizedBox(height: 16),
                  Text('Combine entries by', style: hintStyle),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<TrackerAggregation>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: TrackerAggregation.sum,
                          label: Text('Sum'),
                        ),
                        ButtonSegment(
                          value: TrackerAggregation.average,
                          label: Text('Average'),
                        ),
                      ],
                      selected: {_aggregation},
                      onSelectionChanged: (s) =>
                          setState(() => _aggregation = s.first),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _aggregation == TrackerAggregation.sum
                        ? 'Adds up each day’s entries. For things like water '
                              'or steps.'
                        : 'Averages entries, and skips days with none. For '
                              'measurements like weight.',
                    style: hintStyle,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(_editing ? 'Save' : 'Create'),
        ),
      ],
    );
  }

  List<Widget> _fieldEditors() => [
    const SizedBox(height: 8),
    for (var i = 0; i < _fields.length; i++)
      Row(
        children: [
          Expanded(
            child: TextFormField(
              key: ValueKey(_fields[i]),
              controller: _fields[i],
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Field ${i + 1}',
                hintText: i == 0 ? 'e.g. Systolic' : null,
              ),
              validator: (v) => _validateField(i, v),
            ),
          ),
          if (i >= _lockedFields && _fields.length > 2)
            IconButton(
              icon: const Icon(Icons.remove_circle_outline),
              tooltip: 'Remove field',
              onPressed: () {
                final removed = _fields[i];
                setState(() => _fields.removeAt(i));
                // Its field is still mounted until the next frame.
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => removed.dispose(),
                );
              },
            )
          else
            const SizedBox(width: 48),
        ],
      ),
    if (_fields.length < maxTrackerFields)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add field'),
          onPressed: () => setState(() => _fields.add(TextEditingController())),
        ),
      ),
  ];
}
