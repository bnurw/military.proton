/// Server-date based streak evaluation.
///
/// A streak is a record, not a setting: once a day is missed, the break
/// is permanent history. There is no reset, repair, freeze, or skip API
/// in this library — by design, matching the one-way ratchet contract.
///
/// Dates are contract-timezone calendar dates represented as UTC
/// date-only [DateTime] values (see [dateOnly]). The authoritative
/// "today" comes from server time (see `time_guard.dart`), never from
/// the device clock alone.
library;

/// Outcome of a single contract day.
enum DayOutcome {
  /// All required anchors/blocks for the day were completed.
  completed,

  /// The day ended without completion. Permanent.
  missed,

  /// The day is still in progress (today, not yet completed).
  pending,
}

/// One day's record within the contract period.
class DayRecord {
  /// Creates a record for [date] (normalised to a UTC date).
  DayRecord({
    required DateTime date,
    required this.outcome,
    Set<String> completedAnchorIds = const <String>{},
  })  : date = dateOnly(date),
        completedAnchorIds = Set<String>.unmodifiable(completedAnchorIds);

  /// Decodes a record previously encoded with [toJson].
  factory DayRecord.fromJson(Map<String, Object?> json) {
    final Object? rawDate = json['date'];
    final Object? rawOutcome = json['outcome'];
    final Object? rawAnchors = json['completedAnchorIds'];
    if (rawDate is! String || rawOutcome is! String) {
      throw FormatException('Invalid day record: $json');
    }
    DayOutcome? outcome;
    for (final DayOutcome value in DayOutcome.values) {
      if (value.name == rawOutcome) {
        outcome = value;
        break;
      }
    }
    if (outcome == null) {
      throw FormatException('Unknown day outcome: $rawOutcome');
    }
    final Set<String> anchors = <String>{};
    if (rawAnchors is List<Object?>) {
      for (final Object? item in rawAnchors) {
        if (item is String) {
          anchors.add(item);
        }
      }
    }
    return DayRecord(
      date: DateTime.parse(rawDate),
      outcome: outcome,
      completedAnchorIds: anchors,
    );
  }

  /// Contract-timezone calendar date (UTC date-only value).
  final DateTime date;

  /// How the day ended (or [DayOutcome.pending] while in progress).
  final DayOutcome outcome;

  /// Ids of anchors completed that day, for audit display.
  final Set<String> completedAnchorIds;

  /// Encodes this record as JSON-compatible values.
  Map<String, Object?> toJson() {
    final List<String> sorted = completedAnchorIds.toList()..sort();
    return <String, Object?>{
      'date': date.toIso8601String(),
      'outcome': outcome.name,
      'completedAnchorIds': sorted,
    };
  }

  @override
  bool operator ==(Object other) {
    return other is DayRecord &&
        other.date == date &&
        other.outcome == outcome &&
        other.completedAnchorIds.length == completedAnchorIds.length &&
        other.completedAnchorIds.containsAll(completedAnchorIds);
  }

  @override
  int get hashCode {
    return Object.hash(
      date,
      outcome,
      Object.hashAllUnordered(completedAnchorIds),
    );
  }

  @override
  String toString() => 'DayRecord($date, ${outcome.name})';
}

/// Normalises [value] to a UTC date-only [DateTime].
DateTime dateOnly(DateTime value) {
  return DateTime.utc(value.year, value.month, value.day);
}

/// A permanent record of one broken streak.
class BrokenStreak {
  /// Creates a broken-streak record.
  const BrokenStreak({required this.brokenOn, required this.lengthDays});

  /// The missed date that broke the streak.
  final DateTime brokenOn;

  /// Length of the streak that was broken (may be 0 if the very first
  /// evaluated day was missed).
  final int lengthDays;

  @override
  bool operator ==(Object other) {
    return other is BrokenStreak &&
        other.brokenOn == brokenOn &&
        other.lengthDays == lengthDays;
  }

  @override
  int get hashCode => Object.hash(brokenOn, lengthDays);

  @override
  String toString() {
    return 'BrokenStreak(on $brokenOn, was $lengthDays days)';
  }
}

/// Evaluated streak state over a set of day records.
class StreakState {
  /// Creates a streak state. Prefer [evaluateStreak].
  const StreakState({
    required this.currentStreak,
    required this.longestStreak,
    required this.totalCompletedDays,
    required this.totalMissedDays,
    required this.brokenStreaks,
    required this.todayOutcome,
  });

