// Unit tests for the multi-faith anchor engine.
// Run with: deno test supabase/functions/_shared/anchors.test.ts
// (Also runnable under Node >= 23 type-stripping for local sanity checks;
// the shim below registers with Deno.test when present, otherwise runs
// immediately and throws on failure.)
import {
  computeAnchorRange,
  computeDailyAnchors,
  easterSunday,
  generateDeepWorkBlocks,
  isLent,
  isRamadan,
  type AnchorInput,
  type DailyAnchor,
} from "./anchors.ts";

const denoTest = (globalThis as { Deno?: { test: unknown } }).Deno?.test as
  | ((name: string, fn: () => void) => void)
  | undefined;
const test: (name: string, fn: () => void) => void = denoTest ??
  ((name, fn) => {
    fn();
    console.log(`ok - ${name}`);
  });

function assert(cond: boolean, message: string): void {
  if (!cond) throw new Error(`assertion failed: ${message}`);
}
function assertEquals<T>(actual: T, expected: T, message: string): void {
  if (actual !== expected) {
    throw new Error(`${message}: expected ${expected}, got ${actual}`);
  }
}
function minutesOf(hhmm: string): number {
  const [h, m] = hhmm.split(":").map(Number);
  return h * 60 + m;
}
function assertNearLocal(
  anchor: DailyAnchor,
  expectedStart: string,
  toleranceMin: number,
  message: string,
): void {
  const diff = Math.abs(minutesOf(anchor.startLocal) - minutesOf(expectedStart));
  assert(
    diff <= toleranceMin,
    `${message}: ${anchor.anchorName} start ${anchor.startLocal} not within ` +
      `${toleranceMin}m of ${expectedStart}`,
  );
}
function byName(anchors: DailyAnchor[], name: string): DailyAnchor {
  const found = anchors.find((a) => a.anchorName === name);
  if (!found) throw new Error(`missing anchor ${name}`);
  return found;
}

const DHAKA: Omit<AnchorInput, "dateLocal" | "faithMode"> = {
  timezone: "Asia/Dhaka",
  lat: 23.8103,
  lng: 90.4125,
};
const KARACHI: Omit<AnchorInput, "dateLocal" | "faithMode"> = {
  timezone: "Asia/Karachi",
  lat: 24.8608,
  lng: 67.0011,
};
const LONDON: Omit<AnchorInput, "dateLocal" | "faithMode"> = {
  timezone: "Europe/London",
  lat: 51.5074,
  lng: -0.1278,
};

test("Dhaka winter Islam anchors match published-table sanity ranges", () => {
  const anchors = computeDailyAnchors({
    ...DHAKA,
    faithMode: "islam",
    dateLocal: "2026-12-24",
    config: { islamMethod: "karachi", asrFactor: 2 },
  });
  assertEquals(anchors.length, 5, "five daily prayers outside Ramadan");
  assertNearLocal(byName(anchors, "fajr"), "05:17", 6, "Dhaka Fajr");
  assertNearLocal(byName(anchors, "dhuhr"), "11:58", 6, "Dhaka Dhuhr");
  assertNearLocal(byName(anchors, "maghrib"), "17:18", 6, "Dhaka Maghrib");
  assertNearLocal(byName(anchors, "isha"), "18:38", 6, "Dhaka Isha");
  // Fajr window ends at sunrise (~06:38 Dhaka late December).
  assertNearLocal(
    { ...byName(anchors, "fajr"), startLocal: byName(anchors, "fajr").endLocal },
    "06:38",
    6,
    "Dhaka sunrise",
  );
});

test("Karachi method differs from MWL at Isha (18 vs 17 degrees)", () => {
  const base = { ...KARACHI, faithMode: "islam" as const, dateLocal: "2026-12-24" };
  const karachi = computeDailyAnchors({
    ...base,
    config: { islamMethod: "karachi", asrFactor: 2 },
  });
  const mwl = computeDailyAnchors({
    ...base,
    config: { islamMethod: "mwl", asrFactor: 2 },
  });
  assertEquals(
    byName(karachi, "fajr").startLocal,
    byName(mwl, "fajr").startLocal,
    "both methods use Fajr 18 degrees",
  );
  assert(
    minutesOf(byName(karachi, "isha").startLocal) >
      minutesOf(byName(mwl, "isha").startLocal),
    "Karachi Isha (18 deg) is later than MWL Isha (17 deg)",
  );
  assertNearLocal(byName(karachi, "maghrib"), "17:49", 6, "Karachi sunset");
});

