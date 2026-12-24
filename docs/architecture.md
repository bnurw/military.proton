# Military Proton — Architecture

App name: **Military Proton** (`com.military.proton`). Repository and
internal codename: `ratchet-90` — database objects (`ratchet90_*`), the
`RATCHET90_TIME_ATTESTATION_SECRET` env var, the `ratchet90-time-v1`
attestation payload tag and the Supabase `project_id` keep the codename
on purpose: they are not user-visible, and renaming them would risk
breaking the tested SQL for zero user benefit.

Military Proton is a multi-faith 90-day military-routine, dopamine-detox, deep-work
and gaming/notification blocker built on one rule: **after the contract is
signed, discipline can only become stricter for 90 days. It can never become
weaker.**

## Single foundation (one source of truth)

Binding rule: **change it there, nowhere else.** The same logic is never
duplicated per feature, per platform, or per layer.

| Concern | Single source of truth | Everything else must |
| --- | --- | --- |
| Rules | Rows in Postgres `public.locked_rules` (canonical) | Never store a second editable copy; the client `policy` JSON is a derived projection from `ratchet90_policy_projection(contract_id)` |
| Ratchet validation | `public.ratchet90_assert_tightening(old, new)` in the migration | `tighten_contract` / `add_locked_rule` RPCs AND the `locked_rules` / `contracts` guard triggers all call this one function; client checks are UX hints only |
| Window containment | `ratchet90_window_contained()` (+ `ratchet90_minute_in_window`) | Reused for every window comparison; overnight logic exists only here |
| Anchor calculation | `supabase/functions/_shared/anchors.ts` — one solar core + per-faith definition registry | Dart client consumes the same golden fixtures (`spec/anchor-fixtures.json`); regenerate fixtures when math changes, never hand-edit expected times |
| Anchor persistence | `daily_anchors` rows, immutable once written | Regeneration is idempotent and keeps the original; disagreement >120s raises `ANCHOR_CONFLICT` |
| Scorecards | `weekly_scorecards` VIEW over `daily_logs` | One derivation, always current; no refresh job, no stored copy |
| Design tokens | The app's single theme/token definition | Every screen consumes tokens; no per-screen colours/fonts |
| Platform channel contract | Dart `lib/foundation/constants.dart` (channel `com.military.proton/policy`, method names) + `lib/data/policy_adapter.dart` (payload shapes) | Kotlin/Swift implement it; they do not invent payload shapes |
| Client wire shapes | `lib/data/policy_adapter.dart` — the ONE Dart adapter deriving backend policy/locked-config, native projection and API request bodies from the one `DisciplineContract` model | UI, store and API client never construct policy JSON themselves |
| Server time | `server_time()` RPC + `server-time` Edge Function HMAC attestation | Clients derive "now" from attested server time + monotonic elapsed; drift is reported to `log_bypass_attempt` |

## Phase 1 schema (Postgres / Supabase, strict RLS)

```text
users            id (= auth.users id), email, faith_mode, timezone, lat, lng, created_at
contracts        id, user_id, start_date_utc, end_date_utc (= start + 90d, exclusive),
                 status ACTIVE|COMPLETED, signed_at_utc, agreement_hash,
                 + goal, faith_mode, timezone, lat, lng, strictness, version,
                   locked_config (immutable signed config jsonb)
locked_rules     id, contract_id, rule_type APP_BLOCK|NOTIF_BLOCK|DEEP_WORK|GAMING_CAP,
                 target_identifier, daily_limit_minutes,
                 window_start_anchor, window_end_anchor, is_locked, created_at_utc
daily_anchors    id, user_id, contract_id, date_local, faith_mode, anchor_name,
                 start_utc, end_utc, seasonal_mode, is_required
daily_logs       id, contract_id, date_local, anchor_id, anchor_name,
                 status COMPLETED|MISSED, deep_work_minutes, gaming_minutes,
                 bypass_attempts
weekly_scorecards  VIEW: contract_id, week_number, consistency_pct,
                 total_deep_work_mins, total_gaming_mins, missed_anchors,
                 total_bypass_attempts
contract_events  append-only hash-chained ledger (seq, prev_hash, event_hash)
```

`public.users` is the profile keyed 1:1 to Supabase `auth.users` (auth owns
credentials; this table owns the locked discipline identity). Faith /
timezone / lat / lng freeze while a contract is ACTIVE (trigger on `users`
and identity columns on `contracts`).

Window anchor encoding — one encoding everywhere (SQL, TS, Dart, Kotlin):
`minute:1320` or `clock:22:00` (clock time), `fajr+45` / `sunrise-10` /
`maghrib` (anchor reference), NULL = all day. Deep-work rules use anchor
references so blocks sit **between spiritual windows** and move with the
sun while never being reschedulable: placement is a pure function of
(locked rules, date, anchors).

RLS is deny-by-default on every table: SELECT-own policies only, and
INSERT/UPDATE/DELETE grants are revoked from `anon`/`authenticated`
entirely. The only write paths are SECURITY DEFINER RPCs. There is no
pause, skip, reset, delete-contract or streak-repair RPC.

