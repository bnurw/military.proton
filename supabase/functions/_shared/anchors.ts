// Military Proton — multi-faith anchor calculation service (pure, deterministic).
//
// SINGLE FOUNDATION: one solar core (NOAA fractional-year approximation)
// plus one per-faith definition registry. Every faith mode is a list of
// anchor definitions over the same solar events; there are no duplicated
// per-faith engines. The Dart client consumes the SAME golden fixtures
// (spec/anchor-fixtures.json) so client and server can never drift apart
// silently — change the math here, regenerate fixtures, both sides move.
//
// Determinism contract: same (faithMode, dateLocal, timezone, lat, lng,
// config) in -> byte-identical anchors out. No Date.now(), no randomness,
// no I/O. Anchor *clock times* move daily with the sun; what the contract
// locks is the rule (faith, method, location, timezone, offsets), and this
// function is that rule.
//
// Accuracy: NOAA solar approximation, typically within ~1-2 minutes of
// published prayer/sunrise tables at temperate latitudes. High-latitude
// fallback: when the sun never reaches a required depression angle
// (e.g. Fajr 18° in a London summer), the angle/60-of-night rule is used
// and the anchor is flagged `estimated: true`.
//
// UNIFIED SPEC (Wave 2, FA-04/05/06 — Dart engine must match exactly,
// golden cases in spec/anchor-fixtures.json):
// - Seasonal anchors are CALENDAR-derived: suhoor/iftar only in Ramadan
//   (Hijri month 9), lent_fast only in Lent + fasting locked, fast_break
//   only fasting locked, digital_fast only digital-fast locked. Seasonal
//   anchors are never required except suhoor/iftar in Ramadan.
// - Polar guard: sun never crosses horizon -> sunrise 06:00, sunset
//   18:00, solar noon 12:00 local, every anchor estimated=true, windows
//   always end>start (clamped to start+30 if degenerate).
// - Deep work (single algorithm): start=resolve(windowStartAnchor),
//   end=resolve(windowEndAnchor) wrapping +1440 only if end<start,
//   capped by dailyLimitMinutes, truncated at the next required anchor
//   start (collision guard), skipped if <15 usable minutes remain.
//   Equal start/end with no cap is invalid and skipped, never 24h.

export type FaithMode =
  | "islam"
  | "hinduism"
  | "christianity"
  | "buddhism"
  | "universal";

export type IslamMethod = "karachi" | "mwl";

export interface AnchorConfig {
  /** Islam calculation method chosen at signup. Default "karachi". */
  islamMethod?: IslamMethod;
  /** Asr shadow factor: 1 = Shafi'i/Maliki/Hanbali, 2 = Hanafi. Default 2. */
  asrFactor?: 1 | 2;
  /** Hindu fasting mode / universal digital fast, locked at signing. */
  fasting?: boolean;
  digitalFast?: boolean;
  /** Per-anchor minute offsets locked at signing, keyed by anchor name. */
  anchorOffsetsMinutes?: Record<string, number>;
}

export interface AnchorInput {
  faithMode: FaithMode;
  /** Contract-local calendar date, YYYY-MM-DD. */
  dateLocal: string;
  /** IANA timezone locked at signing, e.g. "Asia/Dhaka". */
  timezone: string;
  lat: number;
  lng: number;
  config?: AnchorConfig;
}

export interface DailyAnchor {
  anchorName: string;
  dateLocal: string;
  faithMode: FaithMode;
  /** ISO-8601 UTC instants; the database stores these verbatim. */
  startUtc: string;
  endUtc: string;
  /** Contract-local HH:MM renderings (display + fixtures). */
  startLocal: string;
  endLocal: string;
  /**
   * Seasonal mode in force for this anchor: "none" | "ramadan" | "jumuah" |
   * "ramadan+jumuah" | "sabbath" | "lent" | "sabbath+lent" | "fasting" |
   * "digital_fast".
   */
  seasonalMode: string;
  /** Required anchors decide the streak day; deep-work blocks are not. */
  isRequired: boolean;
  /** True when a high-latitude fallback produced the time. */
  estimated: boolean;
}

