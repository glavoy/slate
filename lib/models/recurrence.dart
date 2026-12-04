import 'dart:convert';

enum RecurrenceType {
  none,
  daily,
  weekdays,
  weekly,
  biweekly,
  monthly,
  monthlyWeekday,
  yearly,
}

extension RecurrenceTypeX on RecurrenceType {
  String get label => switch (this) {
    RecurrenceType.none => 'None',
    RecurrenceType.daily => 'Daily',
    RecurrenceType.weekdays => 'Every weekday',
    RecurrenceType.weekly => 'Weekly',
    RecurrenceType.biweekly => 'Every 2 weeks',
    RecurrenceType.monthly => 'Monthly',
    RecurrenceType.monthlyWeekday => 'Custom…',
    RecurrenceType.yearly => 'Yearly',
  };

  String toJson() => switch (this) {
    RecurrenceType.monthlyWeekday => 'monthly_weekday',
    _ => name,
  };

  /// Unknown values (e.g. from a newer app build) fall back to [none] rather
  /// than throwing, so a sync pull can never crash on them.
  static RecurrenceType fromJson(String? value) =>
      RecurrenceType.values.firstWhere(
        (e) => e.toJson() == value,
        orElse: () => RecurrenceType.none,
      );
}

/// "The [ordinals] [weekday] of every month", e.g. the 2nd & 4th Tuesday.
///
/// [weekday] uses [DateTime.monday]..[DateTime.sunday] (1..7). Each ordinal is
/// 1..4, or -1 for the last such weekday of the month.
class MonthlyWeekdayRule {
  MonthlyWeekdayRule({required this.weekday, required List<int> ordinals})
    : ordinals = List.unmodifiable(_normalize(ordinals));

  final int weekday;
  final List<int> ordinals;

  static const last = -1;

  static List<int> _normalize(List<int> ordinals) {
    final set = ordinals.toSet().toList();
    // 1..4 ascending, then "last".
    set.sort((a, b) => (a == last ? 99 : a).compareTo(b == last ? 99 : b));
    return set;
  }

  /// Rule matching [date]: its weekday and its ordinal ("last" when it falls
  /// in the final 7 days and would otherwise be a 5th occurrence).
  factory MonthlyWeekdayRule.fromDate(DateTime date) {
    final ordinal = (date.day - 1) ~/ 7 + 1;
    return MonthlyWeekdayRule(
      weekday: date.weekday,
      ordinals: [ordinal > 4 ? last : ordinal],
    );
  }

  static MonthlyWeekdayRule? tryParse(String? source) {
    if (source == null || source.isEmpty) return null;
    try {
      final map = jsonDecode(source) as Map<String, dynamic>;
      final weekday = (map['weekday'] as num).toInt();
      final ordinals = (map['ordinals'] as List)
          .map((e) => (e as num).toInt())
          .where((o) => o == last || (o >= 1 && o <= 4))
          .toList();
      if (weekday < 1 || weekday > 7 || ordinals.isEmpty) return null;
      return MonthlyWeekdayRule(weekday: weekday, ordinals: ordinals);
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode({'weekday': weekday, 'ordinals': ordinals});

  @override
  bool operator ==(Object other) =>
      other is MonthlyWeekdayRule &&
      other.weekday == weekday &&
      other.ordinals.length == ordinals.length &&
      Iterable.generate(
        ordinals.length,
      ).every((i) => other.ordinals[i] == ordinals[i]);

  @override
  int get hashCode => Object.hash(weekday, Object.hashAll(ordinals));
}

/// Everything that defines how a series repeats and when it stops.
class RecurrenceSettings {
  const RecurrenceSettings({
    this.type = RecurrenceType.none,
    this.rule,
    this.until,
    this.count,
  });

  static const none = RecurrenceSettings();

  final RecurrenceType type;

  /// Only for [RecurrenceType.monthlyWeekday].
  final MonthlyWeekdayRule? rule;

  /// Last allowed occurrence date (date-only); null = no end date.
  final DateTime? until;

  /// Total occurrences in the series; null = no limit.
  final int? count;

  bool get repeats => type != RecurrenceType.none;

  String? get ruleColumn =>
      type == RecurrenceType.monthlyWeekday ? rule?.encode() : null;
  String? get untilColumn =>
      repeats ? until?.toIso8601String().substring(0, 10) : null;
  int? get countColumn => repeats ? count : null;
}
