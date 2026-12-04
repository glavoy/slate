import 'package:flutter/material.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/date_utils.dart';

part 'settings_providers.g.dart';

const _dateFormatKey = 'date_format';
const _timeFormatKey = 'time_format';
const _showCompletedTasksKey = 'show_completed_tasks';
const _showTrackerSectionKey = 'show_tracker_section';
const _lastMainSectionKey = 'last_main_section';
const _taskAlertsEnabledKey = 'task_alerts_enabled';
const _taskAlertDayStartKey = 'task_alert_day_start';
const _notesSidebarCollapsedKey = 'notes_sidebar_collapsed';

const defaultMainSectionName = 'tasks';
const mainSectionNames = <String>{
  'tasks',
  'notes',
  'tracker',
  'todo',
  'settings',
};

enum DateFormatStyle {
  dayMonthShort('Mon Jan 5'),
  medium('Jan 5, 2026'),
  dmyMedium('5 Jan 2026'),
  dmy('5/1/2026'),
  mdy('1/5/2026'),
  iso('2026-01-05');

  final String example;
  const DateFormatStyle(this.example);
}

enum TimeFormatStyle {
  h12('8:00 AM'),
  h24('08:00');

  final String example;
  const TimeFormatStyle(this.example);
}

@Riverpod(keepAlive: true)
class DateFormatNotifier extends _$DateFormatNotifier {
  @override
  DateFormatStyle build() => DateFormatStyle.dayMonthShort;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_dateFormatKey);
    if (stored == null) return;
    state = DateFormatStyle.values.firstWhere(
      (s) => s.name == stored,
      orElse: () => DateFormatStyle.dayMonthShort,
    );
  }

  Future<void> set(DateFormatStyle value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_dateFormatKey, value.name);
  }
}

@Riverpod(keepAlive: true)
class TimeFormatNotifier extends _$TimeFormatNotifier {
  @override
  TimeFormatStyle build() => TimeFormatStyle.h12;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_timeFormatKey);
    if (stored == null) return;
    state = TimeFormatStyle.values.firstWhere(
      (s) => s.name == stored,
      orElse: () => TimeFormatStyle.h12,
    );
  }

  Future<void> set(TimeFormatStyle value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_timeFormatKey, value.name);
  }
}

@Riverpod(keepAlive: true)
class ShowCompletedTasksNotifier extends _$ShowCompletedTasksNotifier {
  @override
  bool build() => true;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool(_showCompletedTasksKey) ?? true;
  }

  Future<void> set(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showCompletedTasksKey, value);
  }
}

@Riverpod(keepAlive: true)
class ShowTrackerSectionNotifier extends _$ShowTrackerSectionNotifier {
  @override
  bool build() => true;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool(_showTrackerSectionKey) ?? true;
  }

  Future<void> set(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showTrackerSectionKey, value);
  }
}

@Riverpod(keepAlive: true)
class LastMainSection extends _$LastMainSection {
  @override
  String build() => defaultMainSectionName;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_lastMainSectionKey);
    state = mainSectionNames.contains(stored)
        ? stored!
        : defaultMainSectionName;
  }

  Future<void> set(String section) async {
    final value = mainSectionNames.contains(section)
        ? section
        : defaultMainSectionName;
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastMainSectionKey, value);
  }
}

/// Whether the Notes list sidebar is hidden on wide (desktop) layouts, giving
/// the editor the full width.
@Riverpod(keepAlive: true)
class NotesSidebarCollapsedNotifier extends _$NotesSidebarCollapsedNotifier {
  @override
  bool build() => false;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool(_notesSidebarCollapsedKey) ?? false;
  }

  Future<void> set(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_notesSidebarCollapsedKey, value);
  }

  Future<void> toggle() => set(!state);
}

/// Hours offered for the all-day task alert time.
const taskAlertDayStartChoices = <TimeOfDay>[
  TimeOfDay(hour: 6, minute: 0),
  TimeOfDay(hour: 7, minute: 0),
  TimeOfDay(hour: 8, minute: 0),
  TimeOfDay(hour: 9, minute: 0),
  TimeOfDay(hour: 10, minute: 0),
  TimeOfDay(hour: 12, minute: 0),
];

@Riverpod(keepAlive: true)
class TaskAlertsEnabledNotifier extends _$TaskAlertsEnabledNotifier {
  @override
  bool build() => true;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool(_taskAlertsEnabledKey) ?? true;
  }

  Future<void> set(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_taskAlertsEnabledKey, value);
  }
}

/// When an all-day task (no due time) raises its in-app alert.
@Riverpod(keepAlive: true)
class TaskAlertDayStartNotifier extends _$TaskAlertDayStartNotifier {
  @override
  TimeOfDay build() => defaultDueTime;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_taskAlertDayStartKey);
    if (stored == null) return;
    try {
      state = parseTime(stored);
    } catch (_) {
      state = defaultDueTime;
    }
  }

  Future<void> set(TimeOfDay value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_taskAlertDayStartKey, timeOfDayToString(value));
  }
}

final dateFormatNotifierProvider = dateFormatProvider;
final timeFormatNotifierProvider = timeFormatProvider;
final showCompletedTasksNotifierProvider = showCompletedTasksProvider;
final showTrackerSectionNotifierProvider = showTrackerSectionProvider;
final lastMainSectionNotifierProvider = lastMainSectionProvider;
final taskAlertsEnabledNotifierProvider = taskAlertsEnabledProvider;
final taskAlertDayStartNotifierProvider = taskAlertDayStartProvider;
