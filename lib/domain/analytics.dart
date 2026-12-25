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

/// Whether [entry] counts toward the gaming total. With [packages]
/// (the contract's gaming apps) membership decides, matching the
/// native cap exactly. Without it, the native gaming flag decides —
/// that flag also covers Android game-category apps the user never
/// put under the cap, so cap meters and metrics must pass
/// [packages] or they read higher than enforcement.
bool _countsAsGaming(UsageEntry entry, Set<String>? packages) {
  if (packages == null) {
    return entry.isGaming;
  }
  return packages.contains(entry.packageName.trim().toLowerCase());
}

/// Total gaming minutes today across [entries].
int gamingMinutesToday(List<UsageEntry> entries, {Set<String>? packages}) {
  return entries
      .where((UsageEntry entry) => _countsAsGaming(entry, packages))
      .fold(0, (int sum, UsageEntry entry) => sum + entry.minutesToday);
}

/// Total gaming minutes this week across [entries].
int gamingMinutesWeek(List<UsageEntry> entries, {Set<String>? packages}) {
  return entries
      .where((UsageEntry entry) => _countsAsGaming(entry, packages))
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

/// One recorded day of per-app usage minutes (Nur: graph shows as
/// many days as record exists). Source is the Android system usage
/// log (UsageStats, last 50 days) merged with locally stored
/// snapshots; never invented for days with no record.
class UsageHistoryDay {
  /// Creates a history day. [date] is contract-local `yyyy-mm-dd`.
  const UsageHistoryDay({required this.date, required this.minutesByPackage});

  /// Decodes one stored day; null when malformed.
  static UsageHistoryDay? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final Object? date = raw['date'];
    final Object? minutes = raw['minutes'];
    if (date is! String || minutes is! Map) return null;
    return UsageHistoryDay(
      date: date,
      minutesByPackage: <String, int>{
        for (final MapEntry<Object?, Object?> e in minutes.entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
      },
    );
  }

  /// Contract-local date, `yyyy-mm-dd`.
  final String date;

  /// Foreground minutes that day, by package name.
  final Map<String, int> minutesByPackage;

  /// Total screen minutes recorded that day.
  int get totalMinutes =>
      minutesByPackage.values.fold(0, (int sum, int m) => sum + m);

  /// JSON shape stored in the encrypted usage-history blob.
  Map<String, Object?> toJson() => <String, Object?>{
    'date': date,
    'minutes': minutesByPackage,
  };
}

/// `yyyy-mm-dd` for [date] (contract-local fields as given).
String usageHistoryDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Merges today's snapshot into [history]: today's entry is replaced
/// with the latest reading, older days untouched, newest [keepDays]
/// kept (90 = the contract). Sorted oldest first.
List<UsageHistoryDay> mergeUsageSnapshot(
  List<UsageHistoryDay> history,
  DateTime today,
  List<UsageEntry> entries, {
  int keepDays = 90,
}) {
  final String key = usageHistoryDateKey(today);
  final List<UsageHistoryDay> merged = <UsageHistoryDay>[
    for (final UsageHistoryDay day in history)
      if (day.date != key) day,
    UsageHistoryDay(
      date: key,
      minutesByPackage: <String, int>{
        for (final UsageEntry entry in entries)
          if (entry.packageName.isNotEmpty)
            entry.packageName: entry.minutesToday,
      },
    ),
  ]..sort((UsageHistoryDay a, UsageHistoryDay b) => a.date.compareTo(b.date));
  if (merged.length > keepDays) {
    return merged.sublist(merged.length - keepDays);
  }
  return merged;
}

/// One bar of a range graph: a calendar day and its minutes.
/// [minutes] null = no record that day (honest empty bar).
typedef UsageDayBar = ({DateTime date, int? minutes});

/// Last [rangeDays] calendar days ending [today], oldest first.
/// [packageName] null = total screen time; otherwise that app only.
List<UsageDayBar> usageRangeSeries(
  List<UsageHistoryDay> history,
  DateTime today,
  int rangeDays, {
  String? packageName,
}) {
  final Map<String, UsageHistoryDay> byDate = <String, UsageHistoryDay>{
    for (final UsageHistoryDay day in history) day.date: day,
  };
  final DateTime end = DateTime(today.year, today.month, today.day);
  return <UsageDayBar>[
    for (int back = rangeDays - 1; back >= 0; back--)
      () {
        final DateTime date = end.subtract(Duration(days: back));
        final UsageHistoryDay? day = byDate[usageHistoryDateKey(date)];
        return (
          date: date,
          minutes: day == null
              ? null
              : packageName == null
              ? day.totalMinutes
              : day.minutesByPackage[packageName] ?? 0,
        );
      }(),
  ];
}

/// Merges [systemDays] (Android UsageStats log) over [stored]
/// snapshots: the system log wins for any date it covers, stored
/// days outside its reach are kept. Sorted oldest first, newest
/// [keepDays] kept.
List<UsageHistoryDay> mergeUsageHistoryDays(
  List<UsageHistoryDay> stored,
  List<UsageHistoryDay> systemDays, {
  int keepDays = 90,
}) {
  final Map<String, UsageHistoryDay> byDate = <String, UsageHistoryDay>{
    for (final UsageHistoryDay day in stored) day.date: day,
    for (final UsageHistoryDay day in systemDays) day.date: day,
  };
  final List<UsageHistoryDay> merged = byDate.values.toList()
    ..sort((UsageHistoryDay a, UsageHistoryDay b) => a.date.compareTo(b.date));
  if (merged.length > keepDays) {
    return merged.sublist(merged.length - keepDays);
  }
  return merged;
}

/// Smart groups (Nur): apps grouped by average daily use over the
/// recorded history. Needs at least 3 recorded days with data —
/// fewer than that makes bad groups, so [ready] is false and the
/// UI says to check back. Original grouping, real records only.
class SmartGroup {
  const SmartGroup({
    required this.title,
    required this.subtitle,
    required this.apps,
  });
  final String title;
  final String subtitle;

  /// (package, average minutes per recorded day), heaviest first.
  final List<({String packageName, int avgMinutes})> apps;
}

class SmartGroups {
  const SmartGroups({required this.daysRecorded, required this.groups});
  final int daysRecorded;
  final List<SmartGroup> groups;
  bool get ready => daysRecorded >= 3;
}

SmartGroups smartGroups(List<UsageHistoryDay> history) {
  final List<UsageHistoryDay> days = history
      .where((UsageHistoryDay d) => d.totalMinutes > 0)
      .toList();
  if (days.length < 3) {
    return SmartGroups(daysRecorded: days.length, groups: const <SmartGroup>[]);
  }
  final Map<String, int> totals = <String, int>{};
  for (final UsageHistoryDay day in days) {
    day.minutesByPackage.forEach((String pkg, int minutes) {
      if (minutes > 0) totals[pkg] = (totals[pkg] ?? 0) + minutes;
    });
  }
  final List<({String packageName, int avgMinutes})> apps =
      <({String packageName, int avgMinutes})>[
        for (final MapEntry<String, int> e in totals.entries)
          (packageName: e.key, avgMinutes: (e.value / days.length).round()),
      ]..sort((a, b) => b.avgMinutes.compareTo(a.avgMinutes));
  List<({String packageName, int avgMinutes})> pick(bool Function(int) test) =>
      apps.where((a) => test(a.avgMinutes)).toList();
  return SmartGroups(
    daysRecorded: days.length,
    groups: <SmartGroup>[
      SmartGroup(
        title: 'Heavy',
        subtitle: 'An hour or more a day on average',
        apps: pick((int m) => m >= 60),
      ),
      SmartGroup(
        title: 'Regular',
        subtitle: '15 minutes to an hour a day',
        apps: pick((int m) => m >= 15 && m < 60),
      ),
      SmartGroup(
        title: 'Light',
        subtitle: 'Under 15 minutes a day',
        apps: pick((int m) => m < 15),
      ),
    ].where((SmartGroup g) => g.apps.isNotEmpty).toList(),
  );
}
