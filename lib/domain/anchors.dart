/// Multi-faith anchor engine.
///
/// Anchors are the fixed daily points of the routine: prayers, aarti,
/// meditation, Sabbath, fasts. Their clock times move naturally with the
/// sun; what the contract locks is the *rule* (faith mode, location,
/// timezone offset, calculation angles, per-anchor offsets). This engine
/// deterministically recomputes each day's schedule from those locked
/// rules — the user has no input into the result after signing.
///
/// Solar events use the standard NOAA sunrise/sunset approximation
/// (fractional-year free, Almanac for Computers formulation), accurate
/// to roughly a minute at temperate latitudes. Islamic prayer times use
/// solar depression angles: Fajr at 18° below the horizon and Isha at
/// 17° by default (Muslim World League convention), Asr by the shadow
/// factor method (factor 1, Shafi'i/Maliki/Hanbali; factor 2 is Hanafi).
/// These are documented approximations, not a fatwa: users who need a
/// specific local timetable should choose offsets at onboarding, before
/// signing locks them.
///
/// All times are minutes of day in the contract timezone. The offset
/// for a date comes from the IANA rule engine in `timezone.dart`
/// (FA-03), falling back to the offset locked at signing for zones
/// without a rule — never a fixed signing-day offset in a DST zone.
///
/// Seasonal semantics (FA-04, matching the backend TS engine):
/// Ramadan anchors (Suhoor/Iftar) exist only in Hijri month 9 and
/// Lent only inside the computus Lent window; the locked
/// seasonal-observance flag enables the Lent fast anchor but never
/// creates Suhoor/Iftar/Lent outside their calendar season.
///
/// Polar convention (FA-06): when the sun does not cross the
/// horizon, sunrise/sunset are the fixed conventional 06:00/18:00
/// (solar noon 12:00) and the schedule is flagged `polar_fallback`.
/// Every anchor window satisfies end > start in absolute minutes;
/// anchors crossing midnight carry a day offset instead of wrapping
/// silently (Isha after midnight sorts after Maghrib, not first).
library;

import 'dart:math' as math;

import 'contract.dart';
import 'timezone.dart';

/// Kind of anchor, used for iconography-free calm labelling in the UI.
enum AnchorKind { prayer, meditation, worship, fast, rest, routine }

/// One fixed point in the daily routine.
class Anchor {
  /// Creates an anchor starting at [minuteOfDay].
  ///
  /// [minuteOfDay] may be an absolute minute outside `0..1439`
  /// (negative for the previous evening, `>= 1440` past midnight);
  /// it is normalised and the excess is carried in [dayOffset].
  /// [windowEndMinute], when given, is in the same absolute frame;
  /// otherwise the window ends [windowDurationMinutes] after the
  /// start. The window end is always strictly after the start
  /// (FA-06): a computed end at or before the start is replaced by
  /// start + [windowDurationMinutes].
  Anchor({
    required this.id,
    required this.name,
    required int minuteOfDay,
    required this.kind,
    this.note = '',
    this.isRequired = true,
    int dayOffset = 0,
    int? windowEndMinute,
    int windowDurationMinutes = 30,
  }) : minuteOfDay = normaliseMinute(minuteOfDay),
       dayOffset = dayOffset + _floorDiv(minuteOfDay, minutesPerDay),
       windowEndMinute = normaliseMinute(
         _windowEndAbsolute(
           minuteOfDay,
           dayOffset,
           windowEndMinute,
           windowDurationMinutes,
         ),
       ),
       windowEndDayOffset = _floorDiv(
         _windowEndAbsolute(
           minuteOfDay,
           dayOffset,
           windowEndMinute,
           windowDurationMinutes,
         ),
         minutesPerDay,
       ),
       windowDurationMinutes =
           _windowEndAbsolute(
             minuteOfDay,
             dayOffset,
             windowEndMinute,
             windowDurationMinutes,
           ) -
           (minuteOfDay + dayOffset * minutesPerDay);

  /// Stable identifier, e.g. `fajr`, `brahma_muhurta`, `sabbath`.
  /// Per-anchor contract offsets are keyed by this id.
  final String id;

  /// Display name, e.g. "Fajr".
  final String name;

  /// Start minute of day in the contract timezone, `0..1439`.
  final int minuteOfDay;

  /// Day offset of the start relative to the schedule date:
  /// 0 same day, 1 past midnight, -1 previous evening.
  final int dayOffset;

  /// Window end minute of day (exclusive), `0..1439` (FA-07: the
  /// adapter lock window is [minuteOfDay]..[windowEndMinute],
  /// matching the backend anchor windows of 30-90 minutes instead
  /// of an invented flat lock).
  final int windowEndMinute;

  /// Day offset of the window end relative to the schedule date.
  final int windowEndDayOffset;

  /// Window length in minutes; always positive.
  final int windowDurationMinutes;

  /// Category of the anchor.
  final AnchorKind kind;

  /// Optional short explanation shown under the anchor.
  final String note;

  /// Whether this anchor decides the streak day. Mirrors the backend
  /// registry (`is_required` in `daily_anchors`): required anchors are
  /// exactly the ones the server generates; extra routine anchors
  /// (sunrise marker, midday pause, Sabbath rest, ...) are display-only
  /// and never break a streak.
  final bool isRequired;

  /// Absolute start minute relative to schedule-date midnight.
  int get absoluteStartMinute => dayOffset * minutesPerDay + minuteOfDay;