### Naming map (canonical projection ↔ client models)

| DB / API (snake_case, canonical) | Dart model | Android `Policy.kt` | Ratchet rule |
| --- | --- | --- | --- |
| `locked_rules` APP_BLOCK `target_identifier` → `policy.blocked_apps` | `blockedApps` | `blockedPackages` | Superset only |
| NOTIF_BLOCK rows → `policy.notification_windows[]` (`target`, `start_minute`, `end_minute`) | `notificationBlockWindows` | `notificationBlockWindows` | Each old window contained in new union (per target) |
| DEEP_WORK rows → `policy.deep_work_blocks[]` (`label`, `window_start_anchor`, `window_end_anchor`, `daily_limit_minutes`) | `deepWorkBlocks` (`startMinute`, `durationMinutes`, `label`) | derived `blockWindows` | Locked at signing |
| GAMING_CAP `daily_limit_minutes` → `policy.gaming_limit_minutes` | `gamingLimitMinutes` | `gamingDailyLimitMinutes` | May only fall |
| `contracts.strictness` → `policy.strictness` | `strictness` | `strictness` | 1–5, may only rise |
| `locked_config.anchor_offsets` | `anchorOffsetsMinutes` | — | Locked |
| `locked_config.emergency_contacts[]` (`name`, `phone`, max 2) | `emergencyContacts` | whitelist projection | Locked |
| `locked_config.whitelist` (all true) | fixed categories | fixed in `Whitelist` | Locked, always allowed |
| `locked_config.islam_method` / `asr_factor` | `islamicMethod` / `asrShadowFactor` | — | Locked (Karachi 18/18, MWL 18/17; Hanafi Asr factor 2) |
| `faith_mode` (`islam`/`hinduism`/`christianity`/`buddhism`) | `FaithMode` (`islam`/`hindu`/`christian`/`buddhistUniversal`) | — | Locked; name mapping lives in the adapter |
| contract `id` (backend UUID from sign response) | `DisciplineContract.id` (local placeholder until signing, then adopted) | `contractId` | Immutable after signing |
| — (display state) | computed at sync from the anchor engine | `contractDay`, `anchorName`, `contractEndEpochMs` | Re-synced on every app launch; native stops enforcing after day 90 |

Emergency contacts: DB stores `{name, phone}`; the Dart model carries
phone-number strings — the one adapter synthesises the display name at
the boundary. The native projection (`blockedPackages`, `blockWindows`,
`notificationBlockWindows`, `gamingDailyLimitMinutes`, shield display
fields) is derived by the same adapter, never authored independently:
blocked apps are all-day (one full-day block window, `start == end`),
matching the windowless backend `APP_BLOCK` rows. Two honest gaps in the
projection: `gamingPackages` is empty because the contract model has no
per-package gaming list (the gaming cap is a global daily limit,
accounted server-side; native per-package gaming enforcement needs that
list added to the one contract model first), and `whitelistPackages` is
empty because emergency contacts are phone numbers — calls go through
the always-whitelisted dialer, and the fixed safety categories live in
the native `Whitelist`.

On-device persistence is two files written together by the channel:
`contract.json` (full Dart contract JSON, restart restore) and
`policy.json` (native projection, enforcement). An unsigned document can
never overwrite a signed one, and a signed contract cannot be cleared
on-device. The `getStatus` map keys are the Dart `BlockerStatus` keys
(`accessibilityEnabled`, `notificationAccessEnabled`,
`usageAccessEnabled`, `policySynced`, `blockingActive`) plus
`overlay`/`exactAlarm`/`notifications` extras; `blockingActive` is
defined once in Kotlin `Policy.blockingActive`.

## The ratchet invariant (formal)

While `status='ACTIVE'` and server `now() < end_date_utc`:

- DELETE on `contracts` or `locked_rules` → `CONTRACT_LOCKED_NO_WEAKENING`
  (HTTP 403 at the API layer).
- A proposed policy `P'` replacing current projection `P` is accepted iff
  `ratchet90_assert_tightening(P, P')` passes: blocked apps superset;
  every notification/app-block window contained in the new union (exact
  1440-minute check, overnight-safe); gaming limit not higher; strictness
  not lower; deep-work blocks, anchor offsets, emergency contacts and
  whitelist identical.
- INSERT of stricter rules and tightening UPDATEs are allowed; the
  `locked_rules` trigger builds the candidate projection for every row
  change and runs the same assertion, so direct table-owner writes are
  checked too.
- `version` increments by exactly 1 per accepted tightening, under a row
  lock with optimistic concurrency (`VERSION_CONFLICT` on stale clients).
- `agreement_hash` = sha256 of canonical contract + rules state, refreshed
  on every accepted tightening; every change appends a hash-chained
  `contract_events` row.

Emergency contacts are locked on purpose: an editable whitelist is a
loosening vector. System whitelist categories (emergency calls, dialer,
alarms, bank/SMS OTP) are always allowed by the native layer.

