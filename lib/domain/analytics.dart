/// Gaming / screen analytics and the weekly discipline scorecard.
///
/// Pure derivations over native usage data, day records, and bypass
/// events. Every number shown is computed from recorded data; when
/// there is no data the scorecard says so instead of inventing values.
library;

import 'contract.dart';
import 'streak.dart';
import 'time_guard.dart';

/// Foreground usage of one app, from the native usage-stats layer.
class UsageEntry {
  /// Creates a usage entry.
  const UsageEntry({
    required this.packageName,
    required this.minutesToday,
    required this.minutesWeek,
    required this.isGaming,
  });

  /// Decodes one entry of the native `getUsageBreakdown` payload.
  factory UsageEntry.fromMap(Map<Object?, Object?> map) {
    int minutes(String key) {
      final Object? value = map[key];
      return value is num ? value.toInt() : 0;
    }

    final Object? packageName = map['packageName'];
    return UsageEntry(
      packageName: packageName is String ? packageName : '',
      minutesToday: minutes('minutesToday'),
      minutesWeek: minutes('minutesWeek'),
      isGaming: map['isGaming'] == true,
    );
  }

  /// Android package name / iOS bundle id.
  final String packageName;

  /// Foreground minutes today.
  final int minutesToday;

  /// Foreground minutes in the current contract week.
  final int minutesWeek;

  /// Whether the native layer categorised this as gaming (mirrors the
  /// contract's gaming-app set).
  final bool isGaming;

  @override
  String toString() {
    return 'UsageEntry($packageName, today ${minutesToday}m, '
        'week ${minutesWeek}m, gaming $isGaming)';
  }
}

/// Total gaming minutes today across [entries].
int gamingMinutesToday(List<UsageEntry> entries) {
  return entries
      .where((UsageEntry entry) => entry.isGaming)
      .fold(0, (int sum, UsageEntry entry) => sum + entry.minutesToday);
}

/// Total gaming minutes this week across [entries].
int gamingMinutesWeek(List<UsageEntry> entries) {
  return entries
      .where((UsageEntry entry) => entry.isGaming)
      .fold(0, (int sum, UsageEntry entry) => sum + entry.minutesWeek);
}

/// The weekly discipline scorecard: consistency, bypass attempts, and
/// the weakest time window, honestly derived from recorded data.
class WeeklyScorecard {
  /// Creates a scorecard. Prefer [deriveWeeklyScorecard].
  const WeeklyScorecard({
    required this.weekNumber,
    required this.consistencyPct,
    required this.bypassAttempts,
    required this.weakestWindowLabel,
    required this.hasData,
  });

  /// 1-based contract week (days 1–7 = week 1, ...).
  final int weekNumber;

  /// Completed days as a percentage of elapsed days in the week, 0..100.
  final double consistencyPct;

  /// Bypass/tamper attempts recorded in the week.
  final int bypassAttempts;

  /// Two-hour window with the most missed anchors / bypass events,
  /// e.g. `22:00–00:00`, or null when there is nothing to derive from.
  final String? weakestWindowLabel;

  /// Whether any record exists for the week at all.
  final bool hasData;
}

/// Derives the scorecard for the contract week containing [today].
///
/// * Consistency: completed / elapsed days within the week (today
///   counts as elapsed only when completed or missed, not pending).
/// * Weakest window: missed required anchors (from [missedAnchorMinutes],
///   minute-of-day values the caller derives from schedules vs records)
///   plus bypass events, bucketed into two-hour windows; the fullest
///   bucket wins. No events means no weakest window — never invented.
WeeklyScorecard deriveWeeklyScorecard({
  required DisciplineContract contract,
  required List<DayRecord> records,
  required List<BypassAttempt> bypassAttempts,
  required List<int> missedAnchorMinutes,
  required DateTime today,
}) {
  final DateTime todayDate = dateOnly(today);
  final int? dayNumber = contract.dayNumberOn(todayDate);
  final int week = dayNumber == null ? 1 : ((dayNumber - 1) ~/ 7) + 1;
  final DateTime weekStart = contract.startDate.add(
    Duration(days: (week - 1) * 7),
  );
  final DateTime weekEnd = weekStart.add(const Duration(days: 7));

  int elapsed = 0;
  int completed = 0;
  for (final DayRecord record in records) {
    if (record.date.isBefore(weekStart) || !record.date.isBefore(weekEnd)) {
      continue;
    }
    if (record.outcome == DayOutcome.pending &&
        record.date.isAtSameMomentAs(todayDate)) {
      continue;
    }
    elapsed++;
    if (record.outcome == DayOutcome.completed) {
      completed++;
    }
  }
  // Past days in the week with no record are missed (elapsed, not
  // completed), matching the streak/grid semantics.
  DateTime cursor = weekStart;
  final Set<DateTime> recorded = <DateTime>{
    for (final DayRecord record in records) record.date,
  };
  while (cursor.isBefore(todayDate) && cursor.isBefore(weekEnd)) {
    if (!recorded.contains(cursor)) {
      elapsed++;
    }
    cursor = cursor.add(const Duration(days: 1));
  }

  final int weekBypass = bypassAttempts.where((BypassAttempt attempt) {
    final DateTime date = dateOnly(attempt.deviceUtc);
    return !date.isBefore(weekStart) && date.isBefore(weekEnd);
  }).length;

  final List<int> buckets = List<int>.filled(12, 0);
  for (final int minute in missedAnchorMinutes) {
    buckets[normaliseMinute(minute) ~/ 120]++;
  }
  for (final BypassAttempt attempt in bypassAttempts) {
    final DateTime date = dateOnly(attempt.deviceUtc);
    if (!date.isBefore(weekStart) && date.isBefore(weekEnd)) {
      buckets[attempt.deviceUtc.hour ~/ 2]++;
    }
  }
  int weakestBucket = -1;
  int weakestCount = 0;
  for (int i = 0; i < buckets.length; i++) {
    if (buckets[i] > weakestCount) {
      weakestCount = buckets[i];
      weakestBucket = i;
    }
  }

  return WeeklyScorecard(
    weekNumber: week,
    consistencyPct: elapsed == 0 ? 0 : completed * 100 / elapsed,
    bypassAttempts: weekBypass,
    weakestWindowLabel: weakestBucket < 0
        ? null
        : '${formatMinute12(weakestBucket * 120)}–'
              '${formatMinute12((weakestBucket + 1) * 120)}',
    hasData: elapsed > 0 || weekBypass > 0 || missedAnchorMinutes.isNotEmpty,
  );
}
