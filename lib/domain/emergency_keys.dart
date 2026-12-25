/// Emergency key system (Nur): a strictly limited way out of a
/// lock session, never a general unlock.
///
/// Rules, one source of truth for Dart (native mirrors in
/// `EmergencyKeys.kt`):
/// * 3 keys for the whole 90-day contract (Nur). No refill.
/// * Using a key cancels only the current lock session: it
///   stays open until that lock would have ended. No timer.
///   The next lock is normal.
/// * At most one key per week (Nur): 7 days must pass between
///   key uses, so all 3 can never be spent in one day or week.
/// * Prayer/anchor lock can never be opened with a key (Nur):
///   "It's prayer time. You cannot open this lock." Keys work
///   only on custom, deep-work and blocked-app locks.
/// * Emergency calls/contacts are always free and never use a key.
/// * Use requires a strict double confirm (type KEY, then press
///   and hold), so an accidental tap can never spend a key.
/// * Display (Nur): "You have X keys left" for the 90 days.
library;

import 'dart:convert';

/// Keys for the whole 90-day contract. No refill (Nur).
const int emergencyKeysTotal = 3;

/// Minimum gap between two key uses: 7 days (Nur).
const int emergencyKeyCooldownDays = 7;

/// Phrase typed as the first confirm before a key is spent.
const String emergencyKeyPhrase = 'KEY';

/// Sentence task (unlockTask=sentence): typed exactly.
/// Mirrored in ShieldActivity.
const String unlockTaskSentence =
    'I am breaking my own lock and I accept the cost';

/// Math task (unlockTask=math): harder with each key spent.
/// Returns (question, answer). Deterministic per seed so the
/// page and shield agree on difficulty, not on the numbers.
(String, int) unlockMathProblem(int keysUsed, int seed) {
  final int level = keysUsed.clamp(0, 2);
  final int a = 12 + (seed.abs() % (20 + level * 30));
  final int b = 3 + (seed.abs() ~/ 7 % (6 + level * 6));
  final int c = 5 + (seed.abs() ~/ 13 % 40);
  return ('$a x $b + $c = ?', a * b + c);
}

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

  /// When the next key may be spent (epoch ms); 0 = available
  /// now. One key per week, so this is 7 days after the last use.
  int get nextKeyAvailableEpochMs {
    if (useEpochsMs.isEmpty) {
      return 0;
    }
    return useEpochsMs.last +
        emergencyKeyCooldownDays * Duration.millisecondsPerDay;
  }

  /// Whether a key may be spent at [nowEpochMs] (cooldown over).
  bool keyAvailableAt(int nowEpochMs) =>
      keysLeft > 0 && nextKeyAvailableEpochMs <= nowEpochMs;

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
/// ends at [lockEndEpochMs]: the whole session is cancelled, so
/// the unlock runs until that lock would have ended. Returns 0
/// when the session end is unknown (blocked app / gaming cap);
/// native then uses the end of the contract day.
int emergencyKeyUnlockUntil(int nowEpochMs, int lockEndEpochMs) {
  return lockEndEpochMs > nowEpochMs ? lockEndEpochMs : 0;
}

/// Plain date for "Next key available ..." wording, e.g.
/// `31 Dec 2026`. Local date of [epochMs].
String formatKeyDate(int epochMs) {
  const List<String> months = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final DateTime date = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}