  /// Absolute window-end minute; always > [absoluteStartMinute].
  int get absoluteEndMinute =>
      windowEndDayOffset * minutesPerDay + windowEndMinute;

  /// `HH:MM` rendering of [minuteOfDay].
  String get timeLabel => formatMinute12(minuteOfDay);

  /// `HH:MM` rendering of [windowEndMinute].
  String get windowEndLabel => formatMinute12(windowEndMinute);

  @override
  bool operator ==(Object other) {
    return other is Anchor &&
        other.id == id &&
        other.name == name &&
        other.minuteOfDay == minuteOfDay &&
        other.dayOffset == dayOffset &&
        other.windowEndMinute == windowEndMinute &&
        other.windowEndDayOffset == windowEndDayOffset &&
        other.windowDurationMinutes == windowDurationMinutes &&
        other.kind == kind &&
        other.note == note &&
        other.isRequired == isRequired;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    minuteOfDay,
    dayOffset,
    windowEndMinute,
    windowEndDayOffset,
    windowDurationMinutes,
    kind,
    note,
    isRequired,
  );

  @override
  String toString() => 'Anchor($id $timeLabel "$name")';
}

int _floorDiv(int value, int divisor) {
  final int quotient = value ~/ divisor;
  return (value % divisor != 0 && (value < 0) != (divisor < 0))
      ? quotient - 1
      : quotient;
}

int _windowEndAbsolute(
  int startMinute,
  int dayOffset,
  int? windowEndMinute,
  int windowDurationMinutes,
) {
  final int startAbsolute = startMinute + dayOffset * minutesPerDay;
  final int duration = windowDurationMinutes < 1 ? 1 : windowDurationMinutes;
  if (windowEndMinute == null) {
    return startAbsolute + duration;
  }
  final int endAbsolute = windowEndMinute + dayOffset * minutesPerDay;
  // FA-06 polar guard: never emit end <= start.
  return endAbsolute > startAbsolute ? endAbsolute : startAbsolute + duration;
}

/// The complete anchor schedule for one contract day.
class AnchorSchedule {
  /// Creates a schedule; [anchors] are sorted by minute of day.
  AnchorSchedule({
    required DateTime date,
    required List<Anchor> anchors,
    required Set<String> flags,
    required this.sunriseMinute,
    required this.sunsetMinute,
    required this.solarNoonMinute,
    this.sunriseDayOffset = 0,
    this.sunsetDayOffset = 0,
    this.solarNoonDayOffset = 0,
  }) : date = DateTime.utc(date.year, date.month, date.day),
       anchors = List<Anchor>.unmodifiable(
         List<Anchor>.of(anchors)..sort((Anchor a, Anchor b) {
           // FA-06: sort by absolute minute so an Isha past
           // midnight (dayOffset 1) stays after Maghrib instead
           // of wrapping to the front of the day.
           final int byTime = a.absoluteStartMinute.compareTo(
             b.absoluteStartMinute,
           );
           return byTime != 0 ? byTime : a.id.compareTo(b.id);
         }),
       ),
       flags = Set<String>.unmodifiable(flags);

  /// Contract-timezone calendar date (UTC date-only value).
  final DateTime date;

  /// Anchors sorted by time of day.
  final List<Anchor> anchors;

  /// Day flags such as `jumuah`, `ramadan`, `sabbath`, `lent`,
  /// `fasting`, `digital_fast`, `polar_fallback`.
  final Set<String> flags;

  /// Sunrise minute of day used by this schedule.
  final int sunriseMinute;

  /// Sunset minute of day used by this schedule.
  final int sunsetMinute;

  /// Solar noon minute of day used by this schedule.
  final int solarNoonMinute;

  /// Day offset of sunrise relative to [date] (usually 0).
  final int sunriseDayOffset;

  /// Day offset of sunset relative to [date]: 1 when sunset falls
  /// past midnight at extreme latitude, so absolute sunset is
  /// always after absolute sunrise (FA-06).
  final int sunsetDayOffset;

  /// Day offset of solar noon relative to [date] (usually 0).
  final int solarNoonDayOffset;

  /// Required anchors only, in schedule order. Their
  /// start..window-end spans are the adapter lock windows (FA-07).
  List<Anchor> get requiredAnchors => List<Anchor>.unmodifiable(
    anchors.where((Anchor anchor) => anchor.isRequired),
  );

  /// Finds an anchor by [id], or `null` if absent that day.
  Anchor? byId(String id) {
    for (final Anchor anchor in anchors) {
      if (anchor.id == id) {
        return anchor;
      }
    }
    return null;
  }

  /// The next anchor strictly after [minuteOfDay], wrapping to the first
  /// anchor of the day (tomorrow's first anchor is approximated by
  /// today's, which is sufficient for a calm "next" display).
  Anchor? nextAfter(int minuteOfDay) {
    final int minute = normaliseMinute(minuteOfDay);
    for (final Anchor anchor in anchors) {
      if (anchor.absoluteStartMinute > minute) {
        return anchor;
      }
    }
    return anchors.isEmpty ? null : anchors.first;
  }
}

/// Raw solar event minutes for one date/location.
class SolarTimes {
  /// Creates solar times from minute-of-day values.
  const SolarTimes({
    required this.sunriseMinute,
    required this.sunsetMinute,
    required this.solarNoonMinute,
    required this.usedPolarFallback,
    this.sunriseDayOffset = 0,
    this.sunsetDayOffset = 0,
    this.solarNoonDayOffset = 0,
  });

