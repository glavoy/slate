import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/tracker_entry.dart';
import '../models/tracker_metric.dart';
import '../providers/settings_providers.dart';
import '../providers/tracker_providers.dart';
import '../utils/date_utils.dart' as du;
import '../utils/tracker_tile_stats.dart';
import '../widgets/tracker_metric_dialog.dart';
import 'tracker_metric_screen.dart';

class TrackerScreen extends ConsumerWidget {
  const TrackerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncMetrics = ref.watch(trackerMetricsProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        title: const Text(
          'Tracker',
          style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2),
        ),
        actions: const [],
      ),
      body: asyncMetrics.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (metrics) {
          if (metrics.isEmpty) {
            return const Center(
              child: Text(
                'No metrics yet — tap + to add one',
                style: TextStyle(fontSize: 16, color: Colors.grey),
              ),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: metrics.length,
            itemBuilder: (_, i) => _MetricCard(
              metric: metrics[i],
              theme: theme,
              colorScheme: colorScheme,
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: 'fab_tracker',
        tooltip: 'New metric',
        onPressed: () => createTrackerMetric(context, ref),
        child: const Icon(Icons.add),
      ),
    );
  }
}

/// "Today", "Yesterday" or the date, for an entry's stored date.
String formatTrackerDay(DateTime date, DateFormatStyle dateStyle) {
  final now = DateTime.now();
  final daysAgo = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(date.year, date.month, date.day)).inDays;
  if (daysAgo == 0) return 'Today';
  if (daysAgo == 1) return 'Yesterday';
  return du.formatDateAs(date, dateStyle);
}

/// Whether a yes/no metric has an entry dated today.
bool isDoneToday(List<TrackerEntry> entries) {
  final now = DateTime.now();
  return entries.any((e) {
    final at = e.recordedAt.toUtc();
    return at.year == now.year && at.month == now.month && at.day == now.day;
  });
}

class _MetricCard extends ConsumerWidget {
  final TrackerMetric metric;
  final ThemeData theme;
  final ColorScheme colorScheme;

  const _MetricCard({
    required this.metric,
    required this.theme,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncEntries = ref.watch(trackerEntriesProvider(metric.id));
    final dateStyle = ref.watch(dateFormatNotifierProvider);
    final entries = asyncEntries.value;
    final stats = entries == null
        ? null
        : buildTrackerTileStats(
            metric: metric,
            entries: entries,
            now: DateTime.now(),
            formatDay: (d) => formatTrackerDay(d, dateStyle),
          );

    Widget? trailing;
    if (metric.kind == TrackerMetricKind.yesNo && entries != null) {
      final done = isDoneToday(entries);
      trailing = IconButton(
        icon: Icon(
          done ? Icons.check_circle : Icons.radio_button_unchecked,
          color: done ? colorScheme.primary : null,
        ),
        iconSize: 28,
        tooltip: done ? 'Done today — tap to undo' : 'Mark done today',
        onPressed: () => ref
            .read(trackerEntriesProvider(metric.id).notifier)
            .setDone(DateTime.now(), !done),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Material(
        color: theme.brightness == Brightness.dark
            ? colorScheme.surfaceContainerHigh
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => TrackerMetricScreen(metric: metric),
            ),
          ),
          onLongPress: () => editTrackerMetric(context, ref, metric),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _MetricCardContent(
              metricName: metric.name,
              stats: stats,
              trailing: trailing,
              theme: theme,
              colorScheme: colorScheme,
            ),
          ),
        ),
      ),
    );
  }
}

class _MetricCardContent extends StatelessWidget {
  final String metricName;
  final List<TrackerStat>? stats;
  final Widget? trailing;
  final ThemeData theme;
  final ColorScheme colorScheme;

  const _MetricCardContent({
    required this.metricName,
    required this.stats,
    required this.trailing,
    required this.theme,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    final values = stats;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                metricName,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (trailing != null)
              SizedBox(height: 28, child: Center(child: trailing)),
          ],
        ),
        const SizedBox(height: 12),
        TrackerMetricStatsGrid(
          children: [
            if (values == null)
              for (var i = 0; i < 4; i++)
                _TrackerStatBlock(
                  label: '',
                  value: '...',
                  theme: theme,
                  colorScheme: colorScheme,
                )
            else
              for (final stat in values)
                _TrackerStatBlock(
                  label: stat.label,
                  value: stat.value,
                  theme: theme,
                  colorScheme: colorScheme,
                ),
          ],
        ),
      ],
    );
  }
}

class TrackerMetricStatsGrid extends StatelessWidget {
  final List<Widget> children;

  const TrackerMetricStatsGrid({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columnCount = constraints.maxWidth >= 600 ? 4 : 2;
        const spacing = 12.0;
        final itemWidth =
            (constraints.maxWidth - (columnCount - 1) * spacing) / columnCount;

        return Wrap(
          spacing: spacing,
          runSpacing: 14,
          children: [
            for (final child in children)
              SizedBox(width: itemWidth, child: child),
          ],
        );
      },
    );
  }
}

class _TrackerStatBlock extends StatelessWidget {
  final String label;
  final String value;
  final ThemeData theme;
  final ColorScheme colorScheme;

  const _TrackerStatBlock({
    required this.label,
    required this.value,
    required this.theme,
    required this.colorScheme,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.58),
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.86),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