export interface DeepWorkRule {
  label: string;
  /**
   * Anchor reference: "fajr+45", "sunrise-10", "maghrib", "minute:540" or
   * "clock:09:00". This is exactly the locked_rules.window_start_anchor /
   * window_end_anchor encoding stored in Postgres.
   */
  windowStartAnchor: string;
  windowEndAnchor: string;
  /** Optional cap; block ends at start+cap if that is before the end anchor. */
  dailyLimitMinutes?: number | null;
}

// ---------------------------------------------------------------------------
// Solar core (the one and only implementation)
// ---------------------------------------------------------------------------

const DEG = Math.PI / 180;

interface SolarDay {
  /** True when polar fallback 06:00/18:00/12:00 was substituted. */
  polarFallback: boolean;
  /** Minutes after contract-local midnight; may fall outside 0..1439. */
  sunrise: number;
  sunset: number;
  solarNoon: number;
  /** Local minutes when the sun is `angle` degrees below the horizon. */
  depressionTime: (angleDeg: number, morning: boolean) => {
    minutes: number;
    estimated: boolean;
  };
  asrTime: (shadowFactor: 1 | 2) => { minutes: number; estimated: boolean };
}

function dayOfYear(y: number, m: number, d: number): number {
  return Math.floor(
    (Date.UTC(y, m - 1, d) - Date.UTC(y, 0, 0)) / 86_400_000,
  );
}

/** UTC offset (minutes) of `timezone` at the given UTC instant. */
export function timezoneOffsetMinutes(timezone: string, atUtc: Date): number {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: timezone,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  }).formatToParts(atUtc);
  const get = (t: string): number =>
    Number(parts.find((p) => p.type === t)?.value ?? "0");
  const asUtc = Date.UTC(
    get("year"),
    get("month") - 1,
    get("day"),
    get("hour"),
    get("minute"),
    get("second"),
  );
  return Math.round((asUtc - atUtc.getTime()) / 60_000);
}

function parseDateLocal(dateLocal: string): { y: number; m: number; d: number } {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(dateLocal);
  if (!match) throw new Error(`INVALID_DATE: ${dateLocal}`);
  return { y: Number(match[1]), m: Number(match[2]), d: Number(match[3]) };
}

/** Local minutes-after-midnight on dateLocal -> UTC instant (DST-aware). */
export function localMinutesToUtc(
  dateLocal: string,
  minutes: number,
  timezone: string,
): Date {
  const { y, m, d } = parseDateLocal(dateLocal);
  const naiveUtc = Date.UTC(y, m - 1, d) + minutes * 60_000;
  // Two passes: offset at the naive instant, then re-check at the result so
  // DST transition days resolve to the offset actually in force locally.
  let offset = timezoneOffsetMinutes(timezone, new Date(naiveUtc));
  let utc = naiveUtc - offset * 60_000;
  const refined = timezoneOffsetMinutes(timezone, new Date(utc));
  if (refined !== offset) {
    offset = refined;
    utc = naiveUtc - offset * 60_000;
  }
  return new Date(utc);
}

function formatLocal(minutes: number): string {
  const wrapped = ((Math.round(minutes) % 1440) + 1440) % 1440;
  const hh = String(Math.floor(wrapped / 60)).padStart(2, "0");
  const mm = String(wrapped % 60).padStart(2, "0");
  return `${hh}:${mm}`;
}

