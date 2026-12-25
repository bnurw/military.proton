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
import '../domain/focus.dart';
import '../domain/weekly_xp.dart';
import '../foundation/custom_icons.dart';
import '../foundation/dot_widgets.dart';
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

  /// Smart groups by average daily use (needs 3 recorded days).
  smartGroups,

  /// Weekly XP leaderboard: this week by day and subject, ranked
  /// against your own past weeks. Offline, no other people.
  weeklyXp,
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
  int? _blockedNotificationsToday;
  ({int today, int total})? _walkedAway;
  List<UsageHistoryDay> _history = const <UsageHistoryDay>[];
  int _rangeDays = 1;
  List<FocusSession>? _focusSessions;
  Map<String, InstalledApp> _installed = const <String, InstalledApp>{};
  final Map<String, Uint8List?> _iconCache = <String, Uint8List?>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.part == AnalyticsPart.scorecard) return;
    if (widget.part == AnalyticsPart.weeklyXp) {
      // Local focus sessions only: no usage access, no server.
      final List<FocusSession> sessions = await widget.store
          .loadFocusSessions();
      if (!mounted) return;
      setState(() => _focusSessions = sessions);
      return;
    }
    try {
      await _loadInner();
    } catch (_) {
      // A platform/store failure must not spin forever: fall through
      // to the honest no-data state, never invented numbers.
      if (!mounted) return;
      setState(() => _entries = const <UsageEntry>[]);
    }
  }

  Future<void> _loadInner() async {
    // Independent of usage access: the native listener counter is
    // readable even when UsageStats is not granted.
    final int? blockedToday = await widget.platform
        .getBlockedNotificationsToday();
    final ({int today, int total})? walkedAway = await widget.platform
        .getWalkedAwayStats();
    _walkedAway = walkedAway;
    // Keep it even if the usage load below fails: the catch in
    // _load still renders the row from this field.
    _blockedNotificationsToday = blockedToday;
    final List<UsageEntry> entries = await widget.platform.getUsageBreakdown();
    final List<InstalledApp> apps = await widget.platform.getInstalledApps();
    // System usage log (last 50 days) wins over stored snapshots;
    // snapshot recording stays as fallback (iOS / no log).
    final List<UsageHistoryDay> systemDays = await widget.platform
        .getUsageHistoryDays();
    final List<UsageHistoryDay> history = systemDays.isNotEmpty
        ? await widget.store.mergeSystemUsageHistory(systemDays)
        : entries.isEmpty
        ? await widget.store.loadUsageHistory()
        : await widget.store.recordUsageSnapshot(entries, widget.today);
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _blockedNotificationsToday = blockedToday;
      _walkedAway = walkedAway;
      _history = history;
      _installed = <String, InstalledApp>{
        for (final InstalledApp app in apps) app.packageName: app,
      };
    });
  }

  String _nameFor(String packageName) {
    final String? label = _installed[packageName]?.label.trim();
    if (label != null && label.isNotEmpty) return label;
    // No installed label (uninstalled / iOS): readable name from the
    // last meaningful segment, never the raw package name.
    final List<String> segments = packageName
        .split('.')
        .where((String part) => part.isNotEmpty)
        .toList();
    if (segments.isEmpty) return 'Unknown app';
    const Set<String> generic = <String>{
      'android',
      'app',
      'apps',
      'client',
      'mobile',
    };
    String last = segments.last;
    if (generic.contains(last.toLowerCase()) && segments.length > 1) {
      last = segments[segments.length - 2];
    }
    final String spaced = last
        .replaceAll(RegExp('[_-]+'), ' ')
        .replaceAllMapped(RegExp('(?<=[a-z0-9])(?=[A-Z])'), (Match _) => ' ')
        .trim();
    if (spaced.isEmpty) return 'Unknown app';
    return spaced
        .split(' ')
        .map(
          (String word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  Widget _appIcon(String packageName, double size) {
    if (!_iconCache.containsKey(packageName)) {
      Uint8List? bytes;
      final String? base64 = _installed[packageName]?.iconBase64;
      if (base64 != null && base64.isNotEmpty) {
        try {
          final Uint8List decoded = base64Decode(base64);
          bytes = decoded.isEmpty ? null : decoded;
        } catch (_) {
          bytes = null;
        }
      }
      _iconCache[packageName] = bytes;
    }
    final Uint8List? bytes = _iconCache[packageName];
    final BorderRadius radius = BorderRadius.circular(size * 0.24);
    Widget fallback() {
      final String name = _nameFor(packageName);
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surfaceRaised,
          borderRadius: radius,
          border: Border.all(color: AppColors.border, width: 0.7),
        ),
        child: Text(
          name.isEmpty ? '?' : name[0].toUpperCase(),
          style: AppType.body.copyWith(fontWeight: FontWeight.w700),
        ),
      );
    }

    if (bytes != null) {
      return ClipRRect(
        borderRadius: radius,
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          // Decode near display size, not full icon resolution.
          cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
          // Valid base64 can still be a corrupt image: letter fallback,
          // never a broken-image box.
          errorBuilder: (
            BuildContext context,
            Object error,
            StackTrace? stack,
          ) => fallback(),
        ),
      );
    }
    return fallback();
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

  List<Widget> _smartGroupsPart() {
    final SmartGroups result = smartGroups(_history);
    if (!result.ready) {
      return <Widget>[
        const SizedBox(height: AppSpacing.lg),
        const Center(child: DotRingLoading(size: 120)),
        const SizedBox(height: AppSpacing.lg),
        Text(
          'Smart groups need at least 3 days of usage to make '
          'good groups. ${result.daysRecorded} of 3 days recorded '
          'so far. Check back in a few days.',
          style: AppType.bodySecondary,
          textAlign: TextAlign.center,
        ),
      ];
    }
    return <Widget>[
      Text(
        'Grouped by average use over ${result.daysRecorded} '
        'recorded days. Real records only.',
        style: AppType.bodySecondary,
      ),
      for (final SmartGroup group in result.groups) ...<Widget>[
        const SizedBox(height: AppSpacing.lg),
        SectionHeader(
          group.title,
          icon: CustomIconName.chart,
          subtitle: group.subtitle,
        ),
        for (final app in group.apps)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Row(
              children: <Widget>[
                _appIcon(app.packageName, 40),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    _nameFor(app.packageName),
                    style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${formatDurationMinutes(app.avgMinutes)} a day',
                  style: AppType.bodySecondary,
                ),
              ],
            ),
          ),
      ],
    ];
  }

  static const List<String> _monthNames = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  static const List<String> _dayNames = <String>[
    'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun',
  ];

  String _shortDate(DateTime date) =>
      '${date.day} ${_monthNames[date.month - 1]}';

  /// Weekly XP leaderboard (offline): this week by day and by
  /// subject, ranked only against your own past weeks. Pastel
  /// fills with dark text; every number comes from the focus
  /// sessions stored on this phone.
  List<Widget> _weeklyXpPart() {
    final WeeklyXpBoard board = deriveWeeklyXpBoard(
      _focusSessions ?? const <FocusSession>[],
      widget.today,
    );
    final DateTime weekEnd = board.weekStart.add(
      const Duration(days: 6),
    );
    final int delta = board.deltaVsPreviousWeek;
    final int maxDayXp = board.days.fold<int>(
      1,
      (int m, WeeklyXpDay d) => math.max(m, d.xp),
    );
    final int maxSubjectXp = board.subjects.fold<int>(
      1,
      (int m, WeeklyXpSubject s) => math.max(m, s.xp),
    );
    const TextStyle tabular = TextStyle(
      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    );
    return <Widget>[
      Container(
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: AppColors.pastelLavender,
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'This week · ${_shortDate(board.weekStart)} – '
              '${_shortDate(weekEnd)}',
              style: AppType.bodySecondary.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  '${board.totalXp}',
                  style: AppType.numeral.copyWith(fontSize: 44),
                ),
                const SizedBox(width: AppSpacing.sm),
                const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text(
                    'XP',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: delta >= 0
                        ? AppColors.pastelMint
                        : AppColors.pastelPink,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                  child: Text(
                    delta >= 0
                        ? '+$delta vs last week'
                        : '$delta vs last week',
                    style: tabular.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              board.hasSessionsThisWeek
                  ? '${board.sessionCount} '
                        '${board.sessionCount == 1 ? 'session' : 'sessions'} · '
                        '${formatDurationMinutes(board.totalMinutes)} '
                        'focused · rank ${board.currentWeekRank} of '
                        'your last ${board.weeks.length} weeks'
                  : 'No focus sessions yet this week. '
                        'Finish one and your XP lands here.',
              style: AppType.bodySecondary.copyWith(
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      const Text(
        'Only you on this board. It is worked out on this phone '
        'from your focus sessions — no server, no other people.',
        style: AppType.caption,
      ),
      const SectionHeader(
        'XP by day',
        icon: CustomIconName.chart,
        subtitle: 'Monday to Sunday. Today is outlined.',
      ),
      SizedBox(
        height: 150,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            for (int i = 0; i < board.days.length; i++)
              Expanded(
                child: Semantics(
                  label:
                      '${_dayNames[i]} ${_shortDate(board.days[i].date)}: '
                      '${board.days[i].isFuture ? 'still to come' : '${board.days[i].xp} XP'}',
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        board.days[i].isFuture
                            ? '·'
                            : '${board.days[i].xp}',
                        style: tabular.copyWith(
                          fontSize: 12,
                          fontWeight: board.days[i].isToday
                              ? FontWeight.w800
                              : FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Container(
                        width: 26,
                        height: board.days[i].isFuture
                            ? 8
                            : math
                                  .max(
                                    8,
                                    92 * board.days[i].xp / maxDayXp,
                                  )
                                  .toDouble(),
                        decoration: BoxDecoration(
                          color: board.days[i].isFuture
                              ? AppColors.surface
                              : AppColors.sectionHues[i %
                                    AppColors.sectionHues.length],
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(6),
                          ),
                          border: Border.all(
                            color: board.days[i].isToday
                                ? AppColors.textPrimary
                                : AppColors.border,
                            width: board.days[i].isToday ? 1.6 : 0.7,
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        _dayNames[i],
                        style: AppType.caption.copyWith(
                          fontWeight: board.days[i].isToday
                              ? FontWeight.w800
                              : FontWeight.w500,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        '${board.days[i].date.day}',
                        style: tabular.copyWith(
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      const SectionHeader(
        'XP by subject',
        icon: CustomIconName.timer,
        subtitle: 'This week, most XP first.',
      ),
      if (board.subjects.isEmpty)
        const Text(
          'No subject XP yet this week.',
          style: AppType.bodySecondary,
        )
      else
        for (int i = 0; i < board.subjects.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
            child: Row(
              children: <Widget>[
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.sectionHues[i %
                        AppColors.sectionHues.length],
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: tabular.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              board.subjects[i].subject,
                              style: AppType.body.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '${board.subjects[i].xp} XP',
                            style: tabular.copyWith(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        child: LinearProgressIndicator(
                          value: board.subjects[i].xp / maxSubjectXp,
                          minHeight: 9,
                          backgroundColor: AppColors.surfaceRaised,
                          color: AppColors.sectionHues[i %
                              AppColors.sectionHues.length],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${formatDurationMinutes(board.subjects[i].minutes)} · '
                        '${board.subjects[i].sessions} '
                        '${board.subjects[i].sessions == 1 ? 'session' : 'sessions'}',
                        style: AppType.caption,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      const SectionHeader(
        'Your weeks',
        icon: CustomIconName.calculator,
        subtitle: 'This week ranked against your own past weeks.',
      ),
      for (int i = 0; i < board.weeks.length; i++)
        Container(
          margin: const EdgeInsets.only(bottom: AppSpacing.sm),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: board.weeks[i].isCurrent
                ? AppColors.pastelYellow
                : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(
              color: board.weeks[i].isCurrent
                  ? AppColors.textPrimary
                  : AppColors.border,
              width: board.weeks[i].isCurrent ? 1.2 : 0.7,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.sectionHues[i %
                      AppColors.sectionHues.length],
                  shape: BoxShape.circle,
                ),
                child: Text(
                  '${i + 1}',
                  style: tabular.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      board.weeks[i].isCurrent
                          ? 'This week'
                          : 'Week of ${_shortDate(board.weeks[i].weekStart)}',
                      style: AppType.body.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      board.weeks[i].sessions == 0
                          ? 'No sessions recorded'
                          : '${formatDurationMinutes(board.weeks[i].minutes)} · '
                                '${board.weeks[i].sessions} '
                                '${board.weeks[i].sessions == 1 ? 'session' : 'sessions'}'
                                '${board.weeks[i].isCurrent ? ' · still running' : ''}',
                      style: AppType.caption.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '${board.weeks[i].xp} XP',
                style: tabular.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      const Text(
        'Completed minute = 2 XP plus a 10 XP finish bonus. '
        'Stopped early = 1 XP a minute. Same XP as your level.',
        style: AppType.caption,
      ),
    ];
  }

  Widget _loading() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
      child: Column(
        children: <Widget>[
          DotRingLoading(),
          SizedBox(height: AppSpacing.md),
          Text('Reading usage from this phone…', style: AppType.bodySecondary),
        ],
      ),
    );
  }

  Widget _noData() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              CustomIcon(CustomIconName.chart),
              SizedBox(width: AppSpacing.sm),
              Text('No usage data yet', style: AppType.sectionTitle),
            ],
          ),
          SizedBox(height: AppSpacing.sm),
          Text(
            'Nothing is estimated or invented here. To see real '
            'usage, open the Blocker tab and turn on Usage access.',
            style: AppType.bodySecondary,
          ),
        ],
      ),
    );
  }

  List<Widget> _graphPart(List<UsageEntry> sorted) {
    return <Widget>[
      Text(
        _rangeDays == 1 ? 'Top apps today' : 'Screen time per day',
        style: AppType.sectionTitle,
      ),
      const SizedBox(height: 2),
      Text(
        _rangeDays == 1
            ? 'Black bar is today, blue bar is this week. '
                  'Tap a bar to open that app.'
            : 'One bar for each day. Blue is today, '
                  'grey means no record for that day.',
        style: AppType.sectionSubtitle,
      ),
      const SizedBox(height: AppSpacing.lg),
      const Text(
        'Choose the range',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textSecondary,
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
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
        Builder(
          builder: (BuildContext context) {
            final List<UsageDayBar> bars = usageRangeSeries(
              _history,
              widget.today,
              _rangeDays,
            );
            return _DailyBarChart(
              bars: bars,
              recordedDays: bars
                  .where((UsageDayBar b) => b.minutes != null)
                  .length,
              rangeDays: _rangeDays,
            );
          },
        ),
    ];
  }

  List<Widget> _topAppsPart(List<UsageEntry> sorted) {
    return <Widget>[
      const Text(
        'Time used today, then this week. '
        'Tap an app to see its own graph.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.sm),
      for (int i = 0; i < sorted.length; i++)
        InkWell(
          onTap: () => _openApp(sorted[i]),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            decoration: BoxDecoration(
              border: i == sorted.length - 1
                  ? null
                  : const Border(
                      bottom: BorderSide(color: AppColors.border, width: 0.7),
                    ),
            ),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 28,
                  child: Text(
                    '${i + 1}',
                    style: AppType.bodySecondary.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
                _appIcon(sorted[i].packageName, 44),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _nameFor(sorted[i].packageName),
                        style: AppType.body.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text.rich(
                        TextSpan(
                          children: <InlineSpan>[
                            TextSpan(
                              text:
                                  '${formatDurationMinutes(sorted[i].minutesToday)} '
                                  'today',
                              style: AppType.body.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            TextSpan(
                              text:
                                  ', ${formatDurationMinutes(sorted[i].minutesWeek)} '
                                  'this week'
                                  '${sorted[i].isGaming ? ', gaming app' : ''}',
                              style: AppType.bodySecondary,
                            ),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  'Graph',
                  style: AppType.bodySecondary.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 2),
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

  Widget _blockedNotificationsRow() {
    final int? count = _blockedNotificationsToday;
    return RuleRow(
      label: 'Notifications blocked today',
      value: count == null
          ? 'Not available on this phone'
          : '$count ${count == 1 ? 'notification' : 'notifications'} '
                'kept silent',
      note: 'Kept silent by your notification windows.',
    );
  }

  Widget _walkedAwayRow() {
    final ({int today, int total})? walked = _walkedAway;
    return RuleRow(
      label: 'Walked away',
      value: walked == null
          ? 'Not available on this phone'
          : '${walked.today} today, ${walked.total} in this contract',
      note: 'Times you saw the lock screen and chose not to open.',
    );
  }

  List<Widget> _capsPart(List<UsageEntry> entries) {
    final DisciplineContract contract = widget.contract;
    return <Widget>[
      const Text(
        'Gaming time used, against the cap in your contract.',
        style: AppType.bodySecondary,
      ),
      const SizedBox(height: AppSpacing.md),
      // Cap meters measure the contract's gaming apps only, the
      // same set the native cap enforces. The native gaming flag
      // also covers game-category apps outside the contract and
      // read higher than enforcement.
      CapMeter(
        label: 'Gaming today',
        usedMinutes: gamingMinutesToday(entries, packages: contract.gamingApps),
        capMinutes: contract.gamingLimitMinutes,
        note: 'At 100%, gaming apps lock for the rest of the day.',
      ),
      CapMeter(
        label: 'Gaming this week',
        usedMinutes: gamingMinutesWeek(entries, packages: contract.gamingApps),
        capMinutes: contract.gamingWeeklyLimitMinutes,
        note: 'At 100%, gaming apps lock for the rest of the week.',
      ),
      _blockedNotificationsRow(),
      _walkedAwayRow(),
      const SizedBox(height: AppSpacing.sm),
      if (contract.gamingApps.isEmpty) ...<Widget>[
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'No gaming apps yet',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'Add gaming apps in the Locked tab. The cap then '
          'measures their combined time.',
          style: AppType.bodySecondary,
        ),
      ],
    ];
  }

  List<Widget> _scorecardPart() {
    if (!widget.scorecard.hasData) {
      return const <Widget>[
        Row(
          children: <Widget>[
            CustomIcon(CustomIconName.calculator),
            SizedBox(width: AppSpacing.sm),
            Text('No scorecard yet', style: AppType.sectionTitle),
          ],
        ),
        SizedBox(height: AppSpacing.sm),
        Text(
          'No recorded days this week yet. The scorecard appears '
          'from real records only, never from a guess.',
          style: AppType.bodySecondary,
        ),
      ];
    }
    return <Widget>[
      RuleRow(
        label: 'Week',
        value: 'Week ${widget.scorecard.weekNumber}',
        note: 'Week of your 90 days.',
      ),
      RuleRow(
        label: 'Consistency',
        value: '${widget.scorecard.consistencyPct.toStringAsFixed(0)}%',
        note: 'Completed days, as a share of the days so far this week.',
      ),
      RuleRow(
        label: 'Bypass attempts',
        value: '${widget.scorecard.bypassAttempts}',
        note: 'Attempts to bypass or tamper with the lock this week.',
      ),
      RuleRow(
        label: 'Weakest window',
        value: widget.scorecard.weakestWindowLabel ?? 'None recorded',
        note: 'The two hours with the most missed anchors or attempts.',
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
      AnalyticsPart.weeklyXp =>
        _focusSessions == null ? <Widget>[_loading()] : _weeklyXpPart(),
      AnalyticsPart.smartGroups =>
        entries == null ? <Widget>[_loading()] : _smartGroupsPart(),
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
        entries == null
            ? <Widget>[_loading()]
            : entries.isEmpty
            // No usage access hides the meters, not the blocked
            // count: that counter does not depend on UsageStats.
            ? <Widget>[
                _blockedNotificationsRow(),
                _walkedAwayRow(),
                _noData(),
              ]
            : _capsPart(entries),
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
    // Equal cells that never move or resize on tap (Nur), 48 high.
    return Row(
      children: <Widget>[
        for (final int days in const <int>[1, 7, 30, 50]) ...<Widget>[
          if (days != 1) const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Semantics(
              button: true,
              selected: rangeDays == days,
              label: '$days days',
              child: Material(
                color: rangeDays == days
                    ? AppColors.selectedFill
                    : AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  side: BorderSide(
                    color: rangeDays == days
                        ? AppColors.selectedFill
                        : AppColors.border,
                  ),
                ),
                child: InkWell(
                  onTap: () => onChanged(days),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  child: SizedBox(
                    height: 48,
                    child: Center(
                      child: Text(
                        days == 1 ? '1 day' : '$days days',
                        style: AppType.body.copyWith(
                          fontWeight: FontWeight.w600,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                          color: rangeDays == days
                              ? AppColors.onAccent
                              : AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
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
        Row(
          children: <Widget>[
            const Expanded(
              child: Text(
                'Highest day in this range',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            Text(
              formatDurationMinutes(maxMinutes),
              style: AppType.body.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        const _ChartLegend(
          items: <(Color, String)>[
            (AppColors.selectedFill, 'Recorded day'),
            (AppColors.acceptedBlue, 'Today'),
            (AppColors.surfaceRaised, 'No record'),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            // Bar width follows the real column width: a fixed 8px bar
            // overlapped neighbours at 50D (~6px per day).
            final double columnWidth = bars.isEmpty
                ? 0
                : constraints.maxWidth / bars.length;
            final double barWidth = (columnWidth * 0.62)
                .clamp(3.0, 26.0)
                .toDouble();
            return SizedBox(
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
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                formatDurationMinutes(
                                  math.max(0, bars[i].minutes!),
                                ),
                                style: AppType.caption.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                                maxLines: 1,
                              ),
                            ),
                          const SizedBox(height: AppSpacing.xs),
                          Container(
                            width: barWidth,
                            // No record stays shorter than a recorded
                            // zero day, so grey never reads as usage.
                            height: bars[i].minutes == null
                                ? 3
                                : math
                                      .max(
                                        6,
                                        120 *
                                            math.max(0, bars[i].minutes!) /
                                            maxMinutes,
                                      )
                                      .toDouble(),
                            decoration: BoxDecoration(
                              color: bars[i].minutes == null
                                  ? AppColors.surfaceRaised
                                  : i == bars.length - 1
                                  ? AppColors.acceptedBlue
                                  : AppColors.selectedFill,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(2),
                              ),
                              border: bars[i].minutes == null
                                  ? Border.all(color: AppColors.border)
                                  : null,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          // Date labels are wider than one day column at
                          // 30D/50D: let them use the empty columns
                          // between labelled days instead of truncating.
                          OverflowBox(
                            maxWidth: 44,
                            child: Text(
                              i % labelEvery == 0 || i == bars.length - 1
                                  ? '${bars[i].date.day}/${bars[i].date.month}'
                                  : '',
                              style: AppType.caption.copyWith(
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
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
    // Scale by the larger of today/week per app: today can exceed the
    // stored week total (week rollover), and the black bar must never
    // overflow the chart height.
    final int maxValue = entries.fold<int>(
      1,
      (int m, UsageEntry e) =>
          math.max(m, math.max(e.minutesWeek, e.minutesToday)),
    );
    Widget bar(double height, Color color, double width) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _ChartLegend(
          items: <(Color, String)>[
            (AppColors.selectedFill, 'Today'),
            (AppColors.acceptedBlue, 'This week'),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double columnWidth = entries.isEmpty
                ? 0
                : constraints.maxWidth / entries.length;
            final double barWidth = (columnWidth * 0.56)
                .clamp(10.0, 26.0)
                .toDouble();
            return SizedBox(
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
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                formatDurationMinutes(
                                  math.max(0, entry.minutesToday),
                                ),
                                style: AppType.caption.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                                maxLines: 1,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            SizedBox(
                              height: 130,
                              child: Stack(
                                alignment: Alignment.bottomCenter,
                                children: <Widget>[
                                  bar(
                                    130 *
                                        math.max(0, entry.minutesWeek) /
                                        maxValue,
                                    AppColors.acceptedBlue,
                                    barWidth,
                                  ),
                                  bar(
                                    130 *
                                        math.max(0, entry.minutesToday) /
                                        maxValue,
                                    AppColors.selectedFill,
                                    barWidth,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs,
                              ),
                              child: Text(
                                nameFor(entry.packageName),
                                style: AppType.caption,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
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
          Text(
            label,
            style: AppType.bodySecondary.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              formatDurationMinutes(math.max(0, minutes)),
              style: AppType.numeral,
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: ListView(
          // Same horizontal padding as DetailPage (page inside page).
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.md,
            AppSpacing.xl,
            AppSpacing.huge,
          ),
          children: <Widget>[
            Align(
              alignment: Alignment.centerLeft,
              child: Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  side: const BorderSide(color: AppColors.border),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  onTap: () => Navigator.of(context).pop(),
                  child: const SizedBox(
                    height: 44,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          CustomIcon(CustomIconName.arrowLeft, size: 18),
                          SizedBox(width: 4),
                          Text(
                            'Back',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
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
                      Text(
                        name,
                        style: AppType.sectionTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        <String>[
                          if (entry.isGaming) 'Gaming app',
                          if (isBlocked) 'Blocked app',
                          if (!entry.isGaming && !isBlocked) 'Normal app',
                        ].join(', '),
                        style: AppType.body.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        <String>[
                          if (isBlocked)
                            'This app cannot open while your contract runs.',
                          if (entry.isGaming)
                            'Its time counts towards your gaming cap.',
                          if (!entry.isGaming && !isBlocked)
                            'No block and no cap on this app.',
                        ].join(' '),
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
                stat(entry.minutesToday, 'Today'),
                const SizedBox(width: AppSpacing.lg),
                Container(width: 0.7, height: 64, color: AppColors.border),
                const SizedBox(width: AppSpacing.lg),
                stat(entry.minutesWeek, 'This week'),
              ],
            ),
            const SectionHeader(
              'Graph',
              icon: CustomIconName.chart,
              subtitle: 'Time used in this app. Tap a range to change it.',
            ),
            const Text(
              'Choose the range',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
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
              Builder(
                builder: (BuildContext context) {
                  final List<UsageDayBar> bars = usageRangeSeries(
                    widget.history,
                    widget.today,
                    _rangeDays,
                    packageName: entry.packageName,
                  );
                  return _DailyBarChart(
                    bars: bars,
                    recordedDays: bars
                        .where((UsageDayBar b) => b.minutes != null)
                        .length,
                    rangeDays: _rangeDays,
                  );
                },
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
              Expanded(
                child: Text(
                  label,
                  style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                formatDurationMinutes(minutes),
                style: AppType.body.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: fraction.clamp(0, 1).toDouble(),
              minHeight: 8,
              backgroundColor: AppColors.surfaceRaised,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Colour legend for a chart: small box + word beside it, so a
/// bar colour never has to be guessed.
class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.items});

  final List<(Color, String)> items;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.sm,
      children: <Widget>[
        for (final (Color color, String label) in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                  border: Border.all(color: AppColors.border, width: 0.7),
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(label, style: AppType.caption),
            ],
          ),
      ],
    );
  }
}