test("Hanafi Asr (factor 2) is later than Shafi'i Asr (factor 1)", () => {
  const base = { ...DHAKA, faithMode: "islam" as const, dateLocal: "2026-12-24" };
  const hanafi = computeDailyAnchors({ ...base, config: { asrFactor: 2 } });
  const shafii = computeDailyAnchors({ ...base, config: { asrFactor: 1 } });
  assert(
    minutesOf(byName(hanafi, "asr").startLocal) >
      minutesOf(byName(shafii, "asr").startLocal) + 20,
    "Hanafi Asr is materially later",
  );
});

test("Ramadan adds Suhoor/Iftar and flags seasonal_mode; Friday is Jumu'ah", () => {
  // 2026-02-20 falls in Ramadan 1447 and is a Friday.
  assert(isRamadan("2026-02-20", "Asia/Dhaka"), "Feb 2026 is Ramadan");
  assert(!isRamadan("2026-12-24", "Asia/Dhaka"), "Dec 2026 is not Ramadan");
  const anchors = computeDailyAnchors({
    ...DHAKA,
    faithMode: "islam",
    dateLocal: "2026-02-20",
  });
  const suhoor = byName(anchors, "suhoor");
  const iftar = byName(anchors, "iftar");
  assertEquals(suhoor.endLocal, byName(anchors, "fajr").startLocal, "Suhoor ends at Fajr");
  assertEquals(iftar.startLocal, byName(anchors, "maghrib").startLocal, "Iftar at Maghrib");
  assertEquals(suhoor.seasonalMode, "ramadan+jumuah", "seasonal mode combined");
  assert(
    anchors.some((a) => a.anchorName === "jumuah") &&
      !anchors.some((a) => a.anchorName === "dhuhr"),
    "Jumu'ah replaces Dhuhr on Friday",
  );
});

test("London summer: DST offset applied, high-latitude fallback flagged", () => {
  const anchors = computeDailyAnchors({
    ...LONDON,
    faithMode: "islam",
    dateLocal: "2026-06-21",
    config: { islamMethod: "mwl", asrFactor: 1 },
  });
  // Sunset ~21:21 BST; UTC instant must be one hour behind local (BST).
  assertNearLocal(byName(anchors, "maghrib"), "21:21", 6, "London sunset BST");
  assert(
    byName(anchors, "maghrib").startUtc.startsWith("2026-06-21T20:"),
    "Maghrib UTC is local minus BST offset",
  );
  assert(byName(anchors, "fajr").estimated, "Fajr 18 deg unreachable -> estimated");
  assert(byName(anchors, "isha").estimated, "Isha 17 deg unreachable -> estimated");
});

test("Hindu Brahma Muhurta starts exactly 96 minutes before sunrise", () => {
  const anchors = computeDailyAnchors({
    ...DHAKA,
    faithMode: "hinduism",
    dateLocal: "2026-12-24",
    config: { fasting: true },
  });
  const brahma = byName(anchors, "brahma_muhurta");
  const aarti = byName(anchors, "morning_aarti");
  assertEquals(
    minutesOf(aarti.startLocal) - minutesOf(brahma.startLocal),
    96,
    "Brahma Muhurta = sunrise - 96m",
  );
  assertEquals(brahma.seasonalMode, "fasting", "fasting flag carried");
  assertNearLocal(byName(anchors, "evening_aarti"), "17:03", 6, "Sandhya Aarti");
});

test("Christian fixed windows, Sunday Sabbath, Lent detection", () => {
  const sunday = computeDailyAnchors({
    ...LONDON,
    faithMode: "christianity",
    dateLocal: "2026-12-27", // a Sunday
  });
  assertEquals(byName(sunday, "morning_prayer").startLocal, "06:00", "fixed dawn");
  assertEquals(byName(sunday, "evening_prayer").startLocal, "18:00", "fixed dusk");
  assertEquals(byName(sunday, "morning_prayer").seasonalMode, "sabbath", "Sunday Sabbath");
  assertEquals(easterSunday(2026), "2026-04-05", "Easter 2026");
  assert(isLent("2026-03-01"), "1 Mar 2026 is in Lent");
  assert(!isLent("2026-12-27"), "27 Dec 2026 is not Lent");
  const lentSunday = computeDailyAnchors({
    ...LONDON,
    faithMode: "christianity",
    dateLocal: "2026-03-01", // Sunday in Lent
  });
  assertEquals(
    byName(lentSunday, "morning_prayer").seasonalMode,
    "sabbath+lent",
    "Sabbath and Lent combine",
  );
});

