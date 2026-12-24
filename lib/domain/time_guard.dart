/// Authoritative time handling.
///
/// Streaks, anchors, and block windows must never trust the device wall
/// clock: a user who sets the clock forward could otherwise "finish" a
/// block early or pre-complete a day. Instead the app anchors itself to
/// a server-issued UTC timestamp plus a monotonic elapsed clock
/// (`SystemClock.elapsedRealtime` on Android, `mach_continuous_time` on
/// iOS, [Stopwatch] as the in-process fallback). Monotonic time cannot
/// be moved by changing the device clock, so authoritative "now" is
/// `serverUtc + (monotonicNow - monotonicAtReceipt)`.
///
/// If the device wall clock disagrees with authoritative time by more
/// than [TimeGuard.maxDrift], the guard fails closed: restrictions stay
/// in force and completion actions are refused until a fresh server
/// attestation is obtained.
library;

import '../foundation/constants.dart';
import 'contract.dart';

/// Source of monotonic milliseconds (never moves backwards, unaffected
/// by wall-clock changes).
abstract interface class MonotonicClock {
  /// Milliseconds since an arbitrary fixed origin (boot or process start).
  int nowMillis();
}

/// In-process monotonic clock backed by a [Stopwatch].
///
/// Suitable while the process lives; the native policy layer supplies a
/// boot-based monotonic reading across process restarts.
class StopwatchMonotonicClock implements MonotonicClock {
  /// Creates and immediately starts the underlying stopwatch.
  StopwatchMonotonicClock() : _stopwatch = Stopwatch()..start();

  final Stopwatch _stopwatch;

  @override
  int nowMillis() => _stopwatch.elapsedMilliseconds;
}

/// A server-issued time attestation: authoritative UTC paired with the
/// monotonic reading at the moment it was received.
class ServerTimeAttestation {
  /// Creates an attestation. [serverUtc] is converted to UTC.
  ServerTimeAttestation({
    required DateTime serverUtc,
    required this.monotonicMillisAtReceipt,
    required this.timezoneOffsetMinutes,
  }) : serverUtc = serverUtc.toUtc() {
    if (timezoneOffsetMinutes < -720 || timezoneOffsetMinutes > 840) {
      throw ArgumentError.value(
        timezoneOffsetMinutes,
        'timezoneOffsetMinutes',
        'must be in -720..840',
      );
    }
  }

  /// Authoritative UTC instant issued by the server.
  final DateTime serverUtc;

  /// Monotonic clock reading when the attestation was received.
  final int monotonicMillisAtReceipt;

  /// Contract timezone UTC offset in minutes, as confirmed by the server.
  final int timezoneOffsetMinutes;

  /// Authoritative UTC "now" given a fresh [monotonicMillis] reading.
  ///
  /// Throws [StateError] if the monotonic clock moved backwards, which
  /// indicates a reboot or tampering; callers must fetch a fresh
  /// attestation instead of guessing.
  DateTime authoritativeUtc(int monotonicMillis) {
    final int elapsed = monotonicMillis - monotonicMillisAtReceipt;
    if (elapsed < 0) {
      throw StateError(
        'Monotonic clock moved backwards; a fresh server time '
        'attestation is required.',
      );
    }
    return serverUtc.add(Duration(milliseconds: elapsed));
  }
}

/// Result of comparing the device wall clock against authoritative time.
class TimeEvaluation {
  /// Creates an evaluation result.
  const TimeEvaluation({
    required this.authoritativeUtc,
    required this.deviceUtc,
    required this.drift,
    required this.isTrusted,
  });

  /// Authoritative UTC now (server + monotonic elapsed).
  final DateTime authoritativeUtc;

  /// Device wall-clock UTC now, for comparison only.
  final DateTime deviceUtc;

  /// `deviceUtc - authoritativeUtc`. Positive means the device clock is
  /// set ahead of real time (the classic block-escaping manipulation).
  final Duration drift;

  /// Whether |drift| is within the guard's tolerance.
  final bool isTrusted;

  /// Fail-closed signal: when true, restrictions must stay enforced and
  /// day/anchor completion must be refused.
  bool get failClosed => !isTrusted;