function solarDay(input: AnchorInput): SolarDay {
  const { y, m, d } = parseDateLocal(input.dateLocal);
  const doy = dayOfYear(y, m, d);
  // Fractional year (radians), evaluated at local noon.
  const gamma = (2 * Math.PI / 365) * (doy - 1);
  const eqTimeMin = 229.18 * (0.000075 + 0.001868 * Math.cos(gamma) -
    0.032077 * Math.sin(gamma) - 0.014615 * Math.cos(2 * gamma) -
    0.040849 * Math.sin(2 * gamma));
  const declRad = 0.006918 - 0.399912 * Math.cos(gamma) +
    0.070257 * Math.sin(gamma) - 0.006758 * Math.cos(2 * gamma) +
    0.000907 * Math.sin(2 * gamma) - 0.002697 * Math.cos(3 * gamma) +
    0.00148 * Math.sin(3 * gamma);
  const latRad = input.lat * DEG;
  const offset = timezoneOffsetMinutes(
    input.timezone,
    new Date(Date.UTC(y, m - 1, d, 12)),
  );
  // Solar noon in contract-local minutes.
  const solarNoon = 720 - 4 * input.lng - eqTimeMin + offset;

  const hourAngleMinutes = (
    zenithDeg: number,
  ): { minutes: number; estimated: boolean } => {
    const cosH = (Math.cos(zenithDeg * DEG) /
      (Math.cos(latRad) * Math.cos(declRad))) -
      Math.tan(latRad) * Math.tan(declRad);
    if (cosH < -1 || cosH > 1) {
      // Sun never crosses this zenith today (polar/high-latitude). Caller
      // applies the portion-of-night fallback.
      return { minutes: Number.NaN, estimated: true };
    }
    return { minutes: 4 * (Math.acos(cosH) / DEG), estimated: false };
  };

  const sunHa = hourAngleMinutes(90.833);
  // FA-06 polar guard (unified with Dart): sun never crosses the horizon
  // -> fixed conventional day 06:00/18:00, noon 12:00, all estimated.
  const polarFallback = Number.isNaN(sunHa.minutes);
  const halfDay = polarFallback ? 360 : sunHa.minutes;
  const sunrise = polarFallback ? 360 : solarNoon - halfDay;
  const sunset = polarFallback ? 1080 : solarNoon + halfDay;
  const noon = polarFallback ? 720 : solarNoon;
  const nightMinutes = 1440 - (sunset - sunrise);

  return {
    polarFallback,
    sunrise,
    sunset,
    solarNoon: noon,
    depressionTime(angleDeg, morning) {
      const ha = hourAngleMinutes(90 + angleDeg);
      if (!polarFallback && !Number.isNaN(ha.minutes)) {
        return {
          minutes: morning ? noon - ha.minutes : noon + ha.minutes,
          estimated: false,
        };
      }
      // Angle/60-of-night rule (standard high-latitude fallback).
      const portion = (angleDeg / 60) * nightMinutes;
      return {
        minutes: morning ? sunrise - portion : sunset + portion,
        estimated: true,
      };
    },
    asrTime(shadowFactor) {
      const altitudeRad = Math.atan(
        1 / (shadowFactor + Math.tan(Math.abs(latRad - declRad))),
      );
      const ha = hourAngleMinutes(90 - altitudeRad / DEG);
      if (polarFallback || Number.isNaN(ha.minutes)) {
        return { minutes: noon + halfDay / 2, estimated: true };
      }
      return { minutes: noon + ha.minutes, estimated: false };
    },
  };
}

// ---------------------------------------------------------------------------
// Seasonal calendars
// ---------------------------------------------------------------------------

/**
 * Hijri month via the platform Islamic calendar (Intl). Note: ICU's
 * "islamic" calendar is the arithmetic/civil variant in most runtimes and
 * can differ by a day from local moon-sighting announcements; the contract
 * locks this deterministic rule at signing and the docs say so plainly.
 */
export function hijriMonth(dateLocal: string, timezone: string): number {
  const noonUtc = localMinutesToUtc(dateLocal, 720, timezone);
  const parts = new Intl.DateTimeFormat("en-u-ca-islamic", {
    timeZone: timezone,
    month: "numeric",
  }).formatToParts(noonUtc);
  return Number(parts.find((p) => p.type === "month")?.value ?? "0");
}

