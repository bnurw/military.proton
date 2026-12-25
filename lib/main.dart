/// Military Proton entry point and app root.
///
/// The root owns the single app state: the signed contract (one model,
/// one JSON), day records, bypass attempts, the server-time guard, and
/// the structured audit log. Every mutation flows back here, through
/// the ratchet validator, to encrypted local persistence and native
/// sync. Offline-first (owner decision): no backend, account, or
/// network is required; the Supabase code in this repo is dormant
/// optional/future and only activates if configured.
///
/// Crash handling: [runZonedGuarded] + [FlutterError.onError] feed the
/// audit log (categories, no PII); an optional crash-report POST fires
/// only when CRASH_REPORT_URL is configured.
library;

import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/audit_log.dart';
import 'data/contract_store.dart';
import 'domain/analytics.dart';
import 'domain/anchors.dart';
import 'domain/auth_session.dart';
import 'domain/completion.dart';
import 'domain/contract.dart';
import 'domain/deep_work.dart';
import 'domain/emergency_keys.dart';
import 'domain/ratchet.dart';
import 'domain/streak.dart';
import 'domain/time_guard.dart';
import 'foundation/constants.dart';
import 'foundation/custom_icons.dart';
import 'foundation/tokens.dart';
import 'foundation/widgets.dart';
import 'ui/blocker_screen.dart';
import 'ui/contract_screen.dart';
import 'ui/lock_overlay_screen.dart';
import 'ui/login_screen.dart';
import 'ui/motivation_screen.dart';
import 'ui/onboarding_screen.dart';
import 'ui/progress_screen.dart';
import 'ui/splash_screen.dart';
import 'ui/today_screen.dart';

/// Shared audit log (one instance for the whole app).
final AuditLog auditLog = AuditLog();