  @override
  String toString() {
    return 'TimeEvaluation(authoritative $authoritativeUtc, '
        'drift ${drift.inSeconds}s, trusted $isTrusted)';
  }
}

/// Guards all time-sensitive decisions with server-anchored time.
class TimeGuard {
  /// Creates a guard from a [ServerTimeAttestation].
  ///
  /// [maxDrift] is the tolerated absolute difference between the device
  /// wall clock and authoritative time (default 5 minutes, generous for
  /// honest clock skew, far too small to escape a block window).
  TimeGuard(
    this.attestation, {
    this.maxDrift = const Duration(minutes: 5),
  });

  /// The server attestation this guard is anchored to.
  final ServerTimeAttestation attestation;

  /// Maximum tolerated absolute wall-clock drift.
  final Duration maxDrift;

  /// Authoritative UTC now for a monotonic reading.
  DateTime authoritativeUtc(int monotonicMillis) {
    return attestation.authoritativeUtc(monotonicMillis);
  }

  /// Compares [deviceNow] against authoritative time derived from
  /// [monotonicMillis].
  TimeEvaluation evaluate({
    required DateTime deviceNow,
    required int monotonicMillis,
  }) {
    final DateTime authoritative = authoritativeUtc(monotonicMillis);
    final DateTime deviceUtc = deviceNow.toUtc();
    final Duration drift = deviceUtc.difference(authoritative);
    return TimeEvaluation(
      authoritativeUtc: authoritative,
      deviceUtc: deviceUtc,
      drift: drift,
      isTrusted: drift.abs() <= maxDrift,
    );
  }

  /// Minute of day in the contract timezone at authoritative now.
  ///
  /// Block windows and anchors are evaluated against this value, so
  /// changing the device clock or device timezone has no effect.
  int authoritativeMinuteOfDay(int monotonicMillis) {
    final DateTime utc = authoritativeUtc(monotonicMillis);
    final int utcMinute = utc.hour * 60 + utc.minute;
    return normaliseMinute(utcMinute + attestation.timezoneOffsetMinutes);
  }

  /// Contract-timezone calendar date at authoritative now, as a UTC
  /// date-only value suitable for streak evaluation.
  DateTime authoritativeDate(int monotonicMillis) {
    final DateTime shifted = authoritativeUtc(monotonicMillis).add(
      Duration(minutes: attestation.timezoneOffsetMinutes),
    );
    return DateTime.utc(shifted.year, shifted.month, shifted.day);
  }

  /// Whether [window] is active at authoritative now.
  bool isWindowActive(BlockWindow window, int monotonicMillis) {
    return window.containsMinute(authoritativeMinuteOfDay(monotonicMillis));
  }

  /// Whether notifications are blocked under [contract] at authoritative
  /// now.
  bool areNotificationsBlocked(
    DisciplineContract contract,
    int monotonicMillis,
  ) {
    return contract.isNotificationBlockedAt(
      authoritativeMinuteOfDay(monotonicMillis),
    );
  }
}

/// A tamper event detected by the native layer (clock/timezone change,
/// permission revocation, suspected force-stop).
///
/// The native layer queues these while the Flutter engine is dead; the
/// app drains them on launch/resume, reports each into
/// `daily_logs.bypass_attempts`, and only then asks native to clear.
class TamperEvent {
  /// Creates a tamper event.
  const TamperEvent({
    required this.kind,
    required this.detectedAtEpochMs,
    this.detail = '',
  });

  /// Decodes one entry of the native `getTamperEvents` payload.
  /// Unknown kinds are preserved verbatim — never silently dropped.
  factory TamperEvent.fromMap(Map<Object?, Object?> map) {
    final Object? kind = map['kind'];
    final Object? detected = map['detectedAtEpochMs'];
    final Object? detail = map['detail'];
    return TamperEvent(
      kind: kind is String && kind.isNotEmpty ? kind : 'unknown',
      detectedAtEpochMs: detected is num ? detected.toInt() : 0,
      detail: detail is String ? detail : '',
    );
  }

  /// One of [BypassKind] (or a future native kind, preserved as-is).
  final String kind;

  /// Device epoch milliseconds at detection (display/audit only; the
  /// server dates the log row itself).
  final int detectedAtEpochMs;