## Multi-faith anchor engine

`supabase/functions/_shared/anchors.ts`: pure, deterministic, one NOAA
solar core + one definition registry per faith mode.

- **Islam:** Fajr/Dhuhr/Asr/Maghrib/Isha; method Karachi (18°/18°) or MWL
  (18°/17°) and Hanafi Asr (shadow factor 2) chosen at signup and locked;
  Ramadan (Hijri month 9 via Intl Islamic calendar — arithmetic variant,
  can differ a day from local moon-sighting; the locked rule is stated
  plainly) adds Suhoor/Iftar and `seasonal_mode=ramadan`; Friday Jumu'ah
  replaces Dhuhr.
- **Hinduism:** Brahma Muhurta (sunrise−96m), morning/evening (Sandhya)
  Aarti from sunrise/sunset; fasting flag.
- **Christianity:** fixed dawn/dusk prayer windows (06:00 / 18:00 local),
  Sunday Sabbath detection, Lent via Gregorian computus.
- **Buddhism / Universal:** sunrise/sunset meditation; digital-fast flag.
- **Deep work:** generated between anchors from locked anchor references
  (e.g. `fajr+90` → `dhuhr-30`, capped by `daily_limit_minutes`).
- **High latitude:** when the sun never reaches a depression angle, the
  angle/60-of-night rule applies and the anchor is flagged `estimated`.

`POST /contracts/anchors/generate` computes a range (≤92 days) and
persists via `persist_daily_anchors`: idempotent, existing rows kept,
>120s disagreement raises `ANCHOR_CONFLICT` — anchors never move.
Unit tests: `supabase/functions/_shared/anchors.test.ts` (Deno).
Golden fixtures shared with Dart: `spec/anchor-fixtures.json`.

## Time and anti-cheat model

- **Server clock is truth.** Signing derives day 1 (contract-local
  midnight) from server time in the locked timezone. Anchor completion
  accepts no client date/time. Streak evaluation judges elapsed days by
  the server clock; incomplete days become permanent MISSED logs.
- **Attested time on device.** `server-time` Edge Function returns an
  HMAC-signed UTC attestation; the client advances it with the monotonic
  clock, never the wall clock. Detected drift is reported to
  `POST /contracts/bypass-attempt` → `log_bypass_attempt` increments
  `daily_logs.bypass_attempts` (server-dated, cannot decrease).
- **Timezone is contract state.** Travel does not rewrite the day
  boundary. Anchor clock times recalculate daily from the locked rule.
- **Append-only history.** Ledger, daily anchors and recorded outcomes
  are trigger-protected; MISSED never flips; metrics/bypass counters
  only increase.
- **Reinstall restores, never resets.** One ACTIVE contract per user
  (partial unique index); signing in returns the same locked contract.
- **Offline is fail-closed.** Cached signed policy keeps blocking; only
  tightening may queue.

## API

Edge Functions (OpenAPI: `docs/openapi.yaml`): `contracts` (sign, tighten,
rules, contract, anchors/generate, anchors/complete, bypass-attempt,
metrics, streak/evaluate, scorecard) with Supabase JWT verification and
error mapping — weakening → **403 `CONTRACT_LOCKED_NO_WEAKENING`**,
version conflict → 409, invalid policy → 422, not found → 404.
`server-time` is the signed attestation endpoint.

## Android vs iOS capability matrix (honest)

| Capability | Android | iOS |
| --- | --- | --- |
| Block selected apps | Yes — AccessibilityService + UsageStats foreground detection, shield screen | Yes — ManagedSettings shields via FamilyControls (opaque app tokens; the app never learns which apps were picked) |
| Block gaming by time limit | Yes — usage measurement + shield | Partial — DeviceActivity thresholds + shield; measurement granularity is Apple's |
| Suppress other apps' notifications | Yes — NotificationListenerService during block windows | **No** — iOS does not let an app suppress other apps' notifications; only Focus/notification-summary guidance is possible |
| Exact anchor alarms | Yes — exact alarms + foreground service (permissions declared) | Limited — local notifications; no true alarm API for third parties |
| Prevent uninstall / permission revocation | **No** — user can uninstall, revoke accessibility, or use Safe Mode | **No** — user can revoke Screen Time authorisation or delete the app |
| Store gate | Play AccessibilityService declaration (core-functionality justification) | Apple Family Controls entitlement approval required before distribution |
| Server ratchet, streak, contract | Identical — enforced in Postgres for both | Identical |

"Hard lock" therefore means: **no in-app or API path exists to weaken the
contract, and server state survives reinstall** — not that the operating
system can be overridden. Stores and both OSes require that the user can
always remove the app; pretending otherwise would be dishonest and would get
the app rejected.

## Safety whitelist

Always allowed, in this precedence, above every block rule: emergency calls,
phone dialer, system alarms, critical bank/SMS OTP notifications, and up to
2 emergency contacts named at signing. The whitelist categories cannot be
disabled in policy (validation rejects any `false`), and the native layer
enforces them even if a policy document were somehow corrupted.
