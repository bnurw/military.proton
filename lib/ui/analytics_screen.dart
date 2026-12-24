/// Gaming & Screen Analytics: usage graph, per-app usage with real
/// app names/icons, cap meters, weekly scorecard. Only today/week
/// totals exist per app; graphs show exactly those, nothing invented.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/analytics.dart';
import '../domain/contract.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Gaming caps, usage breakdown, and weekly scorecard.
class AnalyticsScreen extends StatefulWidget {
  /// Creates the analytics screen.
  const AnalyticsScreen({
    required this.contract,
    required this.platform,
    required this.scorecard,
    super.key,
  });

  /// The signed contract (caps + gaming apps).
  final DisciplineContract contract;

  /// Native bridge for usage data.
  final BlockerPlatform platform;

  /// Weekly scorecard derived by the app root from recorded data.
  final WeeklyScorecard scorecard;

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  List<UsageEntry>? _entries;
  Map<String, InstalledApp> _installed = const <String, InstalledApp>{};
  final Map<String, Uint8List?> _iconCache = <String, Uint8List?>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<UsageEntry> entries = await widget.platform.getUsageBreakdown();
    final List<InstalledApp> apps = await widget.platform.getInstalledApps();
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _installed = <String, InstalledApp>{
        for (final InstalledApp app in apps) app.packageName: app,
      };
    });
  }

  String _nameFor(String packageName) {
    final String? label = _installed[packageName]?.label;
    if (label != null && label.isNotEmpty) return label;
    final String last = packageName.split('.').last;
    if (last.isEmpty) return packageName;
    return '${last[0].toUpperCase()}${last.substring(1)}';
  }

  Widget _appIcon(String packageName, double size) {
    if (!_iconCache.containsKey(packageName)) {
      Uint8List? bytes;
      final String? base64 = _installed[packageName]?.iconBase64;
      if (base64 != null) {
        try {
          bytes = base64Decode(base64);
        } catch (_) {
          bytes = null;
        }
      }
      _iconCache[packageName] = bytes;
    }
    final Uint8List? bytes = _iconCache[packageName];
    if (bytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.24),
        child: Image.memory(bytes, width: size, height: size),
      );
    }
    final String name = _nameFor(packageName);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: AppColors.surfaceRaised,
        shape: BoxShape.circle,
      ),
      child: Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        style: AppType.body.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }

  void _openApp(UsageEntry entry) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => _AppUsagePage(
          entry: entry,
          name: _nameFor(entry.packageName),
          icon: _appIcon(entry.packageName, 56),
          isBlocked: widget.contract.blockedApps.contains(entry.packageName),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final DisciplineContract contract = widget.contract;
    final List<UsageEntry>? entries = _entries;
    final List<UsageEntry> sorted = entries == null
        ? const <UsageEntry>[]
        : (List<UsageEntry>.of(entries)..sort(
            (UsageEntry a, UsageEntry b) =>
                b.minutesToday.compareTo(a.minutesToday),
          ));
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: <Widget>[
        const Text('Gaming & screen', style: AppType.sectionTitle),
        const SizedBox(height: AppSpacing.xs),
        const Text(
          'Tap an app to see its graph.',
          style: AppType.bodySecondary,
        ),
        if (entries == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
            child: Center(
              child: CircularProgressIndicator(color: AppColors.accent),
            ),
          )
        else if (sorted.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Text(
              'No usage data. Grant usage access from the Blocker tab; '
              'nothing is estimated or invented here.',
              style: AppType.bodySecondary,
            ),
          )
        else ...<Widget>[
          const SectionHeader('Top apps today'),
          _UsageBarChart(
            entries: sorted.take(7).toList(),
            nameFor: _nameFor,
            onTap: _openApp,
          ),
          const SectionHeader('Per-app usage'),
          for (final UsageEntry entry in sorted)
            InkWell(
              onTap: () => _openApp(entry),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: AppColors.border, width: 0.7),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    _appIcon(entry.packageName, 44),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            _nameFor(entry.packageName),
                            style: AppType.body.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${formatDurationMinutes(entry.minutesToday)} '
                            'today · '
                            '${formatDurationMinutes(entry.minutesWeek)} week'
                            '${entry.isGaming ? ' · gaming' : ''}',
                            style: AppType.bodySecondary,
                          ),
                        ],
                      ),
                    ),
                    const CustomIcon(
                      CustomIconName.chevronRight,
                      size: 20,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
        ],
        const SectionHeader('Gaming caps'),
        if (entries != null) ...<Widget>[
          CapMeter(
            label: 'Gaming today',
            usedMinutes: gamingMinutesToday(entries),
            capMinutes: contract.gamingLimitMinutes,
          ),
          CapMeter(
            label: 'Gaming this week',
            usedMinutes: gamingMinutesWeek(entries),
            capMinutes: contract.gamingWeeklyLimitMinutes,
          ),
          if (contract.gamingApps.isEmpty)
            const Text(
              'No gaming apps categorised yet. Add them from Locked '
              'Settings — the cap then measures their combined time.',
              style: AppType.caption,
            ),
          const Text(
            'At 100% gaming apps lock for the rest of the day or week.',
            style: AppType.caption,
          ),
        ],
        const SectionHeader('Weekly scorecard'),
        if (!widget.scorecard.hasData)
          const Text(
            'No recorded days this week yet. The scorecard appears '
            'from real records only.',
            style: AppType.bodySecondary,
          )
        else ...<Widget>[
          RuleRow(label: 'Week', value: '${widget.scorecard.weekNumber}'),
          RuleRow(
            label: 'Consistency',
            value: '${widget.scorecard.consistencyPct.toStringAsFixed(0)}%',
          ),
          RuleRow(
            label: 'Bypass attempts',
            value: '${widget.scorecard.bypassAttempts}',
          ),
          RuleRow(
            label: 'Weakest window',
            value: widget.scorecard.weakestWindowLabel ?? 'None recorded',
          ),
        ],
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}

