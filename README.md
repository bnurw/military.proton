# Military Proton

> **Offline-first (owner decision, 2026-12-24):** Military Proton
> requires no account, login, server, or network. Signing, the
> contract, day records, and enforcement all live on the phone in
> encrypted local storage (Android Keystore AES-GCM / iOS Keychain).
> Nothing leaves the device. The Supabase backend in this repo is
> dormant optional/future code, not required and not contacted by
> the shipped build. Honest limit, accepted by the owner: clearing
> app storage or uninstalling removes enforcement and all local
> data — there is no server backstop or restore.

Multi-faith 90-day discipline app. Repository/internal codename:
`ratchet-90` (database objects and env names keep the codename; the app
is **Military Proton**, `com.military.proton`).

A multi-faith 90-day military routine, dopamine detox, deep-work and
gaming/notification blocker — built on a **one-way ratchet contract**.

On onboarding you choose your faith/spiritual mode, set your 90-day goal,
configure your blocked apps, notification-block windows and gaming limits,
and sign a binding digital agreement. From that moment, for 90 days:

- Rules can only **tighten**. Add blocked apps, extend block windows, lower
  the gaming limit, raise strictness — any time.
- Nothing can **weaken**. No removing a blocked app, no shrinking a window,
  no moving prayer/anchor times or deep-work blocks, no pause, no skip, no
  streak reset. Those operations do not exist in the app or the API.
- The **phone is the authority**. Contract, streak and timestamps live in
  encrypted local storage; time is anchored to the monotonic clock so
  wall-clock changes are detected and logged locally. Clearing storage
  or uninstalling removes everything (accepted offline limit).
- Safety always wins: emergency calls, the dialer, system alarms, ongoing
  and call/alarm notifications, your default SMS app (SMS OTPs included)
  and up to 2 emergency contacts named at signing are always allowed. A
  bank app's own push OTP is not whitelisted and can be suppressed during
  locked windows — see [docs/privacy-policy.md](docs/privacy-policy.md).

Faith modes: **Islam** (five daily prayers, Ramadan Suhoor/Iftar shift,
Jumu'ah), **Hinduism** (Brahma Muhurta, morning/evening Aarti/Puja, fasting
mode), **Christianity** (morning/evening prayer, Sunday Sabbath, Lent), and
**Buddhism / Universal** (sunrise/sunset meditation, digital fast).

The interface is deliberately low-dopamine: calm, high-contrast typography,
no confetti, no gamified push spam, no flashy animation.

## Single foundation

One source of truth per concern — change it there, everything changes; never
duplicate the same logic per feature. The canonical policy schema, the single
SQL ratchet function used by both the RPC and the database trigger, the
anchor registry, design tokens and the platform-channel contract are listed
in [docs/architecture.md](docs/architecture.md), including the exact
snake_case (DB) ↔ Dart ↔ Kotlin field-name mapping.

## Stack

- **App:** Flutter (Dart) at the repo root, with native Kotlin for the
  Android blocker (AccessibilityService, UsageStats, NotificationListener)
  and native Swift for iOS Screen Time (FamilyControls, ManagedSettings,
  DeviceActivity).
- **Backend (Phase 1 + 2):** Supabase — Postgres schema (`users`, `contracts`,
  canonical `locked_rules`, `daily_anchors`, `daily_logs`,
  `weekly_scorecards` view, hash-chained `contract_events`) with RLS
  deny-by-default and trigger-enforced one-way ratchet
  (`CONTRACT_LOCKED_NO_WEAKENING`, HTTP 403 at the API), a deterministic
  multi-faith anchor engine (Karachi/MWL, Hanafi Asr, Ramadan, Brahma
  Muhurta, Sabbath/Lent, sunrise/sunset meditation), `contracts` +
  `server-time` Edge Functions, and an OpenAPI spec
  ([docs/openapi.yaml](docs/openapi.yaml)). See
  [supabase/README.md](supabase/README.md).
- **Docs:** [architecture](docs/architecture.md) ·
  [threat model](docs/threat-model.md) ·
  [store compliance](docs/store-compliance.md) ·
  [privacy policy](docs/privacy-policy.md) · [terms](docs/terms.md) ·
  [QA checklist](docs/qa-checklist.md) · [release](docs/release.md)

## Folder structure

```text
ratchet-90/
  lib/                  # Flutter app (domain, data adapter, foundation, ui)
  android/              # Android app + native Kotlin blocker
  ios/                  # iOS Screen Time extensions (Swift) + setup notes
  test/                 # Dart unit/widget tests
  supabase/
    migrations/         # Phase 1 Postgres schema, RLS, ratchet RPCs, triggers
    functions/          # contracts API, server-time attestation, anchor engine
    tests/              # SQL tests: every weakening attempt must fail
  spec/                 # anchor golden fixtures shared server + Dart client
  docs/                 # architecture, OpenAPI, threat model, store compliance,
                        # privacy/terms, QA checklist, release instructions
  .github/workflows/    # CI + release APK build
```

