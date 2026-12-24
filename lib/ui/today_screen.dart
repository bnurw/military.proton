/// Today: contract day, streak, anchor timeline, deep-work blocks.
///
/// Calm by design — no confetti, no badges, no streak flames. A broken
/// streak is stated plainly and permanently.
library;

import 'package:flutter/material.dart';

import '../domain/anchors.dart';
import '../domain/contract.dart';
import '../domain/deep_work.dart';
import '../domain/streak.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// The daily routine screen.
class TodayScreen extends StatelessWidget {
  /// Creates the Today screen.
  const TodayScreen({
    required this.contract,
    required this.streak,
    required this.completedAnchorIds,
    required this.onCompleteAnchor,
    super.key,
    this.timeWarning,
    this.today,
  });

  /// The signed contract.
  final DisciplineContract contract;

  /// Evaluated streak state (server-date based).
  final StreakState streak;

  /// Anchor ids already completed today. Completion is one-way:
  /// a completed anchor cannot be un-completed.
  final Set<String> completedAnchorIds;

  /// Called when the user marks an anchor complete.
  final ValueChanged<String> onCompleteAnchor;

  /// Shown when device time disagrees with server time (fail closed).
  final String? timeWarning;

  /// Overrides "today" (contract-timezone date); defaults to device date
  /// for display when no server attestation is available yet.
  final DateTime? today;

  @override
  Widget build(BuildContext context) {
    final DateTime day = today ?? DateTime.now();
    final AnchorSchedule schedule = scheduleFor(contract, day);
    final int? dayNumber = contract.dayNumberOn(day);
    final int nowMinute = day.hour * 60 + day.minute;
    final Anchor? next = schedule.nextAfter(nowMinute);

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: <Widget>[
        Text(contract.goal, style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        Text(
          '${contract.faithMode.label} · '
          'Strictness ${contract.strictness} '
          '(${strictnessLabel(contract.strictness)})',
          style: AppType.bodySecondary,
        ),
        if (timeWarning != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          ErrorBanner(timeWarning!),
        ],
        const SectionHeader('Contract'),
        AppCard(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      dayNumber == null ? '—' : '$dayNumber',
                      style: AppType.numeral,
                    ),
                    const Text(
                      'of $contractLengthDays days',
                      style: AppType.bodySecondary,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('${streak.currentStreak}', style: AppType.numeral),
                    const Text(
                      'day streak',
                      style: AppType.bodySecondary,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (streak.hasBroken) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Streak broken ${streak.brokenStreaks.length} '
            '${streak.brokenStreaks.length == 1 ? 'time' : 'times'}. '
            'That record is permanent. Today still counts.',
            style: AppType.body.copyWith(color: AppColors.danger),
          ),
        ],
        if (next != null) ...<Widget>[
          const SectionHeader('Next anchor'),
          AppCard(
            child: RuleRow(
              label: next.name,
              value: next.timeLabel,
              valueColor: AppColors.accent,
            ),
          ),
        ],
        const SectionHeader("Today's anchors"),
        AppCard(
          child: Column(
            children: <Widget>[
              for (final Anchor anchor in schedule.anchors)
                _AnchorRow(
                  anchor: anchor,
                  completed: completedAnchorIds.contains(anchor.id),
                  onComplete: () => onCompleteAnchor(anchor.id),
                ),
            ],
          ),
        ),
        if (schedule.flags.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          Text(
            schedule.flags
                .map((String flag) => flag.replaceAll('_', ' '))
                .join(' · '),
            style: AppType.caption,
          ),
        ],
        const SectionHeader('Deep work (anchored)'),
        AppCard(
          child: Column(
            children: <Widget>[
              for (final PlacedDeepWork block
                  in generateAnchoredDeepWork(contract, day))
                RuleRow(
                  label: block.label,
                  value:
                      '${formatMinute(block.startMinute)}–'
                      '${formatMinute(block.endMinute)} · '
                      '${block.durationMinutes} min',
                ),
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  'Placed between your anchors by the locked rules. '
                  'It moves with the anchors, never by hand.',
                  style: AppType.caption,
                ),
              ),
            ],
          ),
        ),
        const SectionHeader('Restrictions in force'),
        AppCard(
          child: Column(
            children: <Widget>[
              RuleRow(
                label: 'Blocked apps',
                value: '${contract.blockedApps.length}',
              ),
              RuleRow(
                label: 'Gaming limit',
                value: '${contract.gamingLimitMinutes} min/day',
              ),
              RuleRow(
                label: 'Notification blocking',
                value:
                    '${contract.notificationBlockedMinutes} min/day',
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}

class _AnchorRow extends StatelessWidget {
  const _AnchorRow({
    required this.anchor,
    required this.completed,
    required this.onComplete,
  });

  final Anchor anchor;
  final bool completed;
  final VoidCallback onComplete;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 64,
            child: Text(anchor.timeLabel, style: AppType.time),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  anchor.name,
                  style: completed
                      ? AppType.body.copyWith(color: AppColors.success)
                      : AppType.body,
                ),
                if (anchor.note.isNotEmpty)
                  Text(anchor.note, style: AppType.caption),
              ],
            ),
          ),
          if (completed)
            const Icon(
              Icons.check,
              color: AppColors.success,
              size: AppSpacing.xl,
            )
          else
            TextButton(
              onPressed: onComplete,
              child: const Text('Done'),
            ),
        ],
      ),
    );
  }
}
