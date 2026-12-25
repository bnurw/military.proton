/// The one-way ratchet: validation that a candidate contract only ever
/// tightens the signed contract.
///
/// This is the client-side mirror of the authoritative backend check.
/// Both layers run the same rules; a mutation that weakens any rule is
/// rejected with every violation listed, never partially applied.
///
/// There is deliberately no API here — or anywhere in the app — to pause,
/// skip, reset, delete, or weaken a signed contract.
library;

import 'contract.dart';

/// Machine-readable reason a candidate contract was rejected.
enum RatchetViolationCode {
  /// Candidate is a different contract (id changed).
  contractIdChanged,

  /// Faith mode differs from the signed contract.
  faithModeChanged,

  /// The 90-day goal was edited.
  goalChanged,

  /// Start date moved (which would shift the whole 90-day period).
  startDateChanged,

  /// Timezone identifier changed.
  timezoneChanged,

  /// Timezone UTC offset changed.
  timezoneOffsetChanged,

  /// Latitude/longitude changed, which would shift solar anchors.
  locationChanged,

  /// Per-anchor offsets changed, which would shift anchor times.
  anchorOffsetsChanged,

  /// Deep-work blocks were moved, resized, added, or removed.
  deepWorkBlocksChanged,

  /// Emergency contacts invalid (over 2, duplicate, or bad number).
  /// Changing the numbers themselves is allowed: safety, not lock.
  emergencyContactsChanged,

  /// User whitelist apps changed after signing (locked at signing).
  whitelistAppsChanged,

  /// A previously blocked app is missing from the candidate.
  blockedAppRemoved,

  /// Daily gaming limit increased.
  gamingLimitIncreased,

  /// A previously categorised gaming app is missing from the candidate.
  gamingAppRemoved,

  /// Weekly gaming limit increased.
  gamingWeeklyLimitIncreased,

  /// Short-video blocking was switched off.
  shortVideoBlockDisabled,

  /// Scroll plan rank lowered (curious/oneReel/blockAll).
  scrollPlanWeakened,

  /// A previously blocked website is missing from the candidate.
  blockedWebsiteRemoved,

  /// Unlock task rank lowered (none/math/sentence).
  unlockTaskWeakened,

  /// Delay-to-open lowered, or a hard block turned into a delay.
  delayWeakened,

  /// Daily reels cap raised or removed.
  reelsDailyLimitIncreased,

  /// Social group daily minutes raised or removed.
  socialDailyLimitIncreased,

  /// Notification-block coverage shrank somewhere in the day.
  notificationCoverageReduced,

  /// My lock time coverage shrank somewhere in the day.
  customLockCoverageReduced,

  /// Strictness level decreased.
  strictnessReduced,

  /// Seasonal observance (Ramadan/fasting/Lent/digital fast) turned off.
  seasonalObservanceDisabled,

  /// Islamic calculation method or Asr shadow factor changed, which
  /// would shift prayer anchors.
  calculationMethodChanged,

  /// Version is not exactly `old.version + 1` (replay / stale client).
  versionNotMonotonic,
}

/// One specific way a candidate contract violates the ratchet.
class RatchetViolation {
  /// Creates a violation with a stable [code] and a human [message].
  const RatchetViolation(this.code, this.message);

  /// Machine-readable violation code.
  final RatchetViolationCode code;

  /// Human-readable explanation, safe to show in the UI.
  final String message;

  @override
  bool operator ==(Object other) {
    return other is RatchetViolation &&
        other.code == code &&
        other.message == message;
  }

  @override
  int get hashCode => Object.hash(code, message);

  @override
  String toString() => 'RatchetViolation(${code.name}: $message)';
}

/// Outcome of [validateTightening].
class RatchetResult {
  /// Creates a result from the full list of [violations] (empty = allowed).
  const RatchetResult(this.violations);

  /// Every violation found; empty when the tightening is legal.
  final List<RatchetViolation> violations;

  /// Whether the candidate may replace the signed contract.
  bool get isAllowed => violations.isEmpty;

  /// Whether the candidate was rejected.
  bool get isRejected => violations.isNotEmpty;

