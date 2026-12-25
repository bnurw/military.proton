<div align="center">

<img src="assets/app_logo.png" alt="Military Proton" width="140" />

# Military Proton

### Block the scroll. Keep the app. Keep your word for 90 days.

**A premium, offline-first 90-day discipline system** — multi-faith routine,
dopamine detox, deep work, gaming and notification control, governed by a
**one-way ratchet contract** that can only ever be tightened.

[![Platform](https://img.shields.io/badge/platform-Android%20first-3DDC84?style=for-the-badge&logo=android&logoColor=white)](#platforms)
[![Offline](https://img.shields.io/badge/offline--first-no%20account%20needed-111111?style=for-the-badge)](#offline-and-privacy)
[![Privacy](https://img.shields.io/badge/privacy-on--device%20encrypted-2563EB?style=for-the-badge)](#offline-and-privacy)
[![Contract](https://img.shields.io/badge/contract-90%20days%20%C2%B7%20tighten--only-F59E0B?style=for-the-badge)](#the-one-way-ratchet-contract)
[![Version](https://img.shields.io/badge/version-1.0.0-7C3AED?style=for-the-badge)](#build-a-release-apk-github-actions)

**No account. No ads. No tracking. No server required. Emergency always open.**

</div>

---

## Why Military Proton exists

Most blocker apps fail at the exact moment they are needed: one tap weakens
the rule, one bad evening deletes the limit, and the streak quietly resets.

Military Proton is built the opposite way. You design your rules once, read a
plain-language agreement, type **MILITARY** to sign — and for the next
**90 days** the contract only moves in one direction:

> **Rules can ONLY be tightened, NEVER weakened or time-shifted for 90 days.**

Add a blocked app, extend a lock, lower a limit, raise strictness — any time.
Remove, shrink, pause, skip, reschedule or reset — those operations do not
exist in the app, in the native blocker, or in the dormant backend API.

It is not a punishment app. Emergency calls, alarms, bank/SMS codes and your
chosen emergency contacts are **always** free, prayer locks are respected,
and every limit is explained in plain words before you sign it.

## Highlights

| | |
|---|---|
| 🕌 **Multi-faith anchors** | Islam (five prayers, Ramadan Suhoor/Iftar, Jumu'ah, MWL/Karachi, Hanafi Asr), Hinduism (Brahma Muhurta, Aarti/Puja, fasting), Christianity (morning/evening prayer, Sabbath, Lent), Buddhism/Universal (sunrise/sunset meditation, digital fast). Deep work is anchored between spiritual windows. |
| 🔒 **One-way ratchet** | Tighten-only rules enforced in three layers: Dart domain, native Android policy, and iOS policy mirror. |
| 🎬 **Scroll plans** | **Curious** (5 min reels, then 5 min blocked), **One Reel** (one scroll, next one blocked 5 min), **Block All** (immediate shield) — tighten-only. |
| 👁 **Reel counter** | Per-app scroll count + scrolling time, today and this week, free time included. A small eye overlay ticks the count inside feed apps. |
| ⏳ **Delay to open** | Optional 10/30/60-second breathing countdown + press-and-hold before a blocked app opens for one 5-minute session, then auto-kick. |
| 🌐 **Website blocking** | Block a whole site or only a path — `youtube.com/shorts` blocks Shorts while YouTube stays open. |
| 🎮 **Gaming caps** | Daily + weekly limits (weekly never above daily × 7), in-game finish-your-game grace that gets stricter across the 90 days. |
| 🔑 **Emergency keys** | 3 keys for the whole 90 days, maximum one per week, double confirmation + unlock task (math or sentence). A key cancels that lock session. **Prayer lock can never be opened with a key.** |
| 📥 **Notification inbox** | Silenced notifications are stored encrypted on-device, grouped by app, star to keep, unstarred clear after a day. Bank/OTP/alarm/emergency are never blocked and never stored. |
| 🍅 **Focus sessions** | Pomodoro by subject (Bangla, English, Math, Physics, Chemistry, Biology, ICT, Religion…), XP, levels, badges and an offline weekly leaderboard. |
| 📴 **Internet block** | Optional local-VPN tunnel that gives blocked/gaming apps no internet at all. Nothing is read, stored or sent. |
| 🏠 **Home widget + shortcuts** | Day-of-90 widget, long-press shortcuts (Today, Next lock, motivation). |

## The one-way ratchet contract

Onboarding is the only free-edit place. After signing:

- ✅ Add blocked/gaming apps, websites and lock windows
- ✅ Extend windows, lower daily/weekly/reels/social caps
- ✅ Raise strictness, scroll plan (Curious → One Reel → Block All),
  delay seconds and unlock task (none → math → sentence)
- ✅ Update emergency contacts any time — safety is never locked
- ❌ Remove a blocked app or website
- ❌ Shrink or move a lock, prayer time, deep-work block or anchor offset
- ❌ Pause, skip, freeze, repair or reset a streak
- ❌ Lower strictness or turn a protection off

Every tightening passes the same ratchet check before it is saved, and the
native blocker re-checks it before accepting a new policy. A weaker policy
is rejected even if it arrives from outside the UI.

**Editable prayer times, done safely:** before signing you may shift an
anchor (for example Dhuhr) within strict limits. The shift is stored as an
*offset from the calculated daily time*, never as a fixed clock time — so
prayer times still move with the sun every day, and your offset moves with
them. After signing, offsets are locked like everything else.

## How blocking actually works

One enforcement decision, in order. Earlier wins:

1. **Safety whitelist** — emergency calls, dialer, alarms, default SMS/OTP,
   always-allowed apps and emergency contacts. During custom lock / my lock
   time only the emergency path stays open.
2. **Prayer/anchor lock** — shields everything, no key, no delay-open.
3. **Custom lock, night lock (12:30–3:00 AM), my lock time, deep work.**
4. **Blocked app** — immediate shield, or delay-to-open if you signed a
   delay plan and no lock/cap forbids it.
5. **Caps used up** — social shared limit, gaming daily/weekly limit,
   daily reels limit.
6. **Inside-app guards** — Reels/Shorts tab tap, feed-scroll guard
   (3 scrolls in 30 s), short-video surface and view-id detection,
   website/path blocking.

**Reel counting logic:** a scroll is counted first, then the plan decides.
Block All still counts the first scroll and shields immediately; Curious
counts through its 5 free minutes; free time (no lock) counts too, so
Analytics always shows the truth. Messenger is never feed-blocked — entering
Facebook to reach Messenger ends with a shield telling you to open Messenger
directly. **Study mode** keeps YouTube lectures open while Shorts and feed
scrolling stay blocked.

System essentials — Settings, Phone, Clock, Messages, launcher, installer
and Military Proton itself — can never be blocked and never appear in the
app picker, so a contract can never trap you out of your own phone. Chrome
and other browsers *can* be blocked.

## App tour

A calm pastel colour-combination UI — light, sweet, section-distinct hues,
dark text on pastel, custom hand-drawn symbols, page-inside-page everywhere.
Every list row opens its own page; nothing is mixed on one screen.
Animations are smooth and disciplined (count-ups, staggered rise, morphing
dot intro, dot-art splash) and respect reduced-motion settings.

**Intro** — dot-art pages that morph phone → seated figure → keys:
*Stop the scroll* (press-and-hold to continue) → *That is what Military
Proton does* → *Give us the keys* (honest permission preview).

**Onboarding, 4 steps**

1. Faith mode, calculation method, seasonal observance, location
   (GPS detect, approximate internet fallback only when GPS is off and you
   tap Detect), confirm-it-is-yours shield, today's anchors with editable
   offset times.
2. Goal (120 characters), blocked apps (smart suggestions, real icons,
   pick by name — never package names), scroll plan, daily reels limit,
   social shared limit, gaming caps, always-allowed, notification windows
   (night 10 PM–6 AM by default), deep work, my lock time, strictness,
   delay to open, blocked websites, unlock task, emergency contacts,
   import rules.
3. Exact locked-rules summary → binding agreement page → type **MILITARY**
   → locking animation.
4. Permissions, one by one, after signing (below).

**Four tabs**

| Tab | What lives there |
|---|---|
| **Today** | Next lock + live countdown first, next anchor, notification state, today's checklist (Done/Later/Missed), day/streak, scroll stats (Sessions / Blocked / Scroll time), walked-away count, restrictions in force, start custom lock / study mode / focus session / emergency keys. |
| **Analytics** | 90-day journey (Hard 1–30 · Medium 31–60 · Normal 61–90), every-day grid, usage graph (1/7/30/50 days from the phone's own log), top apps, gaming caps, weekly scorecard, reels scrolled per app with scrolling time, smart groups (Heavy/Regular/Light), focus XP + badges, weekly XP leaderboard, audit log. |
| **Locked** | Your rules, tighten-only, each section its own page with word-labelled actions ("Add blocked app", "Lower daily limit"…). Export/import rules. Emergency contacts editable. |
| **Blocker** | Enforcement status, permissions, doom-scrolling apps, browsers, all restricted apps, internet block, export rules, safety whitelist, delete local data. |

The **shield** over a blocked app shows the period (Morning/Afternoon/
Evening/Night/My lock time…), the reason in plain words, day of 90,
"used X today", a calm breathing cue, emergency buttons first, redirect
bubbles ("Go here instead"), key/delay actions when eligible, and
**Walk away** — counted, because choosing to leave is a win. Back goes Home
and never reveals the blocked app. Screen pinning is requested once per
lock session, never repeatedly.

## Permissions — asked honestly, one by one

Permissions turn on **after** signing, in a guided flow: restricted-settings
gate first (the main permission), then a trust card, progress with
"Next: …", grouped **Essential → Protection → Comfort**. Each permission has
its own page — why, what breaks without it, privacy, a drawn guide diagram,
numbered steps — and an explanation dialog before system settings open.
Status is icon **and** word (On / Off / Checking / Locked), never colour
alone. Skipping is possible only behind a warning naming exactly what will
not work.

| Permission | Why | What it sees |
|---|---|---|
| Accessibility (blocker) | Detect blocked apps, Reels/Shorts surfaces, feed scrolling, browser address bar for website rules | Foreground package, window class/description, view-ids in feed apps, browser URL-bar text only. Never page body, never keystrokes, nothing stored from screens. |
| Notification access | Silence notifications in locked/silent windows into the encrypted inbox | Notification title/text of silenced items only, stored on-device. Bank/OTP/alarm/emergency never touched. |
| Usage access | Gaming/social caps, usage analytics, "used X today" | App usage durations from Android's own log. |
| Display over other apps | Reel eye counter, mindful count pill, gaming grace prompt | Nothing. Display only. |
| Device admin | Uninstall guard while the contract runs | Force-lock only. No wipe, no password, no camera. |
| Exact alarms | Lock windows start/end on time, reboot recovery | Nothing. |
| Notifications | Countdowns and lock notices | Nothing. |
| Battery (unrestricted) | So the blocker is not killed in the background | Nothing. |
| VPN consent (optional) | Internet block for blocked/gaming apps | Packets are dropped locally; nothing is read, stored or sent. One VPN at a time — it replaces any other VPN while on. |

## Offline and privacy

- **No account, login, server or network is required.** Signing, the
  contract, day records, counters, focus sessions and the notification
  inbox live on the phone in encrypted local storage (Android Keystore
  AES-256-GCM / iOS Keychain).
- Time is anchored to the monotonic clock; wall-clock/timezone changes are
  detected and logged locally. Enforcement fails closed, never open.
- The Supabase backend in this repo is **dormant optional/future code** —
  not deployed, not contacted by the shipped build. If it is ever enabled,
  the same ratchet is enforced in Postgres
  (`CONTRACT_LOCKED_NO_WEAKENING`, HTTP 403).
- Two honest network exceptions, both user-triggered: approximate
  internet/IP location when GPS is off and you tap Detect, and the optional
  internet-block VPN (local tunnel, no traffic leaves the phone).
- Export/import is rules-only JSON (no goal, contacts, location or dates),
  shared only where you send it. Import in Locked merges tighten-only.

## Honest limits

Premium means honest. These are real, and the app says so in-product:

- **Clearing app storage or uninstalling removes enforcement** and all
  local data — accepted offline limit, no server backstop or restore.
- No app can truly trap its user: Safe Mode, work profile/clones, a second
  device, permission revocation outside locked windows, and device-admin
  deactivation remain possible. The guarantee is narrower and real: no
  in-app path weakens the contract.
- Reels/Shorts detection is heuristic (class, description, view-id, scroll
  events). App updates can rename internals; app-level blocking still
  covers. Browsers that hide their URL bar can slip website rules —
  blocking the browser covers fully.
- Notification heads-up flash/sound can appear for a moment before
  cancellation; that is Android platform behaviour.
- A secure lock screen (PIN/pattern/fingerprint) cannot be bypassed — the
  shield shows over it and emergency calling works, unlocking stays yours.
- Grayscale-per-app is not offered: it needs privileged access a normal
  install does not have, and a fake tint would be dishonest.
- **iOS is gated on Apple.** Blocking needs the Family Controls
  entitlement; notification suppression, Reels interception, delay-open
  and website enforcement have no iOS equivalent. Parity is not claimed.
- Device verification across OEM Android variants is ongoing; run
  [docs/qa-checklist.md](docs/qa-checklist.md) before store submission.

## Platforms

- **Android first** (`com.military.proton`, minSdk 26): Flutter UI + native
  Kotlin blocker — AccessibilityService, UsageStats, NotificationListener,
  ShieldActivity, exact alarms, boot recovery, WorkManager, encrypted
  policy store, device-admin guard, home widget and shortcuts.
- **iOS**: Swift FamilyControls/ManagedSettings/DeviceActivity bridge and
  shield, entitlement-gated — see [ios/README.md](ios/README.md).
- **Backend (dormant)**: Supabase Postgres + Edge Functions, RLS
  deny-by-default, one ratchet function, deterministic anchor engine with
  golden fixtures shared with the Dart client.

## Single foundation

One source of truth per concern — change it there, everything changes:
one theme/token set, reusable widgets, one `DisciplineContract`, one policy
projection read by UI/native/server, one anchor engine, one ratchet check.
Field mapping and design decisions live in
[docs/architecture.md](docs/architecture.md); the reference-feature plan
(where each idea sits, unified algorithm, transitions) lives in
[docs/reference-plan.md](docs/reference-plan.md).

Reference blocker apps (Curbox, Mindful, FocusForge, Nudge, NoScroll) were
studied for **feature ideas and arrangement only**. Every line of code,
text and artwork here is original; nothing was copied from them.

## Build a release APK (GitHub Actions)

Releases are built by GitHub Actions, only on the owner's word:

- **Manual:** GitHub → Actions → *Release APK* → **Run workflow**.
  Analyze → test → split-per-ABI APKs
  (`military_proton_android_v<version>+<run>_<abi>.apk`) attached to the run
  and to a GitHub Release (`v<version>+<run>`).
- **Tagged:** push a version tag (e.g. `v1.0.0`) to build and publish.
- **Never on push:** an ordinary push runs only CI analyze/test and builds
  no APK.

Signing: if the signing secrets (`KEY_STORE`, `STORE_PASSWORD`, `KEY_ALIAS`,
`KEY_PASSWORD`) are absent, CI falls back to a debug-signed, installable APK
and the release notes say so. The owner has declined a release keystore for
now; configure one before any public/store distribution.

## Local development

```bash
flutter pub get
flutter run
flutter analyze
flutter test
```

No dart-defines are needed for the offline build. The dormant backend, if
ever provisioned, is documented in [supabase/README.md](supabase/README.md);
its SQL tests must run only against a disposable database.

## Repository map

```text
ratchet-90/
  lib/                  Flutter app — domain, data adapter, foundation, ui
  android/              Android app + native Kotlin blocker
  ios/                  iOS Screen Time extensions (Swift) + setup notes
  test/                 Dart unit/widget tests
  supabase/             Dormant backend — migrations, functions, SQL tests
  spec/                 Anchor golden fixtures (server + Dart)
  docs/                 Architecture, reference plan, threat model, privacy,
                        terms, store compliance, QA checklist, release
  .github/workflows/    CI (analyze/test) + Release APK (manual/tag only)
```

## Documentation

[Architecture](docs/architecture.md) ·
[Reference plan](docs/reference-plan.md) ·
[Threat model](docs/threat-model.md) ·
[Privacy policy](docs/privacy-policy.md) ·
[Terms](docs/terms.md) ·
[Store compliance](docs/store-compliance.md) ·
[QA checklist](docs/qa-checklist.md) ·
[Release](docs/release.md)

## Status

Version **1.0.0**. Android build pipeline produces installable APKs through
the manual Release workflow; feature work is device-tested by the owner
screenshot by screenshot. Screenshots for this README will be added from a
verified device build — no mockups presented as real.

## License

Proprietary — all rights reserved. No part of this repository may be copied,
modified, or distributed without the owner's written permission.

<div align="center">

**Military Proton — temporary pain, good result. You are not trapped; you are committed.**

</div>
