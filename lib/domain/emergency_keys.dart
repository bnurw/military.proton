/// Emergency key system (Nur): a strictly limited way out of a
/// lock session, never a general unlock.
///
/// Rules, one source of truth for Dart (native mirrors in
/// `EmergencyKeys.kt`):
/// * 3 keys for the whole 90-day contract (Nur). No refill.
/// * Using a key unlocks only the current lock session, for at
///   most [emergencyKeyUnlockMinutes] minutes and never past the
///   end of that lock window. The next lock is normal.
/// * Emergency calls/contacts are always free and never use a key.
/// * Use requires a strict double confirm (type KEY, then press
///   and hold), so an accidental tap can never spend a key.
/// * Display (Nur): "You have X keys left" for the 90 days.
library;

import 'dart:convert';

/// Keys for the whole 90-day contract. No refill (Nur).
const int emergencyKeysTotal = 3;

/// Longest unlock one key buys, in minutes.
const int emergencyKeyUnlockMinutes = 30;

/// Phrase typed as the first confirm before a key is spent.
const String emergencyKeyPhrase = 'KEY';

/// Persisted emergency-key state for one contract.
///
/// [useEpochsMs] is the audit trail: one epoch per key spent.
class EmergencyKeyState {
  /// Creates a key state.
  const EmergencyKeyState({
    required this.contractId,
    required this.useEpochsMs,
    required this.keyUnlockUntilEpochMs,
  });

  /// Empty state for [contractId] (no key ever used).
  factory EmergencyKeyState.empty(String contractId) {
    return EmergencyKeyState(
      contractId: contractId,
      useEpochsMs: const <int>[],
      keyUnlockUntilEpochMs: 0,
    );
  }

  /// Decodes the native blob JSON; null on anything malformed.
  static EmergencyKeyState? tryParse(String? json) {
    if (json == null || json.isEmpty) {
      return null;
    }
    try {
      final Object? decoded = jsonDecode(json);
      if (decoded is! Map<Object?, Object?>) {
        return null;
      }
      final Object? contractId = decoded['contractId'];
      final Object? epochs = decoded['useEpochsMs'];
      final Object? unlockUntil = decoded['keyUnlockUntilEpochMs'];
      if (contractId is! String || epochs is! List<Object?>) {
        return null;
      }
      final List<int> parsed = <int>[
        for (final Object? epoch in epochs)
          if (epoch is num) epoch.toInt(),
      ]..sort();
      return EmergencyKeyState(
        contractId: contractId,
        useEpochsMs: List<int>.unmodifiable(parsed),
        keyUnlockUntilEpochMs: unlockUntil is num ? unlockUntil.toInt() : 0,
      );
    } on FormatException {
      return null;
    }
  }

  /// Contract this state belongs to; a new contract starts fresh.
  final String contractId;

  /// Epoch ms of every key spent, oldest first (audit trail).
  final List<int> useEpochsMs;

  /// Key-unlock end (epoch ms); 0/past = no key unlock live.
  final int keyUnlockUntilEpochMs;

  /// Total keys spent in this contract.
  int get keysUsed => useEpochsMs.length;

  /// Keys left for the 90 days.
  int get keysLeft {
    final int left = emergencyKeysTotal - keysUsed;
    return left < 0 ? 0 : left;
  }

  /// Whether a key unlock is live at [nowEpochMs].
  bool unlockActiveAt(int nowEpochMs) => keyUnlockUntilEpochMs > nowEpochMs;

  /// JSON for the native encrypted blob.
  String toJson() {
    return jsonEncode(<String, Object?>{
      'contractId': contractId,
      'keysUsed': keysUsed,
      'useEpochsMs': useEpochsMs,
      'keyUnlockUntilEpochMs': keyUnlockUntilEpochMs,
    });
  }
}

/// Unlock end for a key spent at [nowEpochMs] inside a lock that
/// ends at [lockEndEpochMs] (0 = no known end, e.g. a blocked app
/// or gaming cap): at most 30 minutes, never past the lock end.
int emergencyKeyUnlockUntil(int nowEpochMs, int lockEndEpochMs) {
  final int cap =
      nowEpochMs + emergencyKeyUnlockMinutes * Duration.millisecondsPerMinute;
  if (lockEndEpochMs > nowEpochMs && lockEndEpochMs < cap) {
    return lockEndEpochMs;
  }
  return cap;
}