  /// All violation messages joined for display.
  String get summary {
    return violations
        .map((RatchetViolation violation) => violation.message)
        .join('\n');
  }

  @override
  String toString() {
    return isAllowed
        ? 'RatchetResult(allowed)'
        : 'RatchetResult(rejected: ${violations.length} violations)';
  }
}

/// Validates that [candidate] only tightens [signed].
///
/// Rules enforced (all violations are collected, not just the first):
///
/// * Identity is immutable: id, faith mode, goal, start date, timezone,
///   timezone offset, location, anchor offsets, and deep-work blocks
///   must be identical. Emergency contacts are the safety exception
///   (owner decision): numbers may change after signing, still max 2,
///   two different people, valid phone numbers.
/// * Blocked apps: candidate set must be a superset of the signed set.
/// * Gaming limits (daily and weekly): candidate must be less than or
///   equal to signed; the gaming-app set may only grow; short-video
///   blocking may switch on, never off.
/// * Notification blocking: every minute blocked under the signed
///   contract must still be blocked under the candidate (union coverage,
///   so windows may be merged or extended but never shrunk).
/// * Strictness: candidate must be greater than or equal to signed.
/// * Seasonal observance may switch on, never off.
/// * Version must be exactly `signed.version + 1`.
RatchetResult validateTightening(
  DisciplineContract signed,
  DisciplineContract candidate,
) {
  final List<RatchetViolation> violations = <RatchetViolation>[];

  void reject(RatchetViolationCode code, String message) {
    violations.add(RatchetViolation(code, message));
  }

  if (candidate.id != signed.id) {
    reject(
      RatchetViolationCode.contractIdChanged,
      'Contract id cannot change after signing.',
    );
  }
  if (candidate.faithMode != signed.faithMode) {
    reject(
      RatchetViolationCode.faithModeChanged,
      'Faith mode is locked for the 90-day contract.',
    );
  }
  if (candidate.goal != signed.goal) {
    reject(
      RatchetViolationCode.goalChanged,
      'The 90-day goal cannot be edited after signing.',
    );
  }
  if (candidate.startDate != signed.startDate) {
    reject(
      RatchetViolationCode.startDateChanged,
      'The contract start date cannot move.',
    );
  }
  if (candidate.timezoneId != signed.timezoneId) {
    reject(
      RatchetViolationCode.timezoneChanged,
      'Timezone is locked; travelling does not move your anchors.',
    );
  }
  if (candidate.timezoneOffsetMinutes != signed.timezoneOffsetMinutes) {
    reject(
      RatchetViolationCode.timezoneOffsetChanged,
      'Timezone offset is locked for the contract period.',
    );
  }
  if (candidate.latitude != signed.latitude ||
      candidate.longitude != signed.longitude) {
    reject(
      RatchetViolationCode.locationChanged,
      'Anchor location is locked; prayer/anchor times cannot be shifted '
      'by changing location.',
    );
  }
  if (!_intMapEquals(
    candidate.anchorOffsetsMinutes,
    signed.anchorOffsetsMinutes,
  )) {
    reject(
      RatchetViolationCode.anchorOffsetsChanged,
      'Anchor offsets are locked after signing.',
    );
  }
  if (!_deepWorkEquals(candidate.deepWorkBlocks, signed.deepWorkBlocks)) {
    reject(
      RatchetViolationCode.deepWorkBlocksChanged,
      'Deep-work blocks cannot be moved, resized, added, or removed.',
    );
  }
  // Safety exception (owner decision): emergency contact numbers
  // may change after signing. Still max 2 (constructor), two
  // different people, and each a valid phone number.
  final List<String> contactDigits = candidate.emergencyContacts
      .map((String c) => c.replaceAll(RegExp('[^0-9]'), ''))
      .toList();
  final bool contactsValid =
      candidate.emergencyContacts.length <= 2 &&
      contactDigits.toSet().length == contactDigits.length &&
      candidate.emergencyContacts.every(
        (String c) =>
            RegExp(r'^\+?[0-9][0-9 \-]{5,18}$').hasMatch(c.trim()) &&
            c.replaceAll(RegExp('[^0-9]'), '').length >= 7 &&
            c.replaceAll(RegExp('[^0-9]'), '').length <= 15,
      );
  if (!contactsValid) {
    reject(
      RatchetViolationCode.emergencyContactsChanged,
      'Emergency contacts: max 2, two different people, '
      'valid phone numbers.',
    );
  }

  final Set<String> removedApps = signed.blockedApps.difference(
    candidate.blockedApps,
  );
  if (removedApps.isNotEmpty) {
    final List<String> sorted = removedApps.toList()..sort();
    reject(
      RatchetViolationCode.blockedAppRemoved,
      'Blocked apps can never be removed during the contract: '
      '${sorted.join(', ')}.',
    );
  }

  if (candidate.gamingLimitMinutes > signed.gamingLimitMinutes) {
    reject(
      RatchetViolationCode.gamingLimitIncreased,
      'Gaming limit can only decrease '
      '(${signed.gamingLimitMinutes} -> '
      '${candidate.gamingLimitMinutes} min is not allowed).',
    );
  }

  final Set<String> removedGamingApps = signed.gamingApps.difference(
    candidate.gamingApps,
  );
  if (removedGamingApps.isNotEmpty) {
    final List<String> sorted = removedGamingApps.toList()..sort();
    reject(
      RatchetViolationCode.gamingAppRemoved,
      'Gaming apps can never be removed from the gaming cap during '
      'the contract: ${sorted.join(', ')}.',
    );
  }

  if (candidate.gamingWeeklyLimitMinutes > signed.gamingWeeklyLimitMinutes) {
    reject(
      RatchetViolationCode.gamingWeeklyLimitIncreased,
      'Weekly gaming limit can only decrease '
      '(${signed.gamingWeeklyLimitMinutes} -> '
      '${candidate.gamingWeeklyLimitMinutes} min is not allowed).',
    );
  }

  if (candidate.scrollPlan.rank < signed.scrollPlan.rank) {
    reject(
      RatchetViolationCode.scrollPlanWeakened,
      'Scroll plan can only get stricter: '
      '${signed.scrollPlan.label} -> ${candidate.scrollPlan.label} '
      'is not allowed.',
    );
  }
  final Set<String> removedWebsites = signed.blockedWebsites.difference(
    candidate.blockedWebsites,
  );
  if (removedWebsites.isNotEmpty) {
    final List<String> sorted = removedWebsites.toList()..sort();
    reject(
      RatchetViolationCode.blockedWebsiteRemoved,
      'Blocked websites can never be removed during the contract: '
      '${sorted.join(', ')}.',
    );
  }
  if (candidate.unlockTask.rank < signed.unlockTask.rank) {
    reject(
      RatchetViolationCode.unlockTaskWeakened,
      'Unlock task can only get harder: '
      '${signed.unlockTask.label} -> ${candidate.unlockTask.label} '
      'is not allowed.',
    );
  }
  // Delay-to-open: 0 is a hard block, so 0 -> positive weakens
  // even though the number rises. A signed delay may only rise;
  // lowering it (including back to 0 by number alone is a
  // tightening in effect, but the one-way rule keeps the plan
  // exactly as signed-or-longer, never re-chosen mid-contract).
  final bool delayWeakened =
      (signed.delaySeconds == 0 && candidate.delaySeconds != 0) ||
      (signed.delaySeconds > 0 &&
          candidate.delaySeconds < signed.delaySeconds);
  if (delayWeakened) {
    reject(
      RatchetViolationCode.delayWeakened,
      'Delay can only get longer: '
      '${delayLabel(signed.delaySeconds)} -> '
      '${delayLabel(candidate.delaySeconds)} is not allowed.',
    );
  }
  // 0 = no cap (infinity): setting a cap tightens, raising or
  // removing one weakens.
  if (signed.reelsDailyLimit > 0 &&
      (candidate.reelsDailyLimit == 0 ||
          candidate.reelsDailyLimit > signed.reelsDailyLimit)) {
    reject(
      RatchetViolationCode.reelsDailyLimitIncreased,
      'Daily reels limit can only decrease '
      '(${signed.reelsDailyLimit} -> '
      '${candidate.reelsDailyLimit == 0 ? 'no limit' : candidate.reelsDailyLimit} '
      'is not allowed).',
    );
  }
  if (signed.socialDailyLimitMinutes > 0 &&
      (candidate.socialDailyLimitMinutes == 0 ||
          candidate.socialDailyLimitMinutes > signed.socialDailyLimitMinutes)) {
    reject(
      RatchetViolationCode.socialDailyLimitIncreased,
      'Social daily limit can only decrease '
      '(${signed.socialDailyLimitMinutes} -> '
      '${candidate.socialDailyLimitMinutes == 0 ? 'no limit' : candidate.socialDailyLimitMinutes} '
      'min is not allowed).',
    );
  }
  if (signed.blockShortVideo && !candidate.blockShortVideo) {
    reject(
      RatchetViolationCode.shortVideoBlockDisabled,
      'Short-video blocking cannot be switched off once enabled.',
    );
  }

  final int? firstUncoveredMinute = _firstUncoveredMinute(signed, candidate);
  if (firstUncoveredMinute != null) {
    reject(
      RatchetViolationCode.notificationCoverageReduced,
      'Notification blocking cannot shrink; '
      '${formatMinute12(firstUncoveredMinute)} would become unblocked.',
    );
  }

  for (int minute = 0; minute < minutesPerDay; minute++) {
    if (signed.isCustomLockAt(minute) && !candidate.isCustomLockAt(minute)) {
      reject(
        RatchetViolationCode.customLockCoverageReduced,
        'My lock time can only grow; '
        '${formatMinute12(minute)} would become unlocked.',
      );
      break;
    }
  }

  if (candidate.whitelistApps.length != signed.whitelistApps.length ||
      !candidate.whitelistApps.containsAll(signed.whitelistApps)) {
    reject(
      RatchetViolationCode.whitelistAppsChanged,
      'Whitelisted apps are locked at signing and cannot change.',
    );
  }

  if (candidate.strictness < signed.strictness) {
    reject(
      RatchetViolationCode.strictnessReduced,
      'Strictness can only increase '
      '(${signed.strictness} -> ${candidate.strictness} is not allowed).',
    );
  }

  if (candidate.islamicMethod != signed.islamicMethod ||
      candidate.asrShadowFactor != signed.asrShadowFactor) {
    reject(
      RatchetViolationCode.calculationMethodChanged,
      'Calculation method and Asr shadow factor are locked; prayer '
      'anchors cannot be shifted after signing.',
    );
  }

  if (signed.seasonalObservance && !candidate.seasonalObservance) {
    reject(
      RatchetViolationCode.seasonalObservanceDisabled,
      'Seasonal observance cannot be switched off once enabled.',
    );
  }

  if (candidate.version != signed.version + 1) {
    reject(
      RatchetViolationCode.versionNotMonotonic,
      'Contract version must increase by exactly one '
      '(${signed.version} -> ${candidate.version} is not allowed).',
    );
  }

  return RatchetResult(List<RatchetViolation>.unmodifiable(violations));
}

/// Convenience predicate: whether [candidate] is a legal tightening of
/// [signed]. Prefer [validateTightening] when the reasons matter.
bool isLegalTightening(
  DisciplineContract signed,
  DisciplineContract candidate,
) {
  return validateTightening(signed, candidate).isAllowed;
}

/// Returns the first minute of day that is notification-blocked under
/// [signed] but not under [candidate], or `null` if coverage is intact.
///
/// Checking the union minute-by-minute (1440 iterations) is exact across
/// overnight windows and window merges, and cheap enough to run on every
/// mutation attempt.
int? _firstUncoveredMinute(
  DisciplineContract signed,
  DisciplineContract candidate,
) {
  for (int minute = 0; minute < minutesPerDay; minute++) {
    if (signed.isNotificationBlockedAt(minute) &&
        !candidate.isNotificationBlockedAt(minute)) {
      return minute;
    }
  }
  return null;
}

bool _intMapEquals(Map<String, int> a, Map<String, int> b) {
  if (a.length != b.length) {
    return false;
  }
  for (final MapEntry<String, int> entry in a.entries) {
    if (b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

bool _deepWorkEquals(List<DeepWorkBlock> a, List<DeepWorkBlock> b) {
  if (a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
