# Reference plan — unified arrangement

Ideas were taken from reference blocker apps (Curbox, Mindful,
FocusForge, Nudge). **Ideas only: every line of code here is
original.** Nudge is GPL-3.0; nothing was copied from it or from
any other reference app — no code, text, icons, or layouts.
Where a feature below says "idea adapted", the mechanism was
re-designed for Military Proton's own contract model.

## Core that must never be missing

These are the product. Reference features sit around them and
may never weaken them:

| Core | Rule |
|---|---|
| Ratchet | After signing, rules only tighten. Every layer enforces it: Dart `validateTightening`, Android `policyWeakeningViolations`, iOS policy ratchet. |
| Anchors | Faith anchors (prayer etc.) lock on their own schedule. Prayer/anchor lock has **no key, no delay-open, no grace**. |
| Locks | Locked windows, deep work, my lock time, custom lock, night lock (12:30–3:00 AM) shield everything except the emergency path. |
| Keys | 3 emergency keys per 90 days, one per week, double confirm. Never for prayer. |
| Night | Night lock fixed; its one short grace is unchanged and undocumented in UI. |
| Emergency | Emergency calls, dialer, alarms, OTP/SMS and whitelisted apps are always free, never a key, never delayed. |
| Offline | No account needed to enforce. Contract, counters and sessions live encrypted on-device. Authoritative time, fail closed. |

## Where each feature sits (dashboard / menu / page-inside-page)

Bottom menu stays 4 tabs: **Today, Analytics, Locked, Blocker**.
Every tab is a clean list; each row opens its own page
(page-inside-page). Nothing is mixed on a list page.

### Today (dashboard)
- Day/streak, anchors, deep work, scroll plan stats.
- **Walked away** stat under Scroll plan (today + contract).
- Restrictions in force: blocked apps, gaming cap, short-video,
  **delay to open**, notification blocking — each row taps to
  the tab that owns it.
- Start now: custom lock, study mode, focus, keys.

### Analytics (reports)
- Scorecard, graph, top apps, gaming caps, reels scrolled.
- Gaming caps page also carries notifications-blocked and
  **walked away** rows.
- Reels page: per app — scrolls today/week **and time
  scrolling today/week** (gaps between counted scrolls, each
  capped at 30 s; long pauses are not scrolling time).

### Locked (rules, tighten-only)
- Contract rules (read-only summary incl. delay), Blocked apps
  (**delay raise-only** lives here), Blocked websites + unlock
  task, Gaming, Notification windows, Deep work, My lock time,
  Strictness, **Export / import rules**, Emergency contacts.

### Blocker (security)
- Enforcement status, **Permissions** (guided flow, below),
  Doom-scrolling apps, Browsers, All apps, Internet block,
  **Export my rules**, Safety: never blocked, Delete local data.

### Onboarding (the only free-edit place)
- Step 1 faith/location/anchors. Step 2 goal and rules as
  section rows, incl. **Delay to open** and **Import my rules**.
- Step 3 summary (incl. delay row) then agreement, then sign.
- Step 4 permissions (contract already signed).

### Shield (native, over a blocked app)
Order top to bottom, pastel tint rotating by contract day:
day, period, reason, **usage line** ("used X today", only when
usage access knows), breathing, emergency call(s), **delay
countdown + press-and-hold Open anyway** (signed delay plan
only), **redirect bubbles** ("Go here instead"), key section
(never on prayer), **Walk away**.
Back press goes Home and never reveals the blocked app.

## Unified algorithm order (one enforcement decision)

Android accessibility service, in order. Earlier wins:

1. Own app / system UI / shade handling.
2. Signed + unexpired? Key unlock live? (prayer still wins
   inside `keyUnlockActive`).
3. Whitelist: safety + always-allowed. During custom/my lock
   time only the emergency path is whitelisted.
4. Study mode (YouTube watch only; Shorts/scroll still shield;
   locked/custom override).
5. Short-video tab tap, feed-scroll guard, view-id surface,
   website blocking — inside-app guards. Reel counter +
   duration record here, free time included.
6. Shield decision, first match: custom lock → night lock →
   my lock time → locked anchor/deep-work window → blocked app
   (unless a delay session is live) → social cap used up →
   gaming cap used up → short-video surface.
7. Delay session auto-kick: periodic check while a blocked app
   is foreground; session end re-shields by itself.

