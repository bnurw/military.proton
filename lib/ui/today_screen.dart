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
import 'about_screen.dart';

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
    this.customLockEndEpochMs = 0,
    this.onStartCustomLock,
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

  /// Custom-lock end (epoch ms); 0/past = no custom lock.
  final int customLockEndEpochMs;

  /// Starts a custom lock for the given minutes, returns its end
  /// epoch ms. Tighten-only: cannot cancel or shorten.
  final Future<int> Function(int minutes)? onStartCustomLock;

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

  Duration get _customLockRemaining {
    final int ms =
        widget.customLockEndEpochMs - DateTime.now().millisecondsSinceEpoch;
    return ms <= 0 ? Duration.zero : Duration(milliseconds: ms);
  }

  Future<void> _openCustomLock() async {
    if (_customLockRemaining > Duration.zero) {
      widget.onOpenLockOverlay?.call('Custom lock', _customLockRemaining);
      return;
    }
    final int? minutes = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (BuildContext context) => const _CustomLockPage(),
      ),
    );
    if (minutes == null || !mounted) return;
    final int end = await widget.onStartCustomLock!(minutes);
    if (!mounted) return;
    final Duration remaining = Duration(
      milliseconds: end - DateTime.now().millisecondsSinceEpoch,
    );
    widget.onOpenLockOverlay?.call('Custom lock', remaining);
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
    // Morning silence (Nur): notifications suppressed in the
    // notification window (default Night) and through the morning
    // lock period until its end.
    BlockWindow? silentWindow;
    for (final BlockWindow window in contract.notificationBlockWindows) {
      if (window.containsMinute(nowMinute)) {
        silentWindow = window;
        break;
      }
    }
    final int? silentUntil = morningLock ? morningEnd : silentWindow?.endMinute;
    final String lockLabel =
        activeDeepWork?.label ??
        (morningLock ? '${_dayPartLabel(morningStart)} lock' : '');
    final Duration lockRemaining = activeDeepWork != null
        ? _untilMinute(activeDeepWork.endMinute)
        : _untilMinute(morningEnd);

    return ListView(
      // Same 24px ledger margin as onboarding and detail pages.
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.md,
        AppSpacing.xl,
        AppSpacing.huge,
      ),
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(child: Text('Today', style: AppType.title)),
            Tooltip(
              message: 'About',
              child: Material(
                color: AppColors.surface,
                shape: const CircleBorder(
                  side: BorderSide(color: AppColors.border),
                ),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (BuildContext context) => const AboutScreen(),
                      ),
                    );
                  },
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(child: CustomIcon(CustomIconName.info)),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          contract.goal,
          style: AppType.body.copyWith(fontWeight: FontWeight.w600),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 2),
        Text(
          '${contract.faithMode.label}, '
          'strictness ${contract.strictness}, '
          '${widget.serverVerified ? 'verified time' : 'local time'}',
          style: AppType.caption.copyWith(
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        if (widget.timeWarning != null) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          _WarningRow(text: widget.timeWarning!),
        ],
        if (lockedNow) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: <Widget>[
              const CustomIcon(CustomIconName.lock),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  morningLock && activeDeepWork == null
                      ? '${_dayPartLabel(morningStart)} lock, '
                            '${formatMinute12(morningStart)} – '
                            '${formatMinute12(morningEnd)}'
                      : 'Locked now: $lockLabel',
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
        if (silentUntil != null) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          Row(
            children: <Widget>[
              const CustomIcon(CustomIconName.bellOff),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Notifications silent until '
                  '${formatMinute12(silentUntil)}. '
                  'Emergency calls and alarms still come through.',
                  style: AppType.bodySecondary,
                ),
              ),
            ],
          ),
          const _Hairline(),
        ],
        if (widget.onStartCustomLock != null) ...<Widget>[
          SettingsRow(
            icon: CustomIconName.lock,
            title: 'Custom lock',
            subtitle: _customLockRemaining > Duration.zero
                ? 'Locked, ${_customLockRemaining.inMinutes + 1} min left. '
                      'Emergency calls only.'
                : 'Lock everything except emergency calls',
            onTap: _openCustomLock,
          ),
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
                    style: AppType.caption,
                  ),
                ],
              ),
            ),
            Container(width: 0.7, height: 58, color: AppColors.border),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${widget.streak.currentStreak}',
                    style: AppType.numeral,
                  ),
                  const Text('day streak', style: AppType.caption),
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
            style: AppType.body.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.sm),
          CountdownText(
            remaining: _untilMinute(activeDeepWork.endMinute),
            label:
                'until ${formatMinute12(activeDeepWork.endMinute)}. '
                'One task, nothing else.',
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
                'Deep work, ${formatDurationMinutes(block.durationMinutes)}, '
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
                .join(', '),
            style: AppType.caption,
          ),
        ],
        const SectionHeader('Restrictions in force'),
        RuleRow(label: 'Blocked apps', value: '${contract.blockedApps.length}'),
        RuleRow(
          label: 'Gaming cap',
          value:
              '${formatDurationMinutes(contract.gamingLimitMinutes)}/day, '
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
      ],
    );
  }
}