/// Bar chart: today (black) inside week total (blue), top apps.
/// Tap a bar to open that app.
class _UsageBarChart extends StatelessWidget {
  const _UsageBarChart({
    required this.entries,
    required this.nameFor,
    required this.onTap,
  });

  final List<UsageEntry> entries;
  final String Function(String) nameFor;
  final ValueChanged<UsageEntry> onTap;

  @override
  Widget build(BuildContext context) {
    final int maxWeek = entries.fold<int>(
      1,
      (int m, UsageEntry e) => math.max(m, e.minutesWeek),
    );
    Widget bar(double height, Color color) => Container(
      width: 26,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            for (final (Color color, String label) in <(Color, String)>[
              (AppColors.selectedFill, 'Today'),
              (AppColors.acceptedBlue, 'This week'),
            ]) ...<Widget>[
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(label, style: AppType.caption),
              const SizedBox(width: AppSpacing.md),
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        SizedBox(
          height: 190,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              for (final UsageEntry entry in entries)
                Expanded(
                  child: InkWell(
                    onTap: () => onTap(entry),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          formatDurationMinutes(entry.minutesToday),
                          style: AppType.caption.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        SizedBox(
                          height: 130,
                          child: Stack(
                            alignment: Alignment.bottomCenter,
                            children: <Widget>[
                              bar(
                                130 * entry.minutesWeek / maxWeek,
                                AppColors.acceptedBlue,
                              ),
                              bar(
                                130 * entry.minutesToday / maxWeek,
                                AppColors.selectedFill,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          nameFor(entry.packageName),
                          style: AppType.caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One app's own page: icon, name, today/week graph, status.
class _AppUsagePage extends StatelessWidget {
  const _AppUsagePage({
    required this.entry,
    required this.name,
    required this.icon,
    required this.isBlocked,
  });

  final UsageEntry entry;
  final String name;
  final Widget icon;
  final bool isBlocked;

  @override
  Widget build(BuildContext context) {
    final int weekAverage = (entry.minutesWeek / 7).round();
    final int maxValue = math.max(
      1,
      math.max(entry.minutesToday, entry.minutesWeek),
    );
    Widget stat(int minutes, String label) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(formatDurationMinutes(minutes), style: AppType.numeral),
          Text(label, style: AppType.bodySecondary),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: <Widget>[
            Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const CustomIcon(CustomIconName.arrowLeft, size: 22),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: <Widget>[
                icon,
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(name, style: AppType.sectionTitle),
                      Text(
                        entry.isGaming
                            ? 'Gaming app'
                            : isBlocked
                            ? 'Blocked app'
                            : 'Normal app',
                        style: AppType.bodySecondary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              children: <Widget>[
                stat(entry.minutesToday, 'today'),
                Container(width: 0.7, height: 64, color: AppColors.border),
                const SizedBox(width: AppSpacing.lg),
                stat(entry.minutesWeek, 'this week'),
              ],
            ),
            const SectionHeader('Graph'),
            _GraphBar(
              label: 'Today',
              minutes: entry.minutesToday,
              fraction: entry.minutesToday / maxValue,
              color: AppColors.selectedFill,
            ),
            _GraphBar(
              label: 'Daily average this week',
              minutes: weekAverage,
              fraction: weekAverage / maxValue,
              color: AppColors.acceptedBlue,
            ),
            _GraphBar(
              label: 'This week total',
              minutes: entry.minutesWeek,
              fraction: entry.minutesWeek / maxValue,
              color: AppColors.acceptedBlue,
            ),
            const SizedBox(height: AppSpacing.md),
            const Text(
              'Only today and week totals are recorded, so the graph '
              'shows exactly those. Nothing is invented.',
              style: AppType.caption,
            ),
          ],
        ),
      ),
    );
  }
}

class _GraphBar extends StatelessWidget {
  const _GraphBar({
    required this.label,
    required this.minutes,
    required this.fraction,
    required this.color,
  });

  final String label;
  final int minutes;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(child: Text(label, style: AppType.bodySecondary)),
              Text(
                formatDurationMinutes(minutes),
                style: AppType.body.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: LinearProgressIndicator(
              value: fraction.clamp(0, 1).toDouble(),
              minHeight: 12,
              backgroundColor: AppColors.surfaceRaised,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