export function isRamadan(dateLocal: string, timezone: string): boolean {
  return hijriMonth(dateLocal, timezone) === 9;
}

/** Gregorian computus (Anonymous algorithm) -> Easter Sunday date. */
export function easterSunday(year: number): string {
  const a = year % 19;
  const b = Math.floor(year / 100);
  const c = year % 100;
  const d = Math.floor(b / 4);
  const e = b % 4;
  const f = Math.floor((b + 8) / 25);
  const g = Math.floor((b - f + 1) / 3);
  const h = (19 * a + b - d - g + 15) % 30;
  const i = Math.floor(c / 4);
  const k = c % 4;
  const l = (32 + 2 * e + 2 * i - h - k) % 7;
  const mm = Math.floor((a + 11 * h + 22 * l) / 451);
  const month = Math.floor((h + l - 7 * mm + 114) / 31);
  const day = ((h + l - 7 * mm + 114) % 31) + 1;
  return `${year}-${String(month).padStart(2, "0")}-${
    String(day).padStart(2, "0")
  }`;
}

function addDays(dateLocal: string, days: number): string {
  const { y, m, d } = parseDateLocal(dateLocal);
  const t = new Date(Date.UTC(y, m - 1, d + days));
  return t.toISOString().slice(0, 10);
}

/** Lent: Ash Wednesday (Easter - 46d) through Holy Saturday (Easter - 1d). */
export function isLent(dateLocal: string): boolean {
  const { y } = parseDateLocal(dateLocal);
  for (const year of [y - 1, y, y + 1]) {
    const easter = easterSunday(year);
    if (dateLocal >= addDays(easter, -46) && dateLocal <= addDays(easter, -1)) {
      return true;
    }
  }
  return false;
}

function weekday(dateLocal: string): number {
  const { y, m, d } = parseDateLocal(dateLocal);
  return new Date(Date.UTC(y, m - 1, d)).getUTCDay(); // 0 Sun .. 6 Sat
}

// ---------------------------------------------------------------------------
// Per-faith anchor registry (definitions over the one solar core)
// ---------------------------------------------------------------------------

interface AnchorDef {
  name: string;
  /** Default true; seasonal display anchors are not streak-deciding. */
  isRequired?: boolean;
  /** [startLocalMinutes, endLocalMinutes, estimated] */
  window: (s: SolarDay, input: AnchorInput) => [number, number, boolean];
  seasonalMode: (input: AnchorInput) => string;
  /** Present only on some days (Ramadan, Friday, ...). */
  applies?: (input: AnchorInput) => boolean;
}

const ISLAM_METHODS: Record<IslamMethod, { fajrAngle: number; ishaAngle: number }> = {
  karachi: { fajrAngle: 18, ishaAngle: 18 },
  mwl: { fajrAngle: 18, ishaAngle: 17 },
};

function islamSeasonal(input: AnchorInput): string {
  const ramadan = isRamadan(input.dateLocal, input.timezone);
  const friday = weekday(input.dateLocal) === 5;
  if (ramadan && friday) return "ramadan+jumuah";
  if (ramadan) return "ramadan";
  if (friday) return "jumuah";
  return "none";
}

