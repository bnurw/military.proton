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
/// All times are minutes of day in the contract timezone.
library;

import 'dart:math' as math;

import 'contract.dart';

/// Kind of anchor, used for iconography-free calm labelling in the UI.
enum AnchorKind {
  prayer,
  meditation,
  worship,
  fast,
  rest,
  routine,
}

/// One fixed point in the daily routine.
class Anchor {
  /// Creates an anchor at [minuteOfDay] (normalised to `0..1439`).
  Anchor({
    required this.id,
    required this.name,
    required int minuteOfDay,
    required this.kind,
    this.note = '',
    this.isRequired = true,
  }) : minuteOfDay = normaliseMinute(minuteOfDay);

  /// Stable identifier, e.g. `fajr`, `brahma_muhurta`, `sabbath`.
  /// Per-anchor contract offsets are keyed by this id.
  final String id;

  /// Display name, e.g. "Fajr".
  final String name;

  /// Minute of day in the contract timezone, `0..1439`.
  final int minuteOfDay;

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

  /// `HH:MM` rendering of [minuteOfDay].
  String get timeLabel => formatMinute(minuteOfDay);

  @override
  bool operator ==(Object other) {
    return other is Anchor &&
        other.id == id &&
        other.name == name &&
        other.minuteOfDay == minuteOfDay &&
        other.kind == kind &&
        other.note == note &&
        other.isRequired == isRequired;
  }

  @override
  int get hashCode =>
      Object.hash(id, name, minuteOfDay, kind, note, isRequired);

