/// Persistence and backend sync for the discipline contract.
///
/// Single-foundation rule: there is exactly ONE contract model
/// ([DisciplineContract]). Every wire shape derived from it — the full
/// contract JSON persisted for restart, the native enforcement
/// projection, and the backend policy/locked-config documents — is built
/// in exactly one place, `policy_adapter.dart`. Nothing else in the app
/// constructs policy JSON.
///
/// Layers:
/// * [ContractStore] — on-device persistence via the native policy
///   channel. A signed contract can never be cleared through this API;
///   only an unsigned onboarding draft can.
/// * [BlockerPlatform] — native blocker permissions and policy sync.
/// * [SupabaseRpcClient] — authoritative backend via the contracts Edge
///   Function API: signing, tightening (server-side ratchet, weakening =
///   HTTP 403 `CONTRACT_LOCKED_NO_WEAKENING`), bypass reporting, and
///   signed server time. Tightening requests made while offline are
///   queued; weakening requests cannot be constructed at all because
///   [SupabaseRpcClient.tightenContract] validates with the ratchet
///   before queueing or sending, and a backend 403 is final.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import '../domain/analytics.dart';
import '../domain/auth_session.dart';
import '../domain/contract.dart';
import '../domain/emergency_keys.dart';
import '../domain/focus.dart';
import '../domain/hmac_sha256.dart';
import '../domain/ratchet.dart';
import '../domain/streak.dart';
import '../domain/sync_queue.dart';
import '../domain/time_guard.dart';
import '../foundation/constants.dart';
import 'policy_adapter.dart';

/// Typed failure from the native policy channel.
class ContractStoreException implements Exception {
  /// Creates a store exception.
  const ContractStoreException(this.message, {this.code});

  /// Human-readable failure description.
  final String message;

  /// Platform error code, when available.
  final String? code;

  @override
  String toString() => 'ContractStoreException($code): $message';
}

/// On-device contract persistence through the native policy channel.
///
/// The native side stores the signed policy in app-private storage the
/// blocker service reads directly, so blocking survives process death
/// and reboot. This Dart API intentionally exposes no way to delete or
/// overwrite a signed contract with a weaker one: [savePolicy] is only
/// called by the app after ratchet validation, and [clearDraftOnly]
/// refuses (natively) to touch a signed policy.
/// Shared custom-lock end (epoch ms), loaded once at startup and
/// kept in every policy projection so a re-sync never drops an
/// active custom lock. Tighten-only: only ever moves later.
int customLockEndEpochMsCache = 0;

/// Shared Study mode end (epoch ms), loaded at startup and carried
/// in every projection so a re-sync never drops a live session.
/// Unlike custom lock this is a permission: it may end early.
int studyModeEndEpochMsCache = 0;

/// Shared emergency-key state, loaded from the native encrypted
/// blob and carried in every projection. Native is authoritative
/// (the shield spends keys with no Flutter engine), so this cache
/// is refreshed from native before every save/sync — a stale Dart
/// count can never refill a spent key (native ratchet rejects a
/// lower keysUsed outright).
EmergencyKeyState? emergencyKeyStateCache;

/// Merges a native key state into the cache: same contract only,
/// keysUsed never moves backwards, unlock end never moves earlier
/// while live. Returns the merged state.
EmergencyKeyState mergeEmergencyKeyState(
  EmergencyKeyState incoming,
  String contractId,
) {
  final EmergencyKeyState? current = emergencyKeyStateCache;
  if (current == null || current.contractId != contractId) {
    emergencyKeyStateCache = incoming.contractId == contractId
        ? incoming
        : EmergencyKeyState.empty(contractId);
    return emergencyKeyStateCache!;
  }
  if (incoming.contractId != contractId) {
    return current;
  }
  final Set<int> epochs = <int>{
    ...current.useEpochsMs,
    ...incoming.useEpochsMs,
  };
  final List<int> merged = epochs.toList()..sort();
  final int unlock =
      incoming.keyUnlockUntilEpochMs > current.keyUnlockUntilEpochMs
      ? incoming.keyUnlockUntilEpochMs
      : current.keyUnlockUntilEpochMs;
  emergencyKeyStateCache = EmergencyKeyState(
    contractId: contractId,
    useEpochsMs: merged,
    keyUnlockUntilEpochMs: unlock,
  );
  return emergencyKeyStateCache!;
}

