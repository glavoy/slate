import 'dart:convert';

import 'package:freezed_annotation/freezed_annotation.dart';

part 'tracker_metric.freezed.dart';
part 'tracker_metric.g.dart';

/// What one entry of a metric holds.
enum TrackerMetricKind {
  /// One number per entry (water, steps, weight).
  number('number'),

  /// A habit: an entry means "done" on that date.
  yesNo('yes_no'),

  /// Several numbers per entry, named by [TrackerMetric.fieldNames]
  /// (blood pressure: systolic, diastolic, pulse).
  multi('multi');

  const TrackerMetricKind(this.dbValue);
  final String dbValue;

  static TrackerMetricKind fromDb(Object? value) => values.firstWhere(
    (k) => k.dbValue == value,
    orElse: () => TrackerMetricKind.number,
  );
}

/// How a metric's entries combine within a day, week or month.
enum TrackerAggregation {
  /// Add them up (water, steps). Days without entries count as zero.
  sum('sum'),

  /// Average them (weight). Days without entries are left out.
  average('average');

  const TrackerAggregation(this.dbValue);
  final String dbValue;

  static TrackerAggregation fromDb(Object? value) => values.firstWhere(
    (a) => a.dbValue == value,
    orElse: () => TrackerAggregation.sum,
  );
}

DateTime _dateFromJson(dynamic value) => DateTime.parse(value as String);
String _dateToJson(DateTime dt) => dt.toIso8601String();
TrackerMetricKind _kindFromJson(dynamic value) =>
    TrackerMetricKind.fromDb(value);
String _kindToJson(TrackerMetricKind kind) => kind.dbValue;
TrackerAggregation _aggregationFromJson(dynamic value) =>
    TrackerAggregation.fromDb(value);
String _aggregationToJson(TrackerAggregation a) => a.dbValue;

/// field_names is JSON text in SQLite and Postgres; tolerate a decoded list.
List<String> _fieldNamesFromJson(dynamic value) {
  Object? decoded = value;
  if (value is String) {
    try {
      decoded = value.isEmpty ? const [] : jsonDecode(value);
    } on FormatException {
      return const [];
    }
  }
  if (decoded is! List) return const [];
  return [for (final v in decoded) v.toString()];
}

String _fieldNamesToJson(List<String> names) => jsonEncode(names);

@freezed
abstract class TrackerMetric with _$TrackerMetric {
  const TrackerMetric._();

  const factory TrackerMetric({
    required String id,
    @JsonKey(name: 'user_id') required String userId,
    required String name,
    String? unit,
    @JsonKey(name: 'created_at', fromJson: _dateFromJson, toJson: _dateToJson)
    required DateTime createdAt,
    @JsonKey(fromJson: _kindFromJson, toJson: _kindToJson)
    @Default(TrackerMetricKind.number)
    TrackerMetricKind kind,
    @JsonKey(
      name: 'field_names',
      fromJson: _fieldNamesFromJson,
      toJson: _fieldNamesToJson,
    )
    @Default(<String>[])
    List<String> fieldNames,
    @JsonKey(fromJson: _aggregationFromJson, toJson: _aggregationToJson)
    @Default(TrackerAggregation.sum)
    TrackerAggregation aggregation,
  }) = _TrackerMetric;

  factory TrackerMetric.fromJson(Map<String, dynamic> json) =>
      _$TrackerMetricFromJson(json);

  /// How many numbers one entry holds: one per field for multi metrics.
  int get seriesCount =>
      kind == TrackerMetricKind.multi && fieldNames.isNotEmpty
      ? fieldNames.length
      : 1;

  /// Multi metrics always average; yes/no metrics count days done.
  TrackerAggregation get effectiveAggregation => kind == TrackerMetricKind.multi
      ? TrackerAggregation.average
      : aggregation;
}
