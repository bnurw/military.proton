/// IANA timezone offset engine (FA-03).
///
/// Zero-dependency, rule-based DST calculation for the zones the
/// contract can lock. The contract stores an IANA [zoneId] plus the
/// offset observed at signing; this engine recomputes the offset in
/// force on any later date, so anchor times no longer drift by an
/// hour when DST starts or ends after signing (the FA-03 defect:
/// a fixed signing-day offset used all 90 days).
///
/// Rules implemented (current civil rules, applied to every year —
/// historical rule changes before the contract era are out of scope):
///
/// * United States / Canada (`America/New_York`, `America/Chicago`,
///   `America/Denver`, `America/Los_Angeles`, `America/Toronto`):
///   DST from the second Sunday of March at 02:00 local standard
///   time to the first Sunday of November at 02:00 local DST.
/// * Europe (`Europe/London`, `Europe/Berlin`, `Europe/Paris`):
///   DST from the last Sunday of March at 01:00 UTC to the last
///   Sunday of October at 01:00 UTC.
/// * `Australia/Sydney`: DST (+11) from the first Sunday of October
///   at 02:00 local standard time to the first Sunday of April at
///   03:00 local DST (southern hemisphere: DST spans the new year).
/// * `Pacific/Auckland`: DST (+13) from the last Sunday of
///   September at 02:00 local standard time to the first Sunday of
///   April at 03:00 local DST.
/// * Fixed-offset zones: `Asia/Dhaka` (+06:00), `Asia/Karachi`
///   (+05:00), `Asia/Kolkata` (+05:30), `Asia/Dubai` (+04:00),
///   `Asia/Singapore` (+08:00), `UTC` / `Etc/UTC` (+00:00).
///
/// Unknown zones fall back to a caller-supplied fixed offset (the
/// offset locked at signing), never to a guessed zone.
library;

import 'iana_zones.dart';

/// One zone's standard/DST offsets and transition rule family.
class _ZoneRule {
  const _ZoneRule({
    required this.standardOffsetMinutes,
    required this.daylightOffsetMinutes,
    required this.family,
  });

  final int standardOffsetMinutes;
  final int daylightOffsetMinutes;
  final _RuleFamily family;
}

enum _RuleFamily { fixed, northAmerica, europe, sydney, auckland }

const Map<String, _ZoneRule> _zones = <String, _ZoneRule>{
  'America/New_York': _ZoneRule(
    standardOffsetMinutes: -300,
    daylightOffsetMinutes: -240,
    family: _RuleFamily.northAmerica,
  ),
  'America/Toronto': _ZoneRule(
    standardOffsetMinutes: -300,
    daylightOffsetMinutes: -240,
    family: _RuleFamily.northAmerica,
  ),
  'America/Chicago': _ZoneRule(
    standardOffsetMinutes: -360,
    daylightOffsetMinutes: -300,
    family: _RuleFamily.northAmerica,
  ),
  'America/Denver': _ZoneRule(
    standardOffsetMinutes: -420,
    daylightOffsetMinutes: -360,
    family: _RuleFamily.northAmerica,
  ),
  'America/Los_Angeles': _ZoneRule(
    standardOffsetMinutes: -480,
    daylightOffsetMinutes: -420,
    family: _RuleFamily.northAmerica,
  ),
  'Europe/London': _ZoneRule(
    standardOffsetMinutes: 0,
    daylightOffsetMinutes: 60,
    family: _RuleFamily.europe,
  ),
  'Europe/Berlin': _ZoneRule(
    standardOffsetMinutes: 60,
    daylightOffsetMinutes: 120,
    family: _RuleFamily.europe,
  ),
  'Europe/Paris': _ZoneRule(
    standardOffsetMinutes: 60,
    daylightOffsetMinutes: 120,
    family: _RuleFamily.europe,
  ),
  'Australia/Sydney': _ZoneRule(
    standardOffsetMinutes: 600,
    daylightOffsetMinutes: 660,
    family: _RuleFamily.sydney,
  ),
  'Pacific/Auckland': _ZoneRule(
    standardOffsetMinutes: 720,
    daylightOffsetMinutes: 780,
    family: _RuleFamily.auckland,
  ),
  'Asia/Dhaka': _ZoneRule(
    standardOffsetMinutes: 360,
    daylightOffsetMinutes: 360,
    family: _RuleFamily.fixed,
  ),
  'Asia/Karachi': _ZoneRule(
    standardOffsetMinutes: 300,
    daylightOffsetMinutes: 300,
    family: _RuleFamily.fixed,
  ),
  'Asia/Kolkata': _ZoneRule(
    standardOffsetMinutes: 330,
    daylightOffsetMinutes: 330,
    family: _RuleFamily.fixed,
  ),
  'Asia/Dubai': _ZoneRule(
    standardOffsetMinutes: 240,
    daylightOffsetMinutes: 240,
    family: _RuleFamily.fixed,
  ),
  'Asia/Singapore': _ZoneRule(
    standardOffsetMinutes: 480,
    daylightOffsetMinutes: 480,
    family: _RuleFamily.fixed,
  ),
  'UTC': _ZoneRule(
    standardOffsetMinutes: 0,
    daylightOffsetMinutes: 0,
    family: _RuleFamily.fixed,
  ),
  'Etc/UTC': _ZoneRule(
    standardOffsetMinutes: 0,
    daylightOffsetMinutes: 0,
    family: _RuleFamily.fixed,
  ),
};

/// Every zone id this engine knows, sorted.
List<String> get knownZoneIds {
  final List<String> ids = _zones.keys.toList()..sort();
  return List<String>.unmodifiable(ids);
}

