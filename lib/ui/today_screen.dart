/// Today Command Center: live countdown to the next anchor, active
/// deep-work single-task view, daily non-negotiable checklist, and the
/// morning lock indicator.
///
/// Calm by design — no confetti, no badges, no streak flames. A broken
/// streak is stated plainly and permanently. Layout is zero-scroll by
/// goal: everything essential fits one screen; the list only scrolls
/// on short displays.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../domain/anchors.dart';
import '../domain/completion.dart';
import '../domain/contract.dart';
import '../domain/deep_work.dart';
import '../domain/streak.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// The daily command center.
class TodayScreen extends StatefulWidget {
  /// Creates the Today screen.
  const TodayScreen({
    required this.contract,
    required this.streak,
    required this.completedAnchorIds,
    required this.onCompleteAnchor,
    super.key,
    this.timeWarning,
    this.today,
    this.serverVerified = false,
    this.timeTrusted = false,
    this.onOpenLockOverlay,
  });

  /// The signed contract.
  final DisciplineContract contract;

  /// Evaluated streak state (server-date based).
  final StreakState streak;

  /// Anchor / deep-work ids completed today. Completion is one-way.
  final Set<String> completedAnchorIds;

  /// Called when the user marks an item complete.
  final ValueChanged<String> onCompleteAnchor;

  /// Shown when the local time anchor is unavailable (fail closed).
  final String? timeWarning;

  /// Contract-local now (authoritative UTC + locked offset). Ticks
  /// forward locally each second from this anchor point.
  final DateTime? today;

  /// Whether [today] derives from verified (optional-backend) time.
  final bool serverVerified;

  /// Whether authoritative time is trusted; completion locks when
  /// false (FA-02) and outside each item's window (UI-02).
  final bool timeTrusted;