  /// Sunrise minute of day.
  final double sunriseMinute;

  /// Sunset minute of day.
  final double sunsetMinute;

  /// Solar noon minute of day.
  final double solarNoonMinute;

  /// True when the sun never crosses the horizon that day (polar day or
  /// night) and conventional fallback times were substituted.
  final bool usedPolarFallback;

  /// Day offset of [sunriseMinute] relative to the requested date.
  final int sunriseDayOffset;

  /// Day offset of [sunsetMinute]: 1 when sunset is past midnight.
  /// Absolute sunset is always after absolute sunrise (FA-06).
  final int sunsetDayOffset;

  /// Day offset of [solarNoonMinute] relative to the requested date.
  final int solarNoonDayOffset;

  /// Absolute sunrise minute relative to date midnight.
  int get absoluteSunriseMinute =>
      sunriseDayOffset * minutesPerDay + sunriseMinute.round();

  /// Absolute sunset minute; always > [absoluteSunriseMinute].
  int get absoluteSunsetMinute =>
      sunsetDayOffset * minutesPerDay + sunsetMinute.round();

  /// Absolute solar-noon minute relative to date midnight.
  int get absoluteSolarNoonMinute =>
      solarNoonDayOffset * minutesPerDay + solarNoonMinute.round();
}

/// Calculation parameters for the Islamic anchor set.
class IslamicParameters {
  /// Creates parameters; defaults follow the Muslim World League angles.
  const IslamicParameters({
    this.fajrAngleDegrees = 18,
    this.ishaAngleDegrees = 17,
    this.asrShadowFactor = 1,
  });

  /// Parameters from the locked contract rules — the single source.
  factory IslamicParameters.fromContract(DisciplineContract contract) {
    return IslamicParameters(
      fajrAngleDegrees: contract.islamicMethod.fajrAngleDegrees,
      ishaAngleDegrees: contract.islamicMethod.ishaAngleDegrees,
      asrShadowFactor: contract.asrShadowFactor,
    );
  }

  /// Solar depression angle for Fajr, degrees below horizon.
  final double fajrAngleDegrees;

  /// Solar depression angle for Isha, degrees below horizon.
  final double ishaAngleDegrees;

  /// Asr shadow factor: 1 (majority) or 2 (Hanafi).
  final int asrShadowFactor;
}

double _degToRad(double degrees) => degrees * math.pi / 180;
double _radToDeg(double radians) => radians * 180 / math.pi;

double _normaliseDegrees(double degrees) {
  double result = degrees % 360;
  if (result < 0) {
    result += 360;
  }
  return result;
}

int _dayOfYear(DateTime date) {
  final DateTime start = DateTime.utc(date.year);
  final DateTime day = DateTime.utc(date.year, date.month, date.day);
  return day.difference(start).inDays + 1;
}

/// Minute of day at which the sun crosses [zenithDegrees] in the morning
/// ([isSunrise] true) or evening, or `null` when it never crosses
/// (polar day/night for that zenith).
///
/// Almanac for Computers formulation, as published by NOAA:
/// mean anomaly -> true longitude -> right ascension -> declination ->
/// hour angle -> local time.
double? solarEventMinute({
  required DateTime date,
  required double latitude,
  required double longitude,
  required int timezoneOffsetMinutes,
  required double zenithDegrees,
  required bool isSunrise,
}) {
  final double? raw = _solarEventRawMinute(
    date: date,
    latitude: latitude,
    longitude: longitude,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    zenithDegrees: zenithDegrees,
    isSunrise: isSunrise,
  );
  if (raw == null) {
    return null;
  }
  double minute = raw % minutesPerDay;
  if (minute < 0) {
    minute += minutesPerDay;
  }
  return minute;
}

/// Raw solar-event minute relative to date midnight; may be negative
/// or >= 1440 when the event falls on an adjacent day (FA-06).
double? _solarEventRawMinute({
  required DateTime date,
  required double latitude,
  required double longitude,
  required int timezoneOffsetMinutes,
  required double zenithDegrees,
  required bool isSunrise,
}) {
  final int dayOfYear = _dayOfYear(date);
  final double lngHour = longitude / 15;
  final double approxTime = dayOfYear + (((isSunrise ? 6 : 18) - lngHour) / 24);

  final double meanAnomaly = (0.9856 * approxTime) - 3.289;
  final double trueLongitude = _normaliseDegrees(
    meanAnomaly +
        (1.916 * math.sin(_degToRad(meanAnomaly))) +
        (0.020 * math.sin(_degToRad(2 * meanAnomaly))) +
        282.634,
  );

  double rightAscension = _radToDeg(
    math.atan(0.91764 * math.tan(_degToRad(trueLongitude))),
  );
  rightAscension = _normaliseDegrees(rightAscension);
  // Move right ascension into the same quadrant as true longitude.
  rightAscension +=
      (trueLongitude / 90).floor() * 90 - (rightAscension / 90).floor() * 90;
  rightAscension /= 15; // hours

  final double sinDeclination = 0.39782 * math.sin(_degToRad(trueLongitude));
  final double cosDeclination = math.cos(math.asin(sinDeclination));

  final double cosHourAngle =
      (math.cos(_degToRad(zenithDegrees)) -
          (sinDeclination * math.sin(_degToRad(latitude)))) /
      (cosDeclination * math.cos(_degToRad(latitude)));
  if (cosHourAngle > 1 || cosHourAngle < -1) {
    return null; // Sun never reaches this zenith today.
  }

  double hourAngle = _radToDeg(math.acos(cosHourAngle));
  if (isSunrise) {
    hourAngle = 360 - hourAngle;
  }
  hourAngle /= 15; // hours

  final double localMeanTime =
      hourAngle + rightAscension - (0.06571 * approxTime) - 6.622;
  final double utcHours = localMeanTime - lngHour;
  final double localHours = utcHours + timezoneOffsetMinutes / 60;
  return localHours * 60;
}