## Build a release APK (GitHub Actions)

Releases are built by GitHub Actions, the same way as Imishong Tunes:

- **Manual:** GitHub → Actions → *Release APK* workflow → **Run workflow**
  (`workflow_dispatch`). Split-per-ABI APKs
  (`military_proton_android_v<version>+<run>_<abi>.apk`) are attached to
  the workflow run and to a GitHub Release.
- **Tagged:** push a version tag (e.g. `v1.0.0`) and the release workflow
  builds and publishes the APKs to that tag's GitHub Release.
- **Never on push:** an ordinary push to `main` runs only CI
  analyze/test (`ci.yml`) and builds no APK. Release builds happen only
  when the owner dispatches the workflow or pushes a version tag.

Signing is optional for a first build: if the signing secrets
(`KEY_STORE` base64 keystore, `STORE_PASSWORD`, `KEY_ALIAS`,
`KEY_PASSWORD` — same names as Imishong Tunes) are not configured in the
repository, CI falls back to a debug-signed APK so the pipeline still
produces an installable artifact, and the release notes say so.
Configure the secrets before any public distribution — a debug-signed
build must never ship to users. Backend configuration is passed via
dart-defines from repository variables/secrets (`SUPABASE_URL` variable,
`SUPABASE_ANON_KEY` secret); unset means a local-only build. No keys
live in this repo.

The binary `android/gradle/wrapper/gradle-wrapper.jar` is not in this
repository (text-only snapshot pushes cannot carry it); both workflows
download the official Gradle 8.14.3 wrapper when it is missing. For
local Android builds, fetch it once the same way or run
`flutter create --platforms=android .` to regenerate the wrapper.

## Local development

```bash
flutter pub get
flutter run \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon-key> \
  --dart-define=RATCHET90_TIME_ATTESTATION_SECRET=<attestation-secret>

flutter analyze
flutter test
```

Backend (local Supabase):

```bash
supabase start
supabase db reset
supabase functions serve contracts
supabase functions serve server-time
psql "$DATABASE_URL" -f supabase/tests/ratchet_test.sql
deno test supabase/functions/_shared/anchors.test.ts
```

The SQL tests create a throwaway user and leave append-only rows behind by
design — run them only against a disposable database, never production.

## Phase 2 / 3 status

Phase 2 (native enforcement): Android Accessibility/UsageStats/
NotificationListener blocker with locked anchor+deep-work windows,
Reels/Shorts interception, daily+weekly gaming caps, Device Admin
uninstall guard, reboot recovery, tamper detection synced to
`bypass_attempts`, reinstall restore from server. iOS FamilyControls
bridge + extensions (entitlement-gated, see `ios/README.md`). Backend
policy v2: `gaming_apps`, `gaming_weekly_limit_minutes`,
`block_short_video`, five tamper kinds, restore payload — ratchet
enforced in Postgres for all of them.

Phase 3 (UI + release hardening): onboarding/contract-signing flow,
Today command center, 90-day grid, gaming/scorecard analytics,
increase-only locked settings, lock overlay, encrypted offline cache,
privacy/terms texts, store declarations, QA checklist and release
instructions (`docs/`).

## Status and honest limitations

- **Android is the lead platform.** The full blocking promise (apps, gaming
  limits, notification suppression) is deliverable there, subject to Play's
  AccessibilityService declaration.
- **iOS is gated on Apple.** App blocking requires Apple's Family Controls
  entitlement approval, which has no guaranteed timeline. iOS also cannot
  suppress other apps' notifications the way Android can; feature parity is
  not claimed.
- **No app can truly trap its user.** Uninstall, permission revocation, Safe
  Mode, a second device, or deleting the account (Settings/Locked screen,
  typed DELETE; session clears after server confirmation and
  enforcement ends on uninstall) always remain possible — the OS and
  the stores require
  it. What Military Proton guarantees is that no
  in-app or API path weakens the contract, the server record survives
  reinstall, and a broken streak stays broken.
- **Device verification is pending** for the native blocker layers; code and
  SQL tests are not a substitute for testing on real phones across OEM
  Android variants. Run `docs/qa-checklist.md` before store submission.
- **Backend is not yet deployed** to a hosted Supabase project, and no
  APK has been built yet — release builds happen only on the owner's
  word (`docs/release.md`).
- Anchor clock times (Fajr, sunrise, …) are recalculated daily from the
  locked rule — faith mode, method, location, offsets. The rule is frozen;
  the sun is not.

## License

Proprietary — all rights reserved. No part of this repository may be copied,
modified, or distributed without the owner's written permission.
