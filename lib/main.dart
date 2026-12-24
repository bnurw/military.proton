/// Military Proton entry point and app root.
///
/// The root owns the single app state: the signed contract (one model,
/// one JSON), day records, bypass attempts, the server-time guard, and
/// the structured audit log. Every mutation flows back here, through
/// the ratchet validator, to persistence, native sync, and backend.
///
/// Crash handling: [runZonedGuarded] + [FlutterError.onError] feed the
/// audit log (categories, no PII); an optional crash-report POST fires
/// only when CRASH_REPORT_URL is configured.
library;

import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/material.dart';

import 'data/audit_log.dart';
import 'data/contract_store.dart';
import 'data/policy_adapter.dart';
import 'domain/analytics.dart';
import 'domain/anchors.dart';
import 'domain/contract.dart';
import 'domain/deep_work.dart';
import 'domain/ratchet.dart';
import 'domain/streak.dart';
import 'domain/time_guard.dart';
import 'foundation/constants.dart';
import 'foundation/tokens.dart';
import 'foundation/widgets.dart';
import 'ui/analytics_screen.dart';
import 'ui/blocker_screen.dart';
import 'ui/contract_screen.dart';
import 'ui/lock_overlay_screen.dart';
import 'ui/onboarding_screen.dart';
import 'ui/progress_screen.dart';
import 'ui/today_screen.dart';

/// Shared audit log (one instance for the whole app).
final AuditLog auditLog = AuditLog();

/// App entry point.
void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      FlutterError.onError = (FlutterErrorDetails details) {
        FlutterError.presentError(details);
        unawaited(
          auditLog.reportCrash(
            details.exception,
            details.stack ?? StackTrace.current,
          ),
        );
      };
      auditLog.record(AuditCategory.lifecycle, 'app_launch');
      runApp(const MilitaryProtonApp());
    },
    (Object error, StackTrace stack) {
      unawaited(auditLog.reportCrash(error, stack));
    },
  );
}

/// Root widget: theme + home state.
class MilitaryProtonApp extends StatelessWidget {
  /// Creates the app.
  const MilitaryProtonApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: const _HomePage(),
    );
  }
}

class _HomePage extends StatefulWidget {
  const _HomePage();