/// Slim flat warning: red lock symbol + short text + hairline.
/// No red card wall (Nur).
class _WarningRow extends StatelessWidget {
  const _WarningRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Row(
        children: <Widget>[
          const CustomIcon(CustomIconName.lock, color: AppColors.danger),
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
        ],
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
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border, width: 0.7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Fixed time column: every row's label starts on one line.
          SizedBox(
            width: 84,
            child: Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text(timeLabel, style: AppType.time),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: completed
                      ? AppType.body.copyWith(
                          color: AppColors.success,
                          fontWeight: FontWeight.w600,
                        )
                      : AppType.body,
                ),
                if (note.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(note, style: AppType.caption),
                ],
              ],
            ),
          ),
          // Fixed status column so Done / Later / Missed align.
          if (completed)
            const SizedBox(
              width: 72,
              child: Align(
                alignment: Alignment.centerRight,
                child: Icon(
                  Icons.check,
                  color: AppColors.success,
                  size: AppSpacing.xl,
                ),
              ),
            )
          else if (gate.allowed)
            SizedBox(
              width: 72,
              child: FilledButton(
                onPressed: onComplete,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.onAccent,
                  minimumSize: const Size(72, 44),
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadii.md),
                  ),
                ),
                child: const Text('Done'),
              ),
            )
          else
            SizedBox(
              width: 72,
              child: Text(
                gate.reason.contains('missed') ||
                        gate.reason.contains('passed') ||
                        gate.reason.contains('over')
                    ? 'Missed'
                    : 'Later',
                textAlign: TextAlign.right,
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

/// Custom lock duration picker (Nur): choose how long everything
/// except emergency calls/contacts stays locked. Confirming is
/// final — no cancel, no shorten (tighten-only).
class _CustomLockPage extends StatefulWidget {
  const _CustomLockPage();

  @override
  State<_CustomLockPage> createState() => _CustomLockPageState();
}

class _CustomLockPageState extends State<_CustomLockPage> {
  int _minutes = 30;
  final TextEditingController _custom = TextEditingController();

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final int? custom = int.tryParse(_custom.text.trim());
    final int minutes = custom != null && custom > 0 ? custom : _minutes;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('Start custom lock?'),
        content: Text(
          'For ${formatDurationMinutes(minutes)} nothing opens except '
          'emergency calls and your emergency contacts. '
          'Notifications stay silent. This cannot be cancelled '
          'or shortened.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not yet'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Lock now'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      Navigator.of(context).pop(minutes);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DetailPage(
      icon: CustomIconName.lock,
      title: 'Custom lock',
      subtitle: 'Everything locked. Emergency calls only.',
      children: <Widget>[
        FixedSelectGrid(
          columns: 4,
          labels: <String>[
            for (final int m in <int>[15, 30, 60, 120])
              formatDurationMinutes(m),
          ],
          selected: <bool>[
            for (final int m in <int>[15, 30, 60, 120])
              _minutes == m && _custom.text.trim().isEmpty,
          ],
          onTap: (int index) => setState(() {
            _minutes = <int>[15, 30, 60, 120][index];
            _custom.clear();
          }),
        ),
        const SizedBox(height: AppSpacing.lg),
        AppTextField(
          controller: _custom,
          label: 'Custom minutes',
          hint: '45',
          keyboardType: TextInputType.number,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.lg),
        const Text(
          'Once started it cannot be cancelled or shortened. '
          'Going into a call does not unlock other apps.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.lg),
        PrimaryButton(label: 'Start custom lock', onPressed: _confirm),
      ],
    );
  }
}
