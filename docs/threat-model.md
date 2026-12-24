# Military Proton — Threat Model

> **Offline-first (owner decision, 2026-12-24):** Military Proton
> requires no account, login, server, or network. Signing, the
> contract, day records, and enforcement all live on the phone in
> encrypted local storage (Android Keystore AES-GCM / iOS Keychain).
> Nothing leaves the device. The Supabase backend in this repo is
> dormant optional/future code, not required and not contacted by
> the shipped build. Honest limit, accepted by the owner: clearing
> app storage or uninstalling removes enforcement and all local
> data — there is no server backstop or restore.

The adversary is usually the user's own weaker moment, not a third party.
The goal is not to make escape physically impossible — no store-compliant
app can do that — but to remove every *easy, in-app, reversible* escape, so
breaking the contract requires a deliberate, visible, consequential act
(uninstall, new account) rather than a tired tap at 1 a.m.

## Assets

- Contract integrity (rules cannot weaken for 90 days)
- Streak truth (missed days stay missed)
- Anchor/block timing truth (server time, not device time)
- Account identity (the contract follows the account, not the install)

## Threats, mitigations, residual risk

### 1. Device clock manipulation
- **Attack:** set the phone clock forward to end a block window, backward to
  redo a missed anchor, or across midnight to skip a day.
- **Mitigation:** all state-changing RPCs derive dates/timestamps from the
  server clock and accept no client time. On device, "now" comes from an
  HMAC-signed server-time attestation advanced by the monotonic clock, which
  wall-clock changes do not affect. Contract timezone is locked at signing,
  so timezone-hopping cannot move the day boundary either.
- **Residual:** a user who stays offline indefinitely runs on the last
  attestation + monotonic clock; monotonic time still advances correctly, so
  blocks still end at the right real moment. Reboot resets monotonic origin,
  so after reboot the client must re-attest before trusting local time and
  stays fail-closed until it can.

### 2. Reinstall / clear app data
- **Attack:** delete the app or wipe its data to "start over".
- **Mitigation:** the contract is account-bound in Postgres. Signing in again
  restores the same contract, version, policy and streak history. One active
  contract per user is enforced by a partial unique index; there is no
  delete-contract RPC.
- **Residual:** uninstalling does remove on-device blocking until reinstall —
  both OSes guarantee the user can remove an app. The contract and streak
  consequences survive; the shield does not. This is a store/OS limit, stated
  honestly in the README.

### 3. Safe Mode / revoking permissions (Android)
- **Attack:** boot into Safe Mode (third-party apps disabled), revoke the
  accessibility service, force-stop, or disable notifications/alarms.
- **Mitigation:** the app detects missing permissions on next launch, shows a
  calm repair screen, and records the gap; anchor/streak evaluation on the
  server is unaffected, so a Safe-Mode evening still produces a missed day if
  anchors were not completed. Blocking resumes as soon as permissions return.
- **Residual:** while permissions are revoked, other apps are usable. No
  Play-compliant API can prevent revocation. Device Owner mode could, but it
  is enterprise-only and not available to a consumer Play listing.

### 4. New account / account sharing
- **Attack:** register a fresh account with a clean contract; or share one
  account across devices/people to blur responsibility.
- **Mitigation:** a new account starts a *new* 90 days from day 1 — it does
  not shorten the old contract, it abandons it, and the abandoned contract
  remains on record. Email confirmation and rate limits raise the cost of
  throwaway accounts.
- **Residual:** a determined user can always create a new identity. This is
  inherent to any account system without identity verification, which would
  be disproportionate and privacy-hostile for a discipline app. The design
  makes abandonment visible and costly (lose all progress), not impossible.

### 5. Offline operation
- **Attack:** aeroplane mode to stop the server "seeing" a missed day or to
  freeze a block window.
- **Mitigation:** the cached signed policy keeps blocking offline
  (fail-closed). Only tightening actions may queue; loosening does not exist
  in the domain model. Streak evaluation happens server-side whenever the
  client next syncs, judging elapsed days by server time — going offline
  delays the verdict, it does not change it.
- **Residual:** anchor completions recorded offline can only be submitted on
  reconnect, and the server stamps submission time, so an offline completion
  claimed for yesterday cannot be backdated. Users are told anchors need a
  connection to count; the whitelist (calls, alarms, default SMS app)
  never needs one.

### 6. Root / jailbreak / modified client
- **Attack:** patch the app, hook the platform channel, forge policy cache,
  extract the time-attestation secret from the binary.
- **Mitigation:** the server never trusts the client: ratchet validation,
  dates, streaks and hashes are all computed in Postgres. A modified client
  can lie to itself but cannot weaken the stored contract, flip a missed
  day, or forge a completion timestamp. Play Integrity / App Attest checks
  can be layered on RPCs to reject obviously tampered clients.
- **Residual:** on a rooted device the on-device shield can be disabled
  locally. Server truth still stands, and reinstalling the genuine app
  restores the same contract. The HMAC attestation secret shipped in the
  binary is tamper-evidence against casual clock tricks, not a root-proof
  secret — which is why no security decision depends on it alone.

### 7. Direct database / API abuse
- **Attack:** call PostgREST directly with the anon key + user JWT, try to
  UPDATE contracts, DELETE events, or call internal helper functions.
- **Mitigation:** RLS deny-by-default with SELECT-own-only policies; INSERT/
  UPDATE/DELETE grants revoked from `authenticated` and `anon`; internal
  helpers have EXECUTE revoked; the only write paths are SECURITY DEFINER
  RPCs with pinned `search_path`; BEFORE UPDATE/DELETE triggers re-run the
  ratchet and append-only checks even for the table-owner path.
- **Residual:** a leaked service-role key would bypass RLS (true of every
  Supabase project). It must never ship in the app or the repo; triggers
  still block contract weakening and ledger mutation, but key hygiene is an
  operational requirement, documented in `supabase/README.md`.

### 8. Social / whitelist abuse
- **Attack:** name a gaming friend as an "emergency contact", or disable the
  OTP/alarm whitelist to make the phone unusable and justify abandoning.
- **Mitigation:** emergency contacts (max 2) and whitelist categories are
  locked at signing; validation rejects any whitelist category set to
  `false`; the native layer always allows emergency calls, dialer, alarms,
  ongoing/call/alarm-category notifications and the default SMS app
  (SMS OTPs) regardless of policy. A bank app's own push OTP is not
  whitelisted and can be suppressed in locked/notification windows —
  a usability/safety disclosure, not a loophole: widening the whitelist
  to arbitrary "bank" packages would be one.
- **Residual:** the user chooses the two contacts at signing, before the
  contract binds. Onboarding copy must make the consequence explicit.

### 9. Account deletion as escape
- **Attack:** delete the account mid-contract to end enforcement.
- **Mitigation:** deletion is deliberately possible (store policy and
  user rights require it) but it is an account exit, not a weakening
  path: Settings/Locked screen + typed DELETE, server deletes account,
  contract, rules and records together, the local session clears only
  after server confirmation, and on-device enforcement ends on
  uninstall. An offline or failed deletion does not silently unlock
  the device.
- **Residual:** a determined user can delete the account and start over
  as a new identity, losing all progress. That is the honest,
  consequential exit the design intends to leave open.

## Out of scope

- Preventing use of a second phone, a computer, or someone else's device.
  No app can do this; the contract governs this device and this account.
- Identity verification, biometric presence proofs, or location surveillance.
  Disproportionate for the product and a store-review/privacy risk.
