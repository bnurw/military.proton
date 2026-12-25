/// Today Command Center: live lock state and period, custom lock,
/// notification silence, permission status, gaming time used, next
/// anchor, deep work, streak/day, and the daily checklist — one flat
/// ledger of live rows, each opening the tab that owns its detail.
///
/// Calm by design — no confetti, no badges, no streak flames. A broken
/// streak is stated plainly and permanently. Every number is real:
/// permission and gaming rows read the native layer, and an unknown
/// value is stated as unknown, never shown as granted or zero.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../data/policy_adapter.dart';
import '../domain/analytics.dart';
import '../domain/anchors.dart';
import '../domain/completion.dart';
import '../domain/contract.dart';
import '../domain/deep_work.dart';
import '../domain/emergency_keys.dart';
import '../domain/streak.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';
import 'about_screen.dart';
import 'focus_screen.dart';
import 'notification_inbox_screen.dart';
import 'scroll_plan_widgets.dart';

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
    this.studyModeEndEpochMs = 0,
    this.onStartStudyMode,
    this.onEndStudyMode,
    this.platform,
    this.onOpenAnalytics,
    this.onOpenLocked,
    this.onOpenBlocker,
    this.keysLeft,
    this.keyUnlockUntilEpochMs = 0,
    this.nextKeyAvailableEpochMs = 0,
    this.store,
  });

  /// The signed contract.
  final ContractStore? store;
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
  /// [prayerLock] marks a prayer/anchor lock, which no key opens.
  final void Function(String label, Duration remaining, {bool prayerLock})?
  onOpenLockOverlay;

  /// Custom-lock end (epoch ms); 0/past = no custom lock.
  final int customLockEndEpochMs;

  /// Starts a custom lock for the given minutes, returns its end
  /// epoch ms. Tighten-only: cannot cancel or shorten.
  final Future<int> Function(int minutes)? onStartCustomLock;

  /// Study mode end (epoch ms); 0/past = no session.
  final int studyModeEndEpochMs;

  /// Starts a YouTube Study session, returns its end epoch ms.
  final Future<int> Function(int minutes)? onStartStudyMode;

  /// Ends Study mode early. A permission, not a lock.
  final Future<int> Function()? onEndStudyMode;

  /// Native bridge for live permission status and gaming time used.
  /// Null (tests, previews) shows those rows as not checked here —
  /// never as granted or zero.
  final BlockerPlatform? platform;

  /// Opens the Analytics tab (streak, gaming detail). Null hides
  /// the chevron on rows that would open it.
  final VoidCallback? onOpenAnalytics;

  /// Opens the Locked tab (contract rules: lock periods, silent
  /// windows, caps, deep-work blocks).
  final VoidCallback? onOpenLocked;

  /// Opens the Blocker tab (permissions, enforcement state).
  final VoidCallback? onOpenBlocker;

  /// Emergency keys left for the 90 days (Nur). Null hides the row.
  final int? keysLeft;

  /// Live key-unlock end (epoch ms); 0/past = none.
  final int keyUnlockUntilEpochMs;

  /// When the next key may be spent (one per week); 0/past =
  /// available now.
  final int nextKeyAvailableEpochMs;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> with WidgetsBindingObserver {
  late DateTime _now;
  Timer? _timer;

  /// Live native status; null until the first check lands.
  BlockerStatus? _status;

  /// Live per-app usage; null until the first check lands.
  List<UsageEntry>? _usage;

  /// The native check failed: rows say so instead of guessing.
  bool _liveCheckFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _now = widget.today ?? DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      if (!mounted) {
        return;
      }
      setState(() => _now = _now.add(const Duration(seconds: 1)));
    });
    unawaited(_refreshLive());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from system settings: permissions and usage may
    // have changed while the app was away, so re-read them.
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshLive());
    }
  }

  /// Reads permission status and gaming usage from the native
  /// layer, the same sources the Blocker and Analytics tabs use.
  Future<void> _refreshLive() async {
    final BlockerPlatform? platform = widget.platform;
    if (platform == null) {
      return;
    }
    try {
      final BlockerStatus status = await platform.getStatus();
      final List<UsageEntry> usage = await platform.getUsageBreakdown();
      if (!mounted) {
        return;
      }
      setState(() {
        _status = status;
        _usage = usage;
        _liveCheckFailed = false;
      });
    } on ContractStoreException {
      if (!mounted) {
        return;
      }
      setState(() => _liveCheckFailed = true);
    }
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
    WidgetsBinding.instance.removeObserver(this);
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

  Duration get _studyRemaining {
    final int ms =
        widget.studyModeEndEpochMs - DateTime.now().millisecondsSinceEpoch;
    return ms <= 0 ? Duration.zero : Duration(milliseconds: ms);
  }

  Future<void> _openStudyMode() async {
    final bool active = _studyRemaining > Duration.zero;
    final Object? result = await Navigator.of(context).push<Object?>(
      MaterialPageRoute<Object?>(
        builder: (BuildContext context) =>
            _StudyModePage(remaining: active ? _studyRemaining : null),
      ),
    );
    if (!mounted || result == null) return;
    if (result == 'end') {
      await widget.onEndStudyMode?.call();
    } else if (result is int) {
      await widget.onStartStudyMode?.call(result);
    }
  }

  String _periodText(int startMinute, int endMinute) {
    return '${formatMinute12(startMinute)} – '
        '${formatMinute12(endMinute)}';
  }

  /// Lock state for right now: custom lock first, then the active
  /// scheduled lock period, then the next one. Scheduled periods
  /// are the native locked windows — required-anchor windows at
  /// their enforced length ([anchorLockDuration], the same value
  /// the native projection uses) plus placed deep-work blocks.
  /// The morning lock keeps its stated period (first anchor until
  /// the next anchor) while it is the active hero state.
  ({String subtitle, bool locked}) _lockState({
    required DisciplineContract contract,
    required AnchorSchedule schedule,
    required List<PlacedDeepWork> placed,
    required int nowMinute,
    required bool morningLock,
    required int morningStart,
    required int morningEnd,
  }) {
    final List<({String label, int start, int end})> periods =
        <({String label, int start, int end})>[
          for (final Anchor anchor in schedule.anchors)
            if (anchor.isRequired)
              (
                label: anchor.name,
                start: anchor.absoluteStartMinute,
                end:
                    anchor.absoluteStartMinute +
                    anchorLockDuration(contract, schedule, anchor),
              ),
          for (final PlacedDeepWork block in placed)
            (
              label: block.label,
              start: block.absoluteStartMinute,
              end: block.absoluteEndMinute,
            ),
          for (final BlockWindow window in contract.customLockWindows)
            (
              label: 'My lock time',
              start: window.startMinute,
              end: window.startMinute + window.durationMinutes,
            ),
        ]..sort(
          (
            ({String label, int start, int end}) a,
            ({String label, int start, int end}) b,
          ) => a.start.compareTo(b.start),
        );
    ({String label, int start, int end})? active;
    ({String label, int start, int end})? nextPeriod;
    for (final ({String label, int start, int end}) period in periods) {
      for (final int shift in const <int>[-minutesPerDay, 0, minutesPerDay]) {
        if (period.start <= nowMinute + shift &&
            nowMinute + shift < period.end) {
          active = period;
        }
      }
      if (nextPeriod == null && period.start > nowMinute) {
        nextPeriod = period;
      }
    }
    final String? nextText = nextPeriod != null
        ? 'Next: ${nextPeriod.label}, '
              '${_periodText(nextPeriod.start, nextPeriod.end)}.'
        : periods.isEmpty
        ? null
        : 'Next: ${periods.first.label} tomorrow, '
              '${_periodText(periods.first.start, periods.first.end)}.';
    if (_customLockRemaining > Duration.zero) {
      final DateTime end = DateTime.fromMillisecondsSinceEpoch(
        widget.customLockEndEpochMs,
      );
      final String custom =
          'Custom lock until '
          '${formatMinute12(end.hour * 60 + end.minute)}, '
          'emergency calls only.';
      return (
        subtitle: nextText == null ? custom : '$custom $nextText',
        locked: true,
      );
    }
    if (morningLock) {
      return (
        subtitle:
            'In ${_dayPartLabel(morningStart).toLowerCase()} lock, '
            '${_periodText(morningStart, morningEnd)}.',
        locked: true,
      );
    }
    if (active != null) {
      return (
        subtitle:
            'In ${active.label} lock period, '
            '${_periodText(active.start, active.end)}.',
        locked: true,
      );
    }
    final String blockedNote = contract.blockedApps.isEmpty
        ? ''
        : ' Blocked apps stay blocked all day.';
    if (nextText == null) {
      return (subtitle: 'No lock period today.$blockedNote', locked: false);
    }
    return (
      subtitle: 'No lock period now. $nextText$blockedNote',
      locked: false,
    );
  }

  /// Notification state for right now, including when silence
  /// starts next — not only while it is already silent.
  String _notificationsSubtitle({
    required DisciplineContract contract,
    required int? silentUntil,
    required int nowMinute,
  }) {
    const String emergency = 'Emergency calls and alarms still come through.';
    if (_studyRemaining > Duration.zero) {
      return 'Silent during Study mode. $emergency';
    }
    if (contract.allDayNotificationBlock) {
      return 'Silent all day (strictness 5). $emergency';
    }
    if (silentUntil != null) {
      return 'Silent until ${formatMinute12(silentUntil)}. $emergency';
    }
    if (contract.notificationBlockWindows.isEmpty) {
      return 'On now. No silent window is set in your contract.';
    }
    BlockWindow? nextWindow;
    for (final BlockWindow window in contract.notificationBlockWindows) {
      if (window.startMinute > nowMinute &&
          (nextWindow == null || window.startMinute < nextWindow.startMinute)) {
        nextWindow = window;
      }
    }
    final BlockWindow upcoming =
        nextWindow ??
        (List<BlockWindow>.of(contract.notificationBlockWindows)..sort(
              (BlockWindow a, BlockWindow b) =>
                  a.startMinute.compareTo(b.startMinute),
            ))
            .first;
    final String when = nextWindow == null ? ' tomorrow' : '';
    final String label = upcoming.label.isEmpty ? '' : ' (${upcoming.label})';
    return 'On now. Silent from '
        '${formatMinute12(upcoming.startMinute)}$when$label.';
  }

  /// Permission row: granted count over the same eight permissions
  /// the Blocker tab lists, naming the first one that is off.
  ({String subtitle, bool danger}) _permissionsRow() {
    if (widget.platform == null) {
      return (
        subtitle: 'Not checked here. Open Blocker for each permission.',
        danger: false,
      );
    }
    final BlockerStatus? status = _status;
    if (status == null) {
      return _liveCheckFailed
          ? (
              subtitle: 'Could not check. Open Blocker to fix permissions.',
              danger: true,
            )
          : (subtitle: 'Checking permissions on this phone.', danger: false);
    }
    final List<(String, bool)> permissions = <(String, bool)>[
      ('Accessibility blocker', status.accessibilityEnabled),
      ('Notification access', status.notificationAccessEnabled),
      ('Usage access', status.usageAccessEnabled),
      ('Overlay permission', status.overlayEnabled),
      ('Device admin', status.deviceAdminEnabled),
      ('Exact alarms', status.exactAlarmEnabled),
      ('Notifications', status.notificationsEnabled),
      ('Battery exemption', status.batteryExempt),
    ];
    final int granted = permissions.where(((String, bool) p) => p.$2).length;
    final List<String> missing = <String>[
      for (final (String, bool) permission in permissions)
        if (!permission.$2) permission.$1,
    ];
    if (missing.isEmpty) {
      return status.policySynced
          ? (
              subtitle: 'All ${permissions.length} on. Policy synced.',
              danger: false,
            )
          : (
              subtitle:
                  'All ${permissions.length} on, but the policy is '
                  'not synced to the blocker.',
              danger: true,
            );
    }
    final bool coreMissing = status.revokedCorePermissions.isNotEmpty;
    return (
      subtitle:
          '$granted of ${permissions.length} on. '
          '${missing.first} is off.'
          '${coreMissing ? ' Lock will not work.' : ''}',
      danger: coreMissing,
    );
  }

  /// Gaming row: real used time against the caps. Used time is
  /// only claimed when usage access is granted; without it the
  /// native breakdown is empty and zero would be invented.
  ({
    String subtitle,
    bool danger,
    VoidCallback? onTap,
    String destination,
    int? usedToday,
    int? usedWeek,
    bool capReached,
  })
  _gamingRow(DisciplineContract contract) {
    final String caps =
        'Cap ${formatDurationMinutes(contract.gamingLimitMinutes)}/day, '
        '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)}/week.';
    if (contract.gamingApps.isEmpty) {
      return (
        subtitle: 'No gaming apps set. $caps',
        danger: false,
        onTap: widget.onOpenLocked,
        destination: 'Locked',
        usedToday: null,
        usedWeek: null,
        capReached: false,
      );
    }
    if (widget.platform == null) {
      return (
        subtitle: 'Used time not checked here. $caps',
        danger: false,
        onTap: widget.onOpenAnalytics,
        destination: 'Analytics',
        usedToday: null,
        usedWeek: null,
        capReached: false,
      );
    }
    final BlockerStatus? status = _status;
    final List<UsageEntry>? usage = _usage;
    if (status == null || usage == null) {
      return _liveCheckFailed
          ? (
              subtitle: 'Used time could not be checked. $caps',
              danger: true,
              onTap: widget.onOpenBlocker,
              destination: 'Blocker',
              usedToday: null,
              usedWeek: null,
              capReached: false,
            )
          : (
              subtitle: 'Checking used time on this phone. $caps',
              danger: false,
              onTap: widget.onOpenAnalytics,
              destination: 'Analytics',
              usedToday: null,
              usedWeek: null,
              capReached: false,
            );
    }
    if (!status.usageAccessEnabled) {
      return (
        subtitle: 'Usage access off, used time unknown. $caps',
        danger: true,
        onTap: widget.onOpenBlocker,
        destination: 'Blocker',
        usedToday: null,
        usedWeek: null,
        capReached: false,
      );
    }
    // Cap meters count the contract's gaming apps only, matching
    // native enforcement (the native flag also covers game-category
    // apps never put under the cap).
    final int usedToday = gamingMinutesToday(
      usage,
      packages: contract.gamingApps,
    );
    final int usedWeek = gamingMinutesWeek(
      usage,
      packages: contract.gamingApps,
    );
    final bool capReached =
        (contract.gamingLimitMinutes <= 0
            ? usedToday > 0
            : usedToday >= contract.gamingLimitMinutes) ||
        (contract.gamingWeeklyLimitMinutes <= 0
            ? usedWeek > 0
            : usedWeek >= contract.gamingWeeklyLimitMinutes);
    return (
      subtitle: _gamingSubtitle(
        contract,
        usedToday: usedToday,
        usedWeek: usedWeek,
        capReached: capReached,
      ),
      danger: capReached,
      onTap: widget.onOpenAnalytics,
      destination: 'Analytics',
      usedToday: usedToday,
      usedWeek: usedWeek,
      capReached: capReached,
    );
  }

  /// Gaming subtitle for given used minutes. Split out so the
  /// dashboard entrance can count the minutes up to the real
  /// values instead of arriving already complete (Nur).
  String _gamingSubtitle(
    DisciplineContract contract, {
    required int usedToday,
    required int usedWeek,
    required bool capReached,
  }) {
    final String todayText = contract.gamingLimitMinutes <= 0
        ? '${formatDurationMinutes(usedToday)} today, gaming blocked'
        : '${formatDurationMinutes(usedToday)} of '
              '${formatDurationMinutes(contract.gamingLimitMinutes)} today';
    return '$todayText, '
        '${formatDurationMinutes(usedWeek)} of '
        '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)} '
        'this week.'
        '${capReached ? ' Cap reached, gaming apps locked.' : ''}';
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
    final ({String subtitle, bool locked}) lockState = _lockState(
      contract: contract,
      schedule: schedule,
      placed: placed,
      nowMinute: nowMinute,
      morningLock: morningLock,
      morningStart: morningStart,
      morningEnd: morningEnd,
    );
    final ({String subtitle, bool danger}) permissions = _permissionsRow();
    final gaming = _gamingRow(contract);
    // Checklist summary over exactly the rows shown below.
    final List<String> checklistIds = <String>[
      for (final Anchor anchor in schedule.anchors) anchor.id,
      for (final PlacedDeepWork block in placed) 'deep_work:${block.label}',
    ];
    final List<String> requiredIds = <String>[
      for (final Anchor anchor in requiredAnchors) anchor.id,
      for (final PlacedDeepWork block in placed) 'deep_work:${block.label}',
    ];
    final int checklistDone = checklistIds
        .where(widget.completedAnchorIds.contains)
        .length;
    final int requiredLeft = requiredIds
        .where((String id) => !widget.completedAnchorIds.contains(id))
        .length;
    PlacedDeepWork? nextDeepWork;
    for (final PlacedDeepWork block in placed) {
      if (block.absoluteStartMinute > nowMinute &&
          block.absoluteStartMinute < minutesPerDay) {
        nextDeepWork = block;
        break;
      }
    }
    final int deepWorkDone = placed
        .where(
          (PlacedDeepWork block) =>
              widget.completedAnchorIds.contains('deep_work:${block.label}'),
        )
        .length;
    final bool nextAnchorTomorrow =
        next != null && next.absoluteStartMinute <= nowMinute;
    final DateTime customLockEnd = DateTime.fromMillisecondsSinceEpoch(
      widget.customLockEndEpochMs,
    );
    final DateTime studyEnd = DateTime.fromMillisecondsSinceEpoch(
      widget.studyModeEndEpochMs,
    );

    // Next scheduled lock start (required-anchor windows and
    // deep-work blocks), for the forecast at the top of Today.
    final List<int> lockStarts = <int>[
      for (final Anchor anchor in schedule.anchors)
        if (anchor.isRequired) anchor.absoluteStartMinute,
      for (final PlacedDeepWork block in placed) block.absoluteStartMinute,
      for (final BlockWindow window in contract.customLockWindows)
        window.startMinute,
    ]..sort();
    int? nextLockStart;
    for (final int lockStart in lockStarts) {
      if (lockStart > nowMinute) {
        nextLockStart = lockStart;
        break;
      }
    }
    nextLockStart ??= lockStarts.isEmpty
        ? null
        : lockStarts.first + minutesPerDay;

    // The dashboard does not arrive already complete (Nur): rows
    // rise in ledger order, numerals count up, rules fill — one
    // disciplined pass under a second, no bounce, no confetti.
    final List<Widget> sections = <Widget>[
      Row(
        children: <Widget>[
          const Expanded(child: Text('Today', style: AppType.title)),
          // About in words beside its symbol, not a bare circle.
          Material(
            color: AppColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              side: const BorderSide(color: AppColors.border),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (BuildContext context) => const AboutScreen(),
                  ),
                );
              },
              child: const SizedBox(
                height: 44,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: AppSpacing.md),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      CustomIcon(CustomIconName.info, size: 18),
                      SizedBox(width: 4),
                      Text(
                        'About',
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
        ],
      ),
      if (lockedNow) ...<Widget>[
        const SectionHeader(
          'Locked now',
          icon: CustomIconName.lock,
          subtitle: 'Blocked apps cannot open until this lock ends.',
        ),
        Text(
          morningLock && activeDeepWork == null
              ? '${_dayPartLabel(morningStart)} lock, '
                    '${formatMinute12(morningStart)} to '
                    '${formatMinute12(morningEnd)}'
              : '$lockLabel, '
                    '${_periodText(activeDeepWork?.startMinute ?? morningStart, activeDeepWork?.endMinute ?? morningEnd)}',
          style: AppType.body.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.sm),
        CountdownText(
          remaining: lockRemaining,
          label: 'Time left in this lock',
        ),
        if (widget.onOpenLockOverlay != null) ...<Widget>[
          const SizedBox(height: AppSpacing.md),
          SecondaryButton(
            label: 'Open lock screen',
            onPressed: () {
              widget.onOpenLockOverlay!(
                lockLabel,
                lockRemaining,
                prayerLock: morningLock,
              );
            },
          ),
        ],
      ],
      if (!lockedNow) ...<Widget>[
        SectionHeader(
          lockState.locked ? 'Locked now' : 'Next lock',
          icon: lockState.locked
              ? CustomIconName.lock
              : CustomIconName.lockOpen,
          subtitle: lockState.locked
              ? 'Blocked apps cannot open until this lock ends.'
              : 'Your next lock is coming. Plan around it.',
        ),
        Text(
          lockState.subtitle,
          style: AppType.body.copyWith(fontWeight: FontWeight.w600),
        ),
        if (!lockState.locked && nextLockStart != null) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          CountdownText(
            remaining: _untilMinute(nextLockStart % minutesPerDay),
            label: 'Time until the next lock',
          ),
        ],
        if (_customLockRemaining > Duration.zero) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          CountdownText(
            remaining: _customLockRemaining,
            label: 'Time left in this lock',
          ),
        ],
      ],
      if (next != null) ...<Widget>[
        const SectionHeader(
          'Next anchor',
          icon: CustomIconName.clock,
          subtitle: 'Your next fixed time. It does not move.',
        ),
        RuleRow(
          label: 'Anchor',
          value: next.name,
          note: 'Mark it done in the checklist below when its time comes.',
        ),
        RuleRow(
          label: 'Time',
          value: nextAnchorTomorrow
              ? '${next.timeLabel} tomorrow'
              : next.timeLabel,
        ),
        const SizedBox(height: AppSpacing.sm),
        CountdownText(
          remaining: _untilMinute(next.minuteOfDay),
          label:
              'Time until ${next.name}'
              '${nextAnchorTomorrow ? ' tomorrow' : ''}',
        ),
      ],
      const SectionHeader(
        'Notifications',
        icon: CustomIconName.bellOff,
        subtitle:
            'When the phone stays silent. Emergency always comes through.',
      ),
      _LiveRow(
        icon: silentUntil != null || contract.allDayNotificationBlock
            ? CustomIconName.bellOff
            : CustomIconName.bell,
        title: 'Notifications',
        subtitle: _notificationsSubtitle(
          contract: contract,
          silentUntil: silentUntil,
          nowMinute: nowMinute,
        ),
        onTap: widget.onOpenLocked,
        destination: 'Locked',
      ),
      const SectionHeader(
        'Non-negotiables today',
        icon: CustomIconName.shieldCheck,
        subtitle:
            'Tap the black Done button when you finish an item. '
            'Done cannot be undone.',
      ),
      if (checklistIds.isEmpty)
        const Text('Nothing scheduled today.', style: AppType.bodySecondary)
      else
        _CountUpFraction(
          builder: (double t) {
            final int doneShown = (checklistDone * t).round();
            final int requiredDone = requiredIds.length - requiredLeft;
            final int leftShown =
                requiredLeft + requiredDone - (requiredDone * t).round();
            return Text(
              '$doneShown of ${checklistIds.length} done today. '
              '${leftShown == 0 ? 'All required items done.' : '$leftShown required still to do.'}',
              style: AppType.body.copyWith(fontWeight: FontWeight.w600),
            );
          },
        ),
      if (checklistIds.isNotEmpty) ...<Widget>[
        const SizedBox(height: AppSpacing.sm),
        _AnimatedRule(fraction: checklistDone / checklistIds.length),
        const SizedBox(height: AppSpacing.sm),
      ],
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
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Your goal',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textSecondary,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        contract.goal,
        style: AppType.body.copyWith(fontWeight: FontWeight.w600),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      const SizedBox(height: 2),
      Text(
        'Faith mode: ${contract.faithMode.label}. '
        'Strictness: ${contract.strictness}. '
        'Time: ${widget.serverVerified ? 'verified' : 'this phone'}.',
        style: AppType.caption.copyWith(
          fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
      if (widget.timeWarning != null) ...<Widget>[
        const SizedBox(height: AppSpacing.md),
        _WarningRow(text: widget.timeWarning!),
      ],
      const SectionHeader(
        'Your 90 days',
        icon: CustomIconName.flag,
        subtitle: 'Where you are in the contract. Tap to open Analytics.',
      ),
      Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onOpenAnalytics,
          child: Semantics(
            button: widget.onOpenAnalytics != null,
            label: dayNumber == null
                ? 'Outside the contract period, '
                      '${widget.streak.currentStreak} day streak. '
                      'Open Analytics.'
                : 'Day $dayNumber of $contractLengthDays, '
                      '${widget.streak.currentStreak} day streak. '
                      'Open Analytics.',
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Contract day',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        if (dayNumber == null)
                          const Text('—', style: AppType.numeral)
                        else
                          _CountUpFraction(
                            builder: (double t) => Text(
                              '${(dayNumber * t).round()}',
                              style: AppType.numeral,
                            ),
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
                        const Text(
                          'Current streak',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        _CountUpFraction(
                          builder: (double t) => Text(
                            '${(widget.streak.currentStreak * t).round()}',
                            style: AppType.numeral,
                          ),
                        ),
                        const Text('days in a row', style: AppType.caption),
                      ],
                    ),
                  ),
                  if (widget.onOpenAnalytics != null)
                    const Padding(
                      padding: EdgeInsets.only(top: AppSpacing.lg),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            'Analytics',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          SizedBox(width: 2),
                          CustomIcon(
                            CustomIconName.chevronRight,
                            size: 18,
                            color: AppColors.textMuted,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      Text(
        'Longest streak ${widget.streak.longestStreak} '
        '${widget.streak.longestStreak == 1 ? 'day' : 'days'}. '
        '${widget.streak.totalCompletedDays} '
        '${widget.streak.totalCompletedDays == 1 ? 'day' : 'days'} '
        'completed, ${widget.streak.totalMissedDays} missed.',
        style: AppType.bodySecondary,
      ),
      if (dayNumber != null) ...<Widget>[
        const SizedBox(height: AppSpacing.sm),
        _AnimatedRule(fraction: dayNumber / contractLengthDays),
      ],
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
        const SectionHeader(
          'Deep work now',
          icon: CustomIconName.timer,
          subtitle: 'One task only, until this block ends.',
        ),
        const Text(
          'Your one task',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          activeDeepWork.label,
          style: AppType.body.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.sm),
        CountdownText(
          remaining: _untilMinute(activeDeepWork.endMinute),
          label: 'Time left, until ${formatMinute12(activeDeepWork.endMinute)}',
        ),
      ],
      if (activeDeepWork == null) ...<Widget>[
        const SectionHeader(
          'Deep work',
          icon: CustomIconName.timer,
          subtitle:
              'Focused blocks placed around your anchors. '
              'Tap the row to see them in Locked.',
        ),
        _LiveRow(
          icon: CustomIconName.timer,
          title: nextDeepWork?.label ?? 'No deep work left today',
          subtitle: nextDeepWork != null
              ? 'Next block, '
                    '${_periodText(nextDeepWork.startMinute, nextDeepWork.endMinute)} '
                    '(${formatDurationMinutes(nextDeepWork.durationMinutes)}). '
                    '$deepWorkDone of ${placed.length} marked done.'
              : placed.isEmpty
              ? contract.deepWorkBlocks.isEmpty
                    ? 'No deep work blocks in your contract.'
                    : schedule.flags.contains('sabbath')
                    ? 'Sabbath rest today. No deep work placed.'
                    : 'No deep work placed today.'
              : '$deepWorkDone of ${placed.length} marked done today.',
          onTap: widget.onOpenLocked,
          destination: 'Locked',
          last: true,
        ),
      ],
      const SectionHeader(
        'Scroll plan',
        icon: CustomIconName.eye,
        subtitle: 'Sessions, blocked and scroll time today.',
      ),
      if (widget.platform == null)
        const ScrollStatsRow(stats: null)
      else
        FutureBuilder<ScrollStats?>(
          future: widget.platform!.getScrollStats(),
          builder: (BuildContext context, AsyncSnapshot<ScrollStats?> snap) =>
              ScrollStatsRow(stats: snap.data),
        ),
      Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Text(
          '${contract.scrollPlan.label}. '
          '${contract.scrollPlan.description}',
          style: AppType.bodySecondary,
        ),
      ),
      if (widget.platform != null)
        FutureBuilder<({int today, int total})?>(
          future: widget.platform!.getWalkedAwayStats(),
          builder:
              (
                BuildContext context,
                AsyncSnapshot<({int today, int total})?> snap,
              ) {
                final ({int today, int total})? walked = snap.data;
                if (walked == null) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    'Walked away ${walked.today} '
                    '${walked.today == 1 ? 'time' : 'times'} today, '
                    '${walked.total} in this contract.',
                    style: AppType.bodySecondary,
                  ),
                );
              },
        ),
      const SectionHeader(
        'Right now',
        icon: CustomIconName.clock,
        subtitle:
            'Live state on this phone. Tap a row to open the tab '
            'that owns it.',
      ),
      _LiveRow(
        icon: CustomIconName.bell,
        title: 'Notification inbox',
        subtitle:
            'Notifications kept silent wait here. Check them in '
            'free time, star the ones to keep.',
        destination: 'Open',
        onTap: widget.platform == null
            ? null
            : () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        NotificationInboxScreen(platform: widget.platform!),
                  ),
                );
              },
      ),
      _LiveRow(
        icon: CustomIconName.shieldCheck,
        title: 'Permissions',
        subtitle: permissions.subtitle,
        danger: permissions.danger,
        onTap: widget.onOpenBlocker,
        destination: 'Blocker',
      ),
      if (gaming.usedToday == null)
        _LiveRow(
          icon: CustomIconName.gamepad,
          title: 'Gaming today',
          subtitle: gaming.subtitle,
          danger: gaming.danger,
          onTap: gaming.onTap,
          destination: gaming.destination,
          last: true,
        )
      else
        _CountUpFraction(
          builder: (double t) => _LiveRow(
            icon: CustomIconName.gamepad,
            title: 'Gaming today',
            subtitle: _gamingSubtitle(
              contract,
              usedToday: (gaming.usedToday! * t).round(),
              usedWeek: (gaming.usedWeek! * t).round(),
              capReached: gaming.capReached,
            ),
            danger: gaming.danger,
            onTap: gaming.onTap,
            destination: gaming.destination,
            last: true,
          ),
        ),
      const SectionHeader(
        'Restrictions in force',
        icon: CustomIconName.lock,
        subtitle:
            'Rules from your signed contract. Tap a rule to open '
            'where it lives. Rules only get tighter.',
      ),
      _RuleLink(
        label: 'Blocked apps',
        value:
            '${contract.blockedApps.length} '
            '${contract.blockedApps.length == 1 ? 'app' : 'apps'}'
            '${contract.blockedApps.isEmpty ? '' : ', blocked all day'}',
        note: 'These apps cannot open while your contract runs.',
        onTap: widget.onOpenLocked,
      ),
      _RuleLink(
        label: 'Gaming cap',
        value:
            '${formatDurationMinutes(contract.gamingLimitMinutes)} a day, '
            '${formatDurationMinutes(contract.gamingWeeklyLimitMinutes)} '
            'a week',
        note: 'Gaming apps lock when the cap is reached.',
        onTap: widget.onOpenAnalytics,
      ),
      _RuleLink(
        label: 'Short-video block',
        value: contract.effectiveBlockShortVideo
            ? contract.blockShortVideo
                  ? 'On'
                  : 'On (strictness 5)'
            : 'Off',
        note: 'Short videos and reels stay blocked.',
        onTap: widget.onOpenLocked,
      ),
      _RuleLink(
        label: 'Delay to open',
        value: delayLabel(contract.delaySeconds),
        note: contract.delaySeconds == 0
            ? 'Blocked apps never open.'
            : 'Breathe first. Prayer and locked time never open this way.',
        onTap: widget.onOpenLocked,
      ),
      _RuleLink(
        label: 'Notification blocking',
        value: contract.allDayNotificationBlock
            ? 'All day (strictness 5)'
            : '${formatDurationMinutes(contract.notificationBlockedMinutes)} '
                  'a day',
        note: 'Notifications stay silent in your silent windows.',
        onTap: widget.onOpenLocked,
      ),
      if (widget.onStartCustomLock != null ||
          widget.onStartStudyMode != null ||
          widget.keysLeft != null)
        const SectionHeader(
          'Start now',
          icon: CustomIconName.timer,
          subtitle: 'Start a lock or a study session. Keys open one lock.',
        ),
      if (widget.onStartCustomLock != null) ...<Widget>[
        SettingsRow(
          icon: CustomIconName.lock,
          title: 'Custom lock',
          actionLabel: _customLockRemaining > Duration.zero ? 'View' : 'Start',
          last: widget.onStartStudyMode == null && widget.keysLeft == null,
          subtitle: _customLockRemaining > Duration.zero
              ? 'Locked until '
                    '${formatMinute12(customLockEnd.hour * 60 + customLockEnd.minute)}, '
                    '${_customLockRemaining.inMinutes + 1} min left. '
                    'Emergency calls only.'
              : 'Lock everything except emergency calls',
          onTap: _openCustomLock,
        ),
      ],
      if (widget.onStartStudyMode != null) ...<Widget>[
        SettingsRow(
          icon: CustomIconName.timer,
          title: 'Study mode',
          actionLabel: _studyRemaining > Duration.zero ? 'Manage' : 'Start',
          last: widget.keysLeft == null,
          subtitle: _studyRemaining > Duration.zero
              ? 'YouTube study until '
                    '${formatMinute12(studyEnd.hour * 60 + studyEnd.minute)}, '
                    '${_studyRemaining.inMinutes + 1} min left. '
                    'Shorts and feed scrolling stay blocked.'
              : 'Watch YouTube lessons. Shorts and scrolling '
                    'stay blocked.',
          onTap: _openStudyMode,
        ),
      ],
      if (widget.store != null)
        SettingsRow(
          icon: CustomIconName.timer,
          title: 'Focus session',
          actionLabel: 'Start',
          subtitle: 'Pomodoro by subject. Finish to earn XP.',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => FocusScreen(store: widget.store!),
            ),
          ),
        ),
      if (widget.keysLeft != null) ...<Widget>[
        SettingsRow(
          icon: CustomIconName.key,
          title: 'Emergency keys',
          actionLabel: 'View',
          last: true,
          subtitle:
              widget.keyUnlockUntilEpochMs >
                  DateTime.now().millisecondsSinceEpoch
              ? 'Unlocked by one key until '
                    '${formatMinute12(DateTime.fromMillisecondsSinceEpoch(widget.keyUnlockUntilEpochMs).hour * 60 + DateTime.fromMillisecondsSinceEpoch(widget.keyUnlockUntilEpochMs).minute)}. '
                    'You have ${widget.keysLeft} '
                    '${widget.keysLeft == 1 ? 'key' : 'keys'} left.'
              : widget.nextKeyAvailableEpochMs >
                    DateTime.now().millisecondsSinceEpoch
              ? 'You have ${widget.keysLeft} '
                    '${widget.keysLeft == 1 ? 'key' : 'keys'} left. '
                    'One key per week. Next key available '
                    '${formatKeyDate(widget.nextKeyAvailableEpochMs)}.'
              : 'You have ${widget.keysLeft} '
                    '${widget.keysLeft == 1 ? 'key' : 'keys'} left '
                    'for the 90 days.',
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (BuildContext context) => DetailPage(
                  icon: CustomIconName.key,
                  title: 'Emergency keys',
                  subtitle:
                      'You have ${widget.keysLeft} '
                      '${widget.keysLeft == 1 ? 'key' : 'keys'} left.',
                  children: const <Widget>[
                    RuleRow(
                      label: 'What one key does',
                      value: 'Cancels one lock session',
                      note:
                          'Only the lock you are in, until it '
                          'would have ended. Prayer lock cannot '
                          'be opened with a key. At most one key '
                          'per week. The next lock is normal.',
                    ),
                    RuleRow(
                      label: 'How to use a key',
                      value: 'On the lock screen',
                      note:
                          'Tap Use a key, type KEY, then press '
                          'and hold. An accidental tap can never '
                          'spend a key.',
                    ),
                    RuleRow(
                      label: 'Emergency calls',
                      value: 'Always free',
                      note:
                          'Emergency calls and contacts never '
                          'need a key.',
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    ];
    return ListView(
      // Same 24px ledger margin as onboarding and detail pages.
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.md,
        AppSpacing.xl,
        AppSpacing.huge,
      ),
      children: <Widget>[
        for (int i = 0; i < sections.length; i++)
          _Entrance(index: i, child: sections[i]),
      ],
    );
  }
}

/// One dashboard row entering: fade + 10px rise, delayed by its
/// place in the ledger. Each row takes 420ms; the delay steps
/// 45ms and stops growing after the tenth row, so the whole
/// dashboard completes in about 870ms. Ease-out only — nothing
/// bounces. Reduced motion shows the row at once.
class _Entrance extends StatelessWidget {
  const _Entrance({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    final int step = index > 10 ? 10 : index;
    final int delayMs = step * 45;
    const int riseMs = 420;
    final int totalMs = delayMs + riseMs;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: totalMs),
      curve: Interval(delayMs / totalMs, 1, curve: Curves.easeOutCubic),
      builder: (BuildContext context, double t, Widget? child) {
        return Opacity(
          opacity: t.clamp(0, 1).toDouble(),
          child: Transform.translate(
            offset: Offset(0, 10 * (1 - t)),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Counts a value up from nothing to its real state over 750ms:
/// [builder] receives the fraction, 0 to 1. When the real value
/// changes later (usage lands, an item is marked done) the count
/// moves from where it is to the new value. Reduced motion
/// shows the final value at once.
class _CountUpFraction extends StatelessWidget {
  const _CountUpFraction({required this.builder});

  final Widget Function(double fraction) builder;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return builder(1);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 750),
      curve: Curves.easeOutCubic,
      builder: (BuildContext context, double t, Widget? child) =>
          builder(t.clamp(0, 1).toDouble()),
    );
  }
}

/// A flat progress rule that fills to [fraction] over 800ms
/// instead of arriving full. Square ends, hairline height,
/// same ledger language as the rest of the dashboard.
class _AnimatedRule extends StatelessWidget {
  const _AnimatedRule({required this.fraction});

  final double fraction;

  @override
  Widget build(BuildContext context) {
    final double target = fraction.clamp(0, 1).toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      return _rule(target);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: target),
      duration: const Duration(milliseconds: 800),
      curve: Curves.easeOutCubic,
      builder: (BuildContext context, double value, Widget? child) =>
          _rule(value.clamp(0, 1).toDouble()),
    );
  }

  Widget _rule(double value) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 4,
        backgroundColor: AppColors.surfaceRaised,
        color: AppColors.accent,
      ),
    );
  }
}

