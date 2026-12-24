/// Gaming & Screen Analytics parts, each on its own page inside
/// the Analytics tab (Nur: page inside page, full details inside,
/// nothing mixed on one page). Usage graph, per-app usage with
/// real app names/icons, cap meters, weekly scorecard. History
/// comes from the Android system usage log (UsageStats, last 50
/// days) merged over locally stored snapshots (encrypted, max 90
/// days) — real past record even if the app was never opened.
/// Graph ranges 1D/7D/30D/50D; days with no record are honest
/// empty bars, never invented.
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

/// Which analytics part a page shows. One part per page.
enum AnalyticsPart {
  /// Usage graph with 1D/7D/30D/50D range.
  graph,

  /// Per-app usage rows, real name + icon, tap opens app page.
  topApps,

  /// Gaming cap meters.
  gamingCaps,

  /// Weekly scorecard rows.
  scorecard,
}

/// One analytics part (graph / top apps / caps / scorecard),
/// shown alone on its own page inside the Analytics tab.
class AnalyticsSection extends StatefulWidget {
  /// Creates one analytics part.
  const AnalyticsSection({
    required this.contract,
    required this.platform,
    required this.scorecard,
    required this.store,
    required this.today,
    required this.part,
    super.key,
  });

  /// Which part this page shows.
  final AnalyticsPart part;

  /// The signed contract (caps + gaming apps).
  final DisciplineContract contract;

  /// Native bridge for usage data.
  final BlockerPlatform platform;

  /// Weekly scorecard derived by the app root from recorded data.
  final WeeklyScorecard scorecard;

  /// Encrypted local store for the daily usage history.
  final ContractStore store;

  /// Contract-local today (history date key).
  final DateTime today;

  @override
  State<AnalyticsSection> createState() => _AnalyticsSectionState();
}

