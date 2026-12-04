import 'package:freezed_annotation/freezed_annotation.dart';

import 'recurrence.dart';

part 'task.freezed.dart';
part 'task.g.dart';

DateTime _dateFromJson(dynamic value) => DateTime.parse(value as String);
String _dateToJson(DateTime dt) => dt.toIso8601String().substring(0, 10);
DateTime? _nullableDateFromJson(dynamic value) =>
    value == null ? null : DateTime.parse(value as String);
String? _nullableDateToJson(DateTime? dt) => dt?.toIso8601String();

RecurrenceType _recurrenceFromJson(String? value) =>
    RecurrenceTypeX.fromJson(value);
DateTime? _nullableDayFromJson(dynamic value) =>
    value == null ? null : DateTime.parse(value as String);
String? _nullableDayToJson(DateTime? dt) =>
    dt?.toIso8601String().substring(0, 10);
int _occurrenceIndexFromJson(dynamic value) => (value as num?)?.toInt() ?? 1;
String _recurrenceToJson(RecurrenceType r) => r.toJson();

@freezed
abstract class Task with _$Task {
  const factory Task({
    required String id,
    required String title,
    @JsonKey(name: 'due_date', fromJson: _dateFromJson, toJson: _dateToJson)
    required DateTime dueDate,
    String? notes,
    @JsonKey(name: 'is_done') @Default(false) bool isDone,
    @JsonKey(fromJson: _recurrenceFromJson, toJson: _recurrenceToJson)
    @Default(RecurrenceType.none)
    RecurrenceType recurrence,
    @JsonKey(name: 'due_time') String? dueTime,
    @JsonKey(name: 'series_id') String? seriesId,
    @JsonKey(name: 'recurrence_rule') String? recurrenceRule,
    @JsonKey(
      name: 'recurrence_until',
      fromJson: _nullableDayFromJson,
      toJson: _nullableDayToJson,
    )
    DateTime? recurrenceUntil,
    @JsonKey(name: 'recurrence_count') int? recurrenceCount,
    @JsonKey(name: 'occurrence_index', fromJson: _occurrenceIndexFromJson)
    @Default(1)
    int occurrenceIndex,
    @JsonKey(
      name: 'created_at',
      fromJson: _dateFromJson,
      toJson: _nullableDateToJson,
    )
    required DateTime createdAt,
    @JsonKey(
      name: 'completed_at',
      fromJson: _nullableDateFromJson,
      toJson: _nullableDateToJson,
    )
    DateTime? completedAt,
  }) = _Task;

  factory Task.fromJson(Map<String, dynamic> json) => _$TaskFromJson(json);
}

extension TaskRecurrenceX on Task {
  MonthlyWeekdayRule? get monthlyWeekdayRule =>
      MonthlyWeekdayRule.tryParse(recurrenceRule);

  RecurrenceSettings get recurrenceSettings => RecurrenceSettings(
    type: recurrence,
    rule: monthlyWeekdayRule,
    until: recurrenceUntil,
    count: recurrenceCount,
  );
}