Delay-open eligibility is one pure function
(`DelayPlan.eligible`): delay > 0, package blocked, no custom
lock, no locked window of any kind, social cap not used up,
gaming cap not used up. The shield re-checks it live before
granting, so a prayer window starting during the countdown
wins and no session is granted into it.

## Delay plan semantics

- `delaySeconds` ∈ {0, 10, 30, 60}, chosen at onboarding.
- **0 = hard block** (every pre-delay contract; default on
  migration, so existing contracts never silently loosen).
- Positive = breathing countdown, press-and-hold, then one
  5-minute session for that one app; auto-kick at the end.
- Ratchet: 0 → positive is weakening and rejected everywhere;
  a signed delay only rises (10 → 30 → 60).
- Locked/prayer/custom/night windows and used-up caps never
  delay-open. Emergency is never delayed.
- iOS: ManagedSettings shields cannot count down or open
  anyway, so the shield stays closed with breathing wording;
  the value is still ratchet-locked. Delay-open is Android-only
  until Apple allows a defer action we can bound.

## Walked away

Deliberate "Walk away" tap on the shield (Android button, iOS
shield primary button) increments an encrypted per-day counter
(contract timezone, kept for the contract). Back/Home without
the button does not count. Shown on Today and Analytics.
Statistic only; enforcement never reads it.

## Redirect bubbles

Always-allowed apps first; known Quran/notes/study apps on the
phone are added only when no locked window is active. Blocked
and gaming apps never appear. Hidden during custom/my lock
time. Tapping opens that app; the blocked app stays blocked.
Re-checked at tap time so a custom lock starting meanwhile wins.

## Export / import

- Export: rules-only JSON text (no goal, contacts, location,
  dates, id). Copy, system share sheet, or save as a file.
  Locked → Export / import rules; Blocker → Export my rules.
- Import on onboarding prefills the draft; user reviews every
  section before signing. Nothing signs itself.
- Import in Locked merges tighten-only (union sets, stricter
  caps/plans, longer delay, higher strictness; faith, deep
  work, whitelist, calculation method never imported) and
  still passes the ratchet before saving.
- Validation: envelope kind + format version, typed fields,
  ranges, delay ∈ {0,10,30,60}, whitelist/blocked overlap
  rejected with a plain message.

## Permission flow arrangement

Restricted-settings gate first (main permission), then trust
card, progress bar + count + "Next: …" line, then grouped
one-by-one: **Essential first** (Accessibility, Notification
access, Usage access) → **Then protection** (Overlay, Device
admin, Exact alarms) → **Then comfort** (Notifications,
Battery). The next ungranted row carries a "Do this next" tag;
essential rows say so. Each permission opens its own page:
Why / Without it / Privacy / drawn guide / numbered steps /
Open settings (explanation dialog first, then system settings).
Status is circle + word (On/Off/Checking/Locked), never colour
alone. Returning from settings rechecks with a checking state.
Skip is possible only behind a warning naming what is missing.

## Transitions and button actions

- List row → detail page (Material page route); detail pages
  rebuild from live state, so a tightening shows at once.
- Onboarding section row → section page with Done; list and
  page share one revision notifier.
- Buttons are word-labelled, never bare icons. Destructive or
  contract-spending actions double-confirm (key: type + hold;
  delay open: countdown + hold; delete: type DELETE).
- Animations are calm and short: count-ups, progress tween,
  status pop, breathing scale. Reduced-motion is respected
  where the existing widgets already check it. No animation
  gates an emergency action.
- Shield actions: emergency call (dialer, always free), Open
  anyway (delay only), redirect bubble, Use a key (never
  prayer), Walk away (counted, Home). Back = Home, uncounted.

## Feature map (reference idea → our surface)

| Idea | Surface |
|---|---|
| Delay-to-open breathing/hold | Onboarding Delay page; Locked raise-only; native shield countdown |
| Walked away | Shield button; Today + Analytics stat |
| Redirect apps | Shield bubbles |
| Usage line | Shield "used X today" |
| Auto-kick | Delay session end re-shield; gaming/night grace clocks (existing) |
| Export/import | Locked + Blocker export; onboarding + Locked import |
| Permission guidance | Blocker/onboarding Permissions flow |
| Reel counter + duration | Analytics reels page; mindful overlay count |
| Scroll plan / unlock task / caps | Existing Locked + Blocker pages (unchanged rules) |