class ContractStore {
  /// Creates a store, optionally with an injected [channel] for tests.
  ContractStore({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(policyChannelName);

  final MethodChannel _channel;

  /// Persists [contract] as the signed policy.
  ///
  /// Callers must have validated the contract (initial signing, or
  /// [validateTightening] for updates) before calling this.
  Future<void> savePolicy(
    DisciplineContract contract, {
    Map<String, Object?>? serverTimeAnchor,
  }) async {
    await loadEmergencyKeys(contract.id);
    final EmergencyKeyState keys =
        emergencyKeyStateCache ?? EmergencyKeyState.empty(contract.id);
    await _invoke<void>(PolicyMethod.savePolicy, <String, Object?>{
      'json': jsonEncode(contract.toJson()),
      'signed': true,
      'nativeJson': jsonEncode(
        nativePolicyProjection(
          contract,
          signed: true,
          serverTimeAnchor: serverTimeAnchor,
          customLockEndEpochMs: customLockEndEpochMsCache,
          studyModeEndEpochMs: studyModeEndEpochMsCache,
          keysUsed: keys.keysUsed,
          keyUseEpochsMs: keys.useEpochsMs,
          keyUnlockUntilEpochMs: keys.keyUnlockUntilEpochMs,
        ),
      ),
    });
  }

  Future<List<FocusSession>> loadFocusSessions() async {
    try {
      final String? s = await _invoke<String>(PolicyMethod.loadFocus);
      if (s == null || s.isEmpty) return <FocusSession>[];
      final Object? d = jsonDecode(s);
      if (d is! List) return <FocusSession>[];
      return d.map(FocusSession.tryParse).whereType<FocusSession>().toList();
    } catch (_) {
      return <FocusSession>[];
    }
  }

  Future<void> saveFocusSessions(List<FocusSession> v) async {
    try {
      await _invoke<void>(PolicyMethod.saveFocus, <String, Object?>{
        'json': jsonEncode(v.map((e) => e.toJson()).toList()),
      });
    } on ContractStoreException {
      // Focus history is best-effort; never block the app.
    }
  }

  /// Loads the native emergency-key state for [contractId] into
  /// the shared cache. A state for another contract reads as a
  /// fresh set of keys for this one.
  Future<EmergencyKeyState> loadEmergencyKeys(String contractId) async {
    try {
      final String? stored = await _invoke<String>(
        PolicyMethod.loadEmergencyKeys,
      );
      final EmergencyKeyState? parsed = EmergencyKeyState.tryParse(stored);
      if (parsed != null) {
        return mergeEmergencyKeyState(parsed, contractId);
      }
    } on ContractStoreException {
      // Cache/memory fallback stands.
    }
    final EmergencyKeyState? current = emergencyKeyStateCache;
    if (current == null || current.contractId != contractId) {
      emergencyKeyStateCache = EmergencyKeyState.empty(contractId);
    }
    return emergencyKeyStateCache!;
  }

  /// Spends one emergency key through the native layer (the one
  /// consumption path, shared with the shield). [lockEndEpochMs]
  /// is when the current lock would end anyway (0 = unknown);
  /// the unlock cancels that session until it would have ended.
  /// Returns the new state, or null when no key is left. Callers must run the strict double confirm first.
  Future<EmergencyKeyState?> useEmergencyKey(
    String contractId, {
    int lockEndEpochMs = 0,
  }) async {
    try {
      final String? stored = await _invoke<String>(
        PolicyMethod.useEmergencyKey,
        <String, Object?>{
          'contractId': contractId,
          'lockEndEpochMs': lockEndEpochMs,
        },
      );
      final EmergencyKeyState? parsed = EmergencyKeyState.tryParse(stored);
      if (parsed == null) {
        return null;
      }
      return mergeEmergencyKeyState(parsed, contractId);
    } on ContractStoreException {
      return null;
    }
  }

  /// Loads the persisted custom-lock end into the shared cache.
  Future<int> loadCustomLockEnd() async {
    try {
      final String? stored = await _invoke<String>(PolicyMethod.loadCustomLock);
      final int end = int.tryParse(stored ?? '') ?? 0;
      if (end > customLockEndEpochMsCache) {
        customLockEndEpochMsCache = end;
      }
    } on ContractStoreException {
      // Cache/memory fallback stands.
    }
    return customLockEndEpochMsCache;
  }

  /// Starts (or extends) a custom lock. Tighten-only: the end only
  /// ever moves later; there is no cancel or shorten path.
  Future<int> startCustomLock(int durationMinutes) async {
    // Safety cap (Nur audit): a typed typo can never lock the
    // phone for days. One custom lock is at most 24 hours.
    final int minutes = durationMinutes.clamp(1, 24 * 60);
    final int end = DateTime.now().millisecondsSinceEpoch + minutes * 60000;
    if (end > customLockEndEpochMsCache) {
      customLockEndEpochMsCache = end;
      try {
        await _invoke<void>(PolicyMethod.saveCustomLock, <String, Object?>{
          'json': '$end',
        });
      } on ContractStoreException {
        // Native policy projection below still carries the end.
      }
    }
    return customLockEndEpochMsCache;
  }

  /// Loads the persisted Study mode end into the shared cache.
  /// An expired session reads as 0, never as a live permission.
  Future<int> loadStudyModeEnd() async {
    try {
      final String? stored = await _invoke<String>(PolicyMethod.loadStudyMode);
      final int end = int.tryParse(stored ?? '') ?? 0;
      studyModeEndEpochMsCache = end > DateTime.now().millisecondsSinceEpoch
          ? end
          : 0;
    } on ContractStoreException {
      // Cache/memory fallback stands.
    }
    return studyModeEndEpochMsCache;
  }

  /// Starts a YouTube Study session. The caller syncs the policy;
  /// native caps a session at 90 minutes and keeps Shorts and
  /// feed scrolling blocked throughout.
  Future<int> startStudyMode(int durationMinutes) async {
    final int minutes = durationMinutes.clamp(1, 90);
    final int end = DateTime.now().millisecondsSinceEpoch + minutes * 60000;
    studyModeEndEpochMsCache = end;
    try {
      await _invoke<void>(PolicyMethod.saveStudyMode, <String, Object?>{
        'json': '$end',
      });
    } on ContractStoreException {
      // Native policy projection below still carries the end.
    }
    return end;
  }

  /// Ends Study mode early. It is a permission, not a lock, so
  /// ending is always allowed and writes 0 everywhere.
  Future<int> endStudyMode() async {
    studyModeEndEpochMsCache = 0;
    try {
      await _invoke<void>(PolicyMethod.saveStudyMode, <String, Object?>{
        'json': '0',
      });
    } on ContractStoreException {
      // The synced projection below still carries 0.
    }
    return 0;
  }

  /// Persists an unsigned onboarding [draft] so setup survives process
  /// death. Drafts never activate blocking.
  Future<void> saveDraft(DisciplineContract draft) async {
    await _invoke<void>(PolicyMethod.savePolicy, <String, Object?>{
      'json': jsonEncode(draft.toJson()),
      'signed': false,
      'nativeJson': jsonEncode(nativePolicyProjection(draft, signed: false)),
    });
  }

  /// Loads the persisted contract (signed policy if present, otherwise
  /// the draft), or `null` when nothing has been saved yet.
  Future<DisciplineContract?> loadPolicy() async {
    final String? json = await _invoke<String>(PolicyMethod.loadPolicy);
    if (json == null || json.isEmpty) {
      return null;
    }
    final Object? decoded = jsonDecode(json);
    if (decoded is Map<String, Object?>) {
      return DisciplineContract.fromJson(decoded);
    }
    if (decoded is Map<Object?, Object?>) {
      return DisciplineContract.fromJson(
        decoded.map(
          (Object? key, Object? value) =>
              MapEntry<String, Object?>('$key', value),
        ),
      );
    }
    throw const ContractStoreException(
      'Stored policy is not a JSON object; refusing to guess.',
    );
  }

  /// Clears an unsigned onboarding draft.
  ///
  /// There is no corresponding "clear signed contract": the native layer
  /// rejects this call when a signed policy exists, and that rejection
  /// surfaces here as a [ContractStoreException].
  Future<void> clearDraftOnly() async {
    await _invoke<void>(PolicyMethod.clearDraftOnly);
  }

  String? _sessionFallback;
  List<DayRecord> _dayRecordsFallback = const <DayRecord>[];

  /// Persists the auth session JSON via native secure storage
  /// (Keystore/Keychain). Falls back to memory when the native method
  /// is not implemented yet — the session then dies with the process,
  /// which is safe, never insecure.
  Future<void> saveSession(String sessionJson) async {
    _sessionFallback = sessionJson;
    try {
      await _invoke<void>(PolicyMethod.saveSession, <String, Object?>{
        'json': sessionJson,
      });
    } on ContractStoreException {
      // In-memory fallback already kept above.
      return;
    }
  }

  /// Loads the persisted auth session JSON, or null.
  Future<String?> loadSession() async {
    try {
      final String? stored = await _invoke<String>(PolicyMethod.loadSession);
      return stored ?? _sessionFallback;
    } on ContractStoreException {
      return _sessionFallback;
    }
  }

  /// Clears the auth session (account sign-out only; the signed
  /// contract and its enforcement are untouched).
  Future<void> clearSession() async {
    _sessionFallback = null;
    try {
      await _invoke<void>(PolicyMethod.clearSession);
    } on ContractStoreException {
      return;
    }
  }

  /// Persists day-record history (encrypted native cache).
  ///
  /// Returns false when the native write did not land (channel
  /// failure or the encrypted store refused): the in-memory
  /// fallback then holds the records only until process death, so
  /// callers must not treat the checklist/streak as persisted.
  /// The native side returns its write result; ignoring it (the
  /// old behaviour) made a failed save look exactly like success.
  Future<bool> saveDayRecords(List<DayRecord> records) async {
    _dayRecordsFallback = List<DayRecord>.unmodifiable(records);
    try {
      final bool? written = await _invoke<bool>(
        PolicyMethod.saveDayRecords,
        <String, Object?>{
          'json': jsonEncode(
            records.map((DayRecord record) => record.toJson()).toList(),
          ),
        },
      );
      // Older native builds reply null on success.
      return written ?? true;
    } on ContractStoreException {
      return false;
    }
  }

  /// Loads day-record history; empty when none is stored yet.
  ///
  /// One malformed record must not wipe the whole history (the old
  /// behaviour: a single bad entry threw and the streak/checklist
  /// silently reset to empty). Bad entries are skipped — that day
  /// then reads as missed, which is honest — and duplicate dates
  /// are merged (anchors unioned, completed > missed > pending)
  /// instead of crashing [evaluateStreak] on its duplicate check.
  Future<List<DayRecord>> loadDayRecords() async {
    try {
      final String? stored = await _invoke<String>(PolicyMethod.loadDayRecords);
      if (stored == null || stored.isEmpty) {
        return _dayRecordsFallback;
      }
      final Object? decoded = jsonDecode(stored);
      if (decoded is! List<Object?>) {
        return _dayRecordsFallback;
      }
      final Map<DateTime, DayRecord> byDate = <DateTime, DayRecord>{};
      for (final Object? raw in decoded) {
        if (raw is! Map<String, Object?>) {
          continue;
        }
        final DayRecord record;
        try {
          record = DayRecord.fromJson(raw);
        } on FormatException {
          continue;
        }
        final DayRecord? existing = byDate[record.date];
        if (existing == null) {
          byDate[record.date] = record;
          continue;
        }
        int rank(DayOutcome outcome) => switch (outcome) {
          DayOutcome.completed => 2,
          DayOutcome.missed => 1,
          DayOutcome.pending => 0,
        };
        byDate[record.date] = DayRecord(
          date: record.date,
          outcome: rank(record.outcome) > rank(existing.outcome)
              ? record.outcome
              : existing.outcome,
          completedAnchorIds: <String>{
            ...existing.completedAnchorIds,
            ...record.completedAnchorIds,
          },
        );
      }
      return byDate.values.toList()
        ..sort((DayRecord a, DayRecord b) => a.date.compareTo(b.date));
    } on ContractStoreException {
      return _dayRecordsFallback;
    } on FormatException {
      return _dayRecordsFallback;
    }
  }

  String? _syncQueueFallback;
  String? deviceIdFallback;

  /// Persists the offline sync queue (encrypted native blob, UI-03).
  Future<void> saveSyncQueue(SyncQueue queue) async {
    _syncQueueFallback = queue.toJsonString();
    try {
      await _invoke<void>(PolicyMethod.saveSyncQueue, <String, Object?>{
        'json': _syncQueueFallback,
      });
    } on ContractStoreException {
      return;
    }
  }

  /// Loads the persisted sync queue; empty when none/corrupt.
  Future<SyncQueue> loadSyncQueue() async {
    try {
      final String? stored = await _invoke<String>(PolicyMethod.loadSyncQueue);
      return SyncQueue.fromJsonString(stored ?? _syncQueueFallback);
    } on ContractStoreException {
      return SyncQueue.fromJsonString(_syncQueueFallback);
    }
  }

  List<UsageHistoryDay> _usageHistoryFallback = const <UsageHistoryDay>[];

  /// Loads daily usage history (encrypted native blob); empty when
  /// none/corrupt. Recording starts the first day Analytics loads.
  Future<List<UsageHistoryDay>> loadUsageHistory() async {
    try {
      final String? stored = await _invoke<String>(
        PolicyMethod.loadUsageHistory,
      );
      if (stored == null || stored.isEmpty) return _usageHistoryFallback;
      final Object? decoded = jsonDecode(stored);
      if (decoded is List<Object?>) {
        final List<UsageHistoryDay> days = <UsageHistoryDay>[
          for (final Object? raw in decoded)
            if (UsageHistoryDay.fromJson(raw) case final UsageHistoryDay day)
              day,
        ];
        _usageHistoryFallback = days;
        return days;
      }
      return _usageHistoryFallback;
    } on ContractStoreException {
      return _usageHistoryFallback;
    } on FormatException {
      return _usageHistoryFallback;
    }
  }

  /// Records today's usage snapshot (overwrites today's entry with
  /// the latest reading, keeps max 90 days) and returns the full
  /// history for the graph.
  Future<List<UsageHistoryDay>> recordUsageSnapshot(
    List<UsageEntry> entries,
    DateTime today,
  ) async {
    final List<UsageHistoryDay> merged = mergeUsageSnapshot(
      await loadUsageHistory(),
      today,
      entries,
    );
    _usageHistoryFallback = merged;
    try {
      await _invoke<void>(PolicyMethod.saveUsageHistory, <String, Object?>{
        'json': jsonEncode(
          merged.map((UsageHistoryDay day) => day.toJson()).toList(),
        ),
      });
    } on ContractStoreException {
      // Memory fallback kept above; history then dies with process.
    }
    return merged;
  }

  /// Merges system-log days (Android UsageStats) over stored
  /// snapshots, persists the result, returns full history.
  Future<List<UsageHistoryDay>> mergeSystemUsageHistory(
    List<UsageHistoryDay> systemDays,
  ) async {
    final List<UsageHistoryDay> merged = mergeUsageHistoryDays(
      await loadUsageHistory(),
      systemDays,
    );
    _usageHistoryFallback = merged;
    try {
      await _invoke<void>(PolicyMethod.saveUsageHistory, <String, Object?>{
        'json': jsonEncode(
          merged.map((UsageHistoryDay day) => day.toJson()).toList(),
        ),
      });
    } on ContractStoreException {
      // Memory fallback kept above.
    }
    return merged;
  }

  /// Returns the persisted device fingerprint, generating and
  /// persisting one on first use (BE-03 counterpart). Stable across
  /// restarts; a reinstall mints a new id, which the backend sees as
  /// a device change on restore.
  Future<String> deviceId() async {
    try {
      final String? stored = await _invoke<String>(PolicyMethod.loadDeviceId);
      if (stored != null && isValidDeviceId(stored)) {
        deviceIdFallback = stored;
        return stored;
      }
    } on ContractStoreException {
      if (deviceIdFallback != null) {
        return deviceIdFallback!;
      }
    }
    final Random random = Random.secure();
    final String generated = formatDeviceId(
      List<int>.generate(16, (int _) => random.nextInt(256)),
    );
    deviceIdFallback = generated;
    try {
      await _invoke<void>(PolicyMethod.saveDeviceId, <String, Object?>{
        'json': generated,
      });
    } on ContractStoreException {
      return generated;
    }
    return generated;
  }

  /// Native policy state for the startup gate (UI-04/OS-05):
  /// distinguishes no-contract from signed-but-unreadable.
  Future<({bool signedPolicyPresent, bool restoreRequired})>
  policyState() async {
    try {
      final Map<Object?, Object?>? result =
          await _invoke<Map<Object?, Object?>>(PolicyMethod.getPolicyState);
      return (
        signedPolicyPresent: result?['signedPolicyPresent'] == true,
        restoreRequired: result?['restoreRequired'] == true,
      );
    } on ContractStoreException {
      // UI-04 fail-closed: if native state cannot even be read, we
      // cannot prove "no contract exists" — fresh onboarding could be
      // a clean-slate escape from a signed contract. Demand restore.
      return (signedPolicyPresent: false, restoreRequired: true);
    }
  }

  /// Native monotonic milliseconds (boot-based), or null when the
  /// native method is unavailable — callers fall back to the
  /// in-process stopwatch and treat reboot as untrusted (FA-02).
  Future<int?> monotonicMillis() async {
    try {
      final int? result = await _invoke<int>(PolicyMethod.getMonotonicMillis);
      return result;
    } on ContractStoreException {
      return null;
    }
  }

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      throw ContractStoreException(
        error.message ?? 'Native policy channel failed.',
        code: error.code,
      );
    } on MissingPluginException {
      throw const ContractStoreException(
        'Native policy channel is unavailable on this platform.',
        code: 'missing_plugin',
      );
    }
  }
}