/// Sunrise/sunset/solar-noon for a date and location.
///
/// The conventional sunrise/sunset zenith is 90.833° (geometric horizon
/// plus refraction and solar disc radius). At polar latitudes where the
/// sun does not cross the horizon, fallback times of 06:00/18:00 are
/// substituted and [SolarTimes.usedPolarFallback] is set, so the routine
/// remains deterministic instead of crashing or drifting. Absolute
/// sunset is always after absolute sunrise (day offsets carry any
/// past-midnight sunset).
SolarTimes solarTimes({
  required DateTime date,
  required double latitude,
  required double longitude,
  required int timezoneOffsetMinutes,
}) {
  const double horizonZenith = 90.833;
  final double? sunriseRaw = _solarEventRawMinute(
    date: date,
    latitude: latitude,
    longitude: longitude,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    zenithDegrees: horizonZenith,
    isSunrise: true,
  );
  final double? sunsetRaw = _solarEventRawMinute(
    date: date,
    latitude: latitude,
    longitude: longitude,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    zenithDegrees: horizonZenith,
    isSunrise: false,
  );
  // FA-06 polar convention: fixed 06:00/18:00 (noon 12:00) when the
  // sun never crosses the horizon, or when the computed day length
  // is degenerate. One convention everywhere, documented in
  // spec/deep-work.md companion spec/anchor-fixtures.json cases.
  const SolarTimes polarFallback = SolarTimes(
    sunriseMinute: 360,
    sunsetMinute: 1080,
    solarNoonMinute: 720,
    usedPolarFallback: true,
  );
  if (sunriseRaw == null || sunsetRaw == null) {
    return polarFallback;
  }
  // The raw solar formula wraps by whole days; bring sunrise into
  // [-06:00, 18:00) and sunset into (sunrise, sunrise + 24h] so a
  // past-midnight sunset carries a day offset instead of appearing
  // before sunrise (FA-06: no end < start).
  double sunrise = sunriseRaw;
  while (sunrise < -360) {
    sunrise += minutesPerDay;
  }
  while (sunrise >= 1080) {
    sunrise -= minutesPerDay;
  }
  double sunset = sunsetRaw;
  while (sunset <= sunrise) {
    sunset += minutesPerDay;
  }
  while (sunset > sunrise + minutesPerDay) {
    sunset -= minutesPerDay;
  }
  final double dayLength = sunset - sunrise;
  if (dayLength <= 0 || dayLength >= minutesPerDay) {
    return polarFallback;
  }
  final double noon = (sunrise + sunset) / 2;
  final int sunriseOffset = _floorDiv(sunrise.floor(), minutesPerDay);
  final int sunsetOffset = _floorDiv(sunset.floor(), minutesPerDay);
  final int noonOffset = _floorDiv(noon.floor(), minutesPerDay);
  return SolarTimes(
    sunriseMinute: sunrise - sunriseOffset * minutesPerDay,
    sunsetMinute: sunset - sunsetOffset * minutesPerDay,
    solarNoonMinute: noon - noonOffset * minutesPerDay,
    usedPolarFallback: false,
    sunriseDayOffset: sunriseOffset,
    sunsetDayOffset: sunsetOffset,
    solarNoonDayOffset: noonOffset,
  );
}

/// Approximate solar declination in degrees for [date]
/// (Cooper's formula, accurate to ~0.5°).
double solarDeclinationDegrees(DateTime date) {
  final int dayOfYear = _dayOfYear(date);
  return -23.44 * math.cos(_degToRad((360 / 365) * (dayOfYear + 10)));
}

/// Asr minute of day by the shadow-factor method, or `null` when the sun
/// never reaches the required altitude.
///
/// Asr begins when an object's shadow equals [shadowFactor] times its
/// height plus its noon shadow:
/// altitude = atan(1 / (factor + tan(|latitude - declination|))).
double? asrMinute({
  required DateTime date,
  required double latitude,
  required double longitude,
  required int timezoneOffsetMinutes,
  int shadowFactor = 1,
}) {
  final double declination = solarDeclinationDegrees(date);
  final double altitude = _radToDeg(
    math.atan(
      1 / (shadowFactor + math.tan(_degToRad((latitude - declination).abs()))),
    ),
  );
  final double? raw = _solarEventRawMinute(
    date: date,
    latitude: latitude,
    longitude: longitude,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    zenithDegrees: 90 - altitude,
    isSunrise: false,
  );
  if (raw == null) {
    return null;
  }
  double minute = raw % minutesPerDay;
  if (minute < 0) {
    minute += minutesPerDay;
  }
  return minute;
}

