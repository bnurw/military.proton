/// Analytics tab, reports (Nur regroup): clean list, every section its own page
/// inside (page inside page) — full details inside each page,
/// nothing mixed on one page. Bottom menu is 4 tabs: Today,
/// Analytics, Locked, Blocker.
///
/// Completed / Missed / Today / Locked Future, Hard/Medium/Normal
/// journey, honest streak. No freeze or repair tokens anywhere.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/contract_store.dart';
import '../domain/analytics.dart';
import '../domain/contract.dart';
import '../domain/progress.dart';
import '../domain/streak.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';
import 'analytics_screen.dart';
import 'focus_screen.dart';
import 'scroll_plan_widgets.dart';

/// The 90-day matrix screen.
/// Scrolling duration label: `45s`, `12m 30s`, `1h 5m`.
String _scrollDurationLabel(int seconds) {
  if (seconds < 60) return '${seconds}s';
  final int minutes = seconds ~/ 60;
  if (minutes < 60) return '${minutes}m ${seconds % 60}s';
  return '${minutes ~/ 60}h ${minutes % 60}m';
}

class ProgressScreen extends StatelessWidget {
  /// Creates the progress screen.
  const ProgressScreen({
    required this.contract,
    required this.records,
    required this.streak,
    required this.today,
    required this.platform,
    required this.scorecard,
    required this.store,
    super.key,
    this.auditExport,
  });

  /// The signed contract.
  final DisciplineContract contract;

  /// Day-record history (sparse is fine; silence is a miss).
  final List<DayRecord> records;

  /// Evaluated streak state.
  final StreakState streak;

  /// Authoritative contract-timezone today.
  final DateTime today;

  /// Native bridge for the merged analytics section.
  final BlockerPlatform platform;

  /// Weekly scorecard for the merged analytics section.
  final WeeklyScorecard scorecard;

  /// Encrypted local store for usage history.
  final ContractStore store;

  /// Structured audit log JSON for export (report, Nur regroup:
  /// reports live in Analytics, not in Locked rules).
  final String Function()? auditExport;

