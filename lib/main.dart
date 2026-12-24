/// Military Proton entry point and app root.
///
/// The root owns the single app state: the signed contract (one model,
/// one JSON — see `data/contract_store.dart`), today's completed
/// anchors, and the server-time guard. Screens are stateless views over
/// that state; every mutation flows back here, through the ratchet
/// validator, to persistence, native sync, and the backend.
library;

import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/material.dart';

import 'data/contract_store.dart';
import 'data/policy_adapter.dart';
import 'domain/anchors.dart';
import 'domain/contract.dart';
import 'domain/ratchet.dart';
import 'domain/streak.dart';
import 'domain/time_guard.dart';
import 'foundation/constants.dart';
import 'foundation/tokens.dart';
import 'foundation/widgets.dart';
import 'ui/blocker_screen.dart';
import 'ui/contract_screen.dart';
import 'ui/onboarding_screen.dart';
import 'ui/today_screen.dart';

/// App entry point.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MilitaryProtonApp());
}

/// Root widget.
class MilitaryProtonApp extends StatelessWidget {
  /// Creates the app.
  const MilitaryProtonApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: const _AppRoot(),
    );
  }
}

class _AppRoot extends StatefulWidget {
  const _AppRoot();

  @override
  State<_AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<_AppRoot> {
  final ContractStore _store = ContractStore();
  final BlockerPlatform _blocker = BlockerPlatform();
  final SupabaseRpcClient _backend = SupabaseRpcClient();
  final StopwatchMonotonicClock _monotonic = StopwatchMonotonicClock();

  DisciplineContract? _contract;
  bool _loading = true;
  String? _loadError;
  int _tabIndex = 0;
  final Set<String> _completedAnchorIds = <String>{};
  TimeGuard? _timeGuard;
  String? _timeWarning;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final DisciplineContract? stored = await _store.loadPolicy();
      if (!mounted) {
        return;
      }
      setState(() {
        _contract = stored;
        _loading = false;
      });
      if (stored != null) {
        // Re-sync the native projection on every launch so the shield's
        // contract day / next anchor never go stale.
        unawaited(_syncNative(stored));
        unawaited(_refreshServerTime(stored));
        unawaited(_backend.flushQueue());
      }
    } on ContractStoreException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError = error.message;
      });
    }
  }

  /// Anchors the time guard to authoritative server time and fails
  /// closed (with a visible warning) when the device clock disagrees.
  Future<void> _refreshServerTime(DisciplineContract contract) async {
    if (!_backend.isConfigured) {
      return;
    }
    try {
      final DateTime serverUtc =
          await _backend.serverTime(timezoneId: contract.timezoneId);
      final TimeGuard guard = TimeGuard(
        ServerTimeAttestation(
          serverUtc: serverUtc,
          monotonicMillisAtReceipt: _monotonic.nowMillis(),
          timezoneOffsetMinutes: contract.timezoneOffsetMinutes,
        ),
      );
      final TimeEvaluation evaluation = guard.evaluate(
        deviceNow: DateTime.now(),
        monotonicMillis: _monotonic.nowMillis(),
      );
      if (evaluation.failClosed) {
        // Fail closed and report: queue a bypass-attempt log for the
        // server (daily_logs.bypass_attempts). Never unlock.
        unawaited(
          _backend.queueBypassAttempt(
            BypassAttempt.fromEvaluation(
              contractId: contract.id,
              evaluation: evaluation,
              monotonicMillis: _monotonic.nowMillis(),
            ),
          ),
        );
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _timeGuard = guard;
        _timeWarning = evaluation.failClosed
            ? 'Device clock disagrees with server time by '
                '${evaluation.drift.inMinutes} minutes. Restrictions '
                'stay in force and completion is paused until the '
                'clock is corrected.'
            : null;
      });
    } on SupabaseException {
      // Offline: keep the last attestation (if any). Restrictions are
      // enforced natively from the signed policy regardless.
      return;
    } on SocketException {
      return;
    } on TimeoutException {
      return;
    } on FormatException {
      return;
    }
  }

  Future<String?> _sign(DisciplineContract contract) async {
    DisciplineContract signedContract = contract;
    try {
      if (_backend.isConfigured) {
        // The backend witnesses the signing; without it there is no
        // server-time authority, so a configured build refuses to sign
        // offline rather than silently going local-only. The backend
        // contract id replaces the local placeholder id before anything
        // is persisted, so tighten/bypass calls address the real row.
        final String backendId = await _backend.signContract(contract);
        signedContract = contractWithBackendId(contract, backendId);
      }
      await _store.savePolicy(signedContract);
    } on SupabaseException catch (error) {
      return 'Signing failed: ${error.message}';
    } on ContractStoreException catch (error) {
      return 'Could not save the signed contract: ${error.message}';
    }
    await _syncNative(signedContract);
    if (!mounted) {
      return null;
    }
    setState(() {
      _contract = signedContract;
      _tabIndex = 0;
      _completedAnchorIds.clear();
    });
    unawaited(_refreshServerTime(signedContract));
    return null;
  }

  Future<String?> _tighten(DisciplineContract candidate) async {
    final DisciplineContract? current = _contract;
    if (current == null) {
      return 'No signed contract to tighten.';
    }
    final RatchetResult result = validateTightening(current, candidate);
    if (result.isRejected) {
      return result.summary;
    }
    try {
      if (_backend.isConfigured) {
        // Queues automatically when offline; rethrows on a backend
        // ratchet rejection, which is final.
        await _backend.tightenContract(current, candidate);
      }
      await _store.savePolicy(candidate);
    } on ArgumentError catch (error) {
      return '${error.message}';
    } on SupabaseException catch (error) {
      return 'Backend rejected the change: ${error.message}';
    } on ContractStoreException catch (error) {
      return 'Could not save the tightened contract: ${error.message}';
    }
    await _syncNative(candidate);
    if (!mounted) {
      return null;
    }
    setState(() => _contract = candidate);
    return null;
  }

  Future<void> _syncNative(DisciplineContract contract) async {
    try {
      await _blocker.syncPolicy(contract);
    } on ContractStoreException {
      // Native layer unavailable (e.g. desktop dev build). The signed
      // policy is still persisted; the Blocker screen surfaces status
      // and offers a manual re-sync.
      return;
    }
  }

  void _completeAnchor(String anchorId) {
    if (_timeWarning != null) {
      showAppMessage(
        context,
        'Completion is paused while the device clock disagrees with '
        'server time.',
      );
      return;
    }
    setState(() => _completedAnchorIds.add(anchorId));
  }

  StreakState _streakFor(DisciplineContract contract) {
    final DateTime today = _timeGuard?.authoritativeDate(
          _monotonic.nowMillis(),
        ) ??
        dateOnly(DateTime.now());
    final AnchorSchedule schedule = scheduleFor(contract, today);
    final List<Anchor> required = schedule.anchors
        .where((Anchor anchor) => anchor.isRequired)
        .toList();
    final bool allDone = required.isNotEmpty &&
        required.every(
          (Anchor anchor) => _completedAnchorIds.contains(anchor.id),
        );
    // Session record for today; the authoritative multi-day history is
    // evaluated by the backend from the same DayRecord model.
    return evaluateStreak(
      <DayRecord>[
        DayRecord(
          date: today,
          outcome: allDone ? DayOutcome.completed : DayOutcome.pending,
          completedAnchorIds: _completedAnchorIds,
        ),
      ],
      today,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(color: AppColors.accent),
        ),
      );
    }
    final String? loadError = _loadError;
    if (loadError != null) {
      return Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Center(child: ErrorBanner(loadError)),
        ),
      );
    }
    final DisciplineContract? contract = _contract;
    if (contract == null) {
      return OnboardingScreen(onSign: _sign);
    }

    // Contract-local wall time (authoritative UTC + locked offset) so
    // the Today screen's date and next-anchor logic use contract time,
    // never the manipulated device clock.
    final TimeGuard? guard = _timeGuard;
    final DateTime today = guard == null
        ? DateTime.now()
        : guard
            .authoritativeUtc(_monotonic.nowMillis())
            .add(Duration(minutes: contract.timezoneOffsetMinutes));

    return Scaffold(
      appBar: AppBar(
        title: const Text(appName),
        actions: <Widget>[
          if (!_backend.isConfigured)
            const Padding(
              padding: EdgeInsets.only(right: AppSpacing.lg),
              child: Center(
                child: Text('Local only', style: AppType.caption),
              ),
            ),
        ],
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: <Widget>[
          TodayScreen(
            contract: contract,
            streak: _streakFor(contract),
            completedAnchorIds: _completedAnchorIds,
            onCompleteAnchor: _completeAnchor,
            timeWarning: _timeWarning,
            today: today,
          ),
          ContractScreen(contract: contract, onTighten: _tighten),
          BlockerScreen(contract: contract, platform: _blocker),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (int index) {
          setState(() => _tabIndex = index);
        },
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.today_outlined),
            selectedIcon: Icon(Icons.today),
            label: 'Today',
          ),
          NavigationDestination(
            icon: Icon(Icons.lock_outline),
            selectedIcon: Icon(Icons.lock),
            label: 'Contract',
          ),
          NavigationDestination(
            icon: Icon(Icons.shield_outlined),
            selectedIcon: Icon(Icons.shield),
            label: 'Blocker',
          ),
        ],
      ),
    );
  }
}