/// App entry point.
void main() {
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      // White status/navigation bars with dark icons, like the app (Nur).
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          statusBarColor: Color(0xFFFFFFFF),
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
          systemNavigationBarColor: Color(0xFFFFFFFF),
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
      );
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
  late final SupabaseRpcClient _backend = SupabaseRpcClient(queueStore: _store);
  final Stopwatch _monotonic = Stopwatch()..start();

  DisciplineContract? _contract;
  bool _loading = true;
  bool _splashDone = false;
  int _customLockEndEpochMs = 0;
  int _studyModeEndEpochMs = 0;
  EmergencyKeyState? _emergencyKeys;
  bool _onboardingFinished = true;
  int _tab = 0;
  List<DayRecord> _records = <DayRecord>[];
  final List<BypassAttempt> _bypassAttempts = <BypassAttempt>[];
  DateTime? _authoritativeUtc;
  List<String> _revokedPermissions = const <String>[];
  AuthoritativeTime _authoritativeTime = AuthoritativeTime.untrusted();
  StartupGate _gate = StartupGate.onboarding;
  String? _sessionError;
  int _monotonicOffsetMs = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Brief animated splash on entry (Nur), never a trap:
    // 1.4s max, then the real screen. Reduced motion still
    // shows the logo briefly without movement.
    Future<void>.delayed(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _splashDone = true);
    });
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

  /// Long-press launcher shortcut (Nur): Today / Next lock land
  /// on Today (next lock is first there); the motivational lines
  /// open the stay-strong page.
  Future<void> _handleShortcut() async {
    final String? id = await _platform.consumePendingShortcut();
    if (id == null || !mounted) {
      return;
    }
    if (id == 'motivation') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => const MotivationScreen(),
        ),
      );
    } else {
      setState(() => _tab = 0);
    }
  }

  Future<void> _onResume() async {
    await _handleShortcut();
    await _refreshEmergencyKeys();
    await _ensureSession();
    await _syncTamperEvents();
    await _checkPermissions();
    await _refreshAuthoritativeTime();
    final DisciplineContract? contract = _contract;
    if (contract != null) {
      // Day rollover / return: elapsed days are judged MISSED
      // locally and written explicitly into the day records.
      await _materialiseMissedDays(contract);
      if (_backend.isConfigured) {
        await _backend.evaluateStreak(contract.id);
        await _backend.flushSyncQueue();
      }
    }
  }

  /// Refreshes emergency-key state from native (the shield may
  /// have spent a key while the app was away) and audits any
  /// newly spent key. Keys left is shown on Today/lock screens.
  Future<void> _refreshEmergencyKeys() async {
    final DisciplineContract? contract = _contract;
    if (contract == null) {
      return;
    }
    final int before = _emergencyKeys?.keysUsed ?? 0;
    final EmergencyKeyState state = await _store.loadEmergencyKeys(contract.id);
    if (state.keysUsed > before) {
      auditLog.record(
        AuditCategory.contract,
        'emergency_key_used',
        detail: 'keys_left=${state.keysLeft}',
      );
    }
    if (mounted) {
      setState(() => _emergencyKeys = state);
    } else {
      _emergencyKeys = state;
    }
  }

  /// Spends one emergency key for the current lock session
  /// (strict double confirm already done in the UI). Native is
  /// the one consumption path, shared with the shield.
  Future<bool> _useEmergencyKey(Duration lockRemaining) async {
    final DisciplineContract? contract = _contract;
    if (contract == null) {
      return false;
    }
    final int lockEnd = lockRemaining > Duration.zero
        ? DateTime.now().millisecondsSinceEpoch + lockRemaining.inMilliseconds
        : 0;
    final EmergencyKeyState? state = await _store.useEmergencyKey(
      contract.id,
      lockEndEpochMs: lockEnd,
    );
    if (state == null) {
      return false;
    }
    auditLog.record(
      AuditCategory.contract,
      'emergency_key_used',
      detail: 'keys_left=${state.keysLeft}',
    );
    if (mounted) {
      setState(() => _emergencyKeys = state);
    } else {
      _emergencyKeys = state;
    }
    try {
      await _platform.syncPolicy(
        contract,
        serverTimeAnchor: _authoritativeTime.serverTimeAnchor,
      );
    } on ContractStoreException {
      // Blob already carries the unlock; next sync carries it too.
    }
    return true;
  }

  /// Ids that must be completed for [date] to count as done:
  /// required anchors plus the deep-work blocks actually PLACED
  /// that day. Using every contract deep-work block (the old code)
  /// made Sabbath Sundays impossible to complete — placement puts
  /// no deep work on the Sabbath, yet the day still required it,
  /// so the streak broke every week no matter what was done.
  Set<String> _requiredIdsFor(DisciplineContract contract, DateTime date) {
    final AnchorSchedule schedule = scheduleFor(contract, date);
    return <String>{
      for (final Anchor anchor in schedule.anchors)
        if (anchor.isRequired) anchor.id,
      for (final PlacedDeepWork block in generateAnchoredDeepWork(
        contract,
        date,
      ))
        'deep_work:${block.label}',
    };
  }

  /// Writes explicit MISSED outcomes for elapsed contract days whose
  /// required items were not all completed. Local, permanent, and
  /// persisted through the encrypted day-records channel.
  Future<void> _materialiseMissedDays(DisciplineContract contract) async {
    final DateTime today = _today;
    bool changed = false;
    final List<DayRecord> next = <DayRecord>[..._records];
    for (int day = 1; day <= 90; day++) {
      final DateTime date = contract.startDate.add(Duration(days: day - 1));
      if (!date.isBefore(today)) {
        break;
      }
      final int index = next.indexWhere((DayRecord r) => r.date == date);
      final DayRecord? existing = index >= 0 ? next[index] : null;
      if (existing?.outcome == DayOutcome.completed ||
          existing?.outcome == DayOutcome.missed) {
        continue;
      }
      final Set<String> required = _requiredIdsFor(contract, date);
      final Set<String> done = existing?.completedAnchorIds ?? const <String>{};
      final DayRecord judged = DayRecord(
        date: date,
        // A day with nothing required (e.g. Sabbath rest with no
        // required anchors placed) is not a miss: containsAll of
        // the empty set is true, so it completes vacuously.
        outcome: done.containsAll(required)
            ? DayOutcome.completed
            : DayOutcome.missed,
        completedAnchorIds: done,
      );
      if (index >= 0) {
        next[index] = judged;
      } else {
        next.add(judged);
      }
      changed = true;
    }
    if (changed) {
      next.sort((DayRecord a, DayRecord b) => a.date.compareTo(b.date));
      if (mounted) {
        setState(() => _records = next);
      } else {
        _records = next;
      }
      final bool persisted = await _store.saveDayRecords(next);
      auditLog.record(
        AuditCategory.contract,
        persisted
            ? 'missed_days_materialised'
            : 'missed_days_materialised_not_persisted',
      );
    }
  }

  /// Token refresh before backend work (UI-06): persists the rotated
  /// session; failure surfaces a re-login banner, never silent 401s.
  Future<void> _ensureSession() async {
    if (!_backend.isConfigured || !_backend.hasSession) {
      return;
    }
    try {
      final String? rotated = await _backend.ensureFreshSession();
      if (rotated != null) {
        await _store.saveSession(rotated);
        auditLog.record(AuditCategory.sync, 'session_refreshed');
      }
      if (mounted && _sessionError != null) {
        setState(() => _sessionError = null);
      }
    } on SupabaseException catch (error) {
      auditLog.record(AuditCategory.sync, 'session_refresh_failed');
      if (mounted) {
        setState(() => _sessionError = error.message);
      }
    } on SocketException {
      // Offline: queue persists; refresh retries on next resume.
      auditLog.record(AuditCategory.sync, 'session_refresh_offline');
    }
  }

  Future<void> _load() async {
    DisciplineContract? contract;
    bool loadFailed = false;
    try {
      contract = await _store.loadPolicy();
    } on ContractStoreException {
      // UI-04: unreadable != absent. Never fresh onboarding.
      loadFailed = true;
      contract = null;
    } on FormatException {
      loadFailed = true;
      contract = null;
    }
    _records = await _store.loadDayRecords();
    _customLockEndEpochMs = await _store.loadCustomLockEnd();
    _studyModeEndEpochMs = await _store.loadStudyModeEnd();
    if (contract != null) {
      _emergencyKeys = await _store.loadEmergencyKeys(contract.id);
    }
    await _backend.loadPersistedQueue();
    _backend.deviceId = await _store.deviceId();
    final ({bool signedPolicyPresent, bool restoreRequired}) policyState =
        await _store.policyState();
    final String? session = await _store.loadSession();
    if (session != null && _backend.restoreSession(session)) {
      auditLog.record(AuditCategory.sync, 'session_restored');
      await _ensureSession();
      if (contract == null && _backend.isConfigured) {
        try {
          final DisciplineContract? restored = await _backend
              .fetchActiveContract();
          if (restored != null) {
            contract = restored;
            await _store.savePolicy(restored);
            await _platform.syncPolicy(restored);
            _queueRestoreEvent(restored);
            auditLog.record(AuditCategory.contract, 'contract_restored');
          }
        } on SupabaseException {
          auditLog.record(AuditCategory.sync, 'restore_unreachable');
        } on SocketException {
          auditLog.record(AuditCategory.sync, 'restore_unreachable');
        }
      }
    }
    _gate = startupGateFor(
      contractLoaded: contract != null,
      signedPolicyPresent: policyState.signedPolicyPresent,
      restoreRequired: policyState.restoreRequired,
      loadFailed: loadFailed,
    );
    if (_gate == StartupGate.restoreRequired) {
      auditLog.record(AuditCategory.tamper, 'restore_gate_required');
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _contract = contract;
      _loading = false;
    });
    await _handleShortcut();
    if (contract != null) {
      try {
        await _platform.syncPolicy(contract);
      } on ContractStoreException {
        // Surfaced on the Blocker tab; previously synced policy and
        // its server-time anchor keep enforcing natively.
      }
      unawaited(_refreshAuthoritativeTime());
      unawaited(_materialiseMissedDays(contract));
      unawaited(_syncTamperEvents());
      unawaited(_checkPermissions());
      if (_backend.isConfigured) {
        unawaited(_backend.evaluateStreak(contract.id));
        unawaited(_backend.flushSyncQueue());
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
      if (_backend.isConfigured) {
        await _backend.queueBypassAttempt(attempt);
      }
    }
    auditLog.record(
      AuditCategory.tamper,
      'tamper_events_detected',
      detail: 'count=${events.length}',
    );
    if (!_backend.isConfigured) {
      // Offline-first: tamper events are logged locally (bypass list
      // + audit log) and the native queue is drained. No server.
      auditLog.record(AuditCategory.tamper, 'tamper_logged_locally');
      await _platform.clearTamperEvents();
      return;
    }
    final bool accepted = _backend.pendingBypassCount == 0;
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

  Future<void> _refreshAuthoritativeTime() async {
    final DisciplineContract? contract = _contract;
    if (contract == null) {
      return;
    }
    if (!_backend.isConfigured) {
      await _anchorLocalTime(contract);
      return;
    }
    try {
      final int monotonicMillis =
          await _store.monotonicMillis() ?? _monotonic.elapsedMilliseconds;
      final ServerTimeAttestation attestation = await _backend
          .serverTimeAttestation(
            timezoneId: contract.timezoneId,
            timezoneOffsetMinutes: contract.timezoneOffsetMinutes,
            monotonicMillis: monotonicMillis,
          );
      final AuthoritativeTime authoritative = AuthoritativeTime.fromAttestation(
        attestation,
        deviceNow: DateTime.now(),
        monotonicMillis: monotonicMillis,
      );
      if (!mounted) {
        return;
      }
      _monotonicOffsetMs = monotonicMillis - _monotonic.elapsedMilliseconds;
      setState(() {
        _authoritativeTime = authoritative;
        _authoritativeUtc = authoritative.authoritativeUtc(monotonicMillis);
      });
      // Pair the verified anchor into native enforcement (OS-01).
      try {
        await _platform.syncPolicy(
          contract,
          serverTimeAnchor: authoritative.serverTimeAnchor,
        );
      } on ContractStoreException {
        auditLog.record(AuditCategory.sync, 'anchor_sync_failed');
      }
      final TimeEvaluation? evaluation = authoritative.evaluation;
      if (evaluation != null && !evaluation.isTrusted) {
        final BypassAttempt attempt = BypassAttempt.fromEvaluation(
          contractId: contract.id,
          evaluation: evaluation,
          monotonicMillis: monotonicMillis,
        );
        _bypassAttempts.add(attempt);
        auditLog.record(AuditCategory.tamper, 'clock_tamper_detected');
        unawaited(_backend.queueBypassAttempt(attempt));
      }
    } on SupabaseException {
      auditLog.record(AuditCategory.sync, 'server_time_unreachable');
      await _anchorLocalTime(contract);
    } on SocketException {
      auditLog.record(AuditCategory.sync, 'server_time_unreachable');
      await _anchorLocalTime(contract);
    }
  }

  /// Offline-first time anchor: wall clock paired with monotonic
  /// elapsed. An existing anchor keeps governing (wall changes do
  /// not move authoritative now); drift between wall and monotonic
  /// advance is logged locally as clock tamper. Re-anchoring happens
  /// only on first load or monotonic reset (reboot), where the
  /// native anchor guard bounds forgery.
  Future<void> _anchorLocalTime(DisciplineContract contract) async {
    final int monotonicMillis =
        await _store.monotonicMillis() ?? _monotonic.elapsedMilliseconds;
    final DateTime wallUtc = DateTime.now().toUtc();
    final DateTime? existing = _authoritativeTime.authoritativeUtc(
      monotonicMillis,
    );
    if (existing != null && _authoritativeTime.isLocalAnchor) {
      final int driftMs = wallUtc.difference(existing).inMilliseconds.abs();
      if (driftMs > 5 * 60 * 1000) {
        final BypassAttempt attempt = BypassAttempt.fromTamperEvent(
          contractId: contract.id,
          event: TamperEvent(
            kind: BypassKind.clockTamper,
            detectedAtEpochMs: wallUtc.millisecondsSinceEpoch,
            detail:
                'Wall clock drift ${driftMs ~/ 1000}s vs '
                'monotonic anchor (logged locally).',
          ),
          monotonicMillis: monotonicMillis,
        );
        _bypassAttempts.add(attempt);
        auditLog.record(AuditCategory.tamper, 'clock_drift_logged_locally');
        if (_backend.isConfigured) {
          unawaited(_backend.queueBypassAttempt(attempt));
        }
      }
      _monotonicOffsetMs = monotonicMillis - _monotonic.elapsedMilliseconds;
      return;
    }
    final AuthoritativeTime local = AuthoritativeTime.localAnchor(
      wallUtc: wallUtc,
      monotonicMillis: monotonicMillis,
    );
    _monotonicOffsetMs = monotonicMillis - _monotonic.elapsedMilliseconds;
    if (mounted) {
      setState(() {
        _authoritativeTime = local;
        _authoritativeUtc = wallUtc;
      });
    } else {
      _authoritativeTime = local;
      _authoritativeUtc = wallUtc;
    }
    try {
      await _platform.syncPolicy(
        contract,
        serverTimeAnchor: local.serverTimeAnchor,
      );
    } on ContractStoreException {
      auditLog.record(AuditCategory.sync, 'anchor_sync_failed');
    }
  }

  /// Authoritative UTC now, advancing by monotonic elapsed from the
  /// verified attestation. Null when untrusted (fail closed).
  DateTime? get _authoritativeNowUtc {
    return _authoritativeTime.authoritativeUtc(
      _monotonic.elapsedMilliseconds + _monotonicOffsetMs,
    );
  }

  DateTime get _contractLocalNow {
    final DisciplineContract? contract = _contract;
    final DateTime? authoritative = _authoritativeNowUtc;
    if (contract != null && authoritative != null) {
      return authoritative.add(
        Duration(minutes: contract.timezoneOffsetMinutes),
      );
    }
    // No anchor yet (first frames): device time for display; the
    // local anchor is set on load/resume before completion matters.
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
    // Only contract days up to today: a pre-contract record must
    // not extend/break the streak, and a future-dated record
    // (date moved backwards after a completion) must not crash
    // the build through evaluateStreak's future-record rejection.
    final DateTime today = _today;
    return evaluateStreak(
      _records
          .where(
            (DayRecord record) =>
                !record.date.isBefore(contract.startDate) &&
                !record.date.isAfter(today),
          )
          .toList(),
      today,
    );
  }

  void _completeAnchor(String anchorId) {
    final DisciplineContract? contract = _contract;
    if (contract == null) {
      return;
    }
    // UI-02/FA-02: completion only inside the item's window at
    // authoritative time. Untrusted time locks completion entirely.
    final DateTime now = _contractLocalNow;
    final int nowMinute = now.hour * 60 + now.minute;
    final AnchorSchedule schedule = scheduleFor(contract, _today);
    CompletionGate gate;
    if (anchorId.startsWith('deep_work:')) {
      final String label = anchorId.substring('deep_work:'.length);
      // Gate on the PLACED block (what the Today row shows), not
      // the contract block's desired start: placement can shift a
      // block, and gating on the unplaced window silently rejected
      // taps the UI had just allowed, so the count never moved.
      PlacedDeepWork? block;
      for (final PlacedDeepWork candidate in generateAnchoredDeepWork(
        contract,
        _today,
      )) {
        if (candidate.label == label) {
          block = candidate;
          break;
        }
      }
      if (block == null) {
        return;
      }
      gate = deepWorkCompletionGate(
        startMinute: block.startMinute,
        endMinute: block.endMinute,
        nowMinute: nowMinute,
        timeTrusted: _authoritativeTime.isTrusted,
      );
    } else {
      Anchor? anchor;
      for (final Anchor candidate in schedule.anchors) {
        if (candidate.id == anchorId) {
          anchor = candidate;
          break;
        }
      }
      if (anchor == null) {
        return;
      }
      gate = anchorCompletionGate(
        anchorMinute: anchor.minuteOfDay,
        nowMinute: nowMinute,
        timeTrusted: _authoritativeTime.isTrusted,
      );
    }
    if (!gate.allowed) {
      auditLog.record(
        AuditCategory.tamper,
        'completion_blocked_window',
        detail: anchorId,
      );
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
    final Set<String> required = _requiredIdsFor(contract, _today);
    final bool allDone = completed.containsAll(required);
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
    unawaited(
      _store.saveDayRecords(_records).then((bool persisted) {
        if (!persisted) {
          auditLog.record(
            AuditCategory.contract,
            'day_record_not_persisted',
            detail: anchorId,
          );
        }
      }),
    );
    // Offline-first: the encrypted local record above is the truth.
    // The dormant backend queue only runs if a backend is configured.
    final DateTime completedAtUtc =
        _authoritativeNowUtc ?? DateTime.now().toUtc();
    if (_backend.isConfigured && !anchorId.startsWith('deep_work:')) {
      unawaited(
        _backend.queueAnchorCompletion(
          contractId: contract.id,
          anchorName: anchorId,
          contractLocalDate: _today,
          completedAtUtc: completedAtUtc,
        ),
      );
    }
    // Placed durations (a truncated block counts what was placed,
    // not the full contract duration).
    final int deepWorkMinutes = generateAnchoredDeepWork(contract, _today)
        .where(
          (PlacedDeepWork block) =>
              completed.contains('deep_work:${block.label}'),
        )
        .fold(
          0,
          (int sum, PlacedDeepWork block) => sum + block.durationMinutes,
        );
    // Gaming minutes come from the native usage breakdown, never a
    // hardcoded 0 (UI-03): the server scorecard must see real use.
    if (_backend.isConfigured) {
      unawaited(
        _platform.getUsageBreakdown().then((List<UsageEntry> entries) {
          unawaited(_store.recordUsageSnapshot(entries, _today));
          return _backend.queueDailyMetrics(
            contractId: contract.id,
            deepWorkMinutes: deepWorkMinutes,
            gamingMinutes: gamingMinutesToday(
              entries,
              packages: contract.gamingApps,
            ),
            contractLocalDate: _today,
            recordedAtUtc: completedAtUtc,
          );
        }),
      );
    }
  }

  Future<String?> _sign(DisciplineContract contract) async {
    // Offline-first (owner decision): signing is fully local. No
    // backend, account, login, or network. The contract id is the
    // locally generated UUID from onboarding; enforcement is the
    // native signed policy + ratchet + fail-closed encrypted store.
    // If a backend happens to be configured (dormant optional path),
    // it is notified best-effort and never gates signing.
    try {
      await _store.savePolicy(contract);
      await _platform.syncPolicy(contract);
    } on ContractStoreException catch (error) {
      return error.message;
    }
    _emergencyKeys = await _store.loadEmergencyKeys(contract.id);
    auditLog.record(AuditCategory.contract, 'contract_signed_locally');
    setState(() {
      _contract = contract;
      _gate = StartupGate.contractActive;
      _onboardingFinished = false;
    });
    unawaited(_refreshAuthoritativeTime());
    if (_backend.isConfigured) {
      unawaited(
        _backend
            .signContract(contract)
            .then<void>(
              (String _) {},
              onError: (Object _) {
                auditLog.record(
                  AuditCategory.sync,
                  'optional_backend_sign_failed',
                );
              },
            ),
      );
    }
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
      _gate = StartupGate.contractActive;
      _onboardingFinished = true;
      _tab = 0;
    });
    unawaited(_refreshAuthoritativeTime());
    unawaited(_syncTamperEvents());
    unawaited(_checkPermissions());
    return null;
  }

  /// FA-10 account deletion: server deletes account+contract+data;
  /// local session cleared only after server confirms.
  Future<String?> _deleteAccount() async {
    // Offline-first: there is no account. This clears local session
    // and records; native signed enforcement lifts only on uninstall
    // (stated honestly in the UI/docs).
    if (_backend.isConfigured) {
      try {
        await _backend.deleteAccount();
      } on SupabaseException catch (error) {
        return error.message;
      } on SocketException {
        return 'No connection. Account not deleted.';
      }
    }
    await _store.clearSession();
    auditLog.record(AuditCategory.lifecycle, 'account_deleted');
    if (mounted) {
      setState(() {
        _contract = null;
        _records = <DayRecord>[];
        _onboardingFinished = false;
        _gate = StartupGate.onboarding;
      });
    }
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
    final bool contactsChanged =
        accepted.emergencyContacts.join(',') !=
        current.emergencyContacts.join(',');
    auditLog.record(
      AuditCategory.contract,
      contactsChanged ? 'emergency_contacts_changed' : 'contract_tightened',
      // Never the numbers themselves in the audit log.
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
      final DateTime date = contract.startDate.add(Duration(days: day - 1));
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
    if (_loading || !_splashDone) {
      return const SplashScreen();
    }
    final DisciplineContract? contract = _contract;
    if (contract == null && _gate == StartupGate.restoreRequired) {
      // Signed policy unreadable/cleared: enforcement fails closed
      // natively. Offline-first has no account to restore from, so
      // this is an honest recovery screen, not a login dead end.
      // Optional backend restore appears only if configured.
      if (_backend.isConfigured) {
        return LoginScreen(
          backend: _backend,
          onRestore: _restore,
          restoreGate: true,
          onSession: _store.saveSession,
        );
      }
      return Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Signed contract unreadable', style: AppType.title),
              const SizedBox(height: AppSpacing.md),
              const Text(
                'A signed contract exists on this device but its '
                'encrypted policy cannot be read, so restrictions '
                'stay locked (fail-closed) and a new contract cannot '
                'replace it. There is no account or server copy in '
                'the offline build. Emergency calls still work. '
                'Settings and your home screen stay open in this '
                'state: uninstalling the app from App info removes '
                'enforcement and all local data. You are never '
                'stuck with no way out.',
                style: AppType.body,
              ),
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(
                label: 'Open App info',
                onPressed: _platform.openAppInfo,
              ),
            ],
          ),
        ),
      );
    }
    if (contract == null || !_onboardingFinished) {
      return OnboardingScreen(
        onSign: _sign,
        platform: _platform,
        backend: _backend,
        onRestore: _restore,
        onSession: _store.saveSession,
        store: _store,
        onFinished: () => setState(() => _onboardingFinished = true),
      );
    }
    final bool tampered = !_authoritativeTime.isTrusted;
    final List<Widget> screens = <Widget>[
      TodayScreen(
        contract: contract,
        streak: _streak,
        completedAnchorIds: _completedToday,
        onCompleteAnchor: _completeAnchor,
        timeWarning: tampered
            ? 'Time anchor unavailable (reboot before re-anchor). '
                  'Restrictions stay locked until the local anchor '
                  'is re-established.'
            : null,
        timeTrusted: _authoritativeTime.isTrusted,
        serverVerified: _authoritativeTime.hasAttestation,
        today: _contractLocalNow,
        customLockEndEpochMs: _customLockEndEpochMs,
        studyModeEndEpochMs: _studyModeEndEpochMs,
        keysLeft: _emergencyKeys?.keysLeft ?? emergencyKeysTotal,
        keyUnlockUntilEpochMs: _emergencyKeys?.keyUnlockUntilEpochMs ?? 0,
        nextKeyAvailableEpochMs: _emergencyKeys?.nextKeyAvailableEpochMs ?? 0,
        platform: _platform,
        onOpenAnalytics: () => setState(() => _tab = 1),
        onOpenLocked: () => setState(() => _tab = 2),
        onOpenBlocker: () => setState(() => _tab = 3),
        onStartCustomLock: (int minutes) async {
          final int end = await _store.startCustomLock(minutes);
          if (mounted) {
            setState(() => _customLockEndEpochMs = end);
          }
          try {
            await _platform.syncPolicy(
              contract,
              serverTimeAnchor: _authoritativeTime.serverTimeAnchor,
            );
          } on ContractStoreException {
            // Shield still engages on next sync; overlay holds in-app.
          }
          auditLog.record(AuditCategory.contract, 'custom_lock_started');
          return end;
        },
        onStartStudyMode: (int minutes) async {
          final int end = await _store.startStudyMode(minutes);
          if (mounted) {
            setState(() => _studyModeEndEpochMs = end);
          }
          try {
            await _platform.syncPolicy(
              contract,
              serverTimeAnchor: _authoritativeTime.serverTimeAnchor,
            );
          } on ContractStoreException {
            // Session engages on next sync; end time is persisted.
          }
          auditLog.record(AuditCategory.contract, 'study_mode_started');
          return end;
        },
        onEndStudyMode: () async {
          final int end = await _store.endStudyMode();
          if (mounted) {
            setState(() => _studyModeEndEpochMs = end);
          }
          try {
            await _platform.syncPolicy(
              contract,
              serverTimeAnchor: _authoritativeTime.serverTimeAnchor,
            );
          } on ContractStoreException {
            // Projection carries 0 on next sync.
          }
          auditLog.record(AuditCategory.contract, 'study_mode_ended');
          return end;
        },
        onOpenLockOverlay:
            (String label, Duration remaining, {bool prayerLock = false}) {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (BuildContext context) {
                    return LockOverlayScreen(
                      contract: contract,
                      platform: _platform,
                      activeLabel: label,
                      remaining: remaining,
                      serverVerified: _authoritativeTime.hasAttestation,
                      keysLeft: _emergencyKeys?.keysLeft ?? emergencyKeysTotal,
                      onUseKey: _useEmergencyKey,
                      prayerLock: prayerLock,
                      nextKeyAvailableEpochMs:
                          _emergencyKeys?.nextKeyAvailableEpochMs ?? 0,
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
        platform: _platform,
        scorecard: _scorecard(contract),
        store: _store,
        auditExport: auditLog.exportJson,
      ),
      ContractScreen(
        contract: contract,
        onTighten: _tighten,
        platform: _platform,
      ),
      BlockerScreen(
        contract: contract,
        platform: _platform,
        onDeleteAccount: _deleteAccount,
      ),
    ];
    // No app-name bar (Nur): each page shows its own small title
    // inside the scroll, like his other apps.
    // Back (Nur): subpage routes pop to their list first (separate
    // routes, handled by Navigator); on a tab, back goes to Today;
    // only on Today does back ask to exit.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) async {
        if (didPop) {
          return;
        }
        if (_tab != 0) {
          setState(() => _tab = 0);
          return;
        }
        final bool? exit = await showDialog<bool>(
          context: context,
          builder: (BuildContext dialogContext) => AlertDialog(
            title: const Text('Leave Military Proton?'),
            content: const Text('Your contract and lock keep running.'),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Stay'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Leave'),
              ),
            ],
          ),
        );
        if (exit == true) {
          await SystemNavigator.pop();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: <Widget>[
              if (_sessionError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.lg,
                    0,
                  ),
                  child: ErrorBanner(
                    '$_sessionError Sync is paused; queued records are '
                    'kept on this device and will send after login.',
                  ),
                ),
              if (_revokedPermissions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.lg,
                    0,
                  ),
                  child: InkWell(
                    onTap: () => setState(() => _tab = 3),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.md,
                      ),
                      decoration: const BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: AppColors.border,
                            width: 0.7,
                          ),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          const CustomIcon(
                            CustomIconName.lock,
                            color: AppColors.danger,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: Text(
                              '${_revokedPermissions.join(' + ')} off. '
                              'Lock will not work.',
                              style: AppType.bodySecondary.copyWith(
                                color: AppColors.danger,
                                fontWeight: FontWeight.w600,
                              ),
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
                ),
              Expanded(child: screens[_tab]),
            ],
          ),
        ),
        // Hairline above the bar; selected is black, the rest grey.
        // No indicator pill, no shadow: flat like every other surface.
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(
            border: Border(
              top: BorderSide(color: AppColors.border, width: 0.7),
            ),
          ),
          child: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (int index) {
              setState(() => _tab = index);
            },
            destinations: const <NavigationDestination>[
              NavigationDestination(
                icon: CustomIcon(
                  CustomIconName.calendar,
                  size: 24,
                  color: AppColors.textMuted,
                ),
                selectedIcon: CustomIcon(CustomIconName.calendar, size: 24),
                label: 'Today',
              ),
              NavigationDestination(
                icon: CustomIcon(
                  CustomIconName.chart,
                  size: 24,
                  color: AppColors.textMuted,
                ),
                selectedIcon: CustomIcon(CustomIconName.chart, size: 24),
                label: 'Analytics',
              ),
              NavigationDestination(
                icon: CustomIcon(
                  CustomIconName.lock,
                  size: 24,
                  color: AppColors.textMuted,
                ),
                selectedIcon: CustomIcon(CustomIconName.lock, size: 24),
                label: 'Locked',
              ),
              NavigationDestination(
                icon: CustomIcon(
                  CustomIconName.shield,
                  size: 24,
                  color: AppColors.textMuted,
                ),
                selectedIcon: CustomIcon(CustomIconName.shield, size: 24),
                label: 'Blocker',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