  Widget _legend(Color fill, Color border, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(2),
            border: Border.all(color: border),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(label, style: AppType.caption),
      ],
    );
  }

  Widget _phaseRow(PhaseProgress phase, {bool last = false}) {
    final (String name, String line) = switch (phase.phase) {
      1 => ('Hard', 'Days 1 to 30. The hardest part. Survive it.'),
      2 => ('Medium', 'Days 31 to 60. It gets easier. Keep going.'),
      _ => ('Normal', 'Days 61 to 90. This is your life now.'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      decoration: BoxDecoration(
        border: last
            ? null
            : const Border(
                bottom: BorderSide(color: AppColors.border, width: 0.7),
              ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Phase ${phase.phase} of 3',
            style: AppType.bodySecondary.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  name,
                  style: AppType.body.copyWith(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '${phase.completedDays} of 30 days completed',
                style: AppType.body.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(line, style: AppType.bodySecondary),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: phase.fraction.clamp(0, 1).toDouble(),
              minHeight: 4,
              backgroundColor: AppColors.surfaceRaised,
              color: AppColors.accent,
            ),
          ),
        ],
      ),
    );
  }

  void _open(
    BuildContext context, {
    required CustomIconName icon,
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext context) => DetailPage(
          icon: icon,
          title: title,
          subtitle: subtitle,
          children: children,
        ),
      ),
    );
  }

  AnalyticsSection _part(AnalyticsPart part) {
    return AnalyticsSection(
      contract: contract,
      platform: platform,
      scorecard: scorecard,
      store: store,
      today: today,
      part: part,
    );
  }

  Widget _reelsScrolledPage() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        FutureBuilder<ScrollStats?>(
          future: platform.getScrollStats(),
          builder: (BuildContext context, AsyncSnapshot<ScrollStats?> snap) =>
              ScrollStatsRow(stats: snap.data),
        ),
        const SizedBox(height: AppSpacing.md),
        _reelsScrolledList(),
      ],
    );
  }

  Widget _reelsScrolledList() {
    return FutureBuilder<List<ReelsScrolled>>(
      future: platform.getReelsScrolled(),
      builder: (BuildContext context, AsyncSnapshot<List<ReelsScrolled>> snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Text('Counting…', style: AppType.bodySecondary),
          );
        }
        final List<ReelsScrolled> rows = snap.data ?? const <ReelsScrolled>[];
        if (rows.isEmpty) {
          return const Text(
            'No reels scrolled counted yet. When you scroll '
            'Reels or Shorts, it is counted here, free time too.',
            style: AppType.bodySecondary,
          );
        }
        return FutureBuilder<List<InstalledApp>>(
          future: platform.getInstalledApps(),
          builder:
              (
                BuildContext context,
                AsyncSnapshot<List<InstalledApp>> appsSnap,
              ) {
                final Map<String, String> names = <String, String>{
                  for (final InstalledApp a
                      in appsSnap.data ?? const <InstalledApp>[])
                    a.packageName: a.label,
                };
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // Separate section per app (Nur).
                    for (final ReelsScrolled row in rows) ...<Widget>[
                      SectionHeader(
                        names[row.packageName] ?? row.packageName,
                        icon: CustomIconName.eye,
                        subtitle: 'Feed and reel scrolls in this app.',
                      ),
                      RuleRow(label: 'Today', value: '${row.today} scrolls'),
                      RuleRow(
                        label: 'Time scrolling today',
                        value: _scrollDurationLabel(row.todaySeconds),
                      ),
                      RuleRow(
                        label: 'This week',
                        value: '${row.week} scrolls',
                        note: 'Last 7 days, free time included.',
                      ),
                      RuleRow(
                        label: 'Time scrolling this week',
                        value: _scrollDurationLabel(row.weekSeconds),
                        note:
                            'Gaps between scrolls, long pauses '
                            'not counted.',
                      ),
                    ],
                    const SizedBox(height: AppSpacing.md),
                    const Text(
                      'Counted from scroll signals on this phone. '
                      'An app that sends no scroll signal can '
                      'count low, never high.',
                      style: AppType.bodySecondary,
                    ),
                  ],
                );
              },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<ProgressCell> cells = buildProgressGrid(
      contract: contract,
      records: records,
      today: today,
    );
    final int? dayNumber = contract.dayNumberOn(today);
    final int completed = cells
        .where((ProgressCell c) => c.state == ProgressCellState.completed)
        .length;
    final int missed = cells
        .where((ProgressCell c) => c.state == ProgressCellState.missed)
        .length;
    final String dayLine = dayNumber == null
        ? 'Outside the contract period'
        : 'Day $dayNumber of $contractLengthDays, '
              '${streak.currentStreak} day streak';
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.md,
        AppSpacing.xl,
        AppSpacing.huge,
      ),
      children: <Widget>[
        const Text('Analytics', style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Your 90 days and your phone use. Tap a row to open it.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        const Text(
          'Where you are',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          dayLine,
          style: AppType.body.copyWith(fontWeight: FontWeight.w700),
        ),
        const SectionHeader(
          'Your 90 days',
          icon: CustomIconName.flag,
          subtitle: 'Streak, the three phases, and every single day.',
        ),
        SettingsRow(
          icon: CustomIconName.flag,
          title: '90-day journey',
          subtitle: dayNumber == null
              ? dayLine
              : 'Day $dayNumber of $contractLengthDays, '
                    'longest ${streak.longestStreak}',
          onTap: () => _open(
            context,
            icon: CustomIconName.flag,
            title: '90-day journey',
            subtitle: 'Hard, then Medium, then Normal. Each phase is 30 days.',
            children: <Widget>[
              RuleRow(
                label: 'Current streak',
                value:
                    '${streak.currentStreak} '
                    '${streak.currentStreak == 1 ? 'day' : 'days'}',
                note: 'Days completed in a row, up to today.',
              ),
              RuleRow(
                label: 'Longest streak',
                value:
                    '${streak.longestStreak} '
                    '${streak.longestStreak == 1 ? 'day' : 'days'}',
                note: 'Your best run so far.',
              ),
              const SectionHeader(
                'The three phases',
                icon: CustomIconName.flag,
                subtitle: 'Hard first. It gets easier as you go.',
              ),
              const SizedBox(height: AppSpacing.md),
              if (streak.hasBroken) ...<Widget>[
                Text(
                  'Streak broken ${streak.brokenStreaks.length} '
                  '${streak.brokenStreaks.length == 1 ? 'time' : 'times'}. '
                  'Permanent record. No freeze, no repair. '
                  'Today still counts.',
                  style: AppType.body.copyWith(color: AppColors.danger),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              for (final PhaseProgress phase in phaseProgress(cells))
                _phaseRow(phase, last: phase.phase == 3),
            ],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.calendar,
          title: 'Every day',
          subtitle: '$completed completed, $missed missed',
          last: true,
          onTap: () => _open(
            context,
            icon: CustomIconName.calendar,
            title: 'Every day',
            subtitle: 'All 90 days. Dark is completed, blue is today.',
            children: <Widget>[
              Text(
                '$completed completed, $missed missed',
                style: AppType.body.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                'The number in each box is the contract day.',
                style: AppType.bodySecondary,
              ),
              const SizedBox(height: AppSpacing.md),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 10,
                  mainAxisSpacing: AppSpacing.xs,
                  crossAxisSpacing: AppSpacing.xs,
                ),
                itemCount: cells.length,
                itemBuilder: (BuildContext context, int index) {
                  return ProgressGridCell(cell: cells[index]);
                },
              ),
              const SizedBox(height: AppSpacing.lg),
              const Text(
                'What the colours mean',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              // Colour legend: small box + small label beside it (Nur).
              Wrap(
                spacing: AppSpacing.lg,
                runSpacing: AppSpacing.sm,
                children: <Widget>[
                  _legend(AppColors.accent, AppColors.accent, 'Completed'),
                  _legend(
                    AppColors.acceptedBlue,
                    AppColors.acceptedBlue,
                    'Today',
                  ),
                  _legend(AppColors.surface, AppColors.danger, 'Missed'),
                  _legend(
                    AppColors.surfaceRaised,
                    AppColors.border,
                    'Coming days',
                  ),
                ],
              ),
            ],
          ),
        ),
        const SectionHeader(
          'Phone use',
          icon: CustomIconName.chart,
          subtitle: 'Screen time, apps, gaming and your week.',
        ),
        SettingsRow(
          icon: CustomIconName.chart,
          title: 'Usage graph',
          subtitle: 'Screen time for 1, 7, 30 or 50 days',
          onTap: () => _open(
            context,
            icon: CustomIconName.chart,
            title: 'Usage graph',
            subtitle: 'Tap a range to change the graph.',
            children: <Widget>[_part(AnalyticsPart.graph)],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.eye,
          title: 'Top apps',
          subtitle: 'Most used apps first, with time used',
          onTap: () => _open(
            context,
            icon: CustomIconName.eye,
            title: 'Top apps',
            subtitle: 'Most used first. Tap an app to see its graph.',
            children: <Widget>[_part(AnalyticsPart.topApps)],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.eye,
          title: 'Reels scrolled',
          subtitle: 'How many reels you scrolled, today and this week',
          onTap: () => _open(
            context,
            icon: CustomIconName.eye,
            title: 'Reels scrolled',
            subtitle:
                'Per app. Free time counts too. The small eye '
                'at the side of feed apps shows today\'s count — '
                'drag it to move it. Needs overlay permission.',
            children: <Widget>[_reelsScrolledPage()],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.chart,
          title: 'Smart groups',
          subtitle: 'Apps grouped by average daily use',
          onTap: () => _open(
            context,
            icon: CustomIconName.chart,
            title: 'Smart groups',
            subtitle: 'Heavy, regular and light, from real records.',
            children: <Widget>[_part(AnalyticsPart.smartGroups)],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.timer,
          title: 'Focus XP and badges',
          subtitle: 'Level, badges and minutes by subject',
          onTap: () => _open(
            context,
            icon: CustomIconName.timer,
            title: 'Focus XP and badges',
            subtitle: 'Earned from completed focus sessions only.',
            children: <Widget>[FocusBadgesPage(store: store)],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.chart,
          title: 'Weekly XP leaderboard',
          subtitle: 'This week vs your own past weeks, offline',
          onTap: () => _open(
            context,
            icon: CustomIconName.chart,
            title: 'Weekly XP leaderboard',
            subtitle: 'Only you. By day and by subject.',
            children: <Widget>[_part(AnalyticsPart.weeklyXp)],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.gamepad,
          title: 'Gaming caps',
          subtitle:
              'Cap ${formatDurationMinutes(contract.gamingLimitMinutes)} '
              'a day, '
              '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)} '
              'a week',
          onTap: () => _open(
            context,
            icon: CustomIconName.gamepad,
            title: 'Gaming caps',
            subtitle: 'Time used against your cap. At 100% gaming locks.',
            children: <Widget>[_part(AnalyticsPart.gamingCaps)],
          ),
        ),
        SettingsRow(
          icon: CustomIconName.calculator,
          title: 'Weekly scorecard',
          subtitle: scorecard.hasData
              ? 'Week ${scorecard.weekNumber}, '
                    '${scorecard.consistencyPct.toStringAsFixed(0)}% '
                    'consistency'
              : 'No recorded days this week yet',
          last: auditExport == null,
          onTap: () => _open(
            context,
            icon: CustomIconName.calculator,
            title: 'Weekly scorecard',
            subtitle: 'This week, from real records only.',
            children: <Widget>[_part(AnalyticsPart.scorecard)],
          ),
        ),
        if (auditExport != null) ...<Widget>[
          const SectionHeader(
            'Records',
            icon: CustomIconName.calculator,
            subtitle: 'Your own record of what happened.',
          ),
          SettingsRow(
            icon: CustomIconName.calculator,
            title: 'Audit log',
            subtitle: 'Your own record, in full',
            last: true,
            onTap: () => _open(
              context,
              icon: CustomIconName.calculator,
              title: 'Audit log',
              subtitle: 'Your own record, in full.',
              children: <Widget>[
                const Text(
                  'Every tightening, lock and contact change is '
                  'recorded on this phone. Copy it as JSON to keep '
                  'or share your record.',
                  style: AppType.bodySecondary,
                ),
                const SizedBox(height: AppSpacing.lg),
                Builder(
                  builder: (BuildContext pageContext) => SecondaryButton(
                    label: 'Copy audit log JSON',
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: auditExport!()),
                      );
                      if (pageContext.mounted) {
                        showAppMessage(pageContext, 'Audit log copied.');
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}