/// Permission/service status reported by the native blocker layer.
class BlockerStatus {
  /// Creates a status snapshot.
  const BlockerStatus({
    required this.accessibilityEnabled,
    required this.notificationAccessEnabled,
    required this.usageAccessEnabled,
    required this.policySynced,
    required this.blockingActive,
    this.overlayEnabled = false,
    this.exactAlarmEnabled = false,
    this.notificationsEnabled = false,
    this.deviceAdminEnabled = false,
    this.batteryExempt = false,
    this.signedPolicyPresent = false,
    this.restoreRequired = false,
  });

  /// Decodes the map returned by the native `getStatus` method.
  /// Missing keys default to false (fail closed, never assume granted).
  factory BlockerStatus.fromMap(Map<Object?, Object?> map) {
    bool read(String key) => map[key] == true;
    return BlockerStatus(
      accessibilityEnabled: read('accessibilityEnabled'),
      notificationAccessEnabled: read('notificationAccessEnabled'),
      usageAccessEnabled: read('usageAccessEnabled'),
      policySynced: read('policySynced'),
      blockingActive: read('blockingActive'),
      overlayEnabled: read('overlay'),
      exactAlarmEnabled: read('exactAlarm'),
      notificationsEnabled: read('notifications'),
      deviceAdminEnabled: read('deviceAdmin'),
      batteryExempt: read('batteryExempt'),
      signedPolicyPresent: read('signedPolicyPresent'),
      restoreRequired: read('restoreRequired'),
    );
  }

  /// Whether the accessibility blocker service is enabled.
  final bool accessibilityEnabled;

  /// Whether notification-listener access is granted.
  final bool notificationAccessEnabled;

  /// Whether usage-stats access is granted.
  final bool usageAccessEnabled;

  /// Whether the native layer holds the current signed policy.
  final bool policySynced;

  /// Whether blocking is actively enforced right now.
  final bool blockingActive;

  /// Whether draw-over-apps (overlay) permission is granted.
  final bool overlayEnabled;

  /// Whether exact alarms may be scheduled.
  final bool exactAlarmEnabled;

  /// Whether the app may post notifications.
  final bool notificationsEnabled;

  /// Whether device-admin (uninstall guard) is active.
  final bool deviceAdminEnabled;

  /// Whether the app is exempt from battery optimisation.
  final bool batteryExempt;

  /// Whether native holds a signed policy (UI-04).
  final bool signedPolicyPresent;

  /// Whether native demands restore-from-server (corrupt/cleared
  /// signed policy, OS-05). Fresh onboarding is forbidden then.
  final bool restoreRequired;

  /// Whether every permission the blocker needs is granted.
  bool get allPermissionsGranted {
    return accessibilityEnabled &&
        notificationAccessEnabled &&
        usageAccessEnabled;
  }

  /// Core enforcement permissions that are currently revoked — the
  /// tamper banner names these so the user can re-enable them.
  List<String> get revokedCorePermissions {
    return <String>[
      if (!accessibilityEnabled) 'Accessibility blocker',
      if (!notificationAccessEnabled) 'Notification access',
      if (!usageAccessEnabled) 'Usage access',
    ];
  }

  @override
  String toString() {
    return 'BlockerStatus(accessibility $accessibilityEnabled, '
        'notifications $notificationAccessEnabled, '
        'usage $usageAccessEnabled, synced $policySynced, '
        'active $blockingActive, overlay $overlayEnabled, '
        'exactAlarm $exactAlarmEnabled, '
        'notifications $notificationsEnabled)';
  }
}

/// Native blocker controls: status, permission intents, policy sync.
/// One launchable installed app: display name, package (internal
/// only — users pick by name), and its real icon as base64 PNG
/// when available.
typedef InstalledApp = ({String label, String packageName, String? iconBase64});

/// Reels/Shorts scrolls for one app (Nur): today + this week,
/// counted natively from scroll events, free time included.
class ReelsScrolled {
  /// Creates a scroll-count row.
  const ReelsScrolled({
    required this.packageName,
    required this.today,
    required this.week,
    this.todaySeconds = 0,
    this.weekSeconds = 0,
  });

  /// App package (internal; UI shows the real name).
  final String packageName;

  /// Scrolls today (contract timezone).
  final int today;

  /// Scrolls in the last 7 days.
  final int week;

  /// Scrolling seconds today (gaps between counted scrolls,
  /// each capped at 30s natively). 0 can mean unknown for
  /// counts recorded before duration existed.
  final int todaySeconds;

