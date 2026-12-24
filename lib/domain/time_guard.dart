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

/// A recorded clock-tamper / bypass attempt.
///
/// Created when the device wall clock disagrees with signed server time
/// beyond tolerance. The attempt is queued and reported to the server
/// (`daily_logs.bypass_attempts`); it never unlocks anything — the
/// guard fails closed and restrictions remain in force.
class BypassAttempt {
  /// Creates a bypass-attempt record from a failed [TimeEvaluation].
  BypassAttempt({
    required this.contractId,
    required this.deviceUtc,
    required this.authoritativeUtc,
    required this.drift,
    required this.detectedAtMonotonicMillis,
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

  /// Contract the attempt was made against.
  final String contractId;

  /// Device wall-clock UTC at detection (the manipulated value).
  final DateTime deviceUtc;

  /// Authoritative server-anchored UTC at detection.
  final DateTime authoritativeUtc;

  /// device − authoritative; positive = clock set ahead to escape.
  final Duration drift;

  /// Monotonic reading at detection (tamper-proof ordering).
  final int detectedAtMonotonicMillis;

  /// JSON for the `log_bypass_attempt` RPC / daily_logs.bypass_attempts.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'contractId': contractId,
      'deviceUtc': deviceUtc.toUtc().toIso8601String(),
      'authoritativeUtc': authoritativeUtc.toUtc().toIso8601String(),
      'driftSeconds': drift.inSeconds,
      'detectedAtMonotonicMillis': detectedAtMonotonicMillis,
      'kind': 'clock_tamper',
    };
  }

  @override
  String toString() {
    return 'BypassAttempt(contract $contractId, drift ${drift.inSeconds}s)';
  }
}