/// One live ledger row: plain custom symbol, title, current-value
/// subtitle (two lines, so a state is never cut mid-sentence), and
/// a chevron only when tapping opens the owning tab. Same flat
/// metrics as [SettingsRow]; no card, no fill, hairline below.
class _LiveRow extends StatelessWidget {
  const _LiveRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
    this.danger = false,
    this.last = false,
    this.destination,
  });

  final CustomIconName icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  /// Tab the tap opens, drawn in words before the chevron.
  final String? destination;

  /// Subtitle in danger red: a state that needs action.
  final bool danger;

  /// Last row of its section: no hairline under it.
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            border: last
                ? null
                : const Border(
                    bottom: BorderSide(color: AppColors.border, width: 0.7),
                  ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Tooltip(
                message: title,
                child: Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: CustomIcon(icon, size: 24),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.bodySecondary.copyWith(
                        fontSize: 13,
                        height: 1.4,
                        color: danger ? AppColors.danger : null,
                        fontWeight: danger ? FontWeight.w600 : null,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null) ...<Widget>[
                const SizedBox(width: AppSpacing.sm),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (destination != null) ...<Widget>[
                        Text(
                          destination!,
                          style: AppType.bodySecondary.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 2),
                      ],
                      const CustomIcon(
                        CustomIconName.chevronRight,
                        size: 18,
                        color: AppColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A [RuleRow] that opens the tab owning the rule. The chevron
/// sits beside the value; without a callback it is a plain row.
class _RuleLink extends StatelessWidget {
  const _RuleLink({
    required this.label,
    required this.value,
    this.onTap,
    this.note,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: RuleRow(
          label: label,
          value: value,
          note: note,
          trailing: onTap == null
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Open',
                      style: AppType.bodySecondary.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 2),
                    const CustomIcon(
                      CustomIconName.chevronRight,
                      size: 18,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
        ),
      ),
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
                      : AppType.body.copyWith(fontWeight: FontWeight.w600),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  CustomIcon(
                    CustomIconName.check,
                    color: AppColors.success,
                    size: AppSpacing.xl,
                  ),
                  Text(
                    'Done',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.success,
                    ),
                  ),
                ],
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
              child: Builder(
                builder: (BuildContext context) {
                  final bool missed =
                      gate.reason.contains('missed') ||
                      gate.reason.contains('passed') ||
                      gate.reason.contains('over');
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        missed ? 'Missed' : 'Later',
                        textAlign: TextAlign.right,
                        style: AppType.caption.copyWith(
                          fontSize: 13,
                          color: missed
                              ? AppColors.danger
                              : AppColors.textMuted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        missed ? 'window passed' : 'not yet time',
                        textAlign: TextAlign.right,
                        style: AppType.caption,
                      ),
                    ],
                  );
                },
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
    // Safety cap: at most 24 hours, so a typed typo (99999)
    // can never lock the phone for days.
    final int minutes = (custom != null && custom > 0 ? custom : _minutes)
        .clamp(1, 24 * 60);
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
        const SectionHeader(
          'Choose the length',
          icon: CustomIconName.timer,
          subtitle: 'Tap a length, or write your own minutes below.',
        ),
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
          label: 'Or write custom minutes',
          hint: '45',
          helperText:
              'Writing here replaces the tapped length. '
              'Longest custom lock is 24 hours.',
          keyboardType: TextInputType.number,
          onChanged: (_) => setState(() {}),
        ),
        const SectionHeader(
          'Before you start',
          icon: CustomIconName.lock,
          subtitle: 'Read this first. There is no undo.',
        ),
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

/// YouTube Study mode (Nur): people study on YouTube, not only
/// scroll. One session where watching lessons is allowed, while
/// Shorts and feed scrolling stay blocked and notifications stay
/// silent. A permission, not a lock: it can end any time.
class _StudyModePage extends StatefulWidget {
  const _StudyModePage({this.remaining});

  /// Time left when a session is already running.
  final Duration? remaining;

  @override
  State<_StudyModePage> createState() => _StudyModePageState();
}

class _StudyModePageState extends State<_StudyModePage> {
  int _minutes = 50;

  @override
  Widget build(BuildContext context) {
    final Duration? remaining = widget.remaining;
    return DetailPage(
      icon: CustomIconName.timer,
      title: 'Study mode',
      subtitle: remaining != null
          ? 'Studying now, ${remaining.inMinutes + 1} min left.'
          : 'YouTube lessons, without the scroll.',
      children: <Widget>[
        const SectionHeader(
          'The rules',
          icon: CustomIconName.shieldCheck,
          subtitle: 'What Study mode allows, and what stays blocked.',
        ),
        const _StudyRule(
          title: 'Watching is allowed',
          body:
              'Open YouTube and watch your lesson, even if '
              'YouTube is in your blocked apps.',
        ),
        const _StudyRule(
          title: 'Shorts and scrolling stay blocked',
          body:
              'Tapping Shorts brings the block screen at once. '
              'Scrolling the feed does the same.',
        ),
        const _StudyRule(
          title: 'Everything else stays as signed',
          body:
              'Other blocked apps stay blocked, notifications '
              'stay silent, and a lock window still locks.',
          last: true,
        ),
        const SizedBox(height: AppSpacing.lg),
        if (remaining != null) ...<Widget>[
          PrimaryButton(
            label: 'End study mode',
            onPressed: () => Navigator.of(context).pop('end'),
          ),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Study mode is a permission, not a lock. '
            'Ending early is always allowed.',
            style: AppType.bodySecondary,
          ),
        ] else ...<Widget>[
          const SectionHeader(
            'Choose the length',
            icon: CustomIconName.timer,
            subtitle: 'Tap how long this study session runs.',
          ),
          FixedSelectGrid(
            columns: 3,
            labels: <String>[
              for (final int m in <int>[25, 50, 90]) formatDurationMinutes(m),
            ],
            selected: <bool>[
              for (final int m in <int>[25, 50, 90]) _minutes == m,
            ],
            onTap: (int index) =>
                setState(() => _minutes = <int>[25, 50, 90][index]),
          ),
          const SizedBox(height: AppSpacing.lg),
          PrimaryButton(
            label: 'Start study mode',
            onPressed: () => Navigator.of(context).pop(_minutes),
          ),
        ],
      ],
    );
  }
}

/// One plain rule line on the Study mode page: bold title, grey
/// body, hairline under — same ledger language as the dashboard.
class _StudyRule extends StatelessWidget {
  const _StudyRule({
    required this.title,
    required this.body,
    this.last = false,
  });

  final String title;
  final String body;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      decoration: BoxDecoration(
        border: last
            ? null
            : const Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: AppType.body.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(body, style: AppType.bodySecondary),
        ],
      ),
    );
  }
}