class _AnalyticsSectionState extends State<AnalyticsSection> {
  List<UsageEntry>? _entries;
  List<UsageHistoryDay> _history = const <UsageHistoryDay>[];
  int _rangeDays = 1;
  Map<String, InstalledApp> _installed = const <String, InstalledApp>{};
  final Map<String, Uint8List?> _iconCache = <String, Uint8List?>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.part == AnalyticsPart.scorecard) return;
    final List<UsageEntry> entries = await widget.platform.getUsageBreakdown();
    final List<InstalledApp> apps = await widget.platform.getInstalledApps();
    // System usage log (last 50 days) wins over stored snapshots;
    // snapshot recording stays as fallback (iOS / no log).
    final List<UsageHistoryDay> systemDays = await widget.platform
        .getUsageHistoryDays(days: 50);
    final List<UsageHistoryDay> history = systemDays.isNotEmpty
        ? await widget.store.mergeSystemUsageHistory(systemDays)
        : entries.isEmpty
        ? await widget.store.loadUsageHistory()
        : await widget.store.recordUsageSnapshot(entries, widget.today);
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _history = history;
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
          history: _history,
          today: widget.today,
        ),
      ),
    );
  }

  Widget _loading() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
      child: Center(child: CircularProgressIndicator(color: AppColors.accent)),
    );
  }

  Widget _noData() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Text(
        'No usage data. Grant usage access from the Blocker tab; '
        'nothing is estimated or invented here.',
        style: AppType.bodySecondary,
      ),
    );
  }

  List<Widget> _graphPart(List<UsageEntry> sorted) {
    return <Widget>[
      Text(
        _rangeDays == 1 ? 'Top apps today' : 'Screen time per day',
        style: AppType.body.copyWith(fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: AppSpacing.md),
      _RangeChips(
        rangeDays: _rangeDays,
        onChanged: (int days) => setState(() => _rangeDays = days),
      ),
      const SizedBox(height: AppSpacing.md),
      if (_rangeDays == 1)
        _UsageBarChart(
          entries: sorted.take(7).toList(),
          nameFor: _nameFor,
          onTap: _openApp,
        )
      else
        _DailyBarChart(
          bars: usageRangeSeries(_history, widget.today, _rangeDays),
          recordedDays: usageRangeSeries(
            _history,
            widget.today,
            _rangeDays,
          ).where((UsageDayBar b) => b.minutes != null).length,
          rangeDays: _rangeDays,
        ),
    ];
  }

  List<Widget> _topAppsPart(List<UsageEntry> sorted) {
    return <Widget>[
      const Text('Tap an app to see its graph.', style: AppType.bodySecondary),
      const SizedBox(height: AppSpacing.sm),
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
    ];
  }

  List<Widget> _capsPart(List<UsageEntry> entries) {
    final DisciplineContract contract = widget.contract;
    return <Widget>[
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
    ];
  }

  List<Widget> _scorecardPart() {
    if (!widget.scorecard.hasData) {
      return const <Widget>[
        Text(
          'No recorded days this week yet. The scorecard appears '
          'from real records only.',
          style: AppType.bodySecondary,
        ),
      ];
    }
    return <Widget>[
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
    ];
  }

  @override
  Widget build(BuildContext context) {
    final List<UsageEntry>? entries = _entries;
    final List<UsageEntry> sorted = entries == null
        ? const <UsageEntry>[]
        : (List<UsageEntry>.of(entries)..sort(
            (UsageEntry a, UsageEntry b) =>
                b.minutesToday.compareTo(a.minutesToday),
          ));
    final List<Widget> children = switch (widget.part) {
      AnalyticsPart.scorecard => _scorecardPart(),
      AnalyticsPart.graph =>
        entries == null
            ? <Widget>[_loading()]
            : sorted.isEmpty
            ? <Widget>[_noData()]
            : _graphPart(sorted),
      AnalyticsPart.topApps =>
        entries == null
            ? <Widget>[_loading()]
            : sorted.isEmpty
            ? <Widget>[_noData()]
            : _topAppsPart(sorted),
      AnalyticsPart.gamingCaps =>
        entries == null ? <Widget>[_loading()] : _capsPart(entries),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

/// Range selector on top of the graph (Nur): 1D / 7D / 30D / 50D.
/// Selected = dark fill, white label, no tick.
class _RangeChips extends StatelessWidget {
  const _RangeChips({required this.rangeDays, required this.onChanged});

  final int rangeDays;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        for (final int days in const <int>[1, 7, 30, 50]) ...<Widget>[
          InkWell(
            onTap: () => onChanged(days),
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: rangeDays == days
                    ? AppColors.selectedFill
                    : AppColors.surface,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(
                  color: rangeDays == days
                      ? AppColors.selectedFill
                      : AppColors.border,
                ),
              ),
              child: Text(
                '${days}D',
                style: AppType.body.copyWith(
                  fontWeight: FontWeight.w600,
                  color: rangeDays == days
                      ? AppColors.onAccent
                      : AppColors.textPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
      ],
    );
  }
}

/// Bars per day from recorded history. No record = short grey bar.
class _DailyBarChart extends StatelessWidget {
  const _DailyBarChart({
    required this.bars,
    required this.recordedDays,
    required this.rangeDays,
  });

  final List<UsageDayBar> bars;
  final int recordedDays;
  final int rangeDays;

  @override
  Widget build(BuildContext context) {
    final int maxMinutes = bars.fold<int>(
      1,
      (int m, UsageDayBar b) => math.max(m, b.minutes ?? 0),
    );
    final int labelEvery = rangeDays <= 7 ? 1 : (rangeDays <= 30 ? 5 : 10);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          height: 170,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              for (int i = 0; i < bars.length; i++)
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      if (rangeDays <= 7 && bars[i].minutes != null)
                        Text(
                          formatDurationMinutes(bars[i].minutes!),
                          style: AppType.caption.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      const SizedBox(height: AppSpacing.xs),
                      Container(
                        width: rangeDays <= 7 ? 26 : 8,
                        height: bars[i].minutes == null
                            ? 6
                            : math
                                  .max(4, 120 * bars[i].minutes! / maxMinutes)
                                  .toDouble(),
                        decoration: BoxDecoration(
                          color: bars[i].minutes == null
                              ? AppColors.surfaceRaised
                              : i == bars.length - 1
                              ? AppColors.acceptedBlue
                              : AppColors.selectedFill,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(6),
                          ),
                          border: bars[i].minutes == null
                              ? Border.all(color: AppColors.border)
                              : null,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        i % labelEvery == 0 || i == bars.length - 1
                            ? '${bars[i].date.day}/${bars[i].date.month}'
                            : '',
                        style: AppType.caption,
                        maxLines: 1,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (recordedDays < rangeDays) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'From the phone usage log. The phone keeps this log '
            'for a limited time, so older days may be missing. '
            'Grey bars are days with no record.',
            style: AppType.caption,
          ),
        ],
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

/// One app's own page: icon, name, range graph, status.
class _AppUsagePage extends StatefulWidget {
  const _AppUsagePage({
    required this.entry,
    required this.name,
    required this.icon,
    required this.isBlocked,
    required this.history,
    required this.today,
  });

  final UsageEntry entry;
  final String name;
  final Widget icon;
  final bool isBlocked;
  final List<UsageHistoryDay> history;
  final DateTime today;

  @override
  State<_AppUsagePage> createState() => _AppUsagePageState();
}

class _AppUsagePageState extends State<_AppUsagePage> {
  int _rangeDays = 7;

  @override
  Widget build(BuildContext context) {
    final UsageEntry entry = widget.entry;
    final String name = widget.name;
    final Widget icon = widget.icon;
    final bool isBlocked = widget.isBlocked;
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
            _RangeChips(
              rangeDays: _rangeDays,
              onChanged: (int days) => setState(() => _rangeDays = days),
            ),
            const SizedBox(height: AppSpacing.md),
            if (_rangeDays == 1) ...<Widget>[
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
            ] else
              _DailyBarChart(
                bars: usageRangeSeries(
                  widget.history,
                  widget.today,
                  _rangeDays,
                  packageName: entry.packageName,
                ),
                recordedDays: usageRangeSeries(
                  widget.history,
                  widget.today,
                  _rangeDays,
                  packageName: entry.packageName,
                ).where((UsageDayBar b) => b.minutes != null).length,
                rangeDays: _rangeDays,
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