  /// Consecutive completed days ending today (if completed) or yesterday
  /// (if today is still pending). Zero after a missed day.
  final int currentStreak;

  /// Longest run of consecutive completed days ever recorded.
  final int longestStreak;

  /// Total completed days in the evaluated range.
  final int totalCompletedDays;

  /// Total missed days in the evaluated range, including gap days with
  /// no record at all.
  final int totalMissedDays;

  /// Every broken streak, in chronological order. Permanent history:
  /// later completions never remove entries from this list.
  final List<BrokenStreak> brokenStreaks;

  /// Outcome recorded for today, or [DayOutcome.pending] if none yet.
  final DayOutcome todayOutcome;

  /// Whether the streak has ever been broken. Once true, always true.
  bool get hasBroken => brokenStreaks.isNotEmpty;

  @override
  String toString() {
    return 'StreakState(current $currentStreak, longest $longestStreak, '
        'completed $totalCompletedDays, missed $totalMissedDays, '
        'breaks ${brokenStreaks.length})';
  }
}

/// Evaluates the streak from [records] as of [today] (server date).
///
/// Semantics:
///
/// * Records may arrive in any order; duplicate dates are an error.
/// * Every calendar day from the earliest record up to yesterday is
///   evaluated. A day with no record counts as missed — silence is not
///   completion.
/// * A missed day ends the current run and appends a permanent
///   [BrokenStreak]. Nothing later removes it.
/// * Today counts toward the current streak only when recorded
///   [DayOutcome.completed]; a pending today neither extends nor breaks
///   the streak. A today recorded [DayOutcome.missed] (day already
///   closed by the server) breaks it immediately.
/// * Future-dated records are rejected: the server date is authoritative
///   and a manipulated device clock cannot pre-complete tomorrow.
StreakState evaluateStreak(List<DayRecord> records, DateTime today) {
  final DateTime todayDate = dateOnly(today);
  if (records.isEmpty) {
    return const StreakState(
      currentStreak: 0,
      longestStreak: 0,
      totalCompletedDays: 0,
      totalMissedDays: 0,
      brokenStreaks: <BrokenStreak>[],
      todayOutcome: DayOutcome.pending,
    );
  }

  final Map<DateTime, DayRecord> byDate = <DateTime, DayRecord>{};
  DateTime earliest = todayDate;
  for (final DayRecord record in records) {
    if (record.date.isAfter(todayDate)) {
      throw ArgumentError.value(
        record.date,
        'records',
        'future-dated records are not accepted; server date is '
            'authoritative',
      );
    }
    if (byDate.containsKey(record.date)) {
      throw ArgumentError.value(
        record.date,
        'records',
        'duplicate day record',
      );
    }
    byDate[record.date] = record;
    if (record.date.isBefore(earliest)) {
      earliest = record.date;
    }
  }

  int current = 0;
  int longest = 0;
  int completed = 0;
  int missed = 0;
  final List<BrokenStreak> breaks = <BrokenStreak>[];

  void applyMissed(DateTime date) {
    missed++;
    breaks.add(BrokenStreak(brokenOn: date, lengthDays: current));
    current = 0;
  }

  void applyCompleted() {
    completed++;
    current++;
    if (current > longest) {
      longest = current;
    }
  }

  DateTime cursor = earliest;
  while (cursor.isBefore(todayDate)) {
    final DayRecord? record = byDate[cursor];
    if (record != null && record.outcome == DayOutcome.completed) {
      applyCompleted();
    } else {
      // Explicitly missed, still pending after its day ended, or no
      // record at all: all are a miss. Pending is only valid for today.
      applyMissed(cursor);
    }
    cursor = cursor.add(const Duration(days: 1));
  }

  DayOutcome todayOutcome = DayOutcome.pending;
  final DayRecord? todayRecord = byDate[todayDate];
  if (todayRecord != null) {
    todayOutcome = todayRecord.outcome;
    switch (todayRecord.outcome) {
      case DayOutcome.completed:
        applyCompleted();
      case DayOutcome.missed:
        applyMissed(todayDate);
      case DayOutcome.pending:
        break;
    }
  }

  return StreakState(
    currentStreak: current,
    longestStreak: longest,
    totalCompletedDays: completed,
    totalMissedDays: missed,
    brokenStreaks: List<BrokenStreak>.unmodifiable(breaks),
    todayOutcome: todayOutcome,
  );
}