  /// Scrolling seconds in the last 7 days.
  final int weekSeconds;
}

/// Scroll plan stats today (Nur): sessions, blocked, scroll time.
class ScrollStats {
  const ScrollStats({
    required this.sessions,
    required this.blocked,
    required this.scrollSeconds,
    required this.plan,
  });
  final int sessions;
  final int blocked;
  final int scrollSeconds;
  final String plan;
  String get scrollTimeLabel {
    final int m = scrollSeconds ~/ 60;
    final int s = scrollSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}';
  }
}

/// One suppressed notification kept for free-time review.
class NotificationInboxEntry {
  /// Creates an inbox entry.
  const NotificationInboxEntry({
    required this.id,
    required this.packageName,
    required this.title,
    required this.text,
    required this.postTimeMs,
    required this.kept,
  });

  /// Parses a native inbox map; missing fields stay honest empty.
  factory NotificationInboxEntry.fromMap(Map<Object?, Object?> map) {
    final Object? postTime = map['postTimeMs'];
    return NotificationInboxEntry(
      id: map['id'] is String ? map['id']! as String : '',
      packageName: map['packageName'] is String
          ? map['packageName']! as String
          : '',
      title: map['title'] is String ? map['title']! as String : '',
      text: map['text'] is String ? map['text']! as String : '',
      postTimeMs: postTime is num ? postTime.toInt() : 0,
      kept: map['kept'] == true,
    );
  }

  /// Stable id (hash of notification key + post time).
  final String id;

  /// Source app package (internal; UI shows name + icon).
  final String packageName;

  /// Notification title, may be empty.
  final String title;

  /// Notification text, may be empty.
  final String text;

  /// When the notification was posted, epoch ms.
  final int postTimeMs;

  /// Starred by the user: never auto-deleted.
  final bool kept;

  /// Copy with a new kept flag.
  NotificationInboxEntry copyWith({bool? kept}) {
    return NotificationInboxEntry(
      id: id,
      packageName: packageName,
      title: title,
      text: text,
      postTimeMs: postTimeMs,
      kept: kept ?? this.kept,
    );
  }
}

