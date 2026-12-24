# Military Proton — Production Release Instructions

> **Offline-first (owner decision, 2026-12-24):** Military Proton
> requires no account, login, server, or network. Signing, the
> contract, day records, and enforcement all live on the phone in
> encrypted local storage (Android Keystore AES-GCM / iOS Keychain).
> Nothing leaves the device. The Supabase backend in this repo is
> dormant optional/future code, not required and not contacted by
> the shipped build. Honest limit, accepted by the owner: clearing
> app storage or uninstalling removes enforcement and all local
> data — there is no server backstop or restore.

## Owner rules (binding)

- **APK builds only on the owner's word.** Ordinary pushes run CI
  analyze/test only. The release workflow runs on `workflow_dispatch`
  or a `v*` tag — never automatically.
- One foundation: change a rule in its single source (see
  `docs/architecture.md`), never per-feature copies.

## 1. Backend deploy order (Supabase)

1. Create the Supabase project (region close to users); enable email
   auth. Note the project ref, URL and anon key.
2. Apply the migration: `supabase link --project-ref <ref>` then
   `supabase db push` (migration
   `20261224000100_ratchet90_core.sql` is the whole schema — it has
   never been applied to a hosted project, so first push is clean).
3. Set function secrets: `RATCHET90_TIME_ATTESTATION_SECRET`
   (≥32 random chars; `supabase secrets set ...`). `SUPABASE_URL` /
   `SUPABASE_ANON_KEY` are injected by the runtime.
4. Deploy functions: `supabase functions deploy contracts` and
   `supabase functions deploy server-time`.
5. Smoke test: sign up a throwaway user, `POST /contracts/sign`,
   attempt a weakening `POST /contracts/tighten` (expect 403
   `CONTRACT_LOCKED_NO_WEAKENING`), `GET /contracts/contract`
   (restore payload), bypass-attempt with each kind.
6. Never run `supabase/tests/ratchet_test.sql` against production —
   disposable database only.

## 2. App configuration (dart-defines)

Builds take backend config at compile time; no keys in the repo:

```bash
flutter build apk --release \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon-key> \
  --dart-define=RATCHET90_TIME_ATTESTATION_SECRET=<attestation-secret>
```

In GitHub Actions these come from repository variable `SUPABASE_URL`
and secrets `SUPABASE_ANON_KEY` (+ attestation secret if client-side
verification is enabled). Unset = local-only build (no server contract).

## 3. Version bump

- `pubspec.yaml` `version: X.Y.Z+N` — bump before tagging; the release
  workflow names APKs `military_proton_android_v<X.Y.Z>+<run>_<abi>.apk`
  and uses the run number as build number.
- Tag `vX.Y.Z` only when the owner says release.

## 4. Signing

- Android: create the upload keystore once, back it up offline, and set
  repository secrets `KEY_STORE` (base64 of the .jks), `STORE_PASSWORD`,
  `KEY_ALIAS`, `KEY_PASSWORD` (same names as Imishong Tunes). Without
  them CI falls back to a debug-signed APK for pipeline testing only —
  **never distribute a debug-signed build**. Keep the same key for the
  life of the app; Play App Signing enrolment recommended.
- iOS: Apple Developer Program, App ID `com.military.proton` + three
  extension IDs, Family Controls entitlement approval first
  (`ios/README.md`), distribution certificate + provisioning profiles
  with the App Group on all four targets.

## 5. Release build (GitHub Actions)

1. Confirm CI (analyze + test) green on `main`.
2. Owner says build → GitHub → Actions → *Release APK* → Run workflow
   (or push the version tag).
3. Verify: workflow green, `apksigner verify` step passed, split-per-ABI
   APKs attached to the run + GitHub Release, release notes state the
   signing mode honestly.
4. Install the arm64 APK on a real phone and run
   `docs/qa-checklist.md` before any store submission.

## 6. Store submission

Google Play:
1. Play Console app (`com.military.proton`), production track.
2. Declarations per `docs/store-compliance.md`: AccessibilityService
   core-functionality declaration with disclosure video/text
   (`canRetrieveWindowContent=true`, window-state + content-changed
   events — declare exactly as shipped), notification-listener
   disclosure (including bank-app push OTP suppression),
   `SCHEDULE_EXACT_ALARM` use case, no foreground service,
   data-safety form (including exact setup coordinates and
   faith-mode data), in-app account-deletion path
   (Settings/Locked screen, typed DELETE).
3. Privacy policy URL (host `docs/privacy-policy.md` text as-is;
   support contact is the store-listing contact channel). Target API
   level per current Play rules.
4. Closed testing with real devices across OEMs before production
   rollout; accessibility blockers are review-sensitive — expect a
   human review round.

Apple App Store:
1. Family Controls entitlement approved on the App ID (gate; no
   timeline guarantee).
2. Archive from Xcode with all extension targets; TestFlight first.
3. Review notes: paste the justification from `ios/README.md`; privacy
   nutrition labels matching the privacy policy; account deletion
   in-app (5.1.1(v)).
4. Store copy must not promise iOS notification suppression or
   uninstall prevention — see honest limits in
   `docs/store-compliance.md`.

## 7. After release

- Monitor crash reports + bypass-kind distribution (a spike in
  `permission_revoked` usually means an OEM battery killer, not users).
- Backend changes: new migration file, never edit an applied one;
  re-run the SQL suite on a disposable cluster before `db push`.
- Every weakening-shaped bug report is a P0: reproduce against the
  ratchet function first, fix in the single source, add a test.