  @override
  State<_HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<_HomePage> with WidgetsBindingObserver {
  final ContractStore _store = ContractStore();
  final BlockerPlatform _platform = BlockerPlatform();
  final SupabaseRpcClient _backend = SupabaseRpcClient();
  final Stopwatch _monotonic = Stopwatch()..start();

  DisciplineContract? _contract;
  bool _loading = true;
  bool _onboardingFinished = true;
  int _tab = 0;
  List<DayRecord> _records = <DayRecord>[];
  final List<BypassAttempt> _bypassAttempts = <BypassAttempt>[];
  TimeEvaluation? _timeEvaluation;
  DateTime? _authoritativeUtc;
  List<String> _revokedPermissions = const <String>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      auditLog.record(AuditCategory.lifecycle, 'app_resumed');
      unawaited(_onResume());
    }
  }

  Future<void> _onResume() async {
    await _syncTamperEvents();
    await _checkPermissions();
    await _refreshServerTime();
  }

  Future<void> _load() async {
    DisciplineContract? contract;
    try {
      contract = await _store.loadPolicy();
    } on ContractStoreException {
      contract = null;
    }
    _records = await _store.loadDayRecords();
    // Session restore: a stored session re-arms the backend client;
    // with no local contract (reinstall), pull the active contract.
    final String? session = await _store.loadSession();
    if (session != null && _backend.restoreSession(session)) {
      auditLog.record(AuditCategory.sync, 'session_restored');
      if (contract == null && _backend.isConfigured) {
        try {
          final DisciplineContract? restored =
              await _backend.fetchActiveContract();
          if (restored != null) {
            contract = restored;
            await _store.savePolicy(restored);
            await _platform.syncPolicy(restored);
            _queueRestoreEvent(restored);
            auditLog.record(AuditCategory.contract, 'contract_restored');
          }
        } on SupabaseException {
          // Backend unreachable: nothing local to enforce yet; the
          // login entry on onboarding remains available.
          auditLog.record(AuditCategory.sync, 'restore_unreachable');
        }
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _contract = contract;
      _loading = false;
    });
    if (contract != null) {
      // Re-arm the native blocker on every launch; the projection is
      // derived from the one contract model.
      try {
        await _platform.syncPolicy(contract);
      } on ContractStoreException {
        // Surfaced on the Blocker tab; local contract still enforces
        // through the previously synced policy.
      }
      unawaited(_refreshServerTime());
      unawaited(_syncTamperEvents());
      unawaited(_checkPermissions());
      if (_backend.isConfigured) {
        unawaited(_backend.flushQueue());
        unawaited(_backend.flushBypassAttempts());
      }
    }
  }

  void _queueRestoreEvent(DisciplineContract contract) {
    final BypassAttempt attempt = BypassAttempt.fromTamperEvent(
      contractId: contract.id,
      event: TamperEvent(
        kind: BypassKind.reinstallRestore,
        detectedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
        detail: 'Active contract restored after reinstall/login.',
      ),
      monotonicMillis: _monotonic.elapsedMilliseconds,
    );
    _bypassAttempts.add(attempt);
    unawaited(_backend.queueBypassAttempt(attempt));
  }

  /// Tamper sync: native events -> bypass queue (kind preserved) ->
  /// flush -> clear native store ONLY after the server accepts.
  Future<void> _syncTamperEvents() async {
    final DisciplineContract? contract = _contract;
    if (contract == null) {
      return;
    }
    final List<TamperEvent> events = await _platform.getTamperEvents();
    if (events.isEmpty) {
      return;
    }
    for (final TamperEvent event in events) {
      final BypassAttempt attempt = BypassAttempt.fromTamperEvent(
        contractId: contract.id,
        event: event,
        monotonicMillis: _monotonic.elapsedMilliseconds,
        authoritativeUtc: _authoritativeUtc,
      );
      _bypassAttempts.add(attempt);
      await _backend.queueBypassAttempt(attempt);
    }
    auditLog.record(
      AuditCategory.tamper,
      'tamper_events_detected',
      detail: 'count=${events.length}',
    );
    if (!_backend.isConfigured) {
      // Keep native events: they clear only after server acceptance.
      auditLog.record(AuditCategory.tamper, 'tamper_sync_deferred_offline');
      return;
    }
    final bool accepted = _backend.pendingBypassAttempts.isEmpty;
    if (accepted) {
      await _platform.clearTamperEvents();
      auditLog.record(AuditCategory.tamper, 'tamper_events_synced');
    } else {
      auditLog.record(AuditCategory.tamper, 'tamper_sync_failed');
    }
  }

  Future<void> _checkPermissions() async {
    if (_contract == null) {
      return;
    }
    try {
      final BlockerStatus status = await _platform.getStatus();
      if (!mounted) {
        return;
      }
      setState(() => _revokedPermissions = status.revokedCorePermissions);
      if (status.revokedCorePermissions.isNotEmpty) {
        auditLog.record(
          AuditCategory.permission,
          'permission_revoked',
          detail: status.revokedCorePermissions.join(','),
        );
      }
    } on ContractStoreException {
      // Status unavailable; Blocker tab surfaces the error.
    }
  }

  Future<void> _refreshServerTime() async {
    final DisciplineContract? contract = _contract;
    if (contract == null || !_backend.isConfigured) {
      return;
    }
    try {
      final DateTime serverUtc =
          await _backend.serverTime(timezoneId: contract.timezoneId);
      final DateTime deviceUtc = DateTime.now().toUtc();
      final Duration drift = deviceUtc.difference(serverUtc);
      final TimeEvaluation evaluation = TimeEvaluation(
        authoritativeUtc: serverUtc,
        deviceUtc: deviceUtc,
        drift: drift,
        isTrusted: drift.abs() <= const Duration(minutes: 5),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _authoritativeUtc = serverUtc;
        _timeEvaluation = evaluation;
      });
      if (!evaluation.isTrusted) {
        final BypassAttempt attempt = BypassAttempt.fromEvaluation(
          contractId: contract.id,
          evaluation: evaluation,
          monotonicMillis: _monotonic.elapsedMilliseconds,
        );
        _bypassAttempts.add(attempt);
        auditLog.record(AuditCategory.tamper, 'clock_tamper_detected');
        unawaited(_backend.queueBypassAttempt(attempt));
      }
    } on SupabaseException {
      // Offline: the last authoritative time (if any) still governs;
      // local contract keeps enforcing.
      auditLog.record(AuditCategory.sync, 'server_time_unreachable');
    } on SocketException {
      auditLog.record(AuditCategory.sync, 'server_time_unreachable');
    }
  }

  DateTime get _contractLocalNow {
    final DisciplineContract? contract = _contract;
    final DateTime? authoritative = _authoritativeUtc;
    if (contract != null && authoritative != null) {
      return authoritative
          .add(Duration(minutes: contract.timezoneOffsetMinutes));
    }
    return DateTime.now();
  }

  DateTime get _today {
    final DateTime now = _contractLocalNow;
    return DateTime.utc(now.year, now.month, now.day);
  }

  DayRecord get _todayRecord {
    for (final DayRecord record in _records) {
      if (record.date == _today) {
        return record;
      }
    }
    return DayRecord(date: _today, outcome: DayOutcome.pending);
  }

  Set<String> get _completedToday => _todayRecord.completedAnchorIds;

  StreakState get _streak {
    final DisciplineContract? contract = _contract;
    if (contract == null) {
      return const StreakState(
        currentStreak: 0,
        longestStreak: 0,
        totalCompletedDays: 0,
        totalMissedDays: 0,
        brokenStreaks: <BrokenStreak>[],
        todayOutcome: DayOutcome.pending,
      );
    }
    return evaluateStreak(_records, _today);
  }

  void _completeAnchor(String anchorId) {
    if (!(_timeEvaluation?.isTrusted ?? true)) {
      // Fail closed: completion cannot be recorded against a tampered
      // clock; the anchor stays open until server time verifies.
      auditLog.record(AuditCategory.tamper, 'completion_blocked_clock');
      return;
    }
    final DayRecord today = _todayRecord;
    if (today.completedAnchorIds.contains(anchorId)) {
      return;
    }
    final Set<String> completed = <String>{
      ...today.completedAnchorIds,
      anchorId,
    };
    final DisciplineContract? contract = _contract;
    bool allDone = false;
    if (contract != null) {
      final AnchorSchedule schedule = scheduleFor(contract, _today);
      final Set<String> required = <String>{
        for (final Anchor anchor in schedule.anchors)
          if (anchor.isRequired) anchor.id,
        for (final DeepWorkBlock block in contract.deepWorkBlocks)
          'deep_work:${block.label}',
      };
      allDone = required.isNotEmpty && completed.containsAll(required);
    }
    final DayRecord updated = DayRecord(
      date: today.date,
      outcome: allDone ? DayOutcome.completed : DayOutcome.pending,
      completedAnchorIds: completed,
    );
    setState(() {
      _records = <DayRecord>[
        for (final DayRecord record in _records)
          if (record.date != today.date) record,
        updated,
      ];
    });
    unawaited(_store.saveDayRecords(_records));
  }

  Future<String?> _sign(DisciplineContract contract) async {
    DisciplineContract signed = contract;
    if (_backend.isConfigured) {
      try {
        final String backendId = await _backend.signContract(contract);
        signed = contractWithBackendId(contract, backendId);
      } on SupabaseException catch (error) {
        if (error.isRatchetRejection) {
          return 'The server refused: an active contract already '
              'exists and cannot be weakened or replaced.';
        }
        return 'Signing failed: ${error.message}';
      } on SocketException {
        return 'No connection. Signing requires the server so the '
            'contract is anchored to server time.';
      }
    }
    try {
      await _store.savePolicy(signed);
      await _platform.syncPolicy(signed);
    } on ContractStoreException catch (error) {
      return error.message;
    }
    auditLog.record(AuditCategory.contract, 'contract_signed');
    setState(() {
      _contract = signed;
      _onboardingFinished = false;
    });
    unawaited(_refreshServerTime());
    return null;
  }

  Future<String?> _restore(
    DisciplineContract contract,
    String sessionJson,
  ) async {
    try {
      await _store.saveSession(sessionJson);
      await _store.savePolicy(contract);
      await _platform.syncPolicy(contract);
    } on ContractStoreException catch (error) {
      return error.message;
    }
    _queueRestoreEvent(contract);
    auditLog.record(AuditCategory.contract, 'contract_restored');
    setState(() {
      _contract = contract;
      _onboardingFinished = true;
      _tab = 0;
    });
    unawaited(_refreshServerTime());
    unawaited(_syncTamperEvents());
    unawaited(_checkPermissions());
    return null;
  }

  Future<String?> _tighten(DisciplineContract candidate) async {
    final DisciplineContract? current = _contract;
    if (current == null) {
      return 'No active contract.';
    }
    final RatchetResult result = validateTightening(current, candidate);
    if (!result.isAllowed) {
      return result.summary;
    }
    final DisciplineContract accepted = candidate;
    if (_backend.isConfigured) {
      try {
        // Network/5xx failures queue inside the client and return
        // normally: a tightening is safe to apply locally first.
        await _backend.tightenContract(current, candidate);
      } on SupabaseException catch (error) {
        if (error.isRatchetRejection) {
          return 'The server rejected this change: rules can only be '
              'tightened.';
        }
        if (error.isVersionConflict) {
          return 'This contract changed on the server. Restart the '
              'app to reload the current version.';
        }
        return 'Tightening failed: ${error.message}';
      }
    }
    try {
      await _store.savePolicy(accepted);
      await _platform.syncPolicy(accepted);
    } on ContractStoreException catch (error) {
      return error.message;
    }
    auditLog.record(
      AuditCategory.contract,
      'contract_tightened',
      detail: 'version=${accepted.version}',
    );
    setState(() => _contract = accepted);
    return null;
  }

  WeeklyScorecard _scorecard(DisciplineContract contract) {
    // Missed-anchor minutes for elapsed days in the current week:
    // required anchors not in that day's completed set.
    final int dayNumber = contract.dayNumberOn(_today) ?? 1;
    final int weekStartDay = ((dayNumber - 1) ~/ 7) * 7 + 1;
    final List<int> missedMinutes = <int>[];
    for (int day = weekStartDay; day < dayNumber; day++) {
      final DateTime date =
          contract.startDate.add(Duration(days: day - 1));
      DayRecord? record;
      for (final DayRecord entry in _records) {
        if (entry.date == date) {
          record = entry;
          break;
        }
      }
      final AnchorSchedule schedule = scheduleFor(contract, date);
      for (final Anchor anchor in schedule.anchors) {
        if (anchor.isRequired &&
            !(record?.completedAnchorIds.contains(anchor.id) ?? false)) {
          missedMinutes.add(anchor.minuteOfDay);
        }
      }
    }
    return deriveWeeklyScorecard(
      contract: contract,
      records: _records,
      bypassAttempts: _bypassAttempts,
      missedAnchorMinutes: missedMinutes,
      today: _today,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.accent)),
      );
    }
    final DisciplineContract? contract = _contract;
    if (contract == null || !_onboardingFinished) {
      return OnboardingScreen(
        onSign: _sign,
        platform: _platform,
        backend: _backend,
        onRestore: _restore,
        onFinished: () => setState(() => _onboardingFinished = true),
      );
    }
    final bool tampered = !(_timeEvaluation?.isTrusted ?? true);
    final List<Widget> screens = <Widget>[
      TodayScreen(
        contract: contract,
        streak: _streak,
        completedAnchorIds: _completedToday,
        onCompleteAnchor: _completeAnchor,
        timeWarning: tampered
            ? 'Device time disagrees with server time. Anchors follow '
                'server time; completion is paused until they agree. '
                'This attempt was logged.'
            : null,
        today: _contractLocalNow,
        serverVerified: _authoritativeUtc != null,
        onOpenLockOverlay: (String label, Duration remaining) {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (BuildContext context) {
                return LockOverlayScreen(
                  contract: contract,
                  platform: _platform,
                  activeLabel: label,
                  remaining: remaining,
                  serverVerified: _authoritativeUtc != null,
                );
              },
            ),
          );
        },
      ),
      ProgressScreen(
        contract: contract,
        records: _records,
        streak: _streak,
        today: _today,
      ),
      AnalyticsScreen(
        contract: contract,
        platform: _platform,
        scorecard: _scorecard(contract),
      ),
      ContractScreen(
        contract: contract,
        onTighten: _tighten,
        auditExport: auditLog.exportJson,
      ),
      BlockerScreen(contract: contract, platform: _platform),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text(appName)),
      body: Column(
        children: <Widget>[
          if (_revokedPermissions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                0,
              ),
              child: ErrorBanner(
                'Permission revoked: ${_revokedPermissions.join(', ')}. '
                'Your contract is still signed and the 90 days keep '
                'running — open the Blocker tab to re-enable.',
              ),
            ),
          Expanded(child: screens[_tab]),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (int index) {
          setState(() => _tab = index);
        },
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.today), label: 'Today'),
          NavigationDestination(
            icon: Icon(Icons.grid_view),
            label: 'Progress',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart),
            label: 'Analytics',
          ),
          NavigationDestination(
            icon: Icon(Icons.lock_outline),
            label: 'Locked',
          ),
          NavigationDestination(
            icon: Icon(Icons.shield_outlined),
            label: 'Blocker',
          ),
        ],
      ),
    );
  }
}