  @override
  String toString() => 'Anchor($id $timeLabel "$name")';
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
  })  : date = DateTime.utc(date.year, date.month, date.day),
        anchors = List<Anchor>.unmodifiable(
          List<Anchor>.of(anchors)
            ..sort(
              (Anchor a, Anchor b) => a.minuteOfDay.compareTo(b.minuteOfDay),
            ),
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
      if (anchor.minuteOfDay > minute) {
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
}

/// Calculation parameters for the Islamic anchor set.
class IslamicParameters {
  /// Creates parameters; defaults follow the Muslim World League angles.
  const IslamicParameters({
    this.fajrAngleDegrees = 18,
    this.ishaAngleDegrees = 17,
    this.asrShadowFactor = 1,
  });

  /// Solar depression angle for Fajr, degrees below horizon.
  final double fajrAngleDegrees;

  /// Solar depression angle for Isha, degrees below horizon.
  final double ishaAngleDegrees;

  /// Asr shadow factor: 1 (majority) or 2 (Hanafi).
  final int asrShadowFactor;

  /// Parameters from the locked contract rules — the single source.
  factory IslamicParameters.fromContract(DisciplineContract contract) {
    return IslamicParameters(
      fajrAngleDegrees: contract.islamicMethod.fajrAngleDegrees,
      ishaAngleDegrees: contract.islamicMethod.ishaAngleDegrees,
      asrShadowFactor: contract.asrShadowFactor,
    );
  }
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
  final DateTime start = DateTime.utc(date.year, 1, 1);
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
  final int dayOfYear = _dayOfYear(date);
  final double lngHour = longitude / 15;
  final double approxTime =
      dayOfYear + (((isSunrise ? 6 : 18) - lngHour) / 24);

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
  double minute = (localHours * 60) % minutesPerDay;
  if (minute < 0) {
    minute += minutesPerDay;
  }
  return minute;
}

/// Sunrise/sunset/solar-noon for a date and location.
///
/// The conventional sunrise/sunset zenith is 90.833° (geometric horizon
/// plus refraction and solar disc radius). At polar latitudes where the
/// sun does not cross the horizon, fallback times of 06:00/18:00 are
/// substituted and [SolarTimes.usedPolarFallback] is set, so the routine
/// remains deterministic instead of crashing or drifting.
SolarTimes solarTimes({
  required DateTime date,
  required double latitude,
  required double longitude,
  required int timezoneOffsetMinutes,
}) {
  const double horizonZenith = 90.833;
  final double? sunrise = solarEventMinute(
    date: date,
    latitude: latitude,
    longitude: longitude,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    zenithDegrees: horizonZenith,
    isSunrise: true,
  );
  final double? sunset = solarEventMinute(
    date: date,
    latitude: latitude,
    longitude: longitude,
    timezoneOffsetMinutes: timezoneOffsetMinutes,
    zenithDegrees: horizonZenith,
    isSunrise: false,
  );
  if (sunrise == null || sunset == null) {
    return const SolarTimes(
      sunriseMinute: 360,
      sunsetMinute: 1080,
      solarNoonMinute: 720,
      usedPolarFallback: true,
    );
  }
  double noon = (sunrise + sunset) / 2;
  if (sunset < sunrise) {
    // Sunset wrapped past midnight (extreme latitude / offset): the
    // midpoint lies half a day away from the naive average.
    noon = (noon + minutesPerDay / 2) % minutesPerDay;
  }
  return SolarTimes(
    sunriseMinute: sunrise,
    sunsetMinute: sunset,
    solarNoonMinute: noon,
    usedPolarFallback: false,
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
      1 /
          (shadowFactor +
              math.tan(_degToRad((latitude - declination).abs()))),
    ),
  );
  return solarEventMinute(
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
enum AnchorSource {
  fajr,
  sunrise,
  solarNoon,
  asr,
  sunset,
  isha,
}

/// Condition under which an anchor definition applies on a given day.
enum AnchorCondition {
  always,
  seasonalOnly,

  /// Ramadan anchors: present automatically in Hijri month 9 (the
  /// backend rule), or whenever the user locked seasonal observance on.
  ramadanOrSeasonal,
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

  /// Whether this definition applies on [day] given the contract's
  /// seasonal-observance setting.
  bool appliesOn(DateTime day, {required bool seasonalObservance}) {
    switch (condition) {
      case AnchorCondition.always:
        return true;
      case AnchorCondition.seasonalOnly:
        return seasonalObservance;
      case AnchorCondition.ramadanOrSeasonal:
        return seasonalObservance || isRamadanDate(day);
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
      condition: AnchorCondition.ramadanOrSeasonal,
      note: 'Pre-dawn meal ends at Fajr.',
      flagWhenPresent: 'ramadan',
    ),
    AnchorDefinition(
      id: 'fajr',
      name: 'Fajr',
      kind: AnchorKind.prayer,
      source: AnchorSource.fajr,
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
    ),
    AnchorDefinition(
      id: 'jumuah',
      name: "Jumu'ah",
      kind: AnchorKind.prayer,
      source: AnchorSource.solarNoon,
      condition: AnchorCondition.fridayOnly,
      note: 'Friday congregational prayer replaces Dhuhr.',
      flagWhenPresent: 'jumuah',
    ),
    AnchorDefinition(
      id: 'asr',
      name: 'Asr',
      kind: AnchorKind.prayer,
      source: AnchorSource.asr,
    ),
    AnchorDefinition(
      id: 'iftar',
      name: 'Iftar',
      kind: AnchorKind.fast,
      source: AnchorSource.sunset,
      condition: AnchorCondition.ramadanOrSeasonal,
      note: 'Break the fast at Maghrib.',
      flagWhenPresent: 'ramadan',
    ),
    AnchorDefinition(
      id: 'maghrib',
      name: 'Maghrib',
      kind: AnchorKind.prayer,
      source: AnchorSource.sunset,
    ),
    AnchorDefinition(
      id: 'isha',
      name: 'Isha',
      kind: AnchorKind.prayer,
      source: AnchorSource.isha,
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
      condition: AnchorCondition.seasonalOnly,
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
  final SolarTimes solar = solarTimes(
    date: day,
    latitude: contract.latitude,
    longitude: contract.longitude,
    timezoneOffsetMinutes: contract.timezoneOffsetMinutes,
  );
  final int sunrise = solar.sunriseMinute.round();
  final int sunset = solar.sunsetMinute.round();
  final int noon = solar.solarNoonMinute.round();

  final double? fajrRaw = solarEventMinute(
    date: day,
    latitude: contract.latitude,
    longitude: contract.longitude,
    timezoneOffsetMinutes: contract.timezoneOffsetMinutes,
    zenithDegrees: 90 + parameters.fajrAngleDegrees,
    isSunrise: true,
  );
  final double? ishaRaw = solarEventMinute(
    date: day,
    latitude: contract.latitude,
    longitude: contract.longitude,
    timezoneOffsetMinutes: contract.timezoneOffsetMinutes,
    zenithDegrees: 90 + parameters.ishaAngleDegrees,
    isSunrise: false,
  );
  final double? asrRaw = asrMinute(
    date: day,
    latitude: contract.latitude,
    longitude: contract.longitude,
    timezoneOffsetMinutes: contract.timezoneOffsetMinutes,
    shadowFactor: parameters.asrShadowFactor,
  );
  // High-latitude fallback: when twilight never reaches the angle,
  // Fajr/Isha fall back to a fixed portion of the night (the common
  // angle-based portion rule), keeping times deterministic.
  final int nightMinutes = (sunrise - sunset + minutesPerDay) % minutesPerDay;
  final int fajr = fajrRaw?.round() ??
      sunrise -
          (nightMinutes * parameters.fajrAngleDegrees / 60).round();
  final int isha = ishaRaw?.round() ??
      sunset +
          (nightMinutes * parameters.ishaAngleDegrees / 60).round();
  final int asr = asrRaw?.round() ?? (noon + sunset) ~/ 2;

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
  // Seasonal flags mirror the backend `seasonal_mode` derivation:
  // Ramadan and Lent/Sabbath are calendar-derived, fasting/digital-fast
  // come from the locked seasonal-observance choice.
  switch (contract.faithMode) {
    case FaithMode.islam:
      if (contract.seasonalObservance || isRamadanDate(day)) {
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
    anchors.add(
      Anchor(
        id: definition.id,
        name: definition.name,
        minuteOfDay: (definition.fixedMinute ??
                sourceMinutes[definition.source]!) +
            definition.offsetMinutes +
            (contract.anchorOffsetsMinutes[definition.id] ?? 0),
        kind: definition.kind,
        note: definition.note,
        isRequired: definition.isRequired,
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
  );
}