const REGISTRY: Record<FaithMode, AnchorDef[]> = {
  islam: [
    {
      name: "suhoor",
      applies: (i) => isRamadan(i.dateLocal, i.timezone),
      seasonalMode: islamSeasonal,
      window: (s, i) => {
        const fajr = s.depressionTime(
          ISLAM_METHODS[i.config?.islamMethod ?? "karachi"].fajrAngle,
          true,
        );
        return [fajr.minutes - 60, fajr.minutes, fajr.estimated];
      },
    },
    {
      name: "fajr",
      seasonalMode: islamSeasonal,
      window: (s, i) => {
        const fajr = s.depressionTime(
          ISLAM_METHODS[i.config?.islamMethod ?? "karachi"].fajrAngle,
          true,
        );
        return [fajr.minutes, s.sunrise, fajr.estimated];
      },
    },
    {
      // Jumu'ah replaces Dhuhr on Fridays (same solar window, Friday name).
      name: "dhuhr",
      applies: (i) => weekday(i.dateLocal) !== 5,
      seasonalMode: islamSeasonal,
      window: (s) => [s.solarNoon, s.solarNoon + 60, false],
    },
    {
      name: "jumuah",
      applies: (i) => weekday(i.dateLocal) === 5,
      seasonalMode: islamSeasonal,
      window: (s) => [s.solarNoon, s.solarNoon + 90, false],
    },
    {
      name: "asr",
      seasonalMode: islamSeasonal,
      window: (s, i) => {
        const asr = s.asrTime(i.config?.asrFactor ?? 2);
        return [asr.minutes, s.sunset, asr.estimated];
      },
    },
    {
      name: "maghrib",
      seasonalMode: islamSeasonal,
      window: (s) => [s.sunset, s.sunset + 45, false],
    },
    {
      name: "iftar",
      applies: (i) => isRamadan(i.dateLocal, i.timezone),
      seasonalMode: islamSeasonal,
      window: (s) => [s.sunset, s.sunset + 30, false],
    },
    {
      name: "isha",
      seasonalMode: islamSeasonal,
      window: (s, i) => {
        const isha = s.depressionTime(
          ISLAM_METHODS[i.config?.islamMethod ?? "karachi"].ishaAngle,
          false,
        );
        return [isha.minutes, isha.minutes + 60, isha.estimated];
      },
    },
  ],
  hinduism: [
    {
      name: "brahma_muhurta",
      seasonalMode: (i) => (i.config?.fasting ? "fasting" : "none"),
      // Brahma Muhurta begins 96 minutes before sunrise.
      window: (s) => [s.sunrise - 96, s.sunrise - 48, false],
    },
    {
      name: "morning_aarti",
      seasonalMode: (i) => (i.config?.fasting ? "fasting" : "none"),
      window: (s) => [s.sunrise, s.sunrise + 30, false],
    },
    {
      name: "evening_aarti",
      seasonalMode: (i) => (i.config?.fasting ? "fasting" : "none"),
      // Sandhya Aarti around sunset.
      window: (s) => [s.sunset - 15, s.sunset + 15, false],
    },
    {
      name: "fast_break",
      isRequired: false,
      applies: (i) => i.config?.fasting === true,
      seasonalMode: () => "fasting",
      window: (s) => [s.sunset, s.sunset + 30, false],
    },
  ],
  christianity: [
    {
      name: "morning_prayer",
      seasonalMode: (i) => christianSeasonal(i),
      // Fixed dawn window (clock-locked, not solar) per spec.
      window: () => [6 * 60, 6 * 60 + 30, false],
    },
    {
      name: "lent_fast",
      isRequired: false,
      // Calendar-derived: Lent season AND fasting locked at signing.
      applies: (i) => i.config?.fasting === true && isLent(i.dateLocal),
      seasonalMode: (i) => christianSeasonal(i),
      window: (s) => [s.solarNoon, s.solarNoon + 30, false],
    },
    {
      name: "evening_prayer",
      seasonalMode: (i) => christianSeasonal(i),
      window: () => [18 * 60, 18 * 60 + 30, false],
    },
  ],
  buddhism: [
    {
      name: "sunrise_meditation",
      seasonalMode: (i) => (i.config?.digitalFast ? "digital_fast" : "none"),
      window: (s) => [s.sunrise, s.sunrise + 30, false],
    },
    {
      name: "sunset_meditation",
      seasonalMode: (i) => (i.config?.digitalFast ? "digital_fast" : "none"),
      window: (s) => [s.sunset - 30, s.sunset, false],
    },
    {
      name: "digital_fast",
      isRequired: false,
      applies: (i) => i.config?.digitalFast === true,
      seasonalMode: () => "digital_fast",
      window: (s) => [s.sunset, s.sunset + 30, false],
    },
  ],
  universal: [
    {
      name: "sunrise_meditation",
      seasonalMode: (i) => (i.config?.digitalFast ? "digital_fast" : "none"),
      window: (s) => [s.sunrise, s.sunrise + 30, false],
    },
    {
      name: "sunset_meditation",
      seasonalMode: (i) => (i.config?.digitalFast ? "digital_fast" : "none"),
      window: (s) => [s.sunset - 30, s.sunset, false],
    },
    {
      name: "digital_fast",
      isRequired: false,
      applies: (i) => i.config?.digitalFast === true,
      seasonalMode: () => "digital_fast",
      window: (s) => [s.sunset, s.sunset + 30, false],
    },
  ],
};