/// Raw Asr minute (may fall outside `0..1439`), or `null`.
double? _asrRawMinute({
  required DateTime date,
  required double latitude,
  required double longitude,
  required int timezoneOffsetMinutes,
  int shadowFactor = 1,
}) {
  final double declination = solarDeclinationDegrees(date);
  final double altitude = _radToDeg(
    math.atan(
      1 / (shadowFactor + math.tan(_degToRad((latitude - declination).abs()))),
    ),
  );
  return _solarEventRawMinute(
    date: date,
    latitude: latitude,
    longitude: longitude,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    zenithDegrees: 90 - altitude,
    isSunrise: false,
  );
}

/// Which computed solar instant an anchor definition is anchored to.
///
/// This is the single-foundation mechanism for faith modes: one shared
/// solar core computes these instants once per day, and each faith mode
/// is only a declarative list of [AnchorDefinition]s over them. Adding
/// or adjusting a faith mode means editing one table, never writing a
/// new engine.
enum AnchorSource { fajr, sunrise, solarNoon, asr, sunset, isha }

/// Condition under which an anchor definition applies on a given day.
enum AnchorCondition {
  always,

  /// Locked seasonal-observance flag only (Hindu fast break,
  /// Buddhist digital fast): display anchors whose season is the
  /// user's locked choice, matching the backend fasting/digitalFast
  /// config flags.
  seasonalOnly,

  /// Ramadan anchors (Suhoor/Iftar): Hijri month 9 only, exactly
  /// the backend TS rule. The seasonal flag never creates them
  /// outside Ramadan and is not required inside it (FA-04).
  ramadanOnly,

  /// Lent fast anchor: the locked seasonal flag enables the
  /// observance and the computus calendar decides when — present
  /// only inside Lent, never year-round (FA-04).
  lentSeasonal,
  fridayOnly,
  notFriday,
  sundayOnly,
}

/// One row of the anchor-definition registry.
class AnchorDefinition {
  /// Creates a definition row.
  const AnchorDefinition({
    required this.id,
    required this.name,
    required this.kind,
    required this.source,
    this.offsetMinutes = 0,
    this.condition = AnchorCondition.always,
    this.note = '',
    this.flagWhenPresent,
    this.fixedMinute,
    this.isRequired = true,
    this.windowEndSource,
    this.windowDurationMinutes = 30,
  });

  /// Stable anchor id; contract per-anchor offsets key on this.
  final String id;

  /// Display name.
  final String name;

  /// Anchor category.
  final AnchorKind kind;

  /// Solar instant this anchor is derived from.
  final AnchorSource source;

  /// Fixed offset from [source], e.g. Brahma Muhurta is sunrise − 96.
  final int offsetMinutes;

  /// Day condition for inclusion.
  final AnchorCondition condition;

  /// Short explanation shown under the anchor.
  final String note;

  /// Schedule flag added when this anchor is present, e.g. `jumuah`.
  final String? flagWhenPresent;

  /// Fixed clock minute for clock-locked anchors (Christian dawn/dusk
  /// prayer at 06:00 / 18:00, matching the backend registry). When set,
  /// [source] is ignored.
  final int? fixedMinute;

  /// Whether this anchor decides the streak day (backend `is_required`).
  final bool isRequired;

  /// Solar instant the anchor window ends at (FA-07), e.g. Fajr's
  /// window ends at sunrise and Asr's at sunset, matching the
  /// backend TS windows. Null means start + [windowDurationMinutes].
  final AnchorSource? windowEndSource;

  /// Window length when [windowEndSource] is null, and the fallback
  /// length if a computed window end would not be after the start.
  final int windowDurationMinutes;

  /// Whether this definition applies on [day] given the contract's
  /// seasonal-observance setting.
  bool appliesOn(DateTime day, {required bool seasonalObservance}) {
    switch (condition) {
      case AnchorCondition.always:
        return true;
      case AnchorCondition.seasonalOnly:
        return seasonalObservance;
      case AnchorCondition.ramadanOnly:
        return isRamadanDate(day);
      case AnchorCondition.lentSeasonal:
        return seasonalObservance && isLentDate(day);
      case AnchorCondition.fridayOnly:
        return day.weekday == DateTime.friday;
      case AnchorCondition.notFriday:
        return day.weekday != DateTime.friday;
      case AnchorCondition.sundayOnly:
        return day.weekday == DateTime.sunday;
    }
  }
}

