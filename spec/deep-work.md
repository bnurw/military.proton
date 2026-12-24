# Deep-work placement — canonical specification (FA-05)

One algorithm, implemented in Dart (`lib/domain/deep_work.dart`) and
to be mirrored exactly by the backend TS engine
(`generateDeepWorkBlocks` in `supabase/functions/_shared/anchors.ts`).
No second placement algorithm may exist on either side.

## Locked rule encoding

A locked block has a desired start and a duration:

- Dart contract form: clock start minute + duration minutes. The
  adapter encodes this for the backend as `minute:<start>` with
  `daily_limit_minutes = duration`, so both forms are the same rule.
- Backend anchor-ref form: `windowStartAnchor` / `windowEndAnchor`,
  each `anchor`, `anchor+45`, `anchor-30`, `minute:540` or
  `clock:09:00`, plus optional `dailyLimitMinutes`. Desired
  duration is end − start; an end at or before the start wraps to
  the next day (overnight block); the daily limit caps the end at
  start + limit when earlier. (This paragraph is the existing TS
  behaviour, adopted unchanged.)

## Placement

1. **Sabbath**: on a Christian Sunday (schedule flag `sabbath`) no
   deep-work blocks are placed. Rest, no deep-work pressure. The TS
   engine must apply the same rule before generating blocks for a
   Sabbath date (follow-up outside the Dart slice).
2. Blocks are processed in desired-start order (locked order breaks
   ties). Each block is placed at its desired start. A start inside
   a required anchor's window `[anchor start, anchor window end)`
   (FA-07 windows, including adjacent-day copies near midnight) or
   an already-placed block shifts to that interval's end.
3. **Collision truncation**: the block's end is truncated at the
   next required-anchor window or placed block and flagged
   `truncated` when shortened. Example: `minute:600` →
   `minute:1439` in Dhaka truncates to 10:00–11:58 at Dhuhr
   (golden fixture `dhaka-islam-deep-work-single-algorithm`).
   Deterministic; never a user choice. A block shifted past
   midnight carries a day offset.
4. Output is sorted by absolute start minute. No two placed blocks
   overlap; no placed block overlaps a required anchor window;
   every block end is strictly after its start in absolute minutes.

## Examples (golden fixtures in `anchor-fixtures.json`)

- `fajr+90` → `dhuhr-30`, limit 120, Dhaka 2026-12-24:
  06:47–08:47.
- `clock:09:00` → `clock:10:30`: 09:00–10:30.
- Two clock blocks both desired 09:00 (60m each): 09:00–10:00 and
  10:00–11:00 (second shifted past the first, never overlapping).
- A block desired inside the Fajr window shifts to sunrise (the
  Fajr window end); a block running into Dhuhr truncates at
  Dhuhr's start.
