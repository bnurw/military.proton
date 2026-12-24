# Military Proton — Backend (Supabase), Phase 1 + Phase 2

Postgres is the authority for the one-way ratchet contract. Canonical rules
live in `locked_rules` rows; the client `policy` JSON is a derived projection
(`ratchet90_policy_projection`), never a second stored copy. Clients read
their own rows (RLS) and write only through RPCs / the `contracts` Edge
Function. No pause/skip/reset operation exists. Account deletion (FA-10) is the one
delete path: `DELETE /contracts/account` removes the caller's discipline
data and returns a receipt; the auth record is removed via Supabase
admin/dashboard (cascade).

## Layout

```text
supabase/
  config.toml
  migrations/20261224000100_ratchet90_core.sql  # Phase 1 schema, RLS, triggers, RPCs
  functions/
    _shared/anchors.ts          # multi-faith anchor engine (one solar core + registry)
    _shared/anchors.test.ts     # Deno unit tests
    contracts/index.ts          # HTTP API (JWT auth, 403 CONTRACT_LOCKED_NO_WEAKENING)
    server-time/index.ts        # signed server-time attestation
  tests/ratchet_test.sql        # every weakening attempt must fail
spec/anchor-fixtures.json       # golden fixtures shared with Dart client tests
docs/openapi.yaml               # OpenAPI 3.1 for the HTTP API
```

## Apply

```bash
supabase start && supabase db reset
supabase functions serve contracts
supabase functions serve server-time
# hosted:
supabase link --project-ref <your-project-ref>
supabase db push
supabase secrets set RATCHET90_TIME_ATTESTATION_SECRET=<long-random-value>
supabase functions deploy contracts
supabase functions deploy server-time
```

Never edit an applied migration — add a new one preserving the ratchet
invariants (see migration header). Tests run against a disposable database
only (append-only fixtures are not cleaned up):

```bash
psql "$DATABASE_URL" -f supabase/tests/ratchet_test.sql
deno test supabase/functions/_shared/anchors.test.ts
```

## Schema (Phase 1)

`users` (profile keyed to `auth.users`: email, faith_mode, timezone, lat,
lng) · `contracts` (start/end_date_utc = 90 days exclusive, status
ACTIVE|COMPLETED, signed_at_utc, agreement_hash, strictness, version,
immutable `locked_config`) · `locked_rules` (APP_BLOCK / NOTIF_BLOCK /
DEEP_WORK / GAMING_CAP `gaming:daily`+`gaming:weekly` / GAMING_APP /
SHORT_VIDEO_BLOCK, target, daily_limit_minutes, window anchor refs,
is_locked) · `daily_anchors` (immutable generated windows, seasonal_mode) ·
`daily_logs` (COMPLETED|MISSED, deep-work/gaming minutes, bypass_attempts) ·
`weekly_scorecards` (VIEW over daily_logs — one derivation, no refresh) ·
`contract_events` (append-only hash-chained ledger).

Window anchor encoding, one everywhere: `minute:1320`, `clock:22:00`,
`fajr+45`, `sunrise-10`, NULL = all day.

## RPCs (all authenticated, all return jsonb)

| RPC | Purpose | Key failures |
| --- | --- | --- |
| `sign_contract(faith, goal, timezone, lat, lng, policy, locked_config)` | Sign; day 1 server-derived; rules → `locked_rules` | `INVALID_POLICY`, `INVALID_TIMEZONE`, unique violation (active contract exists) |
| `get_contract(id)` / `get_active_contract()` | Contract + locked_rules + v2 policy projection + `restore` block (reinstall restore) | `CONTRACT_NOT_FOUND` |
| `tighten_contract(id, new_policy, expected_version)` | Increase-only policy change | `CONTRACT_LOCKED_NO_WEAKENING` (→ HTTP 403), `VERSION_CONFLICT` |
| `add_locked_rule(id, type, target, limit, start_ref, end_ref, version?)` | Add one stricter rule / lower gaming cap | `CONTRACT_LOCKED_NO_WEAKENING` |
| `persist_daily_anchors(id, anchors)` | Idempotent anchor persistence; never moves | `ANCHOR_CONFLICT` |
| `complete_anchor(id, anchor_name)` | Server-stamped completion for today | `INVALID_ANCHOR`, `CONTRACT_LOCKED_NO_WEAKENING` (already MISSED) |
| `log_bypass_attempt(id, kind, drift_seconds)` | Tamper log; kind ∈ clock_tamper/timezone_change/permission_revoked/force_stop_suspected/reinstall_restore; counter only rises | `INVALID_BYPASS_KIND`, `CONTRACT_NOT_FOUND` |
| `record_daily_metrics(id, deep_work_mins, gaming_mins)` | Monotonic daily minutes | `INVALID_METRICS` |
| `evaluate_streak(id)` | Judge elapsed days permanently; completes after day 90 | `CONTRACT_NOT_FOUND` |
| `get_weekly_scorecards(id)` | Scorecards from the view | `CONTRACT_NOT_FOUND` |
| `server_time(timezone)` | Authoritative UTC now + local rendering | `INVALID_TIMEZONE` |