  /// Opens the lock overlay info screen. Null hides the action.
  final void Function(String label, Duration remaining)? onOpenLockOverlay;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = widget.today ?? DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      if (!mounted) {
        return;
      }
      setState(() => _now = _now.add(const Duration(seconds: 1)));
    });
  }

  @override
  void didUpdateWidget(TodayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final DateTime? today = widget.today;
    if (today != null && today != oldWidget.today) {
      _now = today;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Duration _untilMinute(int minuteOfDay) {
    final int nowSeconds = _now.hour * 3600 + _now.minute * 60 + _now.second;
    int targetSeconds = minuteOfDay * 60;
    if (targetSeconds <= nowSeconds) {
      targetSeconds += minutesPerDay * 60;
    }
    return Duration(seconds: targetSeconds - nowSeconds);
  }

  @override
  Widget build(BuildContext context) {
    final DisciplineContract contract = widget.contract;
    final AnchorSchedule schedule = scheduleFor(contract, _now);
    final int? dayNumber = contract.dayNumberOn(_now);
    final int nowMinute = _now.hour * 60 + _now.minute;
    final Anchor? next = schedule.nextAfter(nowMinute);
    final List<PlacedDeepWork> placed = generateAnchoredDeepWork(
      contract,
      _now,
    );
    PlacedDeepWork? activeDeepWork;
    for (final PlacedDeepWork block in placed) {
      final BlockWindow window = BlockWindow(
        startMinute: block.startMinute,
        endMinute: block.endMinute,
      );
      if (window.containsMinute(nowMinute)) {
        activeDeepWork = block;
        break;
      }
    }
    final List<Anchor> requiredAnchors = schedule.anchors
        .where((Anchor anchor) => anchor.isRequired)
        .toList();
    // Morning lock is a time period: first anchor until the next
    // anchor (e.g. Fajr 5:14 AM – Sunrise 6:34 AM), only inside it.
    final int morningStart = requiredAnchors.isEmpty
        ? 0
        : requiredAnchors.first.minuteOfDay;
    final int morningEnd = schedule.anchors.length > 1
        ? schedule.anchors[1].minuteOfDay
        : morningStart + 60;
    final bool morningLock =
        requiredAnchors.isNotEmpty &&
        !widget.completedAnchorIds.contains(requiredAnchors.first.id) &&
        nowMinute >= morningStart &&
        nowMinute < morningEnd;
    final bool lockedNow = activeDeepWork != null || morningLock;
    final String lockLabel =
        activeDeepWork?.label ??
        (morningLock ? requiredAnchors.first.name : '');
    final Duration lockRemaining = activeDeepWork != null
        ? _untilMinute(activeDeepWork.endMinute)
        : _untilMinute(morningEnd);

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: <Widget>[
        const Text('Today', style: AppType.sectionTitle),
        const SizedBox(height: AppSpacing.xs),
        Text(
          contract.goal,
          style: AppType.body.copyWith(
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Text(
          '${contract.faithMode.label} · '
          'Strictness ${contract.strictness}'
          '${widget.serverVerified ? ' · verified time' : ' · local time'}',
          style: AppType.bodySecondary,
        ),
        if (widget.timeWarning != null) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          _WarningRow(text: widget.timeWarning!),
        ],
        if (lockedNow) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: <Widget>[
              const CustomIcon(CustomIconName.lock, size: 22),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  morningLock && activeDeepWork == null
                      ? '${_dayPartLabel(morningStart)} lock · '
                            '${formatMinute12(morningStart)} – '
                            '${formatMinute12(morningEnd)}'
                      : 'Locked now · $lockLabel',
                  style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          CountdownText(
            remaining: lockRemaining,
            label: 'remaining in this lock',
          ),
          if (widget.onOpenLockOverlay != null) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            SecondaryButton(
              label: 'Lock screen',
              onPressed: () {
                widget.onOpenLockOverlay!(lockLabel, lockRemaining);
              },
            ),
          ],
          const _Hairline(),
        ],
        const SectionHeader('Contract'),
        Row(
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
            Container(width: 0.7, height: 64, color: AppColors.border),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${widget.streak.currentStreak}',
                    style: AppType.numeral,
                  ),
                  const Text('day streak', style: AppType.bodySecondary),
                ],
              ),
            ),
          ],
        ),
        if (widget.streak.hasBroken) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          Text(
            'Streak broken ${widget.streak.brokenStreaks.length} '
            '${widget.streak.brokenStreaks.length == 1 ? 'time' : 'times'}. '
            'That record is permanent. Today still counts.',
            style: AppType.body.copyWith(color: AppColors.danger),
          ),
        ],
        if (activeDeepWork != null) ...<Widget>[
          const SectionHeader('Deep work — single task'),
          Text(
            activeDeepWork.label,
            style: AppType.body.copyWith(
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          CountdownText(
            remaining: _untilMinute(activeDeepWork.endMinute),
            label:
                'until ${formatMinute12(activeDeepWork.endMinute)} · '
                'one task, nothing else',
          ),
        ] else if (next != null) ...<Widget>[
          const SectionHeader('Next anchor'),
          RuleRow(
            label: next.name,
            value: next.timeLabel,
            valueColor: AppColors.accent,
          ),
          const SizedBox(height: AppSpacing.sm),
          CountdownText(
            remaining: _untilMinute(next.minuteOfDay),
            label: 'until ${next.name}',
          ),
        ],
        const SectionHeader('Non-negotiables today'),
        for (final Anchor anchor in schedule.anchors)
          _ChecklistRow(
            timeLabel: anchor.timeLabel,
            label: anchor.name,
            note: anchor.note,
            completed: widget.completedAnchorIds.contains(anchor.id),
            gate: anchorCompletionGate(
              anchorMinute: anchor.minuteOfDay,
              nowMinute: nowMinute,
              timeTrusted: widget.timeTrusted,
            ),
            onComplete: () => widget.onCompleteAnchor(anchor.id),
          ),
        for (final PlacedDeepWork block in placed)
          _ChecklistRow(
            timeLabel: formatMinute12(block.startMinute),
            label: block.label,
            note:
                'Deep work · ${formatDurationMinutes(block.durationMinutes)} · '
                'anchored, cannot move',
            completed: widget.completedAnchorIds.contains(
              'deep_work:${block.label}',
            ),
            gate: deepWorkCompletionGate(
              startMinute: block.startMinute,
              endMinute: block.endMinute,
              nowMinute: nowMinute,
              timeTrusted: widget.timeTrusted,
            ),
            onComplete: () {
              widget.onCompleteAnchor('deep_work:${block.label}');
            },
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
        const SectionHeader('Restrictions in force'),
        RuleRow(label: 'Blocked apps', value: '${contract.blockedApps.length}'),
        RuleRow(
          label: 'Gaming cap',
          value:
              '${formatDurationMinutes(contract.gamingLimitMinutes)}/day · '
              '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)}/week',
        ),
        RuleRow(
          label: 'Short-video block',
          value: contract.blockShortVideo ? 'On' : 'Off',
        ),
        RuleRow(
          label: 'Notification blocking',
          value:
              '${formatDurationMinutes(contract.notificationBlockedMinutes)}/day',
        ),
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}

/// Slim flat warning: red lock symbol + short text + hairline.
/// No red card wall (Nur).
class _WarningRow extends StatelessWidget {
  const _WarningRow({required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: AppColors.border, width: 0.7),
          ),
        ),
        child: Row(
          children: <Widget>[
            const CustomIcon(
              CustomIconName.lock,
              size: 22,
              color: AppColors.danger,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                text,
                style: AppType.bodySecondary.copyWith(
                  color: AppColors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (onTap != null)
              const CustomIcon(
                CustomIconName.chevronRight,
                size: 20,
                color: AppColors.textMuted,
              ),
          ],
        ),
      ),
    );
  }
}