  /// Short native detail string, e.g. which permission was revoked.
  final String detail;

  /// Detection instant as UTC.
  DateTime get detectedAtUtc {
    return DateTime.fromMillisecondsSinceEpoch(
      detectedAtEpochMs,
      isUtc: true,
    );
  }

  @override
  String toString() => 'TamperEvent($kind, $detail)';
}

/// A recorded bypass / tamper attempt of any [BypassKind].
///
/// Created when the device wall clock disagrees with signed server time
/// beyond tolerance, when the native layer reports tampering, or when a
/// contract is restored after reinstall. The attempt is queued and
/// reported to the server (`daily_logs.bypass_attempts`); it never
/// unlocks anything — restrictions remain in force.
class BypassAttempt {
  /// Creates a bypass-attempt record.
  BypassAttempt({
    required this.contractId,
    required this.deviceUtc,
    required this.authoritativeUtc,
    required this.drift,
    required this.detectedAtMonotonicMillis,
    this.kind = BypassKind.clockTamper,
    this.detail = '',
  });

  /// Builds an attempt from a fail-closed [evaluation].
  factory BypassAttempt.fromEvaluation({
    required String contractId,
    required TimeEvaluation evaluation,
    required int monotonicMillis,
  }) {
    return BypassAttempt(
      contractId: contractId,
      deviceUtc: evaluation.deviceUtc,
      authoritativeUtc: evaluation.authoritativeUtc,
      drift: evaluation.drift,
      detectedAtMonotonicMillis: monotonicMillis,
    );
  }

  /// Builds an attempt from a native [TamperEvent]. There is no trusted
  /// drift measurement for native events, so drift is zero and the
  /// server dates the row; [authoritativeUtc] is the best local
  /// estimate (server-anchored when available, else detection time).
  factory BypassAttempt.fromTamperEvent({
    required String contractId,
    required TamperEvent event,
    required int monotonicMillis,
    DateTime? authoritativeUtc,
  }) {
    final DateTime detected = event.detectedAtUtc;
    return BypassAttempt(
      contractId: contractId,
      deviceUtc: detected,
      authoritativeUtc: authoritativeUtc ?? detected,
      drift: Duration.zero,
      detectedAtMonotonicMillis: monotonicMillis,
      kind: event.kind,
      detail: event.detail,
    );
  }

  /// Contract the attempt was made against.
  final String contractId;

  /// Device wall-clock UTC at detection (the manipulated value, when
  /// the kind is clock tampering).
  final DateTime deviceUtc;

  /// Authoritative server-anchored UTC at detection.
  final DateTime authoritativeUtc;

  /// device − authoritative; positive = clock set ahead to escape.
  /// Zero for native tamper events without a drift measurement.
  final Duration drift;

  /// Monotonic reading at detection (tamper-proof ordering).
  final int detectedAtMonotonicMillis;

  /// One of [BypassKind].
  final String kind;

  /// Short detail, e.g. the revoked permission name.
  final String detail;

  /// JSON for the bypass-attempt API / daily_logs.bypass_attempts.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'contractId': contractId,
      'deviceUtc': deviceUtc.toUtc().toIso8601String(),
      'authoritativeUtc': authoritativeUtc.toUtc().toIso8601String(),
      'driftSeconds': drift.inSeconds,
      'detectedAtMonotonicMillis': detectedAtMonotonicMillis,
      'kind': kind,
      'detail': detail,
    };
  }

  @override
  String toString() {
    return 'BypassAttempt($kind, contract $contractId, '
        'drift ${drift.inSeconds}s)';
  }
}

/// Canonical attestation payload, byte-identical to the server-time
/// Edge Function's `canonicalPayload`. One format, both sides.
String attestationCanonicalPayload({
  required String serverTimeUtc,
  required int epochMs,
  required String timezoneId,
  required String localTime,
  required int utcOffsetSeconds,
  required String nonce,
}) {
  return <String>[
    'ratchet90-time-v1',
    serverTimeUtc,
    '$epochMs',
    timezoneId,
    localTime,
    '$utcOffsetSeconds',
    nonce,
  ].join('|');
}