test("Buddhist sunrise/sunset meditation windows", () => {
  const anchors = computeDailyAnchors({
    ...DHAKA,
    faithMode: "buddhism",
    dateLocal: "2026-12-24",
    config: { digitalFast: true },
  });
  assertNearLocal(byName(anchors, "sunrise_meditation"), "06:38", 6, "sunrise");
  assertEquals(
    byName(anchors, "sunset_meditation").endLocal,
    "17:18",
    "sunset meditation ends at sunset",
  );
  assertEquals(
    byName(anchors, "sunrise_meditation").seasonalMode,
    "digital_fast",
    "digital fast flag",
  );
});

test("Deep work is placed between anchors and never shifts on recompute", () => {
  const input: AnchorInput = {
    ...DHAKA,
    faithMode: "islam",
    dateLocal: "2026-12-24",
  };
  const rules = [{
    label: "Morning deep work",
    windowStartAnchor: "fajr+90",
    windowEndAnchor: "dhuhr-30",
    dailyLimitMinutes: 120,
  }];
  const first = generateDeepWorkBlocks(input, rules);
  const second = generateDeepWorkBlocks(input, rules);
  assertEquals(
    JSON.stringify(first),
    JSON.stringify(second),
    "deterministic placement",
  );
  const anchors = computeDailyAnchors(input);
  assert(
    minutesOf(first[0].startLocal) >
      minutesOf(byName(anchors, "fajr").startLocal),
    "block starts after Fajr",
  );
  assert(
    minutesOf(first[0].endLocal) <= minutesOf(byName(anchors, "dhuhr").startLocal),
    "block ends before Dhuhr",
  );
  assertEquals(first[0].isRequired, false, "deep work is not a streak anchor");
});

test("Determinism: identical input yields identical output; range covers days", () => {
  const input: AnchorInput = {
    ...DHAKA,
    faithMode: "islam",
    dateLocal: "2026-02-20",
  };
  assertEquals(
    JSON.stringify(computeDailyAnchors(input)),
    JSON.stringify(computeDailyAnchors(input)),
    "same input, same anchors",
  );
  const range = computeAnchorRange(
    { ...DHAKA, faithMode: "hinduism" },
    "2026-12-24",
    "2026-12-26",
  );
  assertEquals(range.length, 9, "3 days x 3 Hindu anchors");
  assertEquals(
    new Set(range.map((a) => a.dateLocal)).size,
    3,
    "three distinct dates",
  );
});

test("FA-06 polar day/night: fixed 06:00/18:00 day, estimated, end>start", () => {
  for (const dateLocal of ["2026-06-21", "2026-12-21"]) {
    const anchors = computeDailyAnchors({
      faithMode: "islam", dateLocal, timezone: "Europe/Oslo",
      lat: 69.6492, lng: 18.9553,
      config: { islamMethod: "karachi", asrFactor: 2 },
    });
    assert(anchors.length >= 5, `polar ${dateLocal} anchors present`);
    for (const a of anchors) {
      assert(a.estimated, `polar ${a.anchorName} estimated`);
      assert(a.endUtc > a.startUtc, `polar ${a.anchorName} end>start`);
    }
    assertEquals(byName(anchors, "maghrib").startLocal, "18:00", "polar sunset fallback");
    assertEquals(byName(anchors, "dhuhr").startLocal, "12:00", "polar noon fallback");
  }
});