class BlockerPlatform {
  /// Creates the platform bridge, optionally with an injected [channel].
  BlockerPlatform({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(policyChannelName);

  final MethodChannel _channel;

  /// Current blocker permission/service status.
  Future<BlockerStatus> getStatus() async {
    final Map<Object?, Object?>? result = await _invoke<Map<Object?, Object?>>(
      PolicyMethod.getStatus,
    );
    return BlockerStatus.fromMap(result ?? const <Object?, Object?>{});
  }

  /// Whether the local-VPN internet block is running.
  Future<bool> getInternetBlock() async {
    try {
      return await _invoke<bool>(PolicyMethod.getInternetBlock) ?? false;
    } on ContractStoreException {
      return false;
    }
  }

  /// Starts the internet block; false while VPN consent pends.
  Future<bool> startInternetBlock() async {
    try {
      return await _invoke<bool>(PolicyMethod.startInternetBlock) ?? false;
    } on ContractStoreException {
      return false;
    }
  }

  /// Stops the internet block.
  Future<void> stopInternetBlock() async {
    try {
      await _invoke<void>(PolicyMethod.stopInternetBlock);
    } on ContractStoreException {
      // Already stopped.
    }
  }

  /// Opens system accessibility settings (user enables the service).
  Future<void> requestAccessibility() {
    return _invoke<void>(PolicyMethod.requestAccessibility);
  }

  /// Opens this app's App info page (three dots, then
  /// "Allow restricted settings").
  Future<void> openAppInfo() {
    return _invoke<void>(PolicyMethod.openAppInfo);
  }

  /// Whether the user confirmed restricted settings are allowed.
  /// Android has no API for that toggle, so this is the user's own
  /// confirmation, persisted encrypted; a granted Accessibility or
  /// Notification access also proves it (see PermissionSetup).
  Future<bool> loadRestrictedSettingsConfirmed() async {
    try {
      final String? stored = await _invoke<String>(
        PolicyMethod.loadRestrictedSettingsConfirmed,
      );
      return stored == '1';
    } on ContractStoreException {
      return false;
    }
  }

  /// Records the user's restricted-settings confirmation.
  Future<void> saveRestrictedSettingsConfirmed() async {
    try {
      await _invoke<void>(
        PolicyMethod.saveRestrictedSettingsConfirmed,
        <String, Object?>{'json': '1'},
      );
    } on ContractStoreException {
      // In-memory state in the UI still unlocks this session.
    }
  }

  /// Opens system notification-listener settings.
  Future<void> requestNotificationAccess() {
    return _invoke<void>(PolicyMethod.requestNotificationAccess);
  }

  /// Opens system usage-access settings.
  Future<void> requestUsageAccess() {
    return _invoke<void>(PolicyMethod.requestUsageAccess);
  }

  /// Opens system overlay (draw-over-apps) settings.
  Future<void> requestOverlay() {
    return _invoke<void>(PolicyMethod.requestOverlay);
  }

  /// Opens device-admin activation (uninstall guard setup).
  Future<void> requestDeviceAdmin() {
    return _invoke<void>(PolicyMethod.requestDeviceAdmin);
  }

  /// Shortcut id tapped on the launcher icon, if any (once).
  Future<String?> consumePendingShortcut() async {
    try {
      return await _invoke<String>(PolicyMethod.consumePendingShortcut);
    } on ContractStoreException {
      return null;
    }
  }

  /// Opens battery-optimisation exemption settings.
  Future<void> requestBatteryExemption() {
    return _invoke<void>(PolicyMethod.requestBatteryExemption);
  }

  /// Opens exact-alarm permission settings.
  Future<void> requestExactAlarm() {
    return _invoke<void>(PolicyMethod.requestExactAlarm);
  }

  /// Requests notification permission / opens its settings.
  Future<void> requestNotifications() {
    return _invoke<void>(PolicyMethod.requestNotifications);
  }

  /// One-shot device location for onboarding auto-fill. On failure
  /// [error] is 'permission', 'location_off', or 'unavailable' so the
  /// UI can tell the user exactly what to fix; latitude/longitude are
  /// null then. Missing keys from older native builds stay null.
  Future<
    ({
      double? latitude,
      double? longitude,
      String? timezoneId,
      int? utcOffsetMinutes,
      String? city,
      String? error,
    })?
  >
  getLocation() async {
    try {
      final Map<Object?, Object?>? result =
          await _invoke<Map<Object?, Object?>>(PolicyMethod.getLocation);
      if (result == null) {
        return null;
      }
      final Object? latitude = result['latitude'];
      final Object? longitude = result['longitude'];
      final Object? timezoneId = result['timezoneId'];
      final Object? utcOffsetMinutes = result['utcOffsetMinutes'];
      final Object? city = result['city'];
      final Object? error = result['error'];
      return (
        latitude: latitude is num ? latitude.toDouble() : null,
        longitude: longitude is num ? longitude.toDouble() : null,
        timezoneId: timezoneId is String ? timezoneId : null,
        utcOffsetMinutes: utcOffsetMinutes is num
            ? utcOffsetMinutes.toInt()
            : null,
        city: city is String ? city : null,
        error: error is String ? error : null,
      );
    } on ContractStoreException {
      return null;
    }
  }

  /// Launchable installed apps for the onboarding app picker, with
  /// each app's real icon as a small base64 PNG when the platform
  /// provides one (Android; iOS returns empty). Empty on failure —
  /// the UI then keeps suggestion chips + manual package entry.
  Future<List<InstalledApp>> getInstalledApps() async {
    try {
      final List<Object?>? result = await _invoke<List<Object?>>(
        PolicyMethod.getInstalledApps,
      );
      if (result == null) {
        return const <InstalledApp>[];
      }
      final List<InstalledApp> apps = <InstalledApp>[];
      for (final Object? raw in result) {
        if (raw is Map<Object?, Object?>) {
          final Object? label = raw['label'];
          final Object? packageName = raw['packageName'];
          final Object? icon = raw['icon'];
          if (label is String &&
              label.isNotEmpty &&
              packageName is String &&
              packageName.isNotEmpty) {
            apps.add((
              label: label,
              packageName: packageName,
              iconBase64: icon is String && icon.isNotEmpty ? icon : null,
            ));
          }
        }
      }
      return apps;
    } on ContractStoreException {
      return const <InstalledApp>[];
    }
  }

  /// Per-app foreground usage from the native layer. Empty when usage
  /// access is not granted (the UI shows an honest empty state).
  Future<List<UsageEntry>> getUsageBreakdown() async {
    try {
      final List<Object?>? result = await _invoke<List<Object?>>(
        PolicyMethod.getUsageBreakdown,
      );
      if (result == null) {
        return const <UsageEntry>[];
      }
      return <UsageEntry>[
        for (final Object? raw in result)
          if (raw is Map<Object?, Object?>) UsageEntry.fromMap(raw),
      ];
    } on ContractStoreException {
      return const <UsageEntry>[];
    }
  }

  /// Per-day per-app minutes for the last [days] days from the
  /// Android system usage log (UsageStats) — real past record even
  /// if this app was never opened those days. Empty on iOS, without
  /// usage access, or when the phone kept no log that far back.
  Future<List<UsageHistoryDay>> getUsageHistoryDays({int days = 50}) async {
    try {
      final List<Object?>? result = await _invoke<List<Object?>>(
        PolicyMethod.getUsageHistoryDays,
        <String, Object?>{'days': days},
      );
      if (result == null) return const <UsageHistoryDay>[];
      return <UsageHistoryDay>[
        for (final Object? raw in result)
          if (UsageHistoryDay.fromJson(raw) case final UsageHistoryDay day) day,
      ];
    } on ContractStoreException {
      return const <UsageHistoryDay>[];
    }
  }

  /// Distinct notifications the native listener suppressed today
  /// (contract timezone), persisted encrypted natively and reset
  /// daily. Null when the native side cannot answer (iOS / older
  /// build): unknown is shown as unknown, never as zero.
  Future<int?> getBlockedNotificationsToday() async {
    try {
      final int? count = await _invoke<int>(
        PolicyMethod.getBlockedNotificationCountToday,
      );
      return count == null || count < 0 ? null : count;
    } on ContractStoreException {
      return null;
    }
  }

  /// Reels/Shorts scrolls per app, today + week. Empty on
  /// iOS / failure; empty means none counted, shown honestly.
  Future<List<ReelsScrolled>> getReelsScrolled() async {
    try {
      final List<Object?>? result = await _invoke<List<Object?>>(
        PolicyMethod.getReelsScrolled,
      );
      if (result == null) return const <ReelsScrolled>[];
      return <ReelsScrolled>[
        for (final Object? raw in result)
          if (raw is Map<Object?, Object?>)
            ReelsScrolled(
              packageName: raw['packageName'] as String? ?? '',
              today: (raw['today'] as num?)?.toInt() ?? 0,
              week: (raw['week'] as num?)?.toInt() ?? 0,
              todaySeconds: (raw['todaySeconds'] as num?)?.toInt() ?? 0,
              weekSeconds: (raw['weekSeconds'] as num?)?.toInt() ?? 0,
            ),
      ];
    } on ContractStoreException {
      return const <ReelsScrolled>[];
    }
  }

  /// Scroll plan stats today. Null on iOS / failure.
  Future<ScrollStats?> getScrollStats() async {
    try {
      final Map<Object?, Object?>? raw = await _invoke<Map<Object?, Object?>>(
        PolicyMethod.getScrollStats,
      );
      if (raw == null) return null;
      return ScrollStats(
        sessions: (raw['sessions'] as num?)?.toInt() ?? 0,
        blocked: (raw['blocked'] as num?)?.toInt() ?? 0,
        scrollSeconds: (raw['scrollSeconds'] as num?)?.toInt() ?? 0,
        plan: raw['plan'] as String? ?? 'blockAll',
      );
    } on ContractStoreException {
      return null;
    }
  }

  /// Walked-away taps on the shield: today + contract total,
  /// counted natively in the encrypted blob store. Null when
  /// the native side cannot answer: unknown, never zero.
  Future<({int today, int total})?> getWalkedAwayStats() async {
    try {
      final Map<Object?, Object?>? raw = await _invoke<Map<Object?, Object?>>(
        PolicyMethod.getWalkedAwayStats,
      );
      if (raw == null) return null;
      return (
        today: (raw['today'] as num?)?.toInt() ?? 0,
        total: (raw['total'] as num?)?.toInt() ?? 0,
      );
    } on ContractStoreException {
      return null;
    }
  }

  /// System share sheet for plain text (rules export). False
  /// when unavailable (iOS bridge without it / older build):
  /// the caller falls back to Copy, never a dead button.
  Future<bool> shareText(String text, {String title = 'My rules'}) async {
    try {
      final bool? shared = await _invoke<bool>(
        PolicyMethod.shareText,
        <String, Object?>{'text': text, 'title': title},
      );
      return shared ?? false;
    } on ContractStoreException {
      return false;
    }
  }

  /// Suppressed notifications kept in the inbox for free-time
  /// review, newest first. Empty on iOS / failure. Whitelisted
  /// bank/OTP/alarm/emergency notifications are never stored
  /// natively, so they can never appear here.
  Future<List<NotificationInboxEntry>> getNotificationInbox() async {
    try {
      final List<Object?>? result = await _invoke<List<Object?>>(
        PolicyMethod.getNotificationInbox,
      );
      if (result == null) return const <NotificationInboxEntry>[];
      return <NotificationInboxEntry>[
        for (final Object? raw in result)
          if (raw is Map<Object?, Object?>) NotificationInboxEntry.fromMap(raw),
      ];
    } on ContractStoreException {
      return const <NotificationInboxEntry>[];
    }
  }

  /// Stars/unstars one inbox entry. Kept entries never
  /// auto-delete.
  Future<void> setNotificationKept(String id, {required bool kept}) async {
    try {
      await _invoke<void>(PolicyMethod.setNotificationKept, <String, Object?>{
        'id': id,
        'kept': kept,
      });
    } on ContractStoreException {
      return;
    }
  }

  /// Deletes one inbox entry.
  Future<void> deleteNotificationInboxEntry(String id) async {
    try {
      await _invoke<void>(
        PolicyMethod.deleteNotificationInboxEntry,
        <String, Object?>{'id': id},
      );
    } on ContractStoreException {
      return;
    }
  }

  /// Clears all unkept inbox entries; kept entries stay.
  Future<void> clearNotificationInbox() async {
    try {
      await _invoke<void>(PolicyMethod.clearNotificationInbox);
    } on ContractStoreException {
      return;
    }
  }

  /// Native tamper events queued while the engine was dead.
  Future<List<TamperEvent>> getTamperEvents() async {
    try {
      final List<Object?>? result = await _invoke<List<Object?>>(
        PolicyMethod.getTamperEvents,
      );
      if (result == null) {
        return const <TamperEvent>[];
      }
      return <TamperEvent>[
        for (final Object? raw in result)
          if (raw is Map<Object?, Object?>) TamperEvent.fromMap(raw),
      ];
    } on ContractStoreException {
      return const <TamperEvent>[];
    }
  }

  /// Clears native tamper events. Call ONLY after the server accepted
  /// them; clearing earlier would destroy the audit trail.
  Future<void> clearTamperEvents() async {
    try {
      await _invoke<void>(PolicyMethod.clearTamperEvents);
    } on ContractStoreException {
      return;
    }
  }

  /// Presents Apple's FamilyActivityPicker (iOS Screen Time) for
  /// [purpose] ('blocked' or 'gaming'). Returns true when the picker
  /// was presented and a selection saved. Android / unimplemented
  /// native returns false — a graceful no-op, never an error, because
  /// Android selects blocked apps by package name in onboarding.
  Future<bool> presentFamilyActivityPicker({String purpose = 'blocked'}) async {
    try {
      final bool? presented = await _invoke<bool>(
        PolicyMethod.presentFamilyActivityPicker,
        <String, Object?>{'purpose': purpose},
      );
      return presented ?? false;
    } on ContractStoreException {
      return false;
    }
  }

  /// Opens the phone dialer (emergency shortcut). Graceful when the
  /// native method is not implemented yet.
  Future<void> openDialer([String? phone]) async {
    try {
      await _invoke<void>(PolicyMethod.openDialer, <String, Object?>{
        'phone': phone,
      });
    } on ContractStoreException {
      return;
    }
  }

  /// Pushes the native projection of the signed [contract] to the
  /// blocker so it can enforce blocking without the Flutter engine
  /// running. The projection shape is owned by `policy_adapter.dart`.
  Future<void> syncPolicy(
    DisciplineContract contract, {
    Map<String, Object?>? serverTimeAnchor,
  }) async {
    // Refresh key state from native first: the shield may have
    // spent a key since the last sync, and a stale lower count
    // would be rejected by the native ratchet (or worse, refill).
    try {
      final String? stored = await _invoke<String>(
        PolicyMethod.loadEmergencyKeys,
      );
      final EmergencyKeyState? parsed = EmergencyKeyState.tryParse(stored);
      if (parsed != null) {
        mergeEmergencyKeyState(parsed, contract.id);
      }
    } on ContractStoreException {
      // Cache stands; native ratchet still guards the count.
    }
    final EmergencyKeyState keys =
        emergencyKeyStateCache?.contractId == contract.id
        ? emergencyKeyStateCache!
        : EmergencyKeyState.empty(contract.id);
    await _invoke<void>(PolicyMethod.syncPolicy, <String, Object?>{
      'json': jsonEncode(
        nativePolicyProjection(
          contract,
          signed: true,
          serverTimeAnchor: serverTimeAnchor,
          customLockEndEpochMs: customLockEndEpochMsCache,
          studyModeEndEpochMs: studyModeEndEpochMsCache,
          keysUsed: keys.keysUsed,
          keyUseEpochsMs: keys.useEpochsMs,
          keyUnlockUntilEpochMs: keys.keyUnlockUntilEpochMs,
        ),
      ),
    });
  }

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      throw ContractStoreException(
        error.message ?? 'Native blocker channel failed.',
        code: error.code,
      );
    } on MissingPluginException {
      throw const ContractStoreException(
        'Native blocker channel is unavailable on this platform.',
        code: 'missing_plugin',
      );
    }
  }
}

