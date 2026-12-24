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

import 'package:flutter/services.dart';

import '../domain/analytics.dart';
import '../domain/contract.dart';
import '../domain/ratchet.dart';
import '../domain/streak.dart';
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
class ContractStore {
  /// Creates a store, optionally with an injected [channel] for tests.
  ContractStore({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(policyChannelName);

  final MethodChannel _channel;

  /// Persists [contract] as the signed policy.
  ///
  /// Callers must have validated the contract (initial signing, or
  /// [validateTightening] for updates) before calling this.
  Future<void> savePolicy(DisciplineContract contract) async {
    await _invoke<void>(
      PolicyMethod.savePolicy,
      <String, Object?>{
        'json': jsonEncode(contract.toJson()),
        'signed': true,
        'nativeJson': jsonEncode(
          nativePolicyProjection(contract, signed: true),
        ),
      },
    );
  }

  /// Persists an unsigned onboarding [draft] so setup survives process
  /// death. Drafts never activate blocking.
  Future<void> saveDraft(DisciplineContract draft) async {
    await _invoke<void>(
      PolicyMethod.savePolicy,
      <String, Object?>{
        'json': jsonEncode(draft.toJson()),
        'signed': false,
        'nativeJson': jsonEncode(
          nativePolicyProjection(draft, signed: false),
        ),
      },
    );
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
      await _invoke<void>(
        PolicyMethod.saveSession,
        <String, Object?>{'json': sessionJson},
      );
    } on ContractStoreException {
      // In-memory fallback already kept above.
      return;
    }
  }

  /// Loads the persisted auth session JSON, or null.
  Future<String?> loadSession() async {
    try {
      final String? stored =
          await _invoke<String>(PolicyMethod.loadSession);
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
  Future<void> saveDayRecords(List<DayRecord> records) async {
    _dayRecordsFallback = List<DayRecord>.unmodifiable(records);
    try {
      await _invoke<void>(
        PolicyMethod.saveDayRecords,
        <String, Object?>{
          'json': jsonEncode(
            records.map((DayRecord record) => record.toJson()).toList(),
          ),
        },
      );
    } on ContractStoreException {
      return;
    }
  }

  /// Loads day-record history; empty when none is stored yet.
  Future<List<DayRecord>> loadDayRecords() async {
    try {
      final String? stored =
          await _invoke<String>(PolicyMethod.loadDayRecords);
      if (stored == null || stored.isEmpty) {
        return _dayRecordsFallback;
      }
      final Object? decoded = jsonDecode(stored);
      if (decoded is List<Object?>) {
        return <DayRecord>[
          for (final Object? raw in decoded)
            if (raw is Map<String, Object?>) DayRecord.fromJson(raw),
        ];
      }
      return _dayRecordsFallback;
    } on ContractStoreException {
      return _dayRecordsFallback;
    } on FormatException {
      return _dayRecordsFallback;
    }
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? arguments]) async {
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
class BlockerPlatform {
  /// Creates the platform bridge, optionally with an injected [channel].
  BlockerPlatform({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(policyChannelName);

  final MethodChannel _channel;

  /// Current blocker permission/service status.
  Future<BlockerStatus> getStatus() async {
    final Map<Object?, Object?>? result =
        await _invoke<Map<Object?, Object?>>(PolicyMethod.getStatus);
    return BlockerStatus.fromMap(result ?? const <Object?, Object?>{});
  }

  /// Opens system accessibility settings (user enables the service).
  Future<void> requestAccessibility() {
    return _invoke<void>(PolicyMethod.requestAccessibility);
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

  /// Opens battery-optimisation exemption settings.
  Future<void> requestBatteryExemption() {
    return _invoke<void>(PolicyMethod.requestBatteryExemption);
  }

  /// One-shot device location, or null when unavailable/not permitted.
  /// Used only during onboarding, before location is locked.
  Future<({double latitude, double longitude})?> getLocation() async {
    try {
      final Map<Object?, Object?>? result =
          await _invoke<Map<Object?, Object?>>(PolicyMethod.getLocation);
      final Object? latitude = result?['latitude'];
      final Object? longitude = result?['longitude'];
      if (latitude is num && longitude is num) {
        return (
          latitude: latitude.toDouble(),
          longitude: longitude.toDouble(),
        );
      }
      return null;
    } on ContractStoreException {
      return null;
    }
  }

  /// Per-app foreground usage from the native layer. Empty when usage
  /// access is not granted (the UI shows an honest empty state).
  Future<List<UsageEntry>> getUsageBreakdown() async {
    try {
      final List<Object?>? result =
          await _invoke<List<Object?>>(PolicyMethod.getUsageBreakdown);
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

  /// Native tamper events queued while the engine was dead.
  Future<List<TamperEvent>> getTamperEvents() async {
    try {
      final List<Object?>? result =
          await _invoke<List<Object?>>(PolicyMethod.getTamperEvents);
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

  /// Opens the phone dialer (emergency shortcut). Graceful when the
  /// native method is not implemented yet.
  Future<void> openDialer([String? phone]) async {
    try {
      await _invoke<void>(
        PolicyMethod.openDialer,
        <String, Object?>{'phone': phone},
      );
    } on ContractStoreException {
      return;
    }
  }

  /// Pushes the native projection of the signed [contract] to the
  /// blocker so it can enforce blocking without the Flutter engine
  /// running. The projection shape is owned by `policy_adapter.dart`.
  Future<void> syncPolicy(DisciplineContract contract) async {
    await _invoke<void>(
      PolicyMethod.syncPolicy,
      <String, Object?>{
        'json': jsonEncode(nativePolicyProjection(contract, signed: true)),
      },
    );
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? arguments]) async {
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

/// A tightening request waiting for connectivity.
///
/// Only ratchet-validated tightenings can enter the queue, so flushing
/// can never weaken the contract.
class QueuedTightening {
  /// Creates a queued tightening from [signed] to [contract].
  const QueuedTightening(this.signed, this.contract, this.queuedAtUtc);

  /// The signed contract the tightening applies to (backend id +
  /// expected version for the API call).
  final DisciplineContract signed;

  /// The tightened contract to submit.
  final DisciplineContract contract;

  /// When the request was queued (device UTC, for display only).
  final DateTime queuedAtUtc;
}

/// Client for the authoritative backend (contracts Edge Function API).
///
/// Configuration comes from `--dart-define` values (see [BuildConfig]);
/// when no backend is configured the app runs local-only and this client
/// reports [isConfigured] false instead of failing obscurely.
class SupabaseRpcClient {
  /// Creates a client. [httpClientFactory] is injectable for tests.
  SupabaseRpcClient({
    String? baseUrl,
    String? anonKey,
    String? accessToken,
    HttpClient Function()? httpClientFactory,
    this.requestTimeout = const Duration(seconds: 20),
  })  : _baseUrl = (baseUrl ?? BuildConfig.supabaseUrl)
            .replaceAll(RegExp(r'/+$'), ''),
        _anonKey = anonKey ?? BuildConfig.supabaseAnonKey,
        _accessToken = accessToken ?? BuildConfig.supabaseAccessToken,
        _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final String _baseUrl;
  final String _anonKey;
  String _accessToken;
  final HttpClient Function() _httpClientFactory;

  /// Per-request timeout.
  final Duration requestTimeout;

  final List<QueuedTightening> _queue = <QueuedTightening>[];
  final List<BypassAttempt> _bypassQueue = <BypassAttempt>[];

  /// Whether a backend URL and key are configured.
  bool get isConfigured => _baseUrl.isNotEmpty && _anonKey.isNotEmpty;

  /// Whether a user access token is present (logged in).
  bool get hasSession => _accessToken.isNotEmpty;

  /// Adopts a session access token (after login / restore).
  void adoptAccessToken(String token) {
    _accessToken = token;
  }

  /// Email + password login against Supabase Auth
  /// (`POST /auth/v1/token?grant_type=password`). Returns the session
  /// JSON to persist via [ContractStore.saveSession]; the access token
  /// is adopted immediately. Throws [SupabaseException] on failure —
  /// there is no offline login, by design.
  Future<String> login(String email, String password) async {
    if (!isConfigured) {
      throw const SupabaseException(
        'Backend is not configured for this build '
        '(SUPABASE_URL / SUPABASE_ANON_KEY missing).',
      );
    }
    final Uri uri = Uri.parse(
      '$_baseUrl/auth/v1/token?grant_type=password',
    );
    final HttpClient client = _httpClientFactory();
    try {
      final HttpClientRequest request =
          await client.postUrl(uri).timeout(requestTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('apikey', _anonKey);
      request.write(
        jsonEncode(<String, Object?>{
          'email': email.trim(),
          'password': password,
        }),
      );
      final HttpClientResponse response =
          await request.close().timeout(requestTimeout);
      final String responseBody =
          await response.transform(utf8.decoder).join().timeout(
                requestTimeout,
              );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final (String? code, String? message) = _extractError(responseBody);
        throw SupabaseException(
          message ?? 'Login failed with HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: code,
        );
      }
      final Object? decoded = jsonDecode(responseBody);
      final Object? token = switch (decoded) {
        final Map<Object?, Object?> map => map['access_token'],
        _ => null,
      };
      if (token is! String || token.isEmpty) {
        throw const SupabaseException(
          'Login response did not include an access token.',
        );
      }
      _accessToken = token;
      return responseBody;
    } finally {
      client.close(force: true);
    }
  }

  /// Restores a session persisted earlier: adopts its access token.
  /// Returns false when the stored JSON carries no usable token.
  bool restoreSession(String sessionJson) {
    try {
      final Object? decoded = jsonDecode(sessionJson);
      final Object? token = switch (decoded) {
        final Map<Object?, Object?> map => map['access_token'],
        _ => null,
      };
      if (token is String && token.isNotEmpty) {
        _accessToken = token;
        return true;
      }
      return false;
    } on FormatException {
      return false;
    }
  }

  /// Pulls the active contract + locked rules for reinstall restore
  /// (`GET /contracts/active`) and rebuilds the one contract model via
  /// the adapter's reverse mapping. Returns null when the account has
  /// no active contract.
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
    throw SupabaseException(
      'Unexpected active-contract response: $result',
    );
  }

  /// Tightenings waiting for connectivity, oldest first.
  List<QueuedTightening> get pendingTightenings {
    return List<QueuedTightening>.unmodifiable(_queue);
  }

  /// Signs [contract] on the backend (`POST /contracts/sign`) and
  /// returns the backend-issued contract id.
  ///
  /// The caller must adopt that id (see `contractWithBackendId`) before
  /// persisting: every later API call addresses the contract by it.
  /// Throws [SupabaseException] when unconfigured or rejected; signing
  /// is never queued offline, because the backend must witness the
  /// contract start for server-time authority to mean anything. Callers
  /// in local-only mode skip this call explicitly.
  Future<String> signContract(DisciplineContract contract) async {
    final Object? result = await _post(
      ApiRoute.signContract,
      signContractRequestBody(contract),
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

  /// Submits a tightening of [signed] to [candidate]
  /// (`POST /contracts/tighten`).
  ///
  /// The ratchet is validated locally first: an illegal candidate throws
  /// [ArgumentError] with every violation and is never sent or queued.
  /// Network failures (and backend 5xx) queue the (legal) tightening for
  /// [flushQueue] and return normally; a backend ratchet rejection
  /// (HTTP 403 `CONTRACT_LOCKED_NO_WEAKENING`), a version conflict, or
  /// any other client error is rethrown and never queued, because
  /// retrying it unchanged could only fail again.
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
    try {
      await _post(
        ApiRoute.tightenContract,
        tightenContractRequestBody(signed, candidate),
      );
    } on SupabaseException catch (error) {
      if (!error.isRetryable) {
        rethrow;
      }
      _queue.add(
        QueuedTightening(signed, candidate, DateTime.now().toUtc()),
      );
    } on SocketException {
      _queue.add(
        QueuedTightening(signed, candidate, DateTime.now().toUtc()),
      );
    } on TimeoutException {
      _queue.add(
        QueuedTightening(signed, candidate, DateTime.now().toUtc()),
      );
    }
  }

  /// Attempts to submit every queued tightening in order.
  ///
  /// Stops at the first network failure, keeping the remainder queued.
  /// Returns how many were successfully submitted. A final backend
  /// rejection (403 ratchet / 409 version / other 4xx) drops that entry
  /// — it can never succeed unchanged — and continues, because later
  /// tightenings were validated against it locally and the backend
  /// remains the final authority for each.
  Future<int> flushQueue() async {
    int submitted = 0;
    while (_queue.isNotEmpty) {
      final QueuedTightening next = _queue.first;
      try {
        await _post(
          ApiRoute.tightenContract,
          tightenContractRequestBody(next.signed, next.contract),
        );
        _queue.removeAt(0);
        submitted++;
      } on SupabaseException catch (error) {
        if (error.isRetryable) {
          break;
        }
        _queue.removeAt(0);
        continue;
      } on SocketException {
        break;
      } on TimeoutException {
        break;
      }
    }
    return submitted;
  }

  /// Bypass attempts waiting to be reported to the server.
  List<BypassAttempt> get pendingBypassAttempts {
    return List<BypassAttempt>.unmodifiable(_bypassQueue);
  }

  /// Queues a clock-tamper [attempt] for reporting into
  /// `daily_logs.bypass_attempts` and tries to flush immediately.
  ///
  /// Reporting is best-effort and never blocks enforcement: the guard
  /// has already failed closed locally before this is called.
  Future<void> queueBypassAttempt(BypassAttempt attempt) async {
    _bypassQueue.add(attempt);
    await flushBypassAttempts();
  }

  /// Submits queued bypass attempts in order; stops at the first
  /// network failure, keeping the remainder queued. Returns how many
  /// were reported.
  Future<int> flushBypassAttempts() async {
    if (!isConfigured) {
      return 0;
    }
    int reported = 0;
    while (_bypassQueue.isNotEmpty) {
      final BypassAttempt next = _bypassQueue.first;
      try {
        await _post(
          ApiRoute.bypassAttempt,
          bypassAttemptRequestBody(next),
        );
        _bypassQueue.removeAt(0);
        reported++;
      } on SupabaseException {
        break;
      } on SocketException {
        break;
      } on TimeoutException {
        break;
      }
    }
    return reported;
  }

  /// Authoritative server time from the signed attestation endpoint
  /// (`POST /server-time`), as UTC.
  ///
  /// [timezoneId] is the locked contract timezone, echoed in the
  /// attestation. The response carries an HMAC signature; transport is
  /// TLS and every state-changing backend call re-derives time from the
  /// server clock, so a forged attestation cannot unlock anything.
  Future<DateTime> serverTime({String timezoneId = 'UTC'}) async {
    final Object? result = await _post(
      ApiRoute.serverTime,
      <String, Object?>{'nonce': '', 'timezone_id': timezoneId},
    );
    final String? iso = switch (result) {
      final Map<Object?, Object?> map => map['server_time_utc'] as String?,
      _ => null,
    };
    if (iso == null) {
      throw SupabaseException(
        'Unexpected server-time response: $result',
      );
    }
    return DateTime.parse(iso).toUtc();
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
      final HttpClientRequest request =
          await client.postUrl(uri).timeout(requestTimeout);
      request.headers.contentType = ContentType.json;
      request.headers.set('apikey', _anonKey);
      final String bearer =
          _accessToken.isNotEmpty ? _accessToken : _anonKey;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      request.write(jsonEncode(body));
      final HttpClientResponse response =
          await request.close().timeout(requestTimeout);
      final String responseBody =
          await response.transform(utf8.decoder).join().timeout(
                requestTimeout,
              );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final (String? code, String? message) =
            _extractError(responseBody);
        throw SupabaseException(
          message ??
              'POST $route failed with HTTP ${response.statusCode}.',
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
      final HttpClientRequest request =
          await client.getUrl(uri).timeout(requestTimeout);
      request.headers.set('apikey', _anonKey);
      final String bearer =
          _accessToken.isNotEmpty ? _accessToken : _anonKey;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
      final HttpClientResponse response =
          await request.close().timeout(requestTimeout);
      final String responseBody =
          await response.transform(utf8.decoder).join().timeout(
                requestTimeout,
              );
      if (response.statusCode == 404) {
        return null;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final (String? code, String? message) = _extractError(responseBody);
        throw SupabaseException(
          message ??
              'GET $route failed with HTTP ${response.statusCode}.',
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
