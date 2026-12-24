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