function christianSeasonal(input: AnchorInput): string {
  const sabbath = weekday(input.dateLocal) === 0;
  const lent = isLent(input.dateLocal);
  if (sabbath && lent) return "sabbath+lent";
  if (sabbath) return "sabbath";
  if (lent) return "lent";
  return "none";
}

/** Anchor names a faith mode can produce (registry keys, one definition). */
export function anchorNamesFor(faithMode: FaithMode): string[] {
  return REGISTRY[faithMode].map((d) => d.name);
}

function toAnchor(
  input: AnchorInput,
  name: string,
  startMin: number,
  endMin: number,
  seasonalMode: string,
  isRequired: boolean,
  estimated: boolean,
): DailyAnchor {
  const offset = input.config?.anchorOffsetsMinutes?.[name] ?? 0;
  const start = startMin + offset;
  // Invariant: every window ends after it starts (polar/degenerate guard).
  const end = Math.max(endMin + offset, start + 30);
  return {
    anchorName: name,
    dateLocal: input.dateLocal,
    faithMode: input.faithMode,
    startUtc: localMinutesToUtc(input.dateLocal, start, input.timezone)
      .toISOString(),
    endUtc: localMinutesToUtc(input.dateLocal, end, input.timezone)
      .toISOString(),
    startLocal: formatLocal(start),
    endLocal: formatLocal(end),
    seasonalMode,
    isRequired,
    estimated,
  };
}

/** All required anchors for one contract-local day. Pure and deterministic. */
export function computeDailyAnchors(input: AnchorInput): DailyAnchor[] {
  if (input.lat < -90 || input.lat > 90) throw new Error("INVALID_LAT");
  if (input.lng < -180 || input.lng > 180) throw new Error("INVALID_LNG");
  const solar = solarDay(input);
  return REGISTRY[input.faithMode]
    .filter((def) => def.applies?.(input) ?? true)
    .map((def) => {
      const [start, end, estimated] = def.window(solar, input);
      return toAnchor(
        input,
        def.name,
        start,
        end,
        def.seasonalMode(input),
        def.isRequired ?? true,
        estimated || solar.polarFallback,
      );
    })
    .sort((a, b) => a.startUtc.localeCompare(b.startUtc));
}

// ---------------------------------------------------------------------------
// Deep-work placement: anchored BETWEEN spiritual windows, zero shifting.
// Placement is a pure function of (locked rules, date, anchors), so a block
// can never be rescheduled after signing — recomputation yields the same
// block, and persisted daily_anchors rows are never moved (see RPC).
// ---------------------------------------------------------------------------

const ANCHOR_REF = /^([a-z][a-z0-9_]*)([+-]\d{1,3})?$/;