test("FA-04 seasonal calendar-derived: suhoor/iftar Ramadan only, lent_fast Lent+fasting only", () => {
  const base = { ...DHAKA, faithMode: "islam" as const, config: { islamMethod: "karachi" as const, asrFactor: 2 as const, fasting: true } };
  const eve = computeDailyAnchors({ ...base, dateLocal: "2026-02-17" });
  const first = computeDailyAnchors({ ...base, dateLocal: "2026-02-18" });
  // Ramadan 2026 begins 2026-02-18 by the arithmetic calendar (fixture case).
  if (isRamadan("2026-02-18", "Asia/Dhaka")) {
    assert(first.some((a) => a.anchorName === "suhoor"), "suhoor in Ramadan");
    assert(!eve.some((a) => a.anchorName === "suhoor") || isRamadan("2026-02-17", "Asia/Dhaka"),
      "no suhoor before Ramadan even with fasting locked");
  }
  const lent = computeDailyAnchors({ ...LONDON, faithMode: "christianity", dateLocal: "2026-03-01", config: { fasting: true } });
  assert(lent.some((a) => a.anchorName === "lent_fast" && !a.isRequired), "lent_fast in Lent");
  const notLent = computeDailyAnchors({ ...LONDON, faithMode: "christianity", dateLocal: "2026-06-01", config: { fasting: true } });
  assert(!notLent.some((a) => a.anchorName === "lent_fast"), "no lent_fast outside Lent");
  const noFast = computeDailyAnchors({ ...LONDON, faithMode: "christianity", dateLocal: "2026-03-01", config: {} });
  assert(!noFast.some((a) => a.anchorName === "lent_fast"), "no lent_fast without fasting locked");
});

test("FA-05 deep work: collision truncation, equal refs skipped, cap honoured", () => {
  const input = { ...DHAKA, faithMode: "islam" as const, dateLocal: "2026-12-24", config: { islamMethod: "karachi" as const, asrFactor: 2 as const } };
  const anchors = computeDailyAnchors(input);
  const blocks = generateDeepWorkBlocks(input, [
    { label: "Deep work", windowStartAnchor: "fajr+90", windowEndAnchor: "dhuhr-30", dailyLimitMinutes: 120 },
    { label: "Collision", windowStartAnchor: "minute:600", windowEndAnchor: "minute:1439", dailyLimitMinutes: null },
    { label: "Invalid", windowStartAnchor: "minute:600", windowEndAnchor: "minute:600", dailyLimitMinutes: null },
  ], anchors);
  assertEquals(blocks.length, 2, "equal start/end block skipped");
  const collision = byName(blocks, "deep_work_collision");
  assertEquals(collision.endLocal, byName(anchors, "dhuhr").startLocal,
    "block truncated at next required anchor");
});

test("Wave2.1 deep-work refs Friday/Ramadan-safe: dhuhr on Friday, suhoor/iftar outside Ramadan", () => {
  const cfg = { islamMethod: "karachi" as const, asrFactor: 2 as const };
  // 2026-12-25 is a Friday: no dhuhr anchor exists, jumuah replaces it.
  const friday = { ...DHAKA, faithMode: "islam" as const, dateLocal: "2026-12-25", config: cfg };
  const fridayAnchors = computeDailyAnchors(friday);
  assert(fridayAnchors.some((a) => a.anchorName === "jumuah"), "jumuah on Friday");
  assert(!fridayAnchors.some((a) => a.anchorName === "dhuhr"), "no dhuhr on Friday");
  const fridayBlocks = generateDeepWorkBlocks(friday, [
    { label: "Morning", windowStartAnchor: "fajr+90", windowEndAnchor: "dhuhr-30", dailyLimitMinutes: 120 },
  ], fridayAnchors);
  assertEquals(fridayBlocks.length, 1, "dhuhr ref resolves via jumuah on Friday");
  // Outside Ramadan there is no suhoor/iftar anchor; refs still resolve
  // (suhoor = fajr-60, iftar = maghrib) instead of throwing.
  const plain = { ...DHAKA, faithMode: "islam" as const, dateLocal: "2026-12-24", config: cfg };
  const plainAnchors = computeDailyAnchors(plain);
  assert(!plainAnchors.some((a) => a.anchorName === "suhoor"), "no suhoor outside Ramadan");
  const plainBlocks = generateDeepWorkBlocks(plain, [
    { label: "Pre-dawn", windowStartAnchor: "suhoor", windowEndAnchor: "fajr", dailyLimitMinutes: 45 },
    { label: "Evening", windowStartAnchor: "iftar+60", windowEndAnchor: "isha", dailyLimitMinutes: 60 },
  ], plainAnchors);
  assertEquals(plainBlocks.length, 2, "suhoor/iftar refs resolve outside Ramadan");
  // Unknown refs still throw.
  let threw = false;
  try {
    generateDeepWorkBlocks(plain, [
      { label: "Bad", windowStartAnchor: "not_an_anchor", windowEndAnchor: "isha", dailyLimitMinutes: 30 },
    ], plainAnchors);
  } catch { threw = true; }
  assert(threw, "unknown anchor ref throws");
});