/// Whether [zoneId] has a rule in this engine. Unknown zones use the
/// caller's fixed fallback offset in [offsetMinutesFor].
bool isKnownZone(String zoneId) => _zones.containsKey(zoneId.trim());

/// Whether [zoneId] is a real IANA zone name (full tzdata list),
/// even when this engine has no DST rule for it. Onboarding
/// rejects invented names like Mars/Olympus.
bool isValidIanaZone(String zoneId) => ianaZoneNames.contains(zoneId.trim());

/// UTC offset, in minutes, of [zoneId] at the UTC instant
/// [utcInstant]. For an unknown zone, returns
/// [fallbackOffsetMinutes] (the offset locked at signing) unchanged.
int offsetMinutesFor(
  String zoneId,
  DateTime utcInstant, {
  int fallbackOffsetMinutes = 0,
}) {
  final _ZoneRule? rule = _zones[zoneId.trim()];
  if (rule == null) {
    return fallbackOffsetMinutes;
  }
  final DateTime utc = utcInstant.toUtc();
  final bool daylight = switch (rule.family) {
    _RuleFamily.fixed => false,
    _RuleFamily.northAmerica => _northAmericaDaylight(rule, utc),
    _RuleFamily.europe => _europeDaylight(utc),
    _RuleFamily.sydney => _sydneyDaylight(rule, utc),
    _RuleFamily.auckland => _aucklandDaylight(rule, utc),
  };
  return daylight ? rule.daylightOffsetMinutes : rule.standardOffsetMinutes;
}

/// Offset in force for a contract-local calendar [date] in [zoneId],
/// evaluated at 12:00 UTC on that date. Noon UTC is after every
/// transition instant that falls on the local date for the zones
/// above (transitions occur in the small hours local time), so the
/// whole local day's anchors use the offset actually in force that
/// day, including on DST transition days themselves.
int offsetMinutesForLocalDate(
  String zoneId,
  DateTime date, {
  int fallbackOffsetMinutes = 0,
}) {
  return offsetMinutesFor(
    zoneId,
    DateTime.utc(date.year, date.month, date.day, 12),
    fallbackOffsetMinutes: fallbackOffsetMinutes,
  );
}

/// Day-of-month of the [occurrence]-th Sunday of [month] (1-based).
int _nthSunday(int year, int month, int occurrence) {
  final int firstWeekday = DateTime.utc(year, month).weekday;
  // DateTime.weekday: Monday 1 .. Sunday 7.
  final int firstSunday = 1 + (DateTime.sunday - firstWeekday) % 7;
  return firstSunday + 7 * (occurrence - 1);
}

/// Day-of-month of the last Sunday of [month].
int _lastSunday(int year, int month) {
  final int daysInMonth = DateTime.utc(year, month + 1, 0).day;
  final int lastWeekday = DateTime.utc(year, month, daysInMonth).weekday;
  return daysInMonth - (lastWeekday % 7);
}

bool _northAmericaDaylight(_ZoneRule rule, DateTime utc) {
  // Spring forward: second Sunday of March, 02:00 local standard.
  final DateTime start = DateTime.utc(
    utc.year,
    3,
    _nthSunday(utc.year, 3, 2),
    2,
  ).subtract(Duration(minutes: rule.standardOffsetMinutes));
  // Fall back: first Sunday of November, 02:00 local daylight.
  final DateTime end = DateTime.utc(
    utc.year,
    11,
    _nthSunday(utc.year, 11, 1),
    2,
  ).subtract(Duration(minutes: rule.daylightOffsetMinutes));
  return !utc.isBefore(start) && utc.isBefore(end);
}

bool _europeDaylight(DateTime utc) {
  final DateTime start = DateTime.utc(utc.year, 3, _lastSunday(utc.year, 3), 1);
  final DateTime end = DateTime.utc(utc.year, 10, _lastSunday(utc.year, 10), 1);
  return !utc.isBefore(start) && utc.isBefore(end);
}

/// Southern-hemisphere DST: the interval [start, end) wraps the new
/// year, so an instant is in DST when it is at/after this year's
/// start OR before this year's end.
bool _southernDaylight(DateTime utc, DateTime start, DateTime end) {
  return !utc.isBefore(start) || utc.isBefore(end);
}

bool _sydneyDaylight(_ZoneRule rule, DateTime utc) {
  // Start: first Sunday of October, 02:00 local standard (+10).
  final DateTime start = DateTime.utc(
    utc.year,
    10,
    _nthSunday(utc.year, 10, 1),
    2,
  ).subtract(Duration(minutes: rule.standardOffsetMinutes));
  // End: first Sunday of April, 03:00 local daylight (+11).
  final DateTime end = DateTime.utc(
    utc.year,
    4,
    _nthSunday(utc.year, 4, 1),
    3,
  ).subtract(Duration(minutes: rule.daylightOffsetMinutes));
  return _southernDaylight(utc, start, end);
}

bool _aucklandDaylight(_ZoneRule rule, DateTime utc) {
  // Start: last Sunday of September, 02:00 local standard (+12).
  final DateTime start = DateTime.utc(
    utc.year,
    9,
    _lastSunday(utc.year, 9),
    2,
  ).subtract(Duration(minutes: rule.standardOffsetMinutes));
  // End: first Sunday of April, 03:00 local daylight (+13).
  final DateTime end = DateTime.utc(
    utc.year,
    4,
    _nthSunday(utc.year, 4, 1),
    3,
  ).subtract(Duration(minutes: rule.daylightOffsetMinutes));
  return _southernDaylight(utc, start, end);
}
