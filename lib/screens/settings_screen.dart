import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../local/local_database.dart';

import '../providers/auth_provider.dart';
import '../providers/settings_providers.dart';
import '../providers/supabase_provider.dart';
import '../providers/theme_provider.dart';
import '../services/data_export.dart';
import '../services/session_service.dart';
import '../utils/date_utils.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeNotifierProvider);
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    final timeStyle = ref.watch(timeFormatNotifierProvider);
    final showCompletedTasks = ref.watch(showCompletedTasksNotifierProvider);
    final showTrackerSection = ref.watch(showTrackerSectionNotifierProvider);
    final taskAlertsEnabled = ref.watch(taskAlertsEnabledNotifierProvider);
    final alertDayStart = ref.watch(taskAlertDayStartNotifierProvider);
    final user = ref.watch(currentUserProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _SectionHeader(theme: theme, label: 'APPEARANCE'),
          SwitchListTile(
            secondary: Icon(
              themeMode == ThemeMode.dark
                  ? Icons.dark_mode_outlined
                  : Icons.light_mode_outlined,
            ),
            title: Text(
              themeMode == ThemeMode.dark ? 'Dark mode' : 'Light mode',
            ),
            value: themeMode == ThemeMode.dark,
            onChanged: (_) => ref.read(themeNotifierProvider.notifier).toggle(),
          ),

          const Divider(height: 24),
          _SectionHeader(theme: theme, label: 'FORMATS'),

          ListTile(
            leading: const Icon(Icons.calendar_today_outlined),
            title: const Text('Date format'),
            subtitle: Text(dateStyle.example),
            trailing: DropdownButton<DateFormatStyle>(
              value: dateStyle,
              underline: const SizedBox.shrink(),
              onChanged: (v) {
                if (v != null) {
                  ref.read(dateFormatNotifierProvider.notifier).set(v);
                }
              },
              items: [
                for (final s in DateFormatStyle.values)
                  DropdownMenuItem(value: s, child: Text(s.example)),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.access_time_outlined),
            title: const Text('Time format'),
            subtitle: Text(timeStyle.example),
            trailing: DropdownButton<TimeFormatStyle>(
              value: timeStyle,
              underline: const SizedBox.shrink(),
              onChanged: (v) {
                if (v != null) {
                  ref.read(timeFormatNotifierProvider.notifier).set(v);
                }
              },
              items: [
                for (final s in TimeFormatStyle.values)
                  DropdownMenuItem(value: s, child: Text(s.example)),
              ],
            ),
          ),

          const Divider(height: 24),
          _SectionHeader(theme: theme, label: 'SECTIONS'),

          SwitchListTile(
            secondary: const Icon(Icons.show_chart_outlined),
            title: const Text('Show Tracker'),
            value: showTrackerSection,
            onChanged: (value) => ref
                .read(showTrackerSectionNotifierProvider.notifier)
                .set(value),
          ),
          const Divider(height: 24),
          _SectionHeader(theme: theme, label: 'TASKS'),

          SwitchListTile(
            secondary: const Icon(Icons.check_circle_outline),
            title: const Text('Show completed tasks'),
            value: showCompletedTasks,
            onChanged: (value) => ref
                .read(showCompletedTasksNotifierProvider.notifier)
                .set(value),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_active_outlined),
            title: const Text('Due task alerts'),
            subtitle: const Text('Show a banner when a task comes due'),
            value: taskAlertsEnabled,
            onChanged: (value) =>
                ref.read(taskAlertsEnabledNotifierProvider.notifier).set(value),
          ),
          ListTile(
            enabled: taskAlertsEnabled,
            leading: const Icon(Icons.wb_twilight),
            title: const Text('Alert all-day tasks at'),
            subtitle: const Text('Used when a task has no due time'),
            trailing: DropdownButton<TimeOfDay>(
              value: taskAlertDayStartChoices.contains(alertDayStart)
                  ? alertDayStart
                  : defaultDueTime,
              underline: const SizedBox.shrink(),
              onChanged: taskAlertsEnabled
                  ? (v) {
                      if (v != null) {
                        ref
                            .read(taskAlertDayStartNotifierProvider.notifier)
                            .set(v);
                      }
                    }
                  : null,
              items: [
                for (final t in taskAlertDayStartChoices)
                  DropdownMenuItem(
                    value: t,
                    child: Text(formatTimeAs(t, timeStyle)),
                  ),
              ],
            ),
          ),

          const Divider(height: 24),
          _SectionHeader(theme: theme, label: 'DATA'),

          const _ExportDataTile(),

          const Divider(height: 24),
          _SectionHeader(theme: theme, label: 'ACCOUNT'),

          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(user?.email ?? 'Signed out'),
            subtitle: const Text('Signed in'),
          ),
          ListTile(
            leading: Icon(Icons.logout, color: colorScheme.error),
            title: Text('Sign out', style: TextStyle(color: colorScheme.error)),
            onTap: () =>
                SessionService.signOut(ref.read(supabaseClientProvider)),
          ),

          const Divider(height: 24),
          _SectionHeader(theme: theme, label: 'ABOUT'),

          FutureBuilder<PackageInfo>(
            future: PackageInfo.fromPlatform(),
            builder: (context, snapshot) {
              final info = snapshot.data;
              final versionText = info == null
                  ? 'Loading...'
                  : 'Version ${info.version} (${info.buildNumber})';
              return ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('Slate'),
                subtitle: Text(versionText),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ExportDataTile extends StatefulWidget {
  const _ExportDataTile();

  @override
  State<_ExportDataTile> createState() => _ExportDataTileState();
}

class _ExportDataTileState extends State<_ExportDataTile> {
  bool _busy = false;

  Future<void> _export() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final now = DateTime.now();
      final bytes = buildExportZip(
        readExportTables(LocalDatabase.instance),
        exportedAt: now,
      );
      final fileName = exportZipFileName(now);

      if (Platform.isMacOS) {
        final location = await getSaveLocation(
          suggestedName: fileName,
          acceptedTypeGroups: [
            const XTypeGroup(label: 'Zip archive', extensions: ['zip']),
          ],
        );
        if (location == null) return;
        await File(location.path).writeAsBytes(bytes);
        messenger.showSnackBar(
          SnackBar(content: Text('Exported to ${location.path}')),
        );
      } else {
        final dir = await getTemporaryDirectory();
        await dir.create(recursive: true);
        final file = File('${dir.path}/$fileName');
        await file.writeAsBytes(bytes);
        if (!mounted) return;
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path, mimeType: 'application/zip')],
            subject: 'Slate export',
          ),
        );
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.archive_outlined),
      title: const Text('Export all data'),
      subtitle: const Text(
        'Tasks, notes, To Do and Tracker as a .zip (JSON, CSV, Markdown)',
      ),
      trailing: _busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      enabled: !_busy,
      onTap: _export,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final ThemeData theme;
  final String label;
  const _SectionHeader({required this.theme, required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Text(
        label,
        style: theme.textTheme.labelLarge?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}
