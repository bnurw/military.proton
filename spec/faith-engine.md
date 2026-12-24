# Faith/time engine conventions (FA-03, FA-04, FA-06, FA-07)

Implemented in Dart: `lib/domain/timezone.dart`,
`lib/domain/anchors.dart`. The backend TS engine
(`supabase/functions/_shared/anchors.ts`) is the reference for
seasonal and window semantics; where TS is degenerate (polar),
this document is the convention both sides must follow.

## FA-03 — IANA timezone offsets

`offsetMinutesFor(zoneId, utcInstant, {fallbackOffsetMinutes})`
and `isKnownZone(zoneId)` in `timezone.dart`. Rules: US/Canada
second Sunday of March 02:00 local standard → first Sunday of
November 02:00 local DST (New York/Toronto −5/−4, Chicago −6/−5,
Denver −7/−6, Los Angeles −8/−7); Europe last Sunday of March
01:00 UTC → last Sunday of October 01:00 UTC (London 0/+1,
Berlin/Paris +1/+2); Sydney first Sunday of October 02:00 +10 →
first Sunday of April 03:00 +11; Auckland last Sunday of
September 02:00 +12 → first Sunday of April 03:00 +13; fixed
Dhaka +6, Karachi +5, Kolkata +5:30, Dubai +4, Singapore +8,
UTC 0. Unknown zones use the caller-supplied fixed offset locked
at signing. `scheduleFor` evaluates the offset for the schedule
date (12:00 UTC that date), so anchors follow DST transitions
during the 90 days instead of drifting an hour.

## FA-04 — Seasonal calendar semantics

Matching the TS engine exactly:

- **Ramadan**: Suhoor/Iftar (required) exist only in Hijri month 9
  (arithmetic/civil calendar). The locked seasonal-observance flag
  neither creates them outside Ramadan nor is required inside it.
  The `ramadan` flag is calendar-derived only.
- **Lent**: the `lent` flag is computus-derived only (Ash
  Wednesday = Easter − 46d through Holy Saturday). The display
  Lent-fast anchor additionally requires the locked seasonal flag:
  the flag enables the observance, the calendar decides when.
  Never year-round.
- Hindu fast-break / Buddhist digital-fast display anchors remain
  gated by the locked seasonal flag alone, matching the backend
  `fasting` / `digitalFast` config flags.

## FA-06 — Polar and midnight convention

Chosen convention: **fixed 06:00–18:00**. When the sun does not
cross the horizon (polar day/night, e.g. Tromsø in June/December)
or the computed day length is degenerate, sunrise = 06:00,
sunset = 18:00, solar noon = 12:00, schedule flagged
`polar_fallback`, and twilight anchors use the angle/60-of-night
portion of the resulting 720-minute night (Fajr 18° → 02:24,
Isha 17° → 21:24 at the default angles). The nearest-latitude
alternative was rejected: it makes the locked rule depend on an
arbitrary substitute location, while the fixed convention is
deterministic and identical on every device.

Invariants everywhere, polar or not:

- No window or block ever has end ≤ start in absolute minutes.
- Sunset past midnight carries `sunsetDayOffset = 1`; absolute
  sunset is always after absolute sunrise.
- Anchors sort by absolute start minute. An Isha after midnight
  has `dayOffset = 1` and sorts after Maghrib, never first.
- Asr is guarded into (solar noon, sunset).

The TS engine currently emits degenerate polar windows
(end ≤ start); it must adopt this convention (follow-up outside
the Dart slice). Fixture cases `tromso-islam-polar-day` /
`tromso-islam-polar-night` encode the convention.

## FA-07 — Anchor window ends

Every anchor exposes `minuteOfDay` (start), `windowEndMinute`,
`windowEndDayOffset`, `windowDurationMinutes` and absolute
start/end minutes. Windows match the backend TS registry:
Suhoor Fajr−60→Fajr, Fajr→sunrise, Dhuhr +60, Jumu'ah +90,
Asr→sunset, Maghrib +45, Iftar +30, Isha +60, Brahma Muhurta
−96→−48 (48m), Morning Aarti +30, Evening Aarti −15→+15,
Morning/Evening Prayer +30, Sunrise Meditation +30, Sunset
Meditation −30→sunset; display anchors 30m (Sabbath rest and
digital fast 60m). Adapter lock windows must use start..window-end
instead of a flat invented lock duration.