export function resolveAnchorRef(
  ref: string,
  anchors: DailyAnchor[],
  input: AnchorInput,
): number {
  // Returns contract-local minutes after midnight.
  if (ref.startsWith("minute:")) {
    const value = Number(ref.slice("minute:".length));
    if (!Number.isInteger(value) || value < 0 || value > 1439) {
      throw new Error(`INVALID_ANCHOR_REF: ${ref}`);
    }
    return value;
  }
  if (ref.startsWith("clock:")) {
    const match = /^clock:(\d{2}):(\d{2})$/.exec(ref);
    if (!match) throw new Error(`INVALID_ANCHOR_REF: ${ref}`);
    return Number(match[1]) * 60 + Number(match[2]);
  }
  const match = ANCHOR_REF.exec(ref);
  if (!match) throw new Error(`INVALID_ANCHOR_REF: ${ref}`);
  const startOf = (name: string): number | null => {
    const found = anchors.find((a) => a.anchorName === name);
    if (!found) return null;
    const [hh, mm] = found.startLocal.split(":").map(Number);
    return hh * 60 + mm;
  };
  let base = startOf(match[1]);
  if (base === null) {
    // Friday/Ramadan-safe aliases: a ref locked at signing must resolve
    // every day of the 90, including days its anchor does not occur.
    // dhuhr<->jumuah share the solar-noon window; suhoor is fajr-60 and
    // iftar is maghrib outside Ramadan (their in-season definitions).
    if (match[1] === "dhuhr") base = startOf("jumuah");
    else if (match[1] === "jumuah") base = startOf("dhuhr");
    else if (match[1] === "suhoor") {
      const fajr = startOf("fajr");
      base = fajr === null ? null : fajr - 60;
    } else if (match[1] === "iftar") base = startOf("maghrib");
  }
  if (base === null) throw new Error(`UNKNOWN_ANCHOR_REF: ${ref}`);
  void input;
  return base + Number(match[2] ?? "0");
}

export function generateDeepWorkBlocks(
  input: AnchorInput,
  rules: DeepWorkRule[],
  anchors: DailyAnchor[] = computeDailyAnchors(input),
): DailyAnchor[] {
  const requiredStarts = anchors
    .filter((a) => a.isRequired)
    .map((a) => {
      const [hh, mm] = a.startLocal.split(":").map(Number);
      return hh * 60 + mm;
    })
    .sort((a, b) => a - b);
  const blocks: DailyAnchor[] = [];
  rules.forEach((rule, index) => {
    const start = resolveAnchorRef(rule.windowStartAnchor, anchors, input);
    let end = resolveAnchorRef(rule.windowEndAnchor, anchors, input);
    if (end === start && rule.dailyLimitMinutes == null) return; // invalid, never 24h
    if (end < start) end += 1440; // overnight block wraps past midnight
    if (
      rule.dailyLimitMinutes != null &&
      start + rule.dailyLimitMinutes < end
    ) {
      end = start + rule.dailyLimitMinutes;
    }
    // Collision guard: never overlap a required anchor window start.
    for (const anchorStart of requiredStarts) {
      const candidate = anchorStart <= start ? anchorStart + 1440 : anchorStart;
      if (candidate > start && candidate < end) end = candidate;
    }
    if (end - start < 15) return; // no usable block today, deterministic skip
    const slug = rule.label.toLowerCase().replace(/[^a-z0-9]+/g, "_")
      .replace(/^_+|_+$/g, "") || `block_${index + 1}`;
    blocks.push(toAnchor(
      input,
      `deep_work_${slug}`,
      start,
      end,
      "none",
      false,
      false,
    ));
  });
  return blocks;
}

/** Anchors + deep-work blocks for a whole date range (inclusive). */
export function computeAnchorRange(
  input: Omit<AnchorInput, "dateLocal">,
  fromDateLocal: string,
  toDateLocal: string,
  deepWorkRules: DeepWorkRule[] = [],
): DailyAnchor[] {
  const out: DailyAnchor[] = [];
  let date = fromDateLocal;
  let guard = 0;
  while (date <= toDateLocal && guard++ < 366) {
    const dayInput: AnchorInput = { ...input, dateLocal: date };
    const anchors = computeDailyAnchors(dayInput);
    out.push(...anchors, ...generateDeepWorkBlocks(dayInput, deepWorkRules, anchors));
    date = addDays(date, 1);
  }
  return out;
}