/// THE anchor-definition registry: every faith mode's daily anchors as
/// data, over the one shared solar core.
///
/// Change a row here and onboarding previews, the Today timeline, streak
/// requirements, and native policy sync all see the same schedule —
/// nothing re-derives anchors anywhere else.
const Map<FaithMode, List<AnchorDefinition>> anchorRegistry =
    <FaithMode, List<AnchorDefinition>>{
      FaithMode.islam: <AnchorDefinition>[
        AnchorDefinition(
          id: 'suhoor',
          name: 'Suhoor',
          kind: AnchorKind.fast,
          source: AnchorSource.fajr,
          offsetMinutes: -60,
          condition: AnchorCondition.ramadanOnly,
          note: 'Pre-dawn meal ends at Fajr.',
          windowEndSource: AnchorSource.fajr,
          windowDurationMinutes: 60,
          flagWhenPresent: 'ramadan',
        ),
        AnchorDefinition(
          id: 'fajr',
          name: 'Fajr',
          kind: AnchorKind.prayer,
          source: AnchorSource.fajr,
          windowEndSource: AnchorSource.sunrise,
          windowDurationMinutes: 60,
        ),
        AnchorDefinition(
          id: 'sunrise',
          isRequired: false,
          name: 'Sunrise',
          kind: AnchorKind.routine,
          source: AnchorSource.sunrise,
        ),
        AnchorDefinition(
          id: 'dhuhr',
          name: 'Dhuhr',
          kind: AnchorKind.prayer,
          source: AnchorSource.solarNoon,
          condition: AnchorCondition.notFriday,
          windowDurationMinutes: 60,
        ),
        AnchorDefinition(
          id: 'jumuah',
          name: "Jumu'ah",
          kind: AnchorKind.prayer,
          source: AnchorSource.solarNoon,
          condition: AnchorCondition.fridayOnly,
          note: 'Friday congregational prayer replaces Dhuhr.',
          flagWhenPresent: 'jumuah',
          windowDurationMinutes: 90,
        ),
        AnchorDefinition(
          id: 'asr',
          name: 'Asr',
          kind: AnchorKind.prayer,
          source: AnchorSource.asr,
          windowEndSource: AnchorSource.sunset,
          windowDurationMinutes: 60,
        ),
        AnchorDefinition(
          id: 'iftar',
          name: 'Iftar',
          kind: AnchorKind.fast,
          source: AnchorSource.sunset,
          condition: AnchorCondition.ramadanOnly,
          note: 'Break the fast at Maghrib.',
          flagWhenPresent: 'ramadan',
        ),
        AnchorDefinition(
          id: 'maghrib',
          name: 'Maghrib',
          kind: AnchorKind.prayer,
          source: AnchorSource.sunset,
          windowDurationMinutes: 45,
        ),
        AnchorDefinition(
          id: 'isha',
          name: 'Isha',
          kind: AnchorKind.prayer,
          source: AnchorSource.isha,
          windowDurationMinutes: 60,
        ),
      ],
      FaithMode.hindu: <AnchorDefinition>[
        AnchorDefinition(
          id: 'brahma_muhurta',
          name: 'Brahma Muhurta',
          kind: AnchorKind.meditation,
          source: AnchorSource.sunrise,
          offsetMinutes: -96,
          note: 'Wake, bathe, meditate before sunrise.',
          windowDurationMinutes: 48,
        ),
        AnchorDefinition(
          id: 'morning_aarti',
          name: 'Morning Aarti / Puja',
          kind: AnchorKind.worship,
          source: AnchorSource.sunrise,
        ),
        AnchorDefinition(
          id: 'midday_pause',
          isRequired: false,
          name: 'Midday Pause',
          kind: AnchorKind.routine,
          source: AnchorSource.solarNoon,
        ),
        AnchorDefinition(
          id: 'evening_aarti',
          name: 'Evening Aarti / Puja',
          kind: AnchorKind.worship,
          source: AnchorSource.sunset,
          offsetMinutes: -15,
        ),
        AnchorDefinition(
          id: 'fast_break',
          isRequired: false,
          name: 'Fast Break',
          kind: AnchorKind.fast,
          source: AnchorSource.sunset,
          condition: AnchorCondition.seasonalOnly,
          note: 'Fasting mode: first meal after evening aarti.',
          flagWhenPresent: 'fasting',
        ),
      ],
      FaithMode.christian: <AnchorDefinition>[
        AnchorDefinition(
          id: 'morning_prayer',
          name: 'Morning Prayer',
          kind: AnchorKind.prayer,
          source: AnchorSource.sunrise,
          fixedMinute: 6 * 60,
        ),
        AnchorDefinition(
          id: 'sabbath',
          isRequired: false,
          name: 'Sabbath Rest',
          kind: AnchorKind.rest,
          source: AnchorSource.sunrise,
          condition: AnchorCondition.sundayOnly,
          note: 'Sunday: rest, worship, no deep-work pressure.',
          flagWhenPresent: 'sabbath',
          windowDurationMinutes: 60,
        ),
        AnchorDefinition(
          id: 'midday_prayer',
          isRequired: false,
          name: 'Midday Prayer',
          kind: AnchorKind.prayer,
          source: AnchorSource.solarNoon,
        ),
        AnchorDefinition(
          id: 'lent_fast',
          isRequired: false,
          name: 'Lent Fast',
          kind: AnchorKind.fast,
          source: AnchorSource.solarNoon,
          condition: AnchorCondition.lentSeasonal,
          note: 'Lent mode: fasting discipline at midday.',
          flagWhenPresent: 'lent',
        ),
        AnchorDefinition(
          id: 'evening_prayer',
          name: 'Evening Prayer',
          kind: AnchorKind.prayer,
          source: AnchorSource.sunset,
          fixedMinute: 18 * 60,
        ),
      ],
      FaithMode.buddhistUniversal: <AnchorDefinition>[
        AnchorDefinition(
          id: 'sunrise_meditation',
          name: 'Sunrise Meditation',
          kind: AnchorKind.meditation,
          source: AnchorSource.sunrise,
        ),
        AnchorDefinition(
          id: 'midday_mindfulness',
          isRequired: false,
          name: 'Midday Mindfulness',
          kind: AnchorKind.meditation,
          source: AnchorSource.solarNoon,
        ),
        AnchorDefinition(
          id: 'sunset_meditation',
          name: 'Sunset Meditation',
          kind: AnchorKind.meditation,
          source: AnchorSource.sunset,
          offsetMinutes: -30,
        ),
        AnchorDefinition(
          id: 'digital_fast',
          isRequired: false,
          name: 'Digital Fast Begins',
          kind: AnchorKind.fast,
          source: AnchorSource.sunset,
          condition: AnchorCondition.seasonalOnly,
          note: 'No devices from sunset until sunrise.',
          flagWhenPresent: 'digital_fast',
          windowDurationMinutes: 60,
        ),
      ],
    };