/// Typed failure from the contracts API layer.
class SupabaseException implements Exception {
  /// Creates a Supabase exception.
  const SupabaseException(this.message, {this.statusCode, this.code});

  /// Human-readable failure description.
  final String message;

  /// HTTP status code, when the failure came from a response.
  final int? statusCode;

  /// Stable backend error code (`CONTRACT_LOCKED_NO_WEAKENING`,
  /// `VERSION_CONFLICT`, `INVALID_POLICY`, ...), when provided.
  final String? code;

  /// True when the backend rejected a mutation as a weakening attempt
  /// (HTTP 403, code `CONTRACT_LOCKED_NO_WEAKENING`). Such a rejection is
  /// final: the candidate must never be retried or queued offline.
  bool get isRatchetRejection {
    return statusCode == 403 && code == contractLockedErrorCode;
  }

  /// True on an optimistic-concurrency conflict (HTTP 409): the signed
  /// contract moved on the server. Also final for this candidate —
  /// retrying with the same expected version can only fail again.
  bool get isVersionConflict {
    return statusCode == 409 && code == versionConflictErrorCode;
  }

  /// True when retrying later could succeed (server-side 5xx). Client
  /// errors (401/403/404/409/422) are never queued.
  bool get isRetryable => (statusCode ?? 0) >= 500;

  @override
  String toString() => 'SupabaseException($statusCode $code): $message';
}

/// Client for the authoritative backend (contracts Edge Function API).
///
/// Configuration comes from `--dart-define` values (see [BuildConfig]).
/// There is NO local-only mode (UI-01): when unconfigured, signing and
/// every backend call fail loudly instead of silently degrading.
///
/// Offline operations (completions, metrics, bypass reports,
/// tightenings) enter a persistent [SyncQueue] backed by the native
/// encrypted blob channel — never RAM only (UI-03).
class SupabaseRpcClient {
  /// Creates a client. [httpClientFactory] and [queueStore] are
  /// injectable for tests; [queueStore] persists the sync queue.
  SupabaseRpcClient({
    String? baseUrl,
    String? anonKey,
    String? accessToken,
    HttpClient Function()? httpClientFactory,
    ContractStore? queueStore,
    this.requestTimeout = const Duration(seconds: 20),
  }) : _baseUrl = (baseUrl ?? BuildConfig.supabaseUrl).replaceAll(
         RegExp(r'/+$'),
         '',
       ),
       _anonKey = anonKey ?? BuildConfig.supabaseAnonKey,
       _accessToken = accessToken ?? BuildConfig.supabaseAccessToken,
       _httpClientFactory = httpClientFactory ?? HttpClient.new,
       _queueStore = queueStore;

  final String _baseUrl;
  final String _anonKey;
  String _accessToken;
  final HttpClient Function() _httpClientFactory;
  final ContractStore? _queueStore;

  /// Per-request timeout.
  final Duration requestTimeout;

  SyncQueue _syncQueue = SyncQueue();
  bool _queueLoaded = false;
  AuthSession? _session;

  /// Device fingerprint sent at sign/restore (BE-03 counterpart).
  String deviceId = '';

  /// Whether a backend URL and key are configured.
  bool get isConfigured => _baseUrl.isNotEmpty && _anonKey.isNotEmpty;

  /// Whether a user access token is present (logged in).
  bool get hasSession => _accessToken.isNotEmpty;

  /// The parsed live session, when login/restore/refresh provided one.
  AuthSession? get session => _session;

  /// Adopts a session access token (after login / restore).
  set accessToken(String token) {
    _accessToken = token;
  }

  /// Signing readiness right now (UI-01/UI-07/BE-03).
  SigningReadiness get signingReadiness {
    return signingReadinessFor(
      backendConfigured: isConfigured,
      session:
          _session ??
          (_accessToken.isEmpty
              ? null
              : AuthSession(
                  accessToken: _accessToken,
                  refreshToken: '',
                  expiresAtUtc: null,
                  emailConfirmed: false,
                  userId: '',
                )),
    );
  }

  void _requireConfigured() {
    if (!isConfigured) {
      throw const SupabaseException(
        'Backend is not configured for this build '
        '(SUPABASE_URL / SUPABASE_ANON_KEY missing). '
        'Signing and sync are disabled; there is no local-only mode.',
      );
    }
  }

  /// Loads the persisted sync queue once (UI-03).
  Future<void> loadPersistedQueue() async {
    if (_queueLoaded) {
      return;
    }
    _queueLoaded = true;
    final ContractStore? store = _queueStore;
    if (store != null) {
      _syncQueue = await store.loadSyncQueue();
    }
  }

  Future<void> _persistQueue() async {
    await _queueStore?.saveSyncQueue(_syncQueue);
  }

  /// Operations waiting to sync, oldest first.
  List<SyncOperation> get pendingOperations => _syncQueue.operations;

  /// Bypass attempts still queued (native tamper events clear only
  /// when this reaches zero after acceptance).
  int get pendingBypassCount {
    return _syncQueue.operations
        .where((SyncOperation op) => op.kind == SyncOpKind.bypassAttempt)
        .length;
  }

  /// Email + password sign-up (`POST /auth/v1/signup`, UI-07).
  ///
  /// Returns the outcome and, when a session was issued immediately,
  /// the session JSON to persist. Confirmation-pending accounts must
  /// verify email then log in; signing stays blocked until then.
  Future<({SignUpOutcome outcome, String? sessionJson})> signUp(
    String email,
    String password,
  ) async {
    _requireConfigured();
    final List<String> errors = validateSignUpInput(email, password);
    if (errors.isNotEmpty) {
      throw SupabaseException(errors.join('\n'));
    }
    final String body = await _authPost('/auth/v1/signup', <String, Object?>{
      'email': email.trim(),
      'password': password,
    });
    final SignUpOutcome outcome = signUpOutcomeFor(body);
    if (outcome == SignUpOutcome.sessionIssued) {
      _adoptSession(body);
      return (outcome: outcome, sessionJson: body);
    }
    return (outcome: outcome, sessionJson: null);
  }

  /// Email + password login. Returns the session JSON to persist;
  /// the parsed session is adopted immediately. No offline login.
  Future<String> login(String email, String password) async {
    _requireConfigured();
    final String body = await _authPost(
      '/auth/v1/token?grant_type=password',
      <String, Object?>{'email': email.trim(), 'password': password},
    );
    _adoptSession(body);
    return body;
  }

  void _adoptSession(String sessionJson) {
    final AuthSession? parsed = AuthSession.tryParse(sessionJson);
    if (parsed == null) {
      throw const SupabaseException(
        'Auth response did not include an access token.',
      );
    }
    _session = parsed;
    _accessToken = parsed.accessToken;
  }

  /// Restores a persisted session: adopts token + expiry + refresh
  /// token. Returns false when unusable. Expiry is NOT ignored —
  /// call [ensureFreshSession] before backend work (UI-06).
  bool restoreSession(String sessionJson) {
    final AuthSession? parsed = AuthSession.tryParse(sessionJson);
    if (parsed == null) {
      return false;
    }
    _session = parsed;
    _accessToken = parsed.accessToken;
    return true;
  }

  /// Refreshes the access token when expired/expiring (UI-06).
  ///
  /// Returns the rotated session JSON to persist, or null when the
  /// current token is still fresh. Throws [SupabaseException] when
  /// re-authentication is required (no refresh token, or the server
  /// rejected it) — callers surface a re-login prompt, never proceed
  /// with a dead token.
  Future<String?> ensureFreshSession({DateTime? nowUtc}) async {
    final SessionAction action = sessionActionFor(
      _session,
      nowUtc ?? DateTime.now().toUtc(),
    );
    switch (action) {
      case SessionAction.useToken:
        return null;
      case SessionAction.reauthenticate:
        throw const SupabaseException(
          'Session expired. Log in again to continue syncing.',
          code: 'SESSION_EXPIRED',
        );
      case SessionAction.refresh:
        _requireConfigured();
        final String body = await _authPost(
          '/auth/v1/token?grant_type=refresh_token',
          <String, Object?>{'refresh_token': _session!.refreshToken},
        );
        _adoptSession(body);
        return body;
    }
  }