/// Live authoritative-time state for the app (FA-02/OS-01).
///
/// Wraps a [TimeGuard] once a verified attestation arrives. Before
/// that — or after drift/reboot invalidates it — [isTrusted] is
/// false and every completion/lock decision fails closed: the device
/// wall clock is never promoted to authority.
class AuthoritativeTime {
  /// Creates an untrusted state (no anchor yet).
  AuthoritativeTime.untrusted()
      : _guard = null,
        _evaluation = null,
        _localWallUtc = null,
        _localMonotonicMillis = null;

  /// Offline-first local anchor: device wall time paired with the
  /// monotonic clock at [monotonicMillis]. Authoritative now then
  /// advances by monotonic elapsed only, so later wall-clock changes
  /// do not move it within the session; drift against the wall clock
  /// is detected and logged locally as tamper. Honest limit: with no
  /// server, a clock changed before first anchor / after reboot can
  /// only be bounded by the native anchor guard, not proven false.
  AuthoritativeTime.localAnchor({
    required DateTime wallUtc,
    required int monotonicMillis,
  })  : _guard = null,
        _evaluation = null,
        _localWallUtc = wallUtc.toUtc(),
        _localMonotonicMillis = monotonicMillis;

  /// Creates a trusted state from a verified [attestation] evaluated
  /// against the device clock at receipt.
  AuthoritativeTime.fromAttestation(
    ServerTimeAttestation attestation, {
    required DateTime deviceNow,
    required int monotonicMillis,
  })  : _guard = TimeGuard(attestation),
        _evaluation = TimeGuard(attestation).evaluate(
          deviceNow: deviceNow,
          monotonicMillis: monotonicMillis,
        ),
        _localWallUtc = null,
        _localMonotonicMillis = null;

  final TimeGuard? _guard;
  final TimeEvaluation? _evaluation;
  final DateTime? _localWallUtc;
  final int? _localMonotonicMillis;

  /// Whether this state is a local (offline) anchor.
  bool get isLocalAnchor => _localWallUtc != null;

  /// Whether a verified attestation anchors time right now.
  bool get hasAttestation => _guard != null;

  /// The receipt-time drift evaluation, when attested.
  TimeEvaluation? get evaluation => _evaluation;

  /// Fail-closed signal: true only with an attestation whose drift
  /// was within tolerance. Drift beyond tolerance, no attestation,
  /// or a monotonic reset all read untrusted.
  bool get isTrusted => isLocalAnchor || (_evaluation?.isTrusted ?? false);

  /// Authoritative UTC now from monotonic elapsed time — advances
  /// with the monotonic clock, never frozen at fetch instant, never
  /// moved by wall-clock changes. Null when untrusted or when the
  /// monotonic clock reset (reboot) since attestation.
  DateTime? authoritativeUtc(int monotonicMillis) {
    final DateTime? localWall = _localWallUtc;
    final int? localMono = _localMonotonicMillis;
    if (localWall != null && localMono != null) {
      final int elapsed = monotonicMillis - localMono;
      if (elapsed < 0) {
        return null; // Monotonic reset (reboot): re-anchor required.
      }
      return localWall.add(Duration(milliseconds: elapsed));
    }
    final TimeGuard? guard = _guard;
    if (guard == null || !isTrusted) {
      return null;
    }
    try {
      return guard.authoritativeUtc(monotonicMillis);
    } on StateError {
      return null;
    }
  }

  /// Projection payload for the native layer: last verified server
  /// epoch paired with the monotonic reading at receipt, so native
  /// enforcement derives now the same way (OS-01). Null when no
  /// attestation has been verified — native must then fail closed
  /// on its last anchor, never trust the wall clock.
  Map<String, Object?>? get serverTimeAnchor {
    final DateTime? localWall = _localWallUtc;
    final int? localMono = _localMonotonicMillis;
    if (localWall != null && localMono != null) {
      return <String, Object?>{
        'serverEpochMs': localWall.millisecondsSinceEpoch,
        'monotonicMs': localMono,
      };
    }
    final TimeGuard? guard = _guard;
    if (guard == null) {
      return null;
    }
    return <String, Object?>{
      'serverEpochMs':
          guard.attestation.serverUtc.millisecondsSinceEpoch,
      'monotonicMs': guard.attestation.monotonicMillisAtReceipt,
    };
  }
}