HTTP API: `docs/openapi.yaml`. Weakening → **403
`{error:{code:"CONTRACT_LOCKED_NO_WEAKENING",message:"…"}}`**; version
conflict → 409; invalid policy → 422; unauthenticated → 401.

## Policy + locked config documents

```jsonc
// policy (sign/tighten input; projection output has the same shape)
{
  "blocked_apps": ["com.example.game"],              // may only grow
  "notification_windows": [{ "target": "notifications:all",
    "start_minute": 1320, "end_minute": 420 }],       // may only widen, overnight ok
  "deep_work_blocks": [{ "label": "Deep work",        // locked at signing
    "window_start_anchor": "fajr+90", "window_end_anchor": "dhuhr-30",
    "daily_limit_minutes": 120 }],
  "strictness": 3,                                    // 1–5, may only rise
  "gaming_limit_minutes": 30,                         // daily cap, may only fall
  "gaming_apps": ["com.example.game"],                // may only grow
  "gaming_weekly_limit_minutes": 210,                 // weekly cap, may only fall
  "block_short_video": true                           // false -> true only
}
// locked_config (immutable after signing; defaults filled at signing)
{
  "anchor_offsets": { "fajr": 0 },                    // minutes −180..180
  "emergency_contacts": [{ "name": "…", "phone": "+8801…" }],  // max 2
  "whitelist": { "emergency_calls": true, "dialer": true,
                 "alarms": true, "otp": true },       // all true forever
  "islam_method": "karachi",                          // karachi 18/18 | mwl 18/17
  "asr_factor": 2,                                    // 2 Hanafi | 1 Shafi'i
  "fasting": false, "digital_fast": false
}
```

## Anchors

`POST /functions/v1/contracts/anchors/generate` computes a date range with
`_shared/anchors.ts` (Islam incl. Ramadan Suhoor/Iftar + Jumu'ah, Hindu
Brahma Muhurta/Sandhya Aarti, Christian fixed dawn/dusk + Sabbath/Lent,
Buddhist sunrise/sunset meditation; deep work placed between anchors) and
persists it immovably. Golden fixtures: `spec/anchor-fixtures.json` —
regenerate from the TS engine when math changes; Dart tests consume the
same file (single foundation).

## Anti-cheat clock

`POST /functions/v1/server-time {nonce, timezone_id}` returns HMAC-signed
UTC time. The client advances from the attested instant with the
monotonic clock, and on
wall-clock drift reports `POST /functions/v1/contracts/bypass-attempt`,
incrementing `daily_logs.bypass_attempts`.with its validated kind. Every state-changing RPC
re-derives time from the server clock regardless.

Client dart-defines: `SUPABASE_URL`, `SUPABASE_ANON_KEY`,
`RATCHET90_TIME_ATTESTATION_SECRET` (tamper-evidence only — anything in an
app binary can be extracted; Postgres remains the authority). No keys are
committed to the repository.

## Wave 1/2 hardening notes

- BE-01: `persist_daily_anchors` EXECUTE revoked from authenticated/anon;
  only the Edge Function service role persists, after verifying ownership
  with the caller's JWT and generating anchors from locked fields.
  Clients send only contract_id + date range.
- BE-02: `complete_anchor` enforces the server-generated
  `[start_utc, end_utc]` window (403 `OUTSIDE_ANCHOR_WINDOW`).
- BE-03: signing requires verified email (`enable_confirmations = true`)
  + immutable device fingerprint; restore reports `device_match`.
  Honest ceiling: a new verified email is still a new identity.
- BE-04/FA-08: elapsed-day MISSED judging + day-91 completion run via
  pg_cron when available and on every contract read path.
- FA-04/05/06: unified anchor spec in `functions/_shared/anchors.ts`
  header; golden cases (polar/DST/Ramadan/deep-work) in
  `spec/anchor-fixtures.json` — Dart must match.
