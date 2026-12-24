/// Progress page (merged, Nur): 90-day journey + grid, then the
/// Gaming & screen analytics section on the same page. Bottom menu
/// is 4 tabs: Today, Progress, Locked, Blocker.
///
/// Completed / Missed / Today / Locked Future, Hard/Medium/Normal
/// journey, honest streak. No freeze or repair tokens anywhere.
library;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/analytics.dart';
import '../domain/contract.dart';
import '../domain/progress.dart';
import '../domain/streak.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';
import 'analytics_screen.dart';

/// The 90-day matrix screen.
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

  Widget _legend(Color fill, Color border, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: border),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(label, style: AppType.caption),
      ],
    );
  }

  Widget _phaseRow(PhaseProgress phase) {
    final (String name, String line) = switch (phase.phase) {
      1 => ('Hard', 'Days 1–30 · The hardest part. Survive it.'),
      2 => ('Medium', 'Days 31–60 · It gets easier. Keep going.'),
      _ => ('Normal', 'Days 61–90 · This is your life now.'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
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
              Text(
                '${phase.completedDays} / 30',
                style: AppType.body.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(line, style: AppType.bodySecondary),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: LinearProgressIndicator(
              value: phase.fraction,
              minHeight: 6,
              backgroundColor: AppColors.surfaceRaised,
              color: AppColors.accent,
            ),
          ),
        ],
      ),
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
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: <Widget>[
        const Text('90 days', style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        Text(
          dayNumber == null
              ? 'Outside the contract period.'
              : 'Day $dayNumber of $contractLengthDays · '
                    '${streak.currentStreak} day streak · '
                    'longest ${streak.longestStreak}',
          style: AppType.bodySecondary,
        ),
        if (streak.hasBroken) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Streak broken ${streak.brokenStreaks.length} '
            '${streak.brokenStreaks.length == 1 ? 'time' : 'times'}. '
            'Permanent record. No freeze, no repair — today still counts.',
            style: AppType.body.copyWith(color: AppColors.danger),
          ),
        ],
        const SectionHeader('Your journey'),
        for (final PhaseProgress phase in phaseProgress(cells))
          _phaseRow(phase),
        const SectionHeader('Every day'),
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
        const SizedBox(height: AppSpacing.md),
        // Colour legend: small box + small label beside it (Nur).
        Wrap(
          spacing: AppSpacing.lg,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            _legend(AppColors.accent, AppColors.accent, 'Completed'),
            _legend(AppColors.acceptedBlue, AppColors.acceptedBlue, 'Today'),
            _legend(AppColors.surface, AppColors.danger, 'Missed'),
            _legend(AppColors.surfaceRaised, AppColors.border, 'Coming days'),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        AnalyticsSection(
          contract: contract,
          platform: platform,
          scorecard: scorecard,
          store: store,
          today: today,
        ),
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}