  Future<String> _authPost(String path, Map<String, Object?> body) async {
    final Uri uri = Uri.parse('$_baseUrl$path');
    final HttpClient client = _httpClientFactory();
    try {
      final HttpClientRequest request = await client
          .postUrl(uri)
          .timeout(requestTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('apikey', _anonKey);
      request.write(jsonEncode(body));
      final HttpClientResponse response = await request.close().timeout(
        requestTimeout,
      );
      final String responseBody = await response
          .transform(utf8.decoder)
          .join()
          .timeout(requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final (String? code, String? message) = _extractError(responseBody);
        throw SupabaseException(
          message ?? 'Auth failed with HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      return responseBody;
    } finally {
      client.close(force: true);
    }
  }

  /// Pulls the active contract + locked rules for reinstall restore
  /// and rebuilds the one contract model. Null = no active contract.
  /// Sends the device fingerprint so the backend can bind/check the
  /// device on restore (BE-03).
  Future<DisciplineContract?> fetchActiveContract() async {
    final Object? result = await _get(ApiRoute.activeContract);
    if (result == null) {
      return null;
    }
    if (result is Map<Object?, Object?>) {
      final Map<String, Object?> payload = result.map(
        (Object? key, Object? value) =>
            MapEntry<String, Object?>('$key', value),
      );
      if (payload['contract'] == null && payload['id'] == null) {
        return null;
      }
      return contractFromBackendPayload(payload);
    }
    throw SupabaseException('Unexpected active-contract response: $result');
  }

  /// Signs [contract] on the backend and returns its contract id.
  ///
  /// Fails loudly when unconfigured or without a verified session
  /// (UI-01/UI-07) — there is no local-only signing fallback anywhere
  /// in this client. Never queued offline: the backend must witness
  /// the contract start.
  /// Optional dormant backend notification. Offline-first signing
  /// never calls this as a gate; unconfigured returns the local id.
  Future<String> signContract(DisciplineContract contract) async {
    if (!isConfigured) {
      return contract.id;
    }
    final Object? result = await _post(
      ApiRoute.signContract,
      signContractRequestBody(contract, deviceId: deviceId),
    );
    final Object? id = switch (result) {
      final Map<Object?, Object?> map => map['id'],
      _ => null,
    };
    if (id is! String || id.isEmpty) {
      throw SupabaseException(
        'Sign response did not include a contract id: $result',
      );
    }
    return id;
  }

  /// Submits a tightening; offline/5xx queues it persistently.
  /// Ratchet-validated first: a weakening candidate throws and is
  /// never sent or queued. Final backend rejections rethrow.
  Future<void> tightenContract(
    DisciplineContract signed,
    DisciplineContract candidate,
  ) async {
    final RatchetResult result = validateTightening(signed, candidate);
    if (result.isRejected) {
      throw ArgumentError(
        'Refusing to submit a weakening mutation:\n${result.summary}',
      );
    }
    await loadPersistedQueue();
    final SyncOperation operation = SyncOperation(
      kind: SyncOpKind.tighten,
      dedupeKey: 'tighten:${signed.id}:v${candidate.version}',
      payload: tightenContractRequestBody(signed, candidate),
      queuedAtUtc: DateTime.now().toUtc(),
    );
    try {
      await _post(ApiRoute.tightenContract, operation.payload);
    } on SupabaseException catch (error) {
      if (!error.isRetryable) {
        rethrow;
      }
      _syncQueue.enqueue(operation);
      await _persistQueue();
    } on SocketException {
      _syncQueue.enqueue(operation);
      await _persistQueue();
    } on TimeoutException {
      _syncQueue.enqueue(operation);
      await _persistQueue();
    }
  }

  /// Queues an anchor completion for server recording (UI-03).
  /// Deduped per contract/date/anchor; flushed immediately when
  /// online. A server 403 OUTSIDE_ANCHOR_WINDOW on flush drops the
  /// entry as final (BE-02) — it can never become valid later.
  Future<void> queueAnchorCompletion({
    required String contractId,
    required String anchorName,
    required DateTime contractLocalDate,
    DateTime? completedAtUtc,
  }) async {
    await loadPersistedQueue();
    final String date = contractLocalDateString(contractLocalDate);
    _syncQueue.enqueue(
      SyncOperation(
        kind: SyncOpKind.completeAnchor,
        dedupeKey: 'complete_anchor:$contractId:$date:$anchorName',
        payload: completeAnchorRequestBody(
          contractId: contractId,
          anchorName: anchorName,
          dateLocal: contractLocalDate,
          completedAtUtc: completedAtUtc ?? DateTime.now().toUtc(),
        ),
        queuedAtUtc: DateTime.now().toUtc(),
      ),
    );
    await _persistQueue();
    await flushSyncQueue();
  }

  /// Queues today's deep-work/gaming metrics for the server (UI-03).
  Future<void> queueDailyMetrics({
    required String contractId,
    required int deepWorkMinutes,
    required int gamingMinutes,
    required DateTime contractLocalDate,
    DateTime? recordedAtUtc,
  }) async {
    await loadPersistedQueue();
    final String date = contractLocalDateString(contractLocalDate);
    // Metrics are monotonic server-side (greatest wins), so a later
    // same-day update must replace the queued payload, not dedupe
    // away — otherwise the first (smallest) numbers win forever.
    _syncQueue.remove('daily_metrics:$contractId:$date');
    _syncQueue.enqueue(
      SyncOperation(
        kind: SyncOpKind.dailyMetrics,
        dedupeKey: 'daily_metrics:$contractId:$date',
        payload: dailyMetricsRequestBody(
          contractId: contractId,
          deepWorkMinutes: deepWorkMinutes,
          gamingMinutes: gamingMinutes,
          dateLocal: contractLocalDate,
          recordedAtUtc: recordedAtUtc ?? DateTime.now().toUtc(),
        ),
        queuedAtUtc: DateTime.now().toUtc(),
      ),
    );
    await _persistQueue();
    await flushSyncQueue();
  }

  /// Asks the server to judge elapsed days: MISSED rows + day-91
  /// completion transition (BE-04/FA-08). Best-effort; the daily
  /// server job is the backstop when the app never opens.
  Future<void> evaluateStreak(String contractId) async {
    if (!isConfigured) {
      return;
    }
    try {
      await _post(
        ApiRoute.evaluateStreak,
        evaluateStreakRequestBody(contractId),
      );
    } on SupabaseException {
      return;
    } on SocketException {
      return;
    } on TimeoutException {
      return;
    }
  }

  /// Queues a bypass/tamper attempt persistently and flushes.
  Future<void> queueBypassAttempt(BypassAttempt attempt) async {
    await loadPersistedQueue();
    _syncQueue.enqueue(
      SyncOperation(
        kind: SyncOpKind.bypassAttempt,
        dedupeKey:
            'bypass:${attempt.contractId}:${attempt.kind}:'
            '${attempt.deviceUtc.toUtc().toIso8601String()}:'
            '${attempt.detail}',
        payload: bypassAttemptRequestBody(attempt),
        queuedAtUtc: DateTime.now().toUtc(),
      ),
    );
    await _persistQueue();
    await flushSyncQueue();
  }

  /// Flushes the persistent queue in order (UI-03/UI-06).
  ///
  /// The token is refreshed FIRST when a session exists, so an expired
  /// access token never eats queued operations. A 401 mid-flush gets
  /// one refresh-and-retry of the same entry; a 401 that survives
  /// refresh stops the flush with the queue intact — auth failure is
  /// never a reason to drop owed operations. Only final 4xx
  /// rejections (other than 401) drop their entry. Returns submitted
  /// count. No-op when unconfigured — entries stay queued.
  Future<int> flushSyncQueue() async {
    await loadPersistedQueue();
    if (!isConfigured || _syncQueue.isEmpty) {
      return 0;
    }
    if (_session != null && !await _refreshSessionForFlush()) {
      return 0;
    }
    int submitted = 0;
    while (!_syncQueue.isEmpty) {
      final SyncOperation next = _syncQueue.operations.first;
      final String? route = switch (next.kind) {
        SyncOpKind.completeAnchor => ApiRoute.completeAnchor,
        SyncOpKind.dailyMetrics => ApiRoute.recordDailyMetrics,
        SyncOpKind.bypassAttempt => ApiRoute.bypassAttempt,
        SyncOpKind.tighten => ApiRoute.tightenContract,
        _ => null,
      };
      if (route == null) {
        _syncQueue.remove(next.dedupeKey);
        await _persistQueue();
        continue;
      }
      bool alreadyRefreshed = false;
      bool stopFlush = false;
      while (true) {
        try {
          await _post(route, next.payload);
          _syncQueue.remove(next.dedupeKey);
          await _persistQueue();
          submitted++;
          break;
        } on SupabaseException catch (error) {
          final SyncFlushDecision decision = syncFlushDecisionFor(
            error.statusCode,
            alreadyRefreshed: alreadyRefreshed,
          );
          switch (decision) {
            case SyncFlushDecision.refreshAndRetry:
              alreadyRefreshed = true;
              if (await _refreshSessionForFlush(force: true)) {
                continue;
              }
              stopFlush = true;
            case SyncFlushDecision.dropFinal:
              _syncQueue.remove(next.dedupeKey);
              await _persistQueue();
            case SyncFlushDecision.keepAndStop:
              stopFlush = true;
          }
          break;
        } on SocketException {
          stopFlush = true;
          break;
        } on TimeoutException {
          stopFlush = true;
          break;
        }
      }
      if (stopFlush) {
        break;
      }
    }
    return submitted;
  }

  /// Refreshes the session for queue flushing; persists any rotated
  /// session through the queue store so rotation survives restart.
  /// [force] refreshes even when the token looks fresh (a 401 says
  /// otherwise). False = cannot refresh now; caller keeps the queue.
  Future<bool> _refreshSessionForFlush({bool force = false}) async {
    try {
      if (force) {
        final AuthSession? session = _session;
        if (session == null || !session.canRefresh) {
          return false;
        }
        final String body = await _authPost(
          '/auth/v1/token?grant_type=refresh_token',
          <String, Object?>{'refresh_token': session.refreshToken},
        );
        _adoptSession(body);
        await _queueStore?.saveSession(body);
        return true;
      }
      final String? rotated = await ensureFreshSession();
      if (rotated != null) {
        await _queueStore?.saveSession(rotated);
      }
      return true;
    } on SupabaseException {
      return false;
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  /// Verified server-time attestation (FA-02).
  ///
  /// Sends a real random nonce and verifies its echo. When an HMAC
  /// secret is provisioned, the signature over the canonical payload
  /// must verify or the attestation is rejected. Without a secret,
  /// trust rests on TLS to the configured backend plus the nonce
  /// echo (replay of a captured response fails the nonce check);
  /// state-changing calls re-derive server time in Postgres anyway.
  /// [monotonicMillis] is the native/boot monotonic reading paired
  /// with the server epoch for native enforcement (OS-01).
  Future<ServerTimeAttestation> serverTimeAttestation({
    required String timezoneId,
    required int timezoneOffsetMinutes,
    required int monotonicMillis,
  }) async {
    _requireConfigured();
    final Random random = Random.secure();
    final String nonce = List<int>.generate(
      16,
      (int _) => random.nextInt(256),
    ).map((int byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    final Object? result = await _post(ApiRoute.serverTime, <String, Object?>{
      'nonce': nonce,
      'timezone_id': timezoneId,
    });
    if (result is! Map<Object?, Object?>) {
      throw SupabaseException('Unexpected server-time response: $result');
    }
    final Object? serverTimeUtc = result['server_time_utc'];
    final Object? epochMs = result['epoch_ms'];
    final Object? echoedNonce = result['nonce'];
    if (serverTimeUtc is! String || epochMs is! num) {
      throw SupabaseException('Malformed server-time response: $result');
    }
    if (echoedNonce != nonce) {
      throw const SupabaseException(
        'Server-time attestation nonce mismatch; refusing to trust it.',
        code: 'ATTESTATION_NONCE_MISMATCH',
      );
    }
    const String secret = BuildConfig.timeAttestationSecret;
    if (secret.isNotEmpty) {
      final Object? signature = result['signature'];
      final Object? localTime = result['local_time'];
      final Object? offsetSeconds = result['utc_offset_seconds'];
      final String canonical = attestationCanonicalPayload(
        serverTimeUtc: serverTimeUtc,
        epochMs: epochMs.toInt(),
        timezoneId: timezoneId,
        localTime: localTime is String ? localTime : '',
        utcOffsetSeconds: offsetSeconds is num ? offsetSeconds.toInt() : 0,
        nonce: nonce,
      );
      if (signature is! String ||
          !signaturesMatch(hmacSha256Hex(secret, canonical), signature)) {
        throw const SupabaseException(
          'Server-time attestation signature invalid; refusing to '
          'trust it.',
          code: 'ATTESTATION_SIGNATURE_INVALID',
        );
      }
    }
    return ServerTimeAttestation(
      serverUtc: DateTime.fromMillisecondsSinceEpoch(
        epochMs.toInt(),
        isUtc: true,
      ),
      monotonicMillisAtReceipt: monotonicMillis,
      timezoneOffsetMinutes: timezoneOffsetMinutes,
    );
  }

  /// Deletes the account and all server data (FA-10, store policy).
  /// DELETE /contracts/account with the session bearer + device id.
  /// Throws [SupabaseException] on failure; local state is cleared by
  /// the caller only after this succeeds.
  Future<void> deleteAccount() async {
    _requireConfigured();
    if (_accessToken.isEmpty) {
      throw const SupabaseException('Log in before deleting your account.');
    }
    final Uri uri = Uri.parse(
      '$_baseUrl/functions/v1${ApiRoute.deleteAccount}',
    );
    final HttpClient client = _httpClientFactory();
    try {
      final HttpClientRequest request = await client
          .deleteUrl(uri)
          .timeout(requestTimeout);
      request.headers.set('apikey', _anonKey);
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer $_accessToken',
      );
      if (deviceId.isNotEmpty) {
        request.headers.set('x-device-id', deviceId);
      }
      final HttpClientResponse response = await request.close().timeout(
        requestTimeout,
      );
      final String responseBody = await response
          .transform(utf8.decoder)
          .join()
          .timeout(requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final (String? code, String? message) = _extractError(responseBody);
        throw SupabaseException(
          message ??
              'Account deletion failed with HTTP '
                  '${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      _accessToken = '';
      _session = null;
    } finally {
      client.close(force: true);
    }
  }

  /// POSTs [body] to an Edge Function [route] and decodes the JSON
  /// response. Backend errors arrive as
  /// `{error: {code, message}}` and become [SupabaseException] with the
  /// stable [SupabaseException.code] preserved.
  Future<Object?> _post(String route, Map<String, Object?> body) async {
    if (!isConfigured) {
      throw const SupabaseException(
        'Backend is not configured for this build '
        '(SUPABASE_URL / SUPABASE_ANON_KEY missing).',
      );
    }
    final Uri uri = Uri.parse('$_baseUrl/functions/v1$route');
    final HttpClient client = _httpClientFactory();
    try {
      final HttpClientRequest request = await client
          .postUrl(uri)
          .timeout(requestTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('apikey', _anonKey);
      final String bearer = _accessToken.isNotEmpty ? _accessToken : _anonKey;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      if (deviceId.isNotEmpty) {
        request.headers.set('x-device-id', deviceId);
      }
      request.write(jsonEncode(body));
      final HttpClientResponse response = await request.close().timeout(
        requestTimeout,
      );
      final String responseBody = await response
          .transform(utf8.decoder)
          .join()
          .timeout(requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final (String? code, String? message) = _extractError(responseBody);
        throw SupabaseException(
          message ?? 'POST $route failed with HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      if (responseBody.trim().isEmpty) {
        return null;
      }
      return jsonDecode(responseBody) as Object?;
    } finally {
      client.close(force: true);
    }
  }

  /// GETs an Edge Function [route] and decodes the JSON response.
  Future<Object?> _get(String route) async {
    if (!isConfigured) {
      throw const SupabaseException(
        'Backend is not configured for this build '
        '(SUPABASE_URL / SUPABASE_ANON_KEY missing).',
      );
    }
    final Uri uri = Uri.parse('$_baseUrl/functions/v1$route');
    final HttpClient client = _httpClientFactory();
    try {
      final HttpClientRequest request = await client
          .getUrl(uri)
          .timeout(requestTimeout);
      request.headers.set('apikey', _anonKey);
      final String bearer = _accessToken.isNotEmpty ? _accessToken : _anonKey;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      if (deviceId.isNotEmpty) {
        request.headers.set('x-device-id', deviceId);
      }
      final HttpClientResponse response = await request.close().timeout(
        requestTimeout,
      );
      final String responseBody = await response
          .transform(utf8.decoder)
          .join()
          .timeout(requestTimeout);
      if (response.statusCode == 404) {
        return null;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final (String? code, String? message) = _extractError(responseBody);
        throw SupabaseException(
          message ?? 'GET $route failed with HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      if (responseBody.trim().isEmpty) {
        return null;
      }
      return jsonDecode(responseBody) as Object?;
    } finally {
      client.close(force: true);
    }
  }

  /// Extracts `(code, message)` from an API error body, tolerating the
  /// flat `{error: "..."}` shape of the server-time function.
  (String?, String?) _extractError(String body) {
    try {
      final Object? decoded = jsonDecode(body);
      if (decoded is Map<Object?, Object?>) {
        final Object? error = decoded['error'];
        if (error is Map<Object?, Object?>) {
          final Object? code = error['code'];
          final Object? message = error['message'];
          return (
            code is String ? code : null,
            message is String && message.isNotEmpty ? message : null,
          );
        }
        if (error is String && error.isNotEmpty) {
          return (error, error);
        }
        final Object? message = decoded['message'];
        if (message is String && message.isNotEmpty) {
          return (null, message);
        }
      }
    } on FormatException {
      return (null, null);
    }
    return (null, null);
  }
}