/// Hijri month (1..12) of a Gregorian [date] by the arithmetic (civil)
/// Islamic calendar — the same deterministic rule the backend locks in
/// (ICU `islamic` calendar). It can differ by a day from local
/// moon-sighting announcements; the contract states the rule plainly.
int hijriMonth(DateTime date) {
  final int jdn = _julianDayNumber(date.year, date.month, date.day);
  final int days = jdn - 1948440; // days since 1 Muharram 1 AH (civil)
  final int year = (30 * days + 10646) ~/ 10631;
  final int daysBeforeYear = (year - 1) * 354 + (3 + 11 * year) ~/ 30;
  int remaining = days - daysBeforeYear;
  int month = 1;
  while (month < 12) {
    final int length = month.isOdd ? 30 : 29;
    if (remaining < length) {
      break;
    }
    remaining -= length;
    month++;
  }
  return month;
}

int _julianDayNumber(int year, int month, int day) {
  final int a = (14 - month) ~/ 12;
  final int y = year + 4800 - a;
  final int m = month + 12 * a - 3;
  return day +
      (153 * m + 2) ~/ 5 +
      365 * y +
      y ~/ 4 -
      y ~/ 100 +
      y ~/ 400 -
      32045;
}

/// Whether [date] falls in Ramadan (Hijri month 9).
bool isRamadanDate(DateTime date) => hijriMonth(date) == 9;

/// Easter Sunday of [year] by the Gregorian computus.
DateTime easterSunday(int year) {
  final int a = year % 19;
  final int b = year ~/ 100;
  final int c = year % 100;
  final int d = b ~/ 4;
  final int e = b % 4;
  final int f = (b + 8) ~/ 25;
  final int g = (b - f + 1) ~/ 3;
  final int h = (19 * a + b - d - g + 15) % 30;
  final int i = c ~/ 4;
  final int k = c % 4;
  final int l = (32 + 2 * e + 2 * i - h - k) % 7;
  final int mm = (a + 11 * h + 22 * l) ~/ 451;
  final int month = (h + l - 7 * mm + 114) ~/ 31;
  final int day = ((h + l - 7 * mm + 114) % 31) + 1;
  return DateTime.utc(year, month, day);
}

/// Whether [date] falls in Lent (Ash Wednesday through Holy Saturday).
bool isLentDate(DateTime date) {
  final DateTime day = DateTime.utc(date.year, date.month, date.day);
  for (final int year in <int>[day.year - 1, day.year, day.year + 1]) {
    final DateTime easter = easterSunday(year);
    final DateTime start = easter.subtract(const Duration(days: 46));
    final DateTime end = easter.subtract(const Duration(days: 1));
    if (!day.isBefore(start) && !day.isAfter(end)) {
      return true;
    }
  }
  return false;
}

