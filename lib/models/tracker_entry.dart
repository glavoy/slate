import 'dart:convert';

import 'package:freezed_annotation/freezed_annotation.dart';

part 'tracker_entry.freezed.dart';
part 'tracker_entry.g.dart';

DateTime _dateFromJson(dynamic value) => DateTime.parse(value as String);
String _dateToJson(DateTime dt) => dt.toIso8601String();
double _valueFromJson(dynamic value) => (value as num).toDouble();

/// extra_values is JSON text in SQLite and Postgres; tolerate a decoded list.
List<double?> _extraValuesFromJson(dynamic value) {
  Object? decoded = value;
  if (value is String) {
    try {
      decoded = value.isEmpty ? const [] : jsonDecode(value);
    } on FormatException {
      return const [];
    }
  }
  if (decoded is! List) return const [];
  return [for (final v in decoded) v is num ? v.toDouble() : null];
}

String _extraValuesToJson(List<double?> values) => encodeExtraValues(values);

/// JSON for extra_values. Whole numbers are written without ".0".
String encodeExtraValues(List<double?> values) => jsonEncode([
  for (final v in values)
    v == null
        ? null
        : v == v.roundToDouble()
        ? v.toInt()
        : v,
]);

@freezed
abstract class TrackerEntry with _$TrackerEntry {
  const TrackerEntry._();

  const factory TrackerEntry({
    required String id,
    @JsonKey(name: 'metric_id') required String metricId,
    @JsonKey(name: 'user_id') required String userId,
    @JsonKey(fromJson: _valueFromJson) required double value,
    @JsonKey(name: 'recorded_at', fromJson: _dateFromJson, toJson: _dateToJson)
    required DateTime recordedAt,
    String? note,

    /// A multi entry's 2nd and later numbers (null where left blank). The
    /// first number is [value].
    @JsonKey(
      name: 'extra_values',
      fromJson: _extraValuesFromJson,
      toJson: _extraValuesToJson,
    )
    @Default(<double?>[])
    List<double?> extraValues,
  }) = _TrackerEntry;

  factory TrackerEntry.fromJson(Map<String, dynamic> json) =>
      _$TrackerEntryFromJson(json);

  /// The entry's numbers, padded with nulls to [count].
  List<double?> valuesFor(int count) => [
    for (var i = 0; i < count; i++)
      i == 0 ? value : (i - 1 < extraValues.length ? extraValues[i - 1] : null),
  ];
}
