/// 90-Day Progress Grid: the whole contract at a glance.
///
/// Completed / Missed / Today / Locked Future, Phase 1–3 progress, and
/// the honest streak. No freeze or repair tokens exist anywhere.
library;

import 'package:flutter/material.dart';

import '../domain/contract.dart';
import '../domain/progress.dart';
import '../domain/streak.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// The 90-day matrix screen.
class ProgressScreen extends StatelessWidget {
  /// Creates the progress screen.
  const ProgressScreen({
    required this.contract,
    required this.records,
    required this.streak,
    required this.today,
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

  @override
  Widget build(BuildContext context) {
    final List<ProgressCell> cells =
        buildProgressGrid(contract: contract, records: records, today: today);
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
        const SectionHeader('Phases'),
        AppCard(
          child: Column(
            children: <Widget>[
              for (final PhaseProgress phase in phaseProgress(cells))
                PhaseProgressBar(progress: phase),
            ],
          ),
        ),
        const SectionHeader('Every day'),
        AppCard(
          child: GridView.builder(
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
            _legend(
              AppColors.surfaceRaised,
              AppColors.border,
              'Coming days',
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}