/// Builds the anchor schedule for [contract] on [date] by evaluating the
/// [anchorRegistry] rows for the contract's faith mode over the shared
/// solar core.
///
/// Per-anchor offsets locked in the contract are applied last, so the
/// displayed time is always
/// `solar source + definition offset + signed contract offset`.
AnchorSchedule scheduleFor(
  DisciplineContract contract,
  DateTime date, {
  IslamicParameters? islamicParameters,
}) {
  final IslamicParameters parameters =
      islamicParameters ?? IslamicParameters.fromContract(contract);
  final DateTime day = DateTime.utc(date.year, date.month, date.day);
  // FA-03: offset in force on this date in the locked IANA zone;
  // the signing-day offset is only the fallback for unknown zones.
  final int offsetMinutes = offsetMinutesForLocalDate(
    contract.timezoneId,
    day,
    fallbackOffsetMinutes: contract.timezoneOffsetMinutes,
  );
  final SolarTimes solar = solarTimes(
    date: day,
    latitude: contract.latitude,
    longitude: contract.longitude,
    timezoneOffsetMinutes: offsetMinutes,
  );
  // Absolute minutes relative to date midnight (FA-06): sunset past
  // midnight is > 1440, never a small minute before sunrise.
  final int sunrise = solar.absoluteSunriseMinute;
  final int sunset = solar.absoluteSunsetMinute;
  final int noon = solar.absoluteSolarNoonMinute;

  final double? fajrRaw = _solarEventRawMinute(
    date: day,
    latitude: contract.latitude,
    longitude: contract.longitude,
    timezoneOffsetMinutes: offsetMinutes,
    zenithDegrees: 90 + parameters.fajrAngleDegrees,
    isSunrise: true,
  );
  final double? ishaRaw = _solarEventRawMinute(
    date: day,
    latitude: contract.latitude,
    longitude: contract.longitude,
    timezoneOffsetMinutes: offsetMinutes,
    zenithDegrees: 90 + parameters.ishaAngleDegrees,
    isSunrise: false,
  );
  final double? asrRaw = _asrRawMinute(
    date: day,
    latitude: contract.latitude,
    longitude: contract.longitude,
    timezoneOffsetMinutes: offsetMinutes,
    shadowFactor: parameters.asrShadowFactor,
  );
  // High-latitude fallback: when twilight never reaches the angle,
  // Fajr/Isha fall back to a fixed portion of the night (the common
  // angle-based portion rule), keeping times deterministic. In the
  // polar fallback day (06:00-18:00) the night is 720 minutes.
  final int nightMinutes = minutesPerDay - (sunset - sunrise);
  // Raw twilight/Asr minutes wrap by whole days too; adjust each
  // into the window around its solar reference before use.
  double? fajrAdjusted = fajrRaw;
  while (fajrAdjusted != null && fajrAdjusted > sunrise) {
    fajrAdjusted -= minutesPerDay;
  }
  while (fajrAdjusted != null && fajrAdjusted <= sunrise - minutesPerDay) {
    fajrAdjusted += minutesPerDay;
  }
  double? ishaAdjusted = ishaRaw;
  while (ishaAdjusted != null && ishaAdjusted < sunset) {
    ishaAdjusted += minutesPerDay;
  }
  while (ishaAdjusted != null && ishaAdjusted >= sunset + minutesPerDay) {
    ishaAdjusted -= minutesPerDay;
  }
  double? asrAdjusted = asrRaw;
  while (asrAdjusted != null && asrAdjusted <= noon - minutesPerDay ~/ 2) {
    asrAdjusted += minutesPerDay;
  }
  while (asrAdjusted != null && asrAdjusted > noon + minutesPerDay ~/ 2) {
    asrAdjusted -= minutesPerDay;
  }
  int fajr =
      fajrAdjusted?.round() ??
      sunrise - (nightMinutes * parameters.fajrAngleDegrees / 60).round();
  if (solar.usedPolarFallback || fajr >= sunrise) {
    fajr = sunrise - (nightMinutes * parameters.fajrAngleDegrees / 60).round();
  }
  int isha =
      ishaAdjusted?.round() ??
      sunset + (nightMinutes * parameters.ishaAngleDegrees / 60).round();
  if (solar.usedPolarFallback || isha <= sunset) {
    isha = sunset + (nightMinutes * parameters.ishaAngleDegrees / 60).round();
  }
  int asr = asrAdjusted?.round() ?? (noon + sunset) ~/ 2;
  if (solar.usedPolarFallback || asr <= noon || asr >= sunset) {
    // Polar/degenerate guard: Asr sits between noon and sunset.
    asr = (noon + sunset) ~/ 2;
  }

  final Map<AnchorSource, int> sourceMinutes = <AnchorSource, int>{
    AnchorSource.fajr: fajr,
    AnchorSource.sunrise: sunrise,
    AnchorSource.solarNoon: noon,
    AnchorSource.asr: asr,
    AnchorSource.sunset: sunset,
    AnchorSource.isha: isha,
  };

  final Set<String> flags = <String>{};
  if (solar.usedPolarFallback) {
    flags.add('polar_fallback');
  }
  // Seasonal flags mirror the backend `seasonal_mode` derivation
  // (FA-04): Ramadan and Lent/Sabbath are calendar-derived only;
  // fasting/digital-fast come from the locked seasonal choice.
  switch (contract.faithMode) {
    case FaithMode.islam:
      if (isRamadanDate(day)) {
        flags.add('ramadan');
      }
      if (day.weekday == DateTime.friday) {
        flags.add('jumuah');
      }
    case FaithMode.hindu:
      if (contract.seasonalObservance) {
        flags.add('fasting');
      }
    case FaithMode.christian:
      if (day.weekday == DateTime.sunday) {
        flags.add('sabbath');
      }
      if (isLentDate(day)) {
        flags.add('lent');
      }
    case FaithMode.buddhistUniversal:
      if (contract.seasonalObservance) {
        flags.add('digital_fast');
      }
  }
  final List<Anchor> anchors = <Anchor>[];
  final List<AnchorDefinition> definitions =
      anchorRegistry[contract.faithMode] ?? const <AnchorDefinition>[];
  for (final AnchorDefinition definition in definitions) {
    if (!definition.appliesOn(
      day,
      seasonalObservance: contract.seasonalObservance,
    )) {
      continue;
    }
    final String? flag = definition.flagWhenPresent;
    if (flag != null) {
      flags.add(flag);
    }
    final int contractOffset =
        contract.anchorOffsetsMinutes[definition.id] ?? 0;
    final int startAbsolute =
        (definition.fixedMinute ?? sourceMinutes[definition.source]!) +
        definition.offsetMinutes +
        contractOffset;
    final AnchorSource? endSource = definition.windowEndSource;
    anchors.add(
      Anchor(
        id: definition.id,
        name: definition.name,
        minuteOfDay: startAbsolute,
        kind: definition.kind,
        note: definition.note,
        isRequired: definition.isRequired,
        windowEndMinute: endSource == null
            ? null
            : sourceMinutes[endSource]! + contractOffset,
        windowDurationMinutes: definition.windowDurationMinutes,
      ),
    );
  }

  return AnchorSchedule(
    date: day,
    anchors: anchors,
    flags: flags,
    sunriseMinute: normaliseMinute(sunrise),
    sunsetMinute: normaliseMinute(sunset),
    solarNoonMinute: normaliseMinute(noon),
    sunriseDayOffset: _floorDiv(sunrise, minutesPerDay),
    sunsetDayOffset: _floorDiv(sunset, minutesPerDay),
    solarNoonDayOffset: _floorDiv(noon, minutesPerDay),
  );
}