class _Hairline extends StatelessWidget {
  const _Hairline();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(top: AppSpacing.lg),
      child: Divider(height: 0.7, thickness: 0.7, color: AppColors.border),
    );
  }
}

class _ChecklistRow extends StatelessWidget {
  const _ChecklistRow({
    required this.timeLabel,
    required this.label,
    required this.note,
    required this.completed,
    required this.gate,
    required this.onComplete,
  });

  final String timeLabel;
  final String label;
  final String note;
  final bool completed;
  final CompletionGate gate;
  final VoidCallback onComplete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(width: 64, child: Text(timeLabel, style: AppType.time)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: completed
                      ? AppType.body.copyWith(color: AppColors.success)
                      : AppType.body,
                ),
                if (note.isNotEmpty) Text(note, style: AppType.caption),
              ],
            ),
          ),
          if (completed)
            const Icon(
              Icons.check,
              color: AppColors.success,
              size: AppSpacing.xl,
            )
          else if (gate.allowed)
            FilledButton(
              onPressed: onComplete,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
              ),
              child: const Text('Done'),
            )
          else
            Text(
              gate.reason.contains('missed') ||
                      gate.reason.contains('passed') ||
                      gate.reason.contains('over')
                  ? 'Missed'
                  : 'Later',
              style: AppType.caption.copyWith(
                color:
                    gate.reason.contains('missed') ||
                        gate.reason.contains('passed') ||
                        gate.reason.contains('over')
                    ? AppColors.danger
                    : AppColors.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }
}

/// Morning / Afternoon / Evening / Night by time of day (Nur).
String _dayPartLabel(int minuteOfDay) {
  final int hour = (minuteOfDay ~/ 60) % 24;
  if (hour >= 5 && hour < 12) return 'Morning';
  if (hour >= 12 && hour < 17) return 'Afternoon';
  if (hour >= 17 && hour < 21) return 'Evening';
  return 'Night';
}
