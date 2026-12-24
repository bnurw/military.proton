-- ============================================================================
-- Military Proton — PHASE 1: backend, database, anti-cheat & multi-faith engine
-- ----------------------------------------------------------------------------
-- SINGLE FOUNDATION (owner rule): one source of truth per concern.
--   * Rules live ONLY as rows in public.locked_rules (canonical).
--   * The policy JSON the client consumes is a DERIVED PROJECTION produced
--     by public.ratchet90_policy_projection(contract_id) — it is never
--     stored as a second, editable copy. contracts.agreement_hash is the
--     sha256 of the canonical contract+rules state (signed evidence).
--   * Ratchet validation lives ONLY in
--     public.ratchet90_assert_tightening(old_projection, new_projection),
--     called by the tighten/add-rule RPCs AND by the contracts /
--     locked_rules / users guard triggers. No duplicated checks.
--   * Window containment lives ONLY in ratchet90_window_contained().
--
-- INVARIANTS (enforced in Postgres, never trusted to the client):
--   1. A signed contract lasts exactly 90 days:
--      end_date_utc = start_date_utc + 90 days (exclusive end), where
--      start_date_utc is contract-local midnight of day 1, derived from
--      the SERVER clock in the locked timezone at signing.
--   2. While status='ACTIVE' and now() < end_date_utc: DELETE on
--      contracts/locked_rules is rejected; weakening UPDATEs are rejected
--      with CONTRACT_LOCKED_NO_WEAKENING; INSERT of stricter rules and
--      tightening UPDATEs (lower daily_limit_minutes, more blocked apps,
--      wider windows, higher strictness) are allowed.
--   3. Faith mode, goal, timezone, lat/lng, deep-work rules, anchor
--      offsets/config, emergency contacts and the safety whitelist are
--      immutable for the life of the contract.
--   4. There is NO pause, skip, reset, delete-contract or streak-repair
--      RPC, and no direct INSERT/UPDATE/DELETE grant on any table.
--   5. contract_events is append-only and hash-chained. daily_anchors
--      rows never move once persisted. A MISSED daily_log never flips.
--      bypass_attempts and recorded minutes only ever increase.
--   6. Emergency contacts are locked at signing on purpose: an editable
--      whitelist is a loosening vector. System whitelist categories
--      (emergency calls, dialer, alarms, bank/SMS OTP) are always allowed
--      by the native layer regardless of policy.
-- ============================================================================

create extension if not exists pgcrypto;

-- ----------------------------------------------------------------------------
-- Tables (owner Phase 1 schema; extensions marked)
-- ----------------------------------------------------------------------------

-- public.users is the profile keyed 1:1 to Supabase auth.users (auth owns
-- credentials/email verification; this table owns the locked discipline
-- identity). Created by trigger on signup; faith/timezone/lat/lng are set
-- at contract signing and frozen while a contract is ACTIVE.
create table public.users (
  id         uuid primary key references auth.users (id) on delete cascade,
  email      text,
  faith_mode text check (faith_mode in
               ('islam','hinduism','christianity','buddhism','universal')),
  timezone   text,                    -- IANA zone, e.g. 'Asia/Dhaka'
  lat        double precision check (lat between -90 and 90),
  lng        double precision check (lng between -180 and 180),
  created_at timestamptz not null default now()
);
comment on table public.users is
  'Profile keyed to auth.users. Faith/timezone/lat/lng freeze while a contract is ACTIVE (trigger).';

create table public.contracts (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references public.users (id) on delete cascade,
  start_date_utc timestamptz not null,  -- contract-local midnight, day 1
  end_date_utc   timestamptz not null,  -- start + 90 days (exclusive)
  status         text not null default 'ACTIVE'
                   check (status in ('ACTIVE','COMPLETED')),
  signed_at_utc  timestamptz not null,  -- server time at signing
  agreement_hash text not null,         -- sha256 of canonical contract+rules
  -- extensions: locked identity snapshot + monotonic version + signed config
  goal           text not null check (char_length(btrim(goal)) between 1 and 280),
  faith_mode     text not null check (faith_mode in
                   ('islam','hinduism','christianity','buddhism','universal')),
  timezone       text not null,
  lat            double precision not null check (lat between -90 and 90),
  lng            double precision not null check (lng between -180 and 180),
  strictness     int not null check (strictness between 1 and 5),
  version        int not null default 1 check (version >= 1),
  -- Immutable signed configuration (never updated after signing, trigger):
  -- { anchor_offsets:{...}, emergency_contacts:[{name,phone}] (max 2),
  --   whitelist:{emergency_calls,dialer,alarms,otp all true},
  --   islam_method:'karachi'|'mwl', asr_factor:1|2,
  --   fasting:bool, digital_fast:bool }
  locked_config  jsonb not null default '{}'::jsonb,
  -- BE-03: device fingerprint bound at signing (immutable, guard trigger).
  -- Raises abandonment cost; a new VERIFIED email is still a new identity
  -- (documented ceiling — no account system can bind a person).
  device_id      text not null check (char_length(btrim(device_id)) between 8 and 200),
  check (end_date_utc = start_date_utc + interval '90 days')
);
comment on table public.contracts is
  'The signed 90-day contract. Rules are canonical in locked_rules; this row carries identity, schedule, strictness and the agreement hash.';

create unique index contracts_one_active_per_user
  on public.contracts (user_id) where status = 'ACTIVE';
create index contracts_user_idx on public.contracts (user_id, signed_at_utc desc);

-- P0-5: deletion tombstone. Account deletion removes ALL user data
-- immediately (store policy), but deleting mid-contract must not be an
-- escape hatch: this row survives deletion holding ONLY a sha256 of the
-- normalised email, the bound device fingerprint and the contract end.
-- sign_contract rejects the same email_hash OR device_id while
-- contract_end_utc is in the future (DELETION_COOLDOWN). No FK to users,
-- no personal data beyond the hash; rows are inert after contract end.
create table public.deletion_tombstones (
  id               uuid primary key default gen_random_uuid(),
  email_hash       text not null check (email_hash ~ '^[0-9a-f]{64}$'),
  device_id        text check (device_id is null
                       or char_length(btrim(device_id)) between 8 and 200),
  contract_end_utc timestamptz not null,
  deleted_at       timestamptz not null default now()
);
comment on table public.deletion_tombstones is
  'Survives account deletion: sha256(email) + device fingerprint + contract end. Blocks re-signing (DELETION_COOLDOWN) until the deleted contract would have ended. Disclosed in Privacy Policy/Terms.';
create index deletion_tombstones_email_idx
  on public.deletion_tombstones (email_hash, contract_end_utc desc);
create index deletion_tombstones_device_idx
  on public.deletion_tombstones (device_id, contract_end_utc desc);

-- Canonical rule store. window_start_anchor / window_end_anchor encoding
-- (one encoding everywhere — SQL, TS anchor engine, Dart, Kotlin):
--   'minute:1320'   clock minute after contract-local midnight (0..1439)
--   'clock:22:00'   same, human form (normalised to minute: on write)
--   'fajr+45'       anchor reference: that anchor's start + offset minutes
--   'sunrise-10'    anchor reference with negative offset
--   'maghrib'       bare anchor reference
-- NULL window = applies all day (APP_BLOCK / GAMING_CAP).
create table public.locked_rules (
  id                  uuid primary key default gen_random_uuid(),
  contract_id         uuid not null references public.contracts (id) on delete cascade,
  rule_type           text not null check (rule_type in
                        ('APP_BLOCK','NOTIF_BLOCK','DEEP_WORK','GAMING_CAP',
                         'GAMING_APP','SHORT_VIDEO_BLOCK')),
  target_identifier   text not null check (char_length(btrim(target_identifier)) between 1 and 200),
  daily_limit_minutes int check (daily_limit_minutes between 0 and 10080), -- weekly GAMING_CAP row holds minutes/week
  window_start_anchor text check (window_start_anchor ~
                        '^(minute:[0-9]{1,4}|clock:[0-9]{2}:[0-9]{2}|[a-z][a-z0-9_]*([+-][0-9]{1,3})?)$'),
  window_end_anchor   text check (window_end_anchor ~
                        '^(minute:[0-9]{1,4}|clock:[0-9]{2}:[0-9]{2}|[a-z][a-z0-9_]*([+-][0-9]{1,3})?)$'),
  is_locked           boolean not null default true,
  created_at_utc      timestamptz not null default now(),
  check ((window_start_anchor is null) = (window_end_anchor is null)),
  check (rule_type <> 'GAMING_CAP' or daily_limit_minutes is not null),
  check (rule_type <> 'NOTIF_BLOCK' or window_start_anchor is not null),
  check (rule_type <> 'DEEP_WORK' or window_start_anchor is not null)
);
comment on table public.locked_rules is
  'CANONICAL rules. One row per blocked app / notification window / deep-work block / gaming cap (gaming:daily + gaming:weekly rows) / gaming app (GAMING_APP) / short-video block (SHORT_VIDEO_BLOCK, presence = on). Tighten-only while the contract is ACTIVE.';
create unique index locked_rules_identity_idx on public.locked_rules
  (contract_id, rule_type, target_identifier,
   coalesce(window_start_anchor, ''), coalesce(window_end_anchor, ''));
create index locked_rules_contract_idx on public.locked_rules (contract_id, rule_type);

create table public.daily_anchors (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.users (id) on delete cascade,
  contract_id   uuid not null references public.contracts (id) on delete cascade,
  date_local    date not null,
  faith_mode    text not null,
  anchor_name   text not null check (anchor_name ~ '^[a-z][a-z0-9_]{0,63}$'),
  start_utc     timestamptz not null,
  end_utc       timestamptz not null,
  seasonal_mode text not null default 'none',
  is_required   boolean not null default true,  -- extension: streak anchors
  check (end_utc > start_utc),
  unique (contract_id, date_local, anchor_name)
);
comment on table public.daily_anchors is
  'Persisted anchor windows generated by the TS engine. Immutable once written: regeneration keeps the original row (see persist_daily_anchors).';
create index daily_anchors_user_date_idx on public.daily_anchors (user_id, date_local);

-- One row per (contract, day, anchor). The day-level row (anchor_id NULL,
-- anchor_name NULL) carries deep_work_minutes / gaming_minutes /
-- bypass_attempts for the day so scorecards never double-count.
create table public.daily_logs (
  id                uuid primary key default gen_random_uuid(),
  contract_id       uuid not null references public.contracts (id) on delete cascade,
  date_local        date not null,
  anchor_id         uuid references public.daily_anchors (id) on delete set null,
  anchor_name       text,               -- extension: survives anchor lookup
  status            text check (status in ('COMPLETED','MISSED')),
  deep_work_minutes int not null default 0 check (deep_work_minutes between 0 and 1440),
  gaming_minutes    int not null default 0 check (gaming_minutes between 0 and 1440),
  bypass_attempts   int not null default 0 check (bypass_attempts >= 0),
  created_at_utc    timestamptz not null default now(),
  updated_at_utc    timestamptz not null default now()
);
comment on table public.daily_logs is
  'Anchor outcomes + day metrics. MISSED is permanent; bypass_attempts/minutes only increase (trigger).';
create unique index daily_logs_identity_idx on public.daily_logs
  (contract_id, date_local, coalesce(anchor_name, ''));
create index daily_logs_contract_date_idx on public.daily_logs (contract_id, date_local);

-- weekly_scorecards is a VIEW, deliberately: one derivation from
-- daily_logs, always current, no refresh job that can drift or be
-- forgotten. security_invoker makes the caller's RLS apply.
create view public.weekly_scorecards
  with (security_invoker = true) as
with weeks as (
  select c.id as contract_id,
         ((dl.date_local - (c.start_date_utc at time zone c.timezone)::date) / 7) + 1
           as week_number,
         dl.date_local, dl.anchor_name, dl.status,
         dl.deep_work_minutes, dl.gaming_minutes, dl.bypass_attempts
    from public.daily_logs dl
    join public.contracts c on c.id = dl.contract_id
)
select contract_id,
       week_number,
       case when count(*) filter (where anchor_name is not null) = 0 then 0
            else round(100.0 *
                   count(*) filter (where anchor_name is not null
                                      and status = 'COMPLETED')
                   / count(*) filter (where anchor_name is not null), 2)
       end as consistency_pct,
       coalesce(sum(deep_work_minutes) filter (where anchor_name is null), 0)::int
         as total_deep_work_mins,
       coalesce(sum(gaming_minutes) filter (where anchor_name is null), 0)::int
         as total_gaming_mins,
       count(*) filter (where anchor_name is not null and status = 'MISSED')::int
         as missed_anchors,
       coalesce(sum(bypass_attempts), 0)::int as total_bypass_attempts
  from weeks
 group by contract_id, week_number;
comment on view public.weekly_scorecards is
  'Derived weekly scorecard (single derivation from daily_logs; a view, never a stored copy).';

create table public.contract_events (
  id                uuid primary key default gen_random_uuid(),
  contract_id       uuid not null references public.contracts (id) on delete cascade,
  seq               int not null check (seq >= 1),
  event_type        text not null check (event_type in
                      ('signed','tightened','rule_added','anchor_completed',
                       'anchors_generated','bypass_logged','metrics_recorded',
                       'streak_evaluated','completed')),
  payload           jsonb not null default '{}'::jsonb,
  prev_hash         text not null,
  event_hash        text not null,
  server_created_at timestamptz not null,
  unique (contract_id, seq)
);
comment on table public.contract_events is
  'Append-only hash-chained ledger. UPDATE/DELETE blocked by trigger for every role.';
create index contract_events_contract_idx on public.contract_events (contract_id, seq);

-- ----------------------------------------------------------------------------
-- Profile auto-creation from auth.users
-- ----------------------------------------------------------------------------

create or replace function public.ratchet90_handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  insert into public.users (id, email) values (new.id, new.email)
  on conflict (id) do update set email = excluded.email;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_ratchet90 on auth.users;
create trigger on_auth_user_created_ratchet90
  after insert on auth.users
  for each row execute function public.ratchet90_handle_new_user();

-- ----------------------------------------------------------------------------
-- Validation + projection + the one ratchet assertion
-- ----------------------------------------------------------------------------

-- 'minute:1320' / 'clock:22:00' -> 1320; anchor references -> NULL.
create or replace function public.ratchet90_ref_minute(p_ref text)
returns int
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_ref like 'minute:%' then substring(p_ref from 8)::int
    when p_ref like 'clock:%' then
      substring(p_ref from 7 for 2)::int * 60 + substring(p_ref from 10 for 2)::int
    else null
  end;
$$;

-- Anchor registry per faith (mirrors TS REGISTRY in _shared/anchors.ts,
-- incl. seasonal-only names). One definition for ref validation, anchor
-- persistence and the judge fallback.
create or replace function public.ratchet90_anchor_names(p_faith_mode text)
returns text[]
language sql
immutable
set search_path = public, pg_temp
as $$
  select case p_faith_mode
    when 'islam' then array['suhoor','fajr','dhuhr','jumuah','asr',
                            'maghrib','iftar','isha']
    when 'hinduism' then array['brahma_muhurta','morning_aarti',
                               'evening_aarti','fast_break']
    when 'christianity' then array['morning_prayer','lent_fast',
                                   'evening_prayer']
    else array['sunrise_meditation','sunset_meditation','digital_fast']
  end;
$$;

-- Arithmetic (civil) Hijri month for a Gregorian date — same rule the TS
-- engine locks via Intl 'islamic' calendar; can differ a day from local
-- moon-sighting (documented). Kuwaiti algorithm, integer division.
create or replace function public.ratchet90_hijri_month(p_date date)
returns int
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_jd bigint := (p_date - date '1970-01-01') + 2440588;
  v_l bigint;
  v_n bigint;
  v_j bigint;
begin
  v_l := v_jd - 1948440 + 10632;
  v_n := (v_l - 1) / 10631;
  v_l := v_l - 10631 * v_n + 354;
  v_j := ((10985 - v_l) / 5316) * ((50 * v_l) / 17719)
       + (v_l / 5670) * ((43 * v_l) / 15238);
  v_l := v_l - ((30 - v_j) / 15) * ((17719 * v_j) / 50)
             - (v_j / 16) * ((15238 * v_j) / 43) + 29;
  return ((24 * v_l) / 709)::int;
end;
$$;

-- Validate one deep-work window ref for a faith mode: 'minute:0..1439',
-- 'clock:HH:MM', or a registry anchor name with optional +/- offset
-- (<=180). Seasonal names (suhoor/iftar/jumuah/dhuhr) are valid refs all
-- year — generation resolves them Friday/Ramadan-safely (TS alias rules:
-- dhuhr<->jumuah, suhoor=fajr-60, iftar=maghrib outside their season).
create or replace function public.ratchet90_validate_anchor_ref(
  p_ref text, p_faith_mode text)
returns void
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_name text;
  v_offset text;
begin
  if p_ref is null or btrim(p_ref) = '' then
    raise exception 'INVALID_POLICY: deep-work anchor ref is required'
      using errcode = '22023';
  end if;
  if p_ref like 'minute:%' then
    if substring(p_ref from 8) !~ '^[0-9]{1,4}$'
       or substring(p_ref from 8)::int not between 0 and 1439 then
      raise exception 'INVALID_POLICY: deep-work ref % is not minute:0..1439', p_ref
        using errcode = '22023';
    end if;
    return;
  end if;
  if p_ref like 'clock:%' then
    if p_ref !~ '^clock:[0-9]{2}:[0-9]{2}$'
       or substring(p_ref from 7 for 2)::int > 23
       or substring(p_ref from 10 for 2)::int > 59 then
      raise exception 'INVALID_POLICY: deep-work ref % is not clock:HH:MM', p_ref
        using errcode = '22023';
    end if;
    return;
  end if;
  v_name := (regexp_match(p_ref, '^([a-z][a-z0-9_]*)([+-][0-9]{1,3})?$'))[1];
  v_offset := (regexp_match(p_ref, '^([a-z][a-z0-9_]*)([+-][0-9]{1,3})?$'))[2];
  -- p_faith_mode null = syntax/range only against the union registry
  -- (validate_policy has no faith context); signing passes the real faith.
  if v_name is null
     or (v_offset is not null and abs(v_offset::int) > 180)
     or not (v_name = any (
       case when p_faith_mode is null then
         public.ratchet90_anchor_names('islam')
         || public.ratchet90_anchor_names('hinduism')
         || public.ratchet90_anchor_names('christianity')
         || public.ratchet90_anchor_names('universal')
       else public.ratchet90_anchor_names(p_faith_mode) end)) then
    raise exception 'INVALID_POLICY: deep-work ref % is not a known % anchor',
      p_ref, coalesce(p_faith_mode, 'registry') using errcode = '22023';
  end if;
end;
$$;

create or replace function public.ratchet90_validate_locked_config(p_config jsonb)
returns void
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_item jsonb;
begin
  if p_config is null or jsonb_typeof(p_config) <> 'object' then
    raise exception 'INVALID_POLICY: locked_config must be a JSON object'
      using errcode = '22023';
  end if;
  if jsonb_typeof(p_config -> 'anchor_offsets') is distinct from 'object' then
    raise exception 'INVALID_POLICY: anchor_offsets must be an object' using errcode = '22023';
  end if;
  if exists (
    select 1 from jsonb_each(p_config -> 'anchor_offsets') e
    where jsonb_typeof(e.value) <> 'number'
       or (e.value)::text::numeric <> trunc((e.value)::text::numeric)
       or (e.value)::text::int not between -180 and 180
  ) then
    raise exception 'INVALID_POLICY: anchor_offsets values must be integers in -180..180'
      using errcode = '22023';
  end if;
  if jsonb_typeof(p_config -> 'emergency_contacts') is distinct from 'array'
     or jsonb_array_length(p_config -> 'emergency_contacts') > 2 then
    raise exception 'INVALID_POLICY: emergency_contacts must be an array of at most 2'
      using errcode = '22023';
  end if;
  for v_item in select * from jsonb_array_elements(p_config -> 'emergency_contacts') loop
    if coalesce(btrim(v_item ->> 'name'), '') = ''
       or coalesce(v_item ->> 'phone', '') !~ '^\+?[0-9][0-9 \-]{5,19}$' then
      raise exception 'INVALID_POLICY: each emergency contact needs name and valid phone'
        using errcode = '22023';
    end if;
  end loop;
  if (p_config -> 'whitelist' ->> 'emergency_calls') is distinct from 'true'
     or (p_config -> 'whitelist' ->> 'dialer') is distinct from 'true'
     or (p_config -> 'whitelist' ->> 'alarms') is distinct from 'true'
     or (p_config -> 'whitelist' ->> 'otp') is distinct from 'true' then
    raise exception 'INVALID_POLICY: whitelist emergency_calls/dialer/alarms/otp must all be true'
      using errcode = '22023';
  end if;
  if p_config ? 'whitelist_apps' then
    if jsonb_typeof(p_config -> 'whitelist_apps') is distinct from 'array'
       or jsonb_array_length(p_config -> 'whitelist_apps') > 50
       or exists (select 1
                    from jsonb_array_elements(p_config -> 'whitelist_apps') e
                   where jsonb_typeof(e.value) <> 'string'
                      or btrim(e.value #>> '{}') = ''
                      or char_length(e.value #>> '{}') > 200)
       or (select count(*) from (select distinct value
                                   from jsonb_array_elements_text(
                                     p_config -> 'whitelist_apps')) d)
            <> jsonb_array_length(p_config -> 'whitelist_apps') then
      raise exception 'INVALID_POLICY: whitelist_apps must be <=50 unique non-empty package names'
        using errcode = '22023';
    end if;
  end if;
  if coalesce(p_config ->> 'islam_method', 'karachi') not in ('karachi','mwl') then
    raise exception 'INVALID_POLICY: islam_method must be karachi or mwl' using errcode = '22023';
  end if;
  if coalesce((p_config ->> 'asr_factor')::int, 2) not in (1, 2) then
    raise exception 'INVALID_POLICY: asr_factor must be 1 or 2' using errcode = '22023';
  end if;
exception when invalid_text_representation then
  raise exception 'INVALID_POLICY: numeric locked_config fields must be integers'
    using errcode = '22023';
end;
$$;

-- Client policy document (sign/tighten input). Canonicalised by
-- ratchet90_canonical_policy before comparison; stored nowhere.
create or replace function public.ratchet90_validate_policy(p_policy jsonb)
returns void
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_item jsonb;
  v_apps text[];
begin
  if p_policy is null or jsonb_typeof(p_policy) <> 'object' then
    raise exception 'INVALID_POLICY: policy must be a JSON object' using errcode = '22023';
  end if;
  if jsonb_typeof(p_policy -> 'blocked_apps') is distinct from 'array' then
    raise exception 'INVALID_POLICY: blocked_apps must be an array' using errcode = '22023';
  end if;
  select array_agg(value) into v_apps
    from jsonb_array_elements_text(p_policy -> 'blocked_apps');
  if exists (select 1 from unnest(coalesce(v_apps, '{}')) a where btrim(a) = '') then
    raise exception 'INVALID_POLICY: blocked_apps entries must be non-empty' using errcode = '22023';
  end if;
  if (select count(*) from (select distinct unnest(coalesce(v_apps, '{}'))) d)
       <> coalesce(array_length(v_apps, 1), 0) then
    raise exception 'INVALID_POLICY: blocked_apps must not contain duplicates' using errcode = '22023';
  end if;
  if jsonb_typeof(p_policy -> 'notification_windows') is distinct from 'array' then
    raise exception 'INVALID_POLICY: notification_windows must be an array' using errcode = '22023';
  end if;
  for v_item in select * from jsonb_array_elements(p_policy -> 'notification_windows') loop
    if (v_item ->> 'start_minute')::int not between 0 and 1439
       or (v_item ->> 'end_minute')::int not between 0 and 1439
       or (v_item ->> 'start_minute')::int = (v_item ->> 'end_minute')::int then
      raise exception 'INVALID_POLICY: notification window minutes must be 0..1439 and differ'
        using errcode = '22023';
    end if;
  end loop;
  if jsonb_typeof(p_policy -> 'deep_work_blocks') is distinct from 'array' then
    raise exception 'INVALID_POLICY: deep_work_blocks must be an array' using errcode = '22023';
  end if;
  for v_item in select * from jsonb_array_elements(p_policy -> 'deep_work_blocks') loop
    if coalesce(char_length(v_item ->> 'label'), 0) not between 1 and 80 then
      raise exception 'INVALID_POLICY: deep_work_blocks need a label of 1..80 chars'
        using errcode = '22023';
    end if;
    if (v_item ->> 'window_start_anchor') is null
       and ((v_item ->> 'start_minute')::int not between 0 and 1439
            or (v_item ->> 'end_minute')::int not between 0 and 1439) then
      raise exception 'INVALID_POLICY: deep_work_blocks need anchor refs or start/end minutes'
        using errcode = '22023';
    end if;
    -- Ref syntax/range here; faith-registry membership is checked at
    -- signing (ratchet90_validate_anchor_ref with the contract faith).
    if v_item ->> 'window_start_anchor' is not null then
      perform public.ratchet90_validate_anchor_ref(
        v_item ->> 'window_start_anchor', null);
    end if;
    if v_item ->> 'window_end_anchor' is not null then
      perform public.ratchet90_validate_anchor_ref(
        v_item ->> 'window_end_anchor', null);
    end if;
  end loop;
  if (p_policy ->> 'strictness')::int not between 1 and 5 then
    raise exception 'INVALID_POLICY: strictness must be 1..5' using errcode = '22023';
  end if;
  if (p_policy ->> 'gaming_limit_minutes')::int not between 0 and 1440 then
    raise exception 'INVALID_POLICY: gaming_limit_minutes must be 0..1440' using errcode = '22023';
  end if;
  -- Phase 2 policy additions (v2 projection). Optional on the wire for
  -- older clients; canonical defaults are [] / 10080 / false.
  if p_policy ? 'gaming_apps' then
    if jsonb_typeof(p_policy -> 'gaming_apps') is distinct from 'array' then
      raise exception 'INVALID_POLICY: gaming_apps must be an array' using errcode = '22023';
    end if;
    select array_agg(value) into v_apps
      from jsonb_array_elements_text(p_policy -> 'gaming_apps');
    if exists (select 1 from unnest(coalesce(v_apps, '{}')) a where btrim(a) = '') then
      raise exception 'INVALID_POLICY: gaming_apps entries must be non-empty' using errcode = '22023';
    end if;
    if (select count(*) from (select distinct unnest(coalesce(v_apps, '{}'))) d)
         <> coalesce(array_length(v_apps, 1), 0) then
      raise exception 'INVALID_POLICY: gaming_apps must not contain duplicates' using errcode = '22023';
    end if;
  end if;
  if p_policy ? 'gaming_weekly_limit_minutes'
     and (p_policy ->> 'gaming_weekly_limit_minutes')::int not between 0 and 10080 then
    raise exception 'INVALID_POLICY: gaming_weekly_limit_minutes must be 0..10080'
      using errcode = '22023';
  end if;
  if p_policy ? 'block_short_video'
     and jsonb_typeof(p_policy -> 'block_short_video') is distinct from 'boolean' then
    raise exception 'INVALID_POLICY: block_short_video must be a boolean' using errcode = '22023';
  end if;
  if p_policy ? 'whitelist_apps' then
    if jsonb_typeof(p_policy -> 'whitelist_apps') is distinct from 'array'
       or jsonb_array_length(p_policy -> 'whitelist_apps') > 50
       or exists (select 1
                    from jsonb_array_elements(p_policy -> 'whitelist_apps') e
                   where jsonb_typeof(e.value) <> 'string'
                      or btrim(e.value #>> '{}') = ''
                      or char_length(e.value #>> '{}') > 200)
       or (select count(*) from (select distinct value
                                   from jsonb_array_elements_text(
                                     p_policy -> 'whitelist_apps')) d)
            <> jsonb_array_length(p_policy -> 'whitelist_apps') then
      raise exception 'INVALID_POLICY: whitelist_apps must be <=50 unique non-empty package names'
        using errcode = '22023';
    end if;
  end if;
exception when invalid_text_representation or null_value_not_allowed then
  raise exception 'INVALID_POLICY: numeric policy fields must be integers' using errcode = '22023';
end;
$$;

-- Normalise a client policy into the canonical projection shape that
-- ratchet90_policy_projection() produces from locked_rules, so the one
-- assertion compares like with like. Locked sections are taken from the
-- contract's locked_config (they cannot be supplied differently).
create or replace function public.ratchet90_canonical_policy(
  p_policy jsonb, p_locked_config jsonb)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'blocked_apps', coalesce((
      select jsonb_agg(app order by app)
        from jsonb_array_elements_text(p_policy -> 'blocked_apps') app), '[]'::jsonb),
    'app_block_windows', coalesce(p_policy -> 'app_block_windows', '[]'::jsonb),
    'notification_windows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'target', coalesce(w ->> 'target', 'notifications:all'),
               'start_minute', (w ->> 'start_minute')::int,
               'end_minute', (w ->> 'end_minute')::int)
             order by coalesce(w ->> 'target', 'notifications:all'),
                      (w ->> 'start_minute')::int, (w ->> 'end_minute')::int)
        from jsonb_array_elements(p_policy -> 'notification_windows') w), '[]'::jsonb),
    'deep_work_blocks', coalesce((
      select jsonb_agg(jsonb_build_object(
               'label', b ->> 'label',
               'window_start_anchor', coalesce(b ->> 'window_start_anchor',
                 'minute:' || (b ->> 'start_minute')),
               'window_end_anchor', coalesce(b ->> 'window_end_anchor',
                 'minute:' || (b ->> 'end_minute')),
               'daily_limit_minutes', (b ->> 'daily_limit_minutes')::int)
             order by b ->> 'label')
        from jsonb_array_elements(p_policy -> 'deep_work_blocks') b), '[]'::jsonb),
    'gaming_limit_minutes', (p_policy ->> 'gaming_limit_minutes')::int,
    'gaming_apps', coalesce((
      select jsonb_agg(app order by app)
        from jsonb_array_elements_text(
          coalesce(p_policy -> 'gaming_apps', '[]'::jsonb)) app), '[]'::jsonb),
    'gaming_weekly_limit_minutes',
      coalesce((p_policy ->> 'gaming_weekly_limit_minutes')::int, 10080),
    'block_short_video',
      coalesce((p_policy ->> 'block_short_video')::boolean, false),
    'strictness', (p_policy ->> 'strictness')::int,
    'anchor_offsets', p_locked_config -> 'anchor_offsets',
    'emergency_contacts', p_locked_config -> 'emergency_contacts',
    'whitelist', p_locked_config -> 'whitelist',
    -- Client-supplied whitelist_apps is carried through (normalised) so
    -- the ratchet equality check REJECTS a tighten that changes it;
    -- omitted = the signed locked_config value.
    'whitelist_apps', coalesce((
      select jsonb_agg(app order by app)
        from jsonb_array_elements_text(
          coalesce(p_policy -> 'whitelist_apps',
                   p_locked_config -> 'whitelist_apps', '[]'::jsonb)) app),
      '[]'::jsonb)
  );
$$;

-- THE derived client policy. Single derivation from canonical rows.
create or replace function public.ratchet90_policy_projection(p_contract_id uuid)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'blocked_apps', coalesce((
      select jsonb_agg(app order by app) from (
        select distinct target_identifier as app from public.locked_rules
         where contract_id = p_contract_id and rule_type = 'APP_BLOCK') d), '[]'::jsonb),
    'app_block_windows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'target', target_identifier,
               'start_minute', public.ratchet90_ref_minute(window_start_anchor),
               'end_minute', public.ratchet90_ref_minute(window_end_anchor))
             order by target_identifier)
        from public.locked_rules lr
       where lr.contract_id = p_contract_id and lr.rule_type = 'APP_BLOCK'
         and lr.window_start_anchor is not null
         -- BE-10: an all-day row for the same app supersedes its window.
         and not exists (select 1 from public.locked_rules allday
                          where allday.contract_id = lr.contract_id
                            and allday.rule_type = 'APP_BLOCK'
                            and allday.target_identifier = lr.target_identifier
                            and allday.window_start_anchor is null)),
      '[]'::jsonb),
    'notification_windows', coalesce((
      select jsonb_agg(jsonb_build_object(
               'target', target_identifier,
               'start_minute', public.ratchet90_ref_minute(window_start_anchor),
               'end_minute', public.ratchet90_ref_minute(window_end_anchor))
             order by target_identifier,
                      public.ratchet90_ref_minute(window_start_anchor))
        from public.locked_rules
       where contract_id = p_contract_id and rule_type = 'NOTIF_BLOCK'), '[]'::jsonb),
    'deep_work_blocks', coalesce((
      select jsonb_agg(jsonb_build_object(
               'label', target_identifier,
               'window_start_anchor', window_start_anchor,
               'window_end_anchor', window_end_anchor,
               'daily_limit_minutes', daily_limit_minutes)
             order by target_identifier)
        from public.locked_rules
       where contract_id = p_contract_id and rule_type = 'DEEP_WORK'), '[]'::jsonb),
    'gaming_limit_minutes', coalesce((
      select min(daily_limit_minutes) from public.locked_rules
       where contract_id = p_contract_id and rule_type = 'GAMING_CAP'
         and target_identifier in ('gaming:all', 'gaming:daily')), 1440),
    'gaming_apps', coalesce((
      select jsonb_agg(app order by app) from (
        select distinct target_identifier as app from public.locked_rules
         where contract_id = p_contract_id and rule_type = 'GAMING_APP') d), '[]'::jsonb),
    'gaming_weekly_limit_minutes', coalesce((
      select min(daily_limit_minutes) from public.locked_rules
       where contract_id = p_contract_id and rule_type = 'GAMING_CAP'
         and target_identifier = 'gaming:weekly'), 10080),
    'block_short_video', exists (
      select 1 from public.locked_rules
       where contract_id = p_contract_id and rule_type = 'SHORT_VIDEO_BLOCK'),
    'strictness', (select strictness from public.contracts where id = p_contract_id),
    'anchor_offsets', (select locked_config -> 'anchor_offsets'
                         from public.contracts where id = p_contract_id),
    'emergency_contacts', (select locked_config -> 'emergency_contacts'
                             from public.contracts where id = p_contract_id),
    'whitelist', (select locked_config -> 'whitelist'
                    from public.contracts where id = p_contract_id),
    'whitelist_apps', coalesce((
      select jsonb_agg(app order by app)
        from jsonb_array_elements_text(coalesce(
          (select locked_config -> 'whitelist_apps'
             from public.contracts where id = p_contract_id),
          '[]'::jsonb)) app), '[]'::jsonb)
  );
$$;

create or replace function public.ratchet90_minute_in_window(p_minute int, p_window jsonb)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when (p_window ->> 'start_minute')::int < (p_window ->> 'end_minute')::int
      then p_minute >= (p_window ->> 'start_minute')::int
       and p_minute <  (p_window ->> 'end_minute')::int
    else p_minute >= (p_window ->> 'start_minute')::int
      or p_minute <  (p_window ->> 'end_minute')::int
  end;
$$;

-- Exact containment on the 1440-minute circle (overnight/split safe).
create or replace function public.ratchet90_window_contained(p_old jsonb, p_new_windows jsonb)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select not exists (
    select 1
    from generate_series(0, 1439) as m
    where public.ratchet90_minute_in_window(m, p_old)
      and not exists (
        select 1 from jsonb_array_elements(p_new_windows) w
        where public.ratchet90_minute_in_window(m, w)
      )
  );
$$;

-- THE ratchet. One function; RPCs and triggers all call it. Any weakening
-- raises CONTRACT_LOCKED_NO_WEAKENING (the API maps this prefix to HTTP 403).
create or replace function public.ratchet90_assert_tightening(
  p_old jsonb, p_new jsonb)
returns void
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  v_old_window jsonb;
  v_target text;
begin
  if exists (
    select 1 from jsonb_array_elements_text(p_old -> 'blocked_apps') old_app
    where not (p_new -> 'blocked_apps' @> to_jsonb(old_app))
  ) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: a blocked app cannot be removed during the contract'
      using errcode = 'P0001';
  end if;

  -- notification windows: per target, each old window contained in the
  -- union of new windows for that target ('notifications:all' covers all)
  for v_old_window in select * from jsonb_array_elements(p_old -> 'notification_windows') loop
    v_target := coalesce(v_old_window ->> 'target', 'notifications:all');
    if not public.ratchet90_window_contained(v_old_window, coalesce((
        select jsonb_agg(w) from jsonb_array_elements(p_new -> 'notification_windows') w
         where coalesce(w ->> 'target', 'notifications:all')
               in (v_target, 'notifications:all')), '[]'::jsonb)) then
      raise exception 'CONTRACT_LOCKED_NO_WEAKENING: notification block windows cannot shrink'
        using errcode = 'P0001';
    end if;
  end loop;

  -- app-block windows: an app blocked all day (no window row) can never
  -- gain a window (that would unblock it outside the window); a windowed
  -- app block can only widen.
  for v_old_window in select * from jsonb_array_elements(coalesce(p_old -> 'app_block_windows', '[]'::jsonb)) loop
    -- BE-10: windowed -> all-day upgrade: target still blocked and no
    -- window row remains for it in the new projection = full coverage.
    if (p_new -> 'blocked_apps' @> to_jsonb(v_old_window ->> 'target'))
       and not exists (select 1
                         from jsonb_array_elements(
                           coalesce(p_new -> 'app_block_windows', '[]'::jsonb)) w
                        where w ->> 'target' = v_old_window ->> 'target') then
      continue;
    end if;
    if not public.ratchet90_window_contained(v_old_window, coalesce((
        select jsonb_agg(w) from jsonb_array_elements(coalesce(p_new -> 'app_block_windows', '[]'::jsonb)) w
         where w ->> 'target' = v_old_window ->> 'target'), '[]'::jsonb)) then
      raise exception 'CONTRACT_LOCKED_NO_WEAKENING: app block windows cannot shrink'
        using errcode = 'P0001';
    end if;
  end loop;

  if (p_new ->> 'gaming_limit_minutes')::int > (p_old ->> 'gaming_limit_minutes')::int then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: gaming limit cannot increase'
      using errcode = 'P0001';
  end if;
  if exists (
    select 1 from jsonb_array_elements_text(
             coalesce(p_old -> 'gaming_apps', '[]'::jsonb)) old_app
    where not (coalesce(p_new -> 'gaming_apps', '[]'::jsonb) @> to_jsonb(old_app))
  ) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: a gaming app cannot be removed during the contract'
      using errcode = 'P0001';
  end if;
  if coalesce((p_new ->> 'gaming_weekly_limit_minutes')::int, 10080)
       > coalesce((p_old ->> 'gaming_weekly_limit_minutes')::int, 10080) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: weekly gaming limit cannot increase'
      using errcode = 'P0001';
  end if;
  if coalesce((p_old ->> 'block_short_video')::boolean, false)
     and not coalesce((p_new ->> 'block_short_video')::boolean, false) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: short-video blocking cannot be turned off during the contract'
      using errcode = 'P0001';
  end if;
  if (p_new ->> 'strictness')::int < (p_old ->> 'strictness')::int then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: strictness cannot decrease'
      using errcode = 'P0001';
  end if;
  if (p_new -> 'deep_work_blocks') is distinct from (p_old -> 'deep_work_blocks')
     or (p_new -> 'anchor_offsets') is distinct from (p_old -> 'anchor_offsets')
     or (p_new -> 'emergency_contacts') is distinct from (p_old -> 'emergency_contacts')
     or (p_new -> 'whitelist') is distinct from (p_old -> 'whitelist')
     or coalesce(p_new -> 'whitelist_apps', '[]'::jsonb)
          is distinct from coalesce(p_old -> 'whitelist_apps', '[]'::jsonb) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: deep-work blocks, anchor offsets, emergency contacts and whitelist are locked at signing'
      using errcode = 'P0001';
  end if;
end;
$$;

create or replace function public.ratchet90_agreement_hash(p_contract_id uuid)
returns text
language sql
stable
set search_path = public, pg_temp
as $$
  select encode(digest(jsonb_build_object(
    'contract', (select jsonb_build_object(
        'id', id, 'user_id', user_id, 'faith_mode', faith_mode, 'goal', goal,
        'timezone', timezone, 'lat', lat, 'lng', lng,
        'start_date_utc', start_date_utc, 'end_date_utc', end_date_utc,
        'signed_at_utc', signed_at_utc, 'strictness', strictness,
        'version', version, 'locked_config', locked_config, 'device_id', device_id)
      from public.contracts where id = p_contract_id),
    'policy', public.ratchet90_policy_projection(p_contract_id)
  )::text, 'sha256'), 'hex');
$$;

create or replace function public.ratchet90_append_event(
  p_contract_id uuid, p_event_type text, p_payload jsonb)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_seq int;
  v_prev text;
  v_now timestamptz := clock_timestamp();
begin
  select coalesce(max(seq), 0) + 1,
         coalesce((select event_hash from public.contract_events
                   where contract_id = p_contract_id
                   order by seq desc limit 1), repeat('0', 64))
    into v_seq, v_prev
    from public.contract_events where contract_id = p_contract_id;
  insert into public.contract_events
    (contract_id, seq, event_type, payload, prev_hash, event_hash, server_created_at)
  values (p_contract_id, v_seq, p_event_type, p_payload, v_prev,
    encode(digest(v_prev || '|' || p_contract_id::text || '|' || v_seq::text
      || '|' || p_event_type || '|' || p_payload::text || '|'
      || to_char(v_now at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'sha256'), 'hex'), v_now);
end;
$$;

-- Fallback required-anchor names when daily_anchors were not generated for
-- a day. The TS registry (anchors.ts) is the generation source of truth;
-- persisted daily_anchors.is_required rows override this list per day.
-- Date-aware required set (judge fallback when anchors were never
-- persisted): Friday Jumu'ah replaces Dhuhr; Ramadan adds required
-- Suhoor + Iftar. Seasonal display anchors (fast_break/lent_fast/
-- digital_fast) are never required.
create or replace function public.ratchet90_required_anchors(
  p_faith_mode text, p_date date)
returns text[]
language sql
immutable
set search_path = public, pg_temp
as $$
  select case p_faith_mode
    when 'islam' then
      (case when public.ratchet90_hijri_month(p_date) = 9
            then array['suhoor'] else array[]::text[] end)
      || array['fajr',
               case when extract(isodow from p_date) = 5
                    then 'jumuah' else 'dhuhr' end,
               'asr', 'maghrib']
      || (case when public.ratchet90_hijri_month(p_date) = 9
               then array['iftar'] else array[]::text[] end)
      || array['isha']
    when 'hinduism' then array['brahma_muhurta','morning_aarti','evening_aarti']
    when 'christianity' then array['morning_prayer','evening_prayer']
    else array['sunrise_meditation','sunset_meditation']
  end;
$$;

create or replace function public.ratchet90_required_anchors(p_faith_mode text)
returns text[]
language sql
immutable
set search_path = public, pg_temp
as $$
  select case p_faith_mode
    when 'islam' then array['fajr','dhuhr','asr','maghrib','isha']
    when 'hinduism' then array['brahma_muhurta','morning_aarti','evening_aarti']
    when 'christianity' then array['morning_prayer','evening_prayer']
    else array['sunrise_meditation','sunset_meditation']
  end;
$$;

create or replace function public.ratchet90_contract_active(p_contract_id uuid)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select exists (select 1 from public.contracts
                  where id = p_contract_id and status = 'ACTIVE'
                    and now() < end_date_utc);
$$;

-- ----------------------------------------------------------------------------
-- Guard triggers (defence in depth on every write path, incl. table owner)
-- ----------------------------------------------------------------------------

-- FA-10: account deletion sets this transaction-local flag inside
-- delete_account() only; clients cannot set_config via PostgREST.
create or replace function public.ratchet90_deleting_account()
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$ select coalesce(current_setting('ratchet90.deleting', true), '') = 'on'; $$;

create or replace function public.ratchet90_signing_in_progress()
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$ select coalesce(current_setting('ratchet90.signing', true), '') = 'on'; $$;

-- Build the candidate projection after a locked_rules change and run the
-- ONE assertion. The table still holds the old rows in a BEFORE trigger,
-- so the candidate is old-projection +/- the single row change.
create or replace function public.ratchet90_guard_locked_rule()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_contract_id uuid := coalesce(new.contract_id, old.contract_id);
  v_old_proj jsonb;
  v_candidate jsonb;
  v_entry jsonb;
begin
  if tg_op = 'DELETE' then
    if public.ratchet90_deleting_account() then return old; end if;
    if public.ratchet90_contract_active(old.contract_id) then
      raise exception 'CONTRACT_LOCKED_NO_WEAKENING: locked rules cannot be deleted while the contract is active'
        using errcode = 'P0001';
    end if;
    return old;
  end if;

  if new.rule_type = 'GAMING_CAP'
     and new.target_identifier not in ('gaming:all', 'gaming:daily', 'gaming:weekly') then
    raise exception 'INVALID_POLICY: GAMING_CAP target must be gaming:daily or gaming:weekly'
      using errcode = '22023';
  end if;
  if new.rule_type = 'GAMING_CAP' and new.target_identifier = 'gaming:weekly'
     and new.daily_limit_minutes not between 0 and 10080 then
    raise exception 'INVALID_POLICY: weekly gaming limit must be 0..10080' using errcode = '22023';
  end if;
  if new.rule_type = 'GAMING_CAP' and new.target_identifier <> 'gaming:weekly'
     and new.daily_limit_minutes not between 0 and 1440 then
    raise exception 'INVALID_POLICY: daily gaming limit must be 0..1440' using errcode = '22023';
  end if;
  if new.rule_type = 'SHORT_VIDEO_BLOCK'
     and new.target_identifier <> 'short_video:all' then
    raise exception 'INVALID_POLICY: SHORT_VIDEO_BLOCK target must be short_video:all'
      using errcode = '22023';
  end if;
  if new.rule_type in ('GAMING_CAP', 'GAMING_APP', 'SHORT_VIDEO_BLOCK')
     and new.window_start_anchor is not null then
    raise exception 'INVALID_POLICY: gaming/short-video rules do not take windows'
      using errcode = '22023';
  end if;
  if new.window_start_anchor like 'minute:%'
     and public.ratchet90_ref_minute(new.window_start_anchor) not between 0 and 1439 then
    raise exception 'INVALID_POLICY: window minute out of range' using errcode = '22023';
  end if;
  if new.window_end_anchor like 'minute:%'
     and public.ratchet90_ref_minute(new.window_end_anchor) not between 0 and 1439 then
    raise exception 'INVALID_POLICY: window minute out of range' using errcode = '22023';
  end if;

  -- Initial rule inserts during sign_contract are the contract being born,
  -- not a tightening; the signing transaction sets a local flag. Clients
  -- cannot set it (no direct table grants; PostgREST cannot set_config).
  if tg_op = 'INSERT' and public.ratchet90_signing_in_progress() then
    return new;
  end if;
  if not public.ratchet90_contract_active(v_contract_id) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: rules can only change on an active contract'
      using errcode = 'P0001';
  end if;
  if tg_op = 'UPDATE' and (new.contract_id is distinct from old.contract_id
     or new.rule_type is distinct from old.rule_type
     or new.created_at_utc is distinct from old.created_at_utc
     or (old.rule_type in ('GAMING_CAP', 'SHORT_VIDEO_BLOCK')
         and new.target_identifier is distinct from old.target_identifier)) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: rule identity cannot change'
      using errcode = 'P0001';
  end if;
  if not new.is_locked then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: a locked rule cannot be unlocked'
      using errcode = 'P0001';
  end if;
  -- BE-10: a second APP_BLOCK row for the same app is a weakening ONLY
  -- when an all-day block already exists and the new row is windowed.
  -- Windowed -> all-day (upgrade) and windowed + wider-windowed (union
  -- enforcement) are tightenings; the candidate assertion below still
  -- verifies coverage. RPCs upgrade in place; this covers direct writes.
  if tg_op = 'INSERT' and new.rule_type = 'APP_BLOCK'
     and new.window_start_anchor is not null and exists (
       select 1 from public.locked_rules
        where contract_id = new.contract_id and rule_type = 'APP_BLOCK'
          and target_identifier = new.target_identifier
          and window_start_anchor is null) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: app is already blocked all day; a windowed row would weaken it'
      using errcode = 'P0001';
  end if;
  if new.rule_type = 'DEEP_WORK' then
    perform public.ratchet90_validate_anchor_ref(
      new.window_start_anchor,
      (select faith_mode from public.contracts where id = v_contract_id));
    perform public.ratchet90_validate_anchor_ref(
      new.window_end_anchor,
      (select faith_mode from public.contracts where id = v_contract_id));
  end if;
  -- Giving an all-day app block a window would unblock it outside the window.
  if tg_op = 'UPDATE' and old.rule_type = 'APP_BLOCK'
     and old.window_start_anchor is null and new.window_start_anchor is not null then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: an all-day app block cannot gain a window'
      using errcode = 'P0001';
  end if;

  v_old_proj := public.ratchet90_policy_projection(v_contract_id);
  v_candidate := v_old_proj;

  if tg_op = 'UPDATE' then
    -- remove the old entry from the candidate
    if old.rule_type = 'APP_BLOCK' then
      v_candidate := jsonb_set(v_candidate, '{blocked_apps}', coalesce((
        select jsonb_agg(a order by a)
          from jsonb_array_elements_text(v_candidate -> 'blocked_apps') a
         where a <> old.target_identifier), '[]'::jsonb));
      v_candidate := jsonb_set(v_candidate, '{app_block_windows}', coalesce((
        select jsonb_agg(w) from jsonb_array_elements(v_candidate -> 'app_block_windows') w
         where w ->> 'target' <> old.target_identifier), '[]'::jsonb));
    elsif old.rule_type = 'NOTIF_BLOCK' then
      v_candidate := jsonb_set(v_candidate, '{notification_windows}', coalesce((
        select jsonb_agg(w) from jsonb_array_elements(v_candidate -> 'notification_windows') w
         where not (w ->> 'target' = old.target_identifier
           and (w ->> 'start_minute')::int = public.ratchet90_ref_minute(old.window_start_anchor)
           and (w ->> 'end_minute')::int = public.ratchet90_ref_minute(old.window_end_anchor))),
        '[]'::jsonb));
    elsif old.rule_type = 'GAMING_APP' then
      v_candidate := jsonb_set(v_candidate, '{gaming_apps}', coalesce((
        select jsonb_agg(a order by a)
          from jsonb_array_elements_text(
                 coalesce(v_candidate -> 'gaming_apps', '[]'::jsonb)) a
         where a <> old.target_identifier), '[]'::jsonb));
    elsif old.rule_type = 'SHORT_VIDEO_BLOCK' then
      v_candidate := jsonb_set(v_candidate, '{block_short_video}', 'false'::jsonb);
    elsif old.rule_type = 'DEEP_WORK' then
      v_candidate := jsonb_set(v_candidate, '{deep_work_blocks}', coalesce((
        select jsonb_agg(b) from jsonb_array_elements(v_candidate -> 'deep_work_blocks') b
         where b ->> 'label' <> old.target_identifier), '[]'::jsonb));
    end if;
  end if;

  -- add the new entry to the candidate
  if new.rule_type = 'APP_BLOCK' then
    if not (v_candidate -> 'blocked_apps' @> to_jsonb(new.target_identifier)) then
      v_candidate := jsonb_set(v_candidate, '{blocked_apps}',
        (v_candidate -> 'blocked_apps') || to_jsonb(new.target_identifier));
    end if;
    if new.window_start_anchor is not null then
      v_entry := jsonb_build_object('target', new.target_identifier,
        'start_minute', public.ratchet90_ref_minute(new.window_start_anchor),
        'end_minute', public.ratchet90_ref_minute(new.window_end_anchor));
      v_candidate := jsonb_set(v_candidate, '{app_block_windows}',
        (v_candidate -> 'app_block_windows') || v_entry);
    end if;
  elsif new.rule_type = 'NOTIF_BLOCK' then
    v_entry := jsonb_build_object('target', new.target_identifier,
      'start_minute', public.ratchet90_ref_minute(new.window_start_anchor),
      'end_minute', public.ratchet90_ref_minute(new.window_end_anchor));
    v_candidate := jsonb_set(v_candidate, '{notification_windows}',
      (v_candidate -> 'notification_windows') || v_entry);
  elsif new.rule_type = 'GAMING_CAP' then
    if new.target_identifier = 'gaming:weekly' then
      v_candidate := jsonb_set(v_candidate, '{gaming_weekly_limit_minutes}',
        to_jsonb(new.daily_limit_minutes));
    else
      v_candidate := jsonb_set(v_candidate, '{gaming_limit_minutes}',
        to_jsonb(new.daily_limit_minutes));
    end if;
  elsif new.rule_type = 'GAMING_APP' then
    if not (coalesce(v_candidate -> 'gaming_apps', '[]'::jsonb)
              @> to_jsonb(new.target_identifier)) then
      v_candidate := jsonb_set(v_candidate, '{gaming_apps}',
        coalesce(v_candidate -> 'gaming_apps', '[]'::jsonb)
          || to_jsonb(new.target_identifier));
    end if;
  elsif new.rule_type = 'SHORT_VIDEO_BLOCK' then
    v_candidate := jsonb_set(v_candidate, '{block_short_video}', 'true'::jsonb);
  elsif new.rule_type = 'DEEP_WORK' then
    v_entry := jsonb_build_object('label', new.target_identifier,
      'window_start_anchor', new.window_start_anchor,
      'window_end_anchor', new.window_end_anchor,
      'daily_limit_minutes', new.daily_limit_minutes);
    v_candidate := jsonb_set(v_candidate, '{deep_work_blocks}',
      (v_candidate -> 'deep_work_blocks') || v_entry);
  end if;

  perform public.ratchet90_assert_tightening(v_old_proj, v_candidate);
  return new;
end;
$$;

create trigger locked_rules_ratchet_guard
  before insert or update or delete on public.locked_rules
  for each row execute function public.ratchet90_guard_locked_rule();

create or replace function public.ratchet90_guard_contract()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_candidate jsonb;
begin
  if tg_op = 'DELETE' then
    if public.ratchet90_deleting_account() then return old; end if;
    if old.status = 'ACTIVE' and now() < old.end_date_utc then
      raise exception 'CONTRACT_LOCKED_NO_WEAKENING: an active contract cannot be deleted'
        using errcode = 'P0001';
    end if;
    return old;
  end if;
  if old.status = 'COMPLETED' then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: a completed contract is immutable history'
      using errcode = 'P0001';
  end if;
  if new.id is distinct from old.id or new.user_id is distinct from old.user_id
     or new.faith_mode is distinct from old.faith_mode
     or new.goal is distinct from old.goal
     or new.timezone is distinct from old.timezone
     or new.lat is distinct from old.lat or new.lng is distinct from old.lng
     or new.start_date_utc is distinct from old.start_date_utc
     or new.end_date_utc is distinct from old.end_date_utc
     or new.signed_at_utc is distinct from old.signed_at_utc
     or new.locked_config is distinct from old.locked_config
     or new.device_id is distinct from old.device_id then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: faith, goal, timezone, location, dates and locked config cannot change'
      using errcode = 'P0001';
  end if;
  if new.status is distinct from old.status then
    if not (old.status = 'ACTIVE' and new.status = 'COMPLETED'
            and now() >= old.end_date_utc) then
      raise exception 'CONTRACT_LOCKED_NO_WEAKENING: contract cannot complete before day 90 ends'
        using errcode = 'P0001';
    end if;
  end if;
  if new.version not in (old.version, old.version + 1) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: version may only stay or increase by 1'
      using errcode = 'P0001';
  end if;
  if new.strictness is distinct from old.strictness then
    v_candidate := jsonb_set(public.ratchet90_policy_projection(old.id),
                             '{strictness}', to_jsonb(new.strictness));
    perform public.ratchet90_assert_tightening(
      public.ratchet90_policy_projection(old.id), v_candidate);
  end if;
  return new;
end;
$$;

create trigger contracts_ratchet_guard
  before update or delete on public.contracts
  for each row execute function public.ratchet90_guard_contract();

create or replace function public.ratchet90_guard_user()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if exists (select 1 from public.contracts
              where user_id = old.id and status = 'ACTIVE'
                and now() < end_date_utc)
     and (new.faith_mode is distinct from old.faith_mode
       or new.timezone is distinct from old.timezone
       or new.lat is distinct from old.lat
       or new.lng is distinct from old.lng) then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: faith, timezone and location are locked by the active contract'
      using errcode = 'P0001';
  end if;
  return new;
end;
$$;

create trigger users_ratchet_guard
  before update on public.users
  for each row execute function public.ratchet90_guard_user();

create or replace function public.ratchet90_block_mutation()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'DELETE' and public.ratchet90_deleting_account() then
    return old;
  end if;
  raise exception 'APPEND_ONLY: % rows cannot be updated or deleted', tg_table_name
    using errcode = 'P0001';
end;
$$;

create trigger contract_events_append_only
  before update or delete on public.contract_events
  for each row execute function public.ratchet90_block_mutation();
create trigger daily_anchors_immutable
  before update or delete on public.daily_anchors
  for each row execute function public.ratchet90_block_mutation();

create or replace function public.ratchet90_guard_daily_log()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if tg_op = 'DELETE' then
    if public.ratchet90_deleting_account() then return old; end if;
    raise exception 'APPEND_ONLY: daily_logs rows cannot be deleted' using errcode = 'P0001';
  end if;
  if new.contract_id is distinct from old.contract_id
     or new.date_local is distinct from old.date_local
     or new.anchor_name is distinct from old.anchor_name then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: daily log identity cannot change'
      using errcode = 'P0001';
  end if;
  if old.status is not null and new.status is distinct from old.status then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: a recorded anchor outcome is permanent (MISSED never flips)'
      using errcode = 'P0001';
  end if;
  if new.bypass_attempts < old.bypass_attempts
     or new.deep_work_minutes < old.deep_work_minutes
     or new.gaming_minutes < old.gaming_minutes then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: bypass_attempts and minutes only increase'
      using errcode = 'P0001';
  end if;
  new.updated_at_utc := now();
  return new;
end;
$$;

create trigger daily_logs_guard
  before update or delete on public.daily_logs
  for each row execute function public.ratchet90_guard_daily_log();

-- ----------------------------------------------------------------------------
-- Row Level Security: deny by default, SELECT-own only, writes via RPC only
-- ----------------------------------------------------------------------------

alter table public.users enable row level security;
alter table public.contracts enable row level security;
alter table public.locked_rules enable row level security;
alter table public.daily_anchors enable row level security;
alter table public.daily_logs enable row level security;
alter table public.contract_events enable row level security;
alter table public.deletion_tombstones enable row level security;
-- No policies on deletion_tombstones: deny-by-default for every client
-- role; only security-definer RPCs (sign/delete) touch it.

create policy users_select_own on public.users
  for select to authenticated using (id = auth.uid());
create policy contracts_select_own on public.contracts
  for select to authenticated using (user_id = auth.uid());
create policy locked_rules_select_own on public.locked_rules
  for select to authenticated using (
    exists (select 1 from public.contracts c
             where c.id = contract_id and c.user_id = auth.uid()));
create policy daily_anchors_select_own on public.daily_anchors
  for select to authenticated using (user_id = auth.uid());
create policy daily_logs_select_own on public.daily_logs
  for select to authenticated using (
    exists (select 1 from public.contracts c
             where c.id = contract_id and c.user_id = auth.uid()));
create policy contract_events_select_own on public.contract_events
  for select to authenticated using (
    exists (select 1 from public.contracts c
             where c.id = contract_id and c.user_id = auth.uid()));

revoke all on public.users, public.contracts, public.locked_rules,
              public.daily_anchors, public.daily_logs, public.contract_events,
              public.weekly_scorecards, public.deletion_tombstones
  from public, anon, authenticated;
grant select on public.users, public.contracts, public.locked_rules,
                public.daily_anchors, public.daily_logs, public.contract_events,
                public.weekly_scorecards
  to authenticated;

revoke all on function
  public.ratchet90_ref_minute(text),
  public.ratchet90_validate_locked_config(jsonb),
  public.ratchet90_validate_policy(jsonb),
  public.ratchet90_canonical_policy(jsonb, jsonb),
  public.ratchet90_policy_projection(uuid),
  public.ratchet90_minute_in_window(int, jsonb),
  public.ratchet90_window_contained(jsonb, jsonb),
  public.ratchet90_assert_tightening(jsonb, jsonb),
  public.ratchet90_agreement_hash(uuid),
  public.ratchet90_append_event(uuid, text, jsonb),
  public.ratchet90_required_anchors(text),
  public.ratchet90_required_anchors(text, date),
  public.ratchet90_anchor_names(text),
  public.ratchet90_hijri_month(date),
  public.ratchet90_validate_anchor_ref(text, text),
  public.ratchet90_contract_active(uuid),
  public.ratchet90_signing_in_progress(),
  public.ratchet90_deleting_account(),
  public.ratchet90_handle_new_user(),
  public.ratchet90_guard_locked_rule(),
  public.ratchet90_guard_contract(),
  public.ratchet90_guard_user(),
  public.ratchet90_block_mutation(),
  public.ratchet90_guard_daily_log()
  from public, anon, authenticated;

-- ----------------------------------------------------------------------------
-- RPCs — the only write paths. No pause/skip/reset/delete RPC exists.
-- ----------------------------------------------------------------------------

create or replace function public.server_time(p_timezone text default 'UTC')
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_now timestamptz := now();
begin
  if not exists (select 1 from pg_timezone_names where name = p_timezone) then
    raise exception 'INVALID_TIMEZONE: %', p_timezone using errcode = '22023';
  end if;
  return jsonb_build_object(
    'server_time_utc', to_char(v_now at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    'epoch_ms', (extract(epoch from v_now) * 1000)::bigint,
    'timezone', p_timezone,
    'local_time', to_char(v_now at time zone p_timezone, 'YYYY-MM-DD"T"HH24:MI:SS'),
    'utc_offset_seconds', extract(epoch from
      ((v_now at time zone p_timezone) - (v_now at time zone 'UTC')))::int);
end;
$$;
comment on function public.server_time(text) is
  'Authoritative server clock. Clients derive now from this + monotonic elapsed, never the device wall clock.';

create or replace function public.sign_contract(
  p_faith_mode text,
  p_goal text,
  p_timezone text,
  p_lat double precision,
  p_lng double precision,
  p_policy jsonb,
  p_locked_config jsonb default '{}'::jsonb,
  p_device_id text default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_now timestamptz := now();
  v_today date;
  v_start timestamptz;
  v_config jsonb;
  v_contract public.contracts%rowtype;
  v_item jsonb;
begin
  if v_user_id is null then
    raise exception 'UNAUTHENTICATED' using errcode = '42501';
  end if;
  -- BE-03: only a verified account may activate a contract, and the
  -- signing device fingerprint is bound immutably to it.
  if not exists (select 1 from auth.users
                  where id = v_user_id and email_confirmed_at is not null) then
    raise exception 'EMAIL_NOT_VERIFIED: verify your email before signing'
      using errcode = '42501';
  end if;
  if p_device_id is null or char_length(btrim(p_device_id)) not between 8 and 200 then
    raise exception 'DEVICE_ID_REQUIRED: a device fingerprint is required to sign'
      using errcode = '22023';
  end if;
  -- P0-5: deletion is not an escape. A tombstone from a deleted account
  -- blocks re-signing with the same email hash OR device fingerprint
  -- until the deleted contract would have ended.
  if exists (select 1 from public.deletion_tombstones t
              where t.contract_end_utc > now()
                and (t.device_id = btrim(p_device_id)
                     or t.email_hash = encode(digest(
                          lower(btrim(coalesce(
                            (select email from auth.users where id = v_user_id),
                            ''))), 'sha256'), 'hex'))) then
    raise exception 'DELETION_COOLDOWN: a deleted contract is still within its 90-day term; signing is blocked until it would have ended'
      using errcode = '42501';
  end if;
  if p_faith_mode not in ('islam','hinduism','christianity','buddhism','universal') then
    raise exception 'INVALID_POLICY: unknown faith_mode %', p_faith_mode using errcode = '22023';
  end if;
  if not exists (select 1 from pg_timezone_names where name = p_timezone) then
    raise exception 'INVALID_TIMEZONE: %', p_timezone using errcode = '22023';
  end if;
  if p_lat not between -90 and 90 or p_lng not between -180 and 180 then
    raise exception 'INVALID_POLICY: lat/lng out of range' using errcode = '22023';
  end if;
  perform public.ratchet90_validate_policy(p_policy);
  -- Fill locked-config defaults once, here; afterwards it is immutable.
  -- whitelist_apps is stored (sorted) — previously dropped here, which
  -- silently emptied the signed whitelist on restore.
  v_config := jsonb_build_object(
      'anchor_offsets', coalesce(p_locked_config -> 'anchor_offsets', '{}'::jsonb),
      'emergency_contacts', coalesce(p_locked_config -> 'emergency_contacts', '[]'::jsonb),
      'whitelist', coalesce(p_locked_config -> 'whitelist', jsonb_build_object(
        'emergency_calls', true, 'dialer', true, 'alarms', true, 'otp', true)),
      'whitelist_apps', coalesce((
        select jsonb_agg(app order by app)
          from jsonb_array_elements_text(coalesce(
            p_locked_config -> 'whitelist_apps',
            p_policy -> 'whitelist_apps', '[]'::jsonb)) app), '[]'::jsonb),
      'islam_method', coalesce(p_locked_config ->> 'islam_method', 'karachi'),
      'asr_factor', coalesce((p_locked_config ->> 'asr_factor')::int, 2),
      'fasting', coalesce((p_locked_config ->> 'fasting')::boolean, false),
      'digital_fast', coalesce((p_locked_config ->> 'digital_fast')::boolean, false));
  perform public.ratchet90_validate_locked_config(v_config);
  -- Deep-work refs must name real anchors of THIS faith (seasonal names
  -- allowed year-round; generation resolves them Friday/Ramadan-safely).
  for v_item in select * from jsonb_array_elements(p_policy -> 'deep_work_blocks') loop
    perform public.ratchet90_validate_anchor_ref(
      coalesce(v_item ->> 'window_start_anchor',
               'minute:' || (v_item ->> 'start_minute')), p_faith_mode);
    perform public.ratchet90_validate_anchor_ref(
      coalesce(v_item ->> 'window_end_anchor',
               'minute:' || (v_item ->> 'end_minute')), p_faith_mode);
  end loop;
  -- Whitelist apps can never double as blocked/gaming apps.
  if exists (select 1
               from jsonb_array_elements_text(coalesce(
                      p_locked_config -> 'whitelist_apps',
                      p_policy -> 'whitelist_apps', '[]'::jsonb)) w
              where (p_policy -> 'blocked_apps') @> to_jsonb(w)
                 or coalesce(p_policy -> 'gaming_apps', '[]'::jsonb)
                      @> to_jsonb(w)) then
    raise exception 'INVALID_POLICY: whitelist_apps cannot overlap blocked or gaming apps'
      using errcode = '22023';
  end if;

  -- Day 1 is today in the contract timezone, by the SERVER clock.
  v_today := (v_now at time zone p_timezone)::date;
  v_start := (v_today::timestamp at time zone p_timezone);

  insert into public.users (id, faith_mode, timezone, lat, lng)
  values (v_user_id, p_faith_mode, p_timezone, p_lat, p_lng)
  on conflict (id) do update
    set faith_mode = excluded.faith_mode, timezone = excluded.timezone,
        lat = excluded.lat, lng = excluded.lng;
  -- users_ratchet_guard rejects this update if a contract is already ACTIVE.

  perform set_config('ratchet90.signing', 'on', true);
  insert into public.contracts (
    user_id, start_date_utc, end_date_utc, status, signed_at_utc,
    agreement_hash, goal, faith_mode, timezone, lat, lng,
    strictness, version, locked_config, device_id)
  values (
    v_user_id, v_start, v_start + interval '90 days', 'ACTIVE', v_now,
    repeat('0', 64), btrim(p_goal), p_faith_mode, p_timezone, p_lat, p_lng,
    (p_policy ->> 'strictness')::int, 1, v_config, btrim(p_device_id))
  returning * into v_contract;
  -- Partial unique index: a second ACTIVE contract is a unique_violation.

  insert into public.locked_rules (contract_id, rule_type, target_identifier)
  select v_contract.id, 'APP_BLOCK', app
    from jsonb_array_elements_text(p_policy -> 'blocked_apps') app;
  insert into public.locked_rules
    (contract_id, rule_type, target_identifier, window_start_anchor, window_end_anchor)
  select v_contract.id, 'NOTIF_BLOCK',
         coalesce(w ->> 'target', 'notifications:all'),
         'minute:' || (w ->> 'start_minute'), 'minute:' || (w ->> 'end_minute')
    from jsonb_array_elements(p_policy -> 'notification_windows') w;
  insert into public.locked_rules
    (contract_id, rule_type, target_identifier, daily_limit_minutes,
     window_start_anchor, window_end_anchor)
  select v_contract.id, 'DEEP_WORK', b ->> 'label',
         (b ->> 'daily_limit_minutes')::int,
         coalesce(b ->> 'window_start_anchor', 'minute:' || (b ->> 'start_minute')),
         coalesce(b ->> 'window_end_anchor', 'minute:' || (b ->> 'end_minute'))
    from jsonb_array_elements(p_policy -> 'deep_work_blocks') b;
  insert into public.locked_rules
    (contract_id, rule_type, target_identifier, daily_limit_minutes)
  values (v_contract.id, 'GAMING_CAP', 'gaming:daily',
          (p_policy ->> 'gaming_limit_minutes')::int);
  insert into public.locked_rules
    (contract_id, rule_type, target_identifier, daily_limit_minutes)
  values (v_contract.id, 'GAMING_CAP', 'gaming:weekly',
          coalesce((p_policy ->> 'gaming_weekly_limit_minutes')::int, 10080));
  insert into public.locked_rules (contract_id, rule_type, target_identifier)
  select v_contract.id, 'GAMING_APP', app
    from jsonb_array_elements_text(
      coalesce(p_policy -> 'gaming_apps', '[]'::jsonb)) app;
  if coalesce((p_policy ->> 'block_short_video')::boolean, false) then
    insert into public.locked_rules (contract_id, rule_type, target_identifier)
    values (v_contract.id, 'SHORT_VIDEO_BLOCK', 'short_video:all');
  end if;

  update public.contracts
     set agreement_hash = public.ratchet90_agreement_hash(v_contract.id)
   where id = v_contract.id
  returning * into v_contract;
  perform set_config('ratchet90.signing', 'off', true);

  perform public.ratchet90_append_event(v_contract.id, 'signed',
    jsonb_build_object('version', 1, 'agreement_hash', v_contract.agreement_hash,
                       'start_date_utc', v_contract.start_date_utc,
                       'end_date_utc', v_contract.end_date_utc));
  return public.get_contract(v_contract.id);
end;
$$;
comment on function public.sign_contract(text,text,text,double precision,double precision,jsonb,jsonb,text) is
  'Signs the binding 90-day contract; dates server-derived; rules written to locked_rules.';


-- FA-08/BE-04: judge elapsed days (permanent MISSED) and complete expired
-- contracts. Caller must hold the contract row lock (or be the cron sweep,
-- which locks per contract). No event spam: evaluate_streak logs its own.
create or replace function public.ratchet90_judge_elapsed(p_contract_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
  v_today date;
  v_day date;
  v_last date;
  v_required text[];
  v_name text;
begin
  select * into v_contract from public.contracts where id = p_contract_id;
  if not found then return; end if;
  v_today := (now() at time zone v_contract.timezone)::date;
  v_last := least(v_today - 1,
                  (v_contract.end_date_utc at time zone v_contract.timezone)::date - 1);
  v_day := (v_contract.start_date_utc at time zone v_contract.timezone)::date;
  while v_day <= v_last loop
    -- Union of persisted required rows and the date-aware registry
    -- fallback (Friday Jumu'ah, Ramadan Suhoor/Iftar): partial anchor
    -- generation can never shrink the judged set.
    select coalesce(array_agg(distinct name order by name), '{}'::text[])
      into v_required
      from (
        select anchor_name as name from public.daily_anchors
         where contract_id = p_contract_id and date_local = v_day
           and is_required
        union
        select unnest(public.ratchet90_required_anchors(
                        v_contract.faith_mode, v_day))
      ) judged;
    foreach v_name in array v_required loop
      insert into public.daily_logs (contract_id, date_local, anchor_name, status)
      values (p_contract_id, v_day, v_name, 'MISSED')
      on conflict (contract_id, date_local, coalesce(anchor_name, ''))
      do nothing;
    end loop;
    v_day := v_day + 1;
  end loop;
  if now() >= v_contract.end_date_utc and v_contract.status = 'ACTIVE' then
    update public.contracts set status = 'COMPLETED' where id = p_contract_id;
    perform public.ratchet90_append_event(p_contract_id, 'completed',
      jsonb_build_object('end_date_utc', v_contract.end_date_utc));
  end if;
end;
$$;
revoke all on function public.ratchet90_judge_elapsed(uuid)
  from public, anon, authenticated;

-- Daily server-side sweep (pg_cron when available; read paths also judge,
-- so completion never depends on a client remembering to call evaluate).
create or replace function public.ratchet90_cron_judge_all()
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_id uuid;
begin
  for v_id in select id from public.contracts where status = 'ACTIVE' loop
    perform 1 from public.contracts where id = v_id for update;
    perform public.ratchet90_judge_elapsed(v_id);
  end loop;
end;
$$;
revoke all on function public.ratchet90_cron_judge_all()
  from public, anon, authenticated;

do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('ratchet90-daily-judge', '15 0 * * *',
                        'select public.ratchet90_cron_judge_all()');
exception when others then
  raise notice 'pg_cron unavailable (%); read-path judging still applies', sqlerrm;
end;
$$;

create or replace function public.get_contract(
  p_contract_id uuid, p_device_id text default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
begin
  select * into v_contract from public.contracts
   where id = p_contract_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  -- FA-08: reading a contract judges elapsed days and completes it if
  -- day 90 has passed — no client evaluate call required.
  perform public.ratchet90_judge_elapsed(p_contract_id);
  select * into v_contract from public.contracts where id = p_contract_id;
  return jsonb_build_object(
    'id', v_contract.id, 'user_id', v_contract.user_id,
    'status', v_contract.status, 'faith_mode', v_contract.faith_mode,
    'goal', v_contract.goal, 'timezone', v_contract.timezone,
    'timezone_offset_minutes',
      (extract(epoch from ((now() at time zone v_contract.timezone)
        - (now() at time zone 'UTC'))) / 60)::int,
    'lat', v_contract.lat, 'lng', v_contract.lng,
    'start_date_utc', v_contract.start_date_utc,
    'end_date_utc', v_contract.end_date_utc,
    'signed_at_utc', v_contract.signed_at_utc,
    'agreement_hash', v_contract.agreement_hash,
    'strictness', v_contract.strictness, 'version', v_contract.version,
    'device_id', v_contract.device_id,
    'email_verified', exists (select 1 from auth.users
                               where id = v_contract.user_id
                                 and email_confirmed_at is not null),
    'locked_config', v_contract.locked_config,
    -- Reinstall restore: everything the client needs to reconstruct the
    -- signed contract and re-arm native blockers after login, with the
    -- server clock as the only time authority.
    'restore', jsonb_build_object(
      'projection_version', 2,
      'server_time_utc', to_char(now() at time zone 'UTC',
                                 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      'contract_day', least(90, greatest(1,
        ((now() at time zone v_contract.timezone)::date
         - (v_contract.start_date_utc at time zone v_contract.timezone)::date) + 1)),
      'is_active', v_contract.status = 'ACTIVE' and now() < v_contract.end_date_utc,
      'device_id', v_contract.device_id,
      'device_match', case when p_device_id is null then null
                           else btrim(p_device_id) = v_contract.device_id end),
    'policy', public.ratchet90_policy_projection(v_contract.id),
    'locked_rules', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', id, 'rule_type', rule_type,
               'target_identifier', target_identifier,
               'daily_limit_minutes', daily_limit_minutes,
               'window_start_anchor', window_start_anchor,
               'window_end_anchor', window_end_anchor,
               'is_locked', is_locked, 'created_at_utc', created_at_utc)
             order by rule_type, target_identifier)
        from public.locked_rules where contract_id = v_contract.id), '[]'::jsonb));
end;
$$;

create or replace function public.get_active_contract(p_device_id text default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_id uuid;
begin
  select id into v_id from public.contracts
   where user_id = auth.uid() and status = 'ACTIVE'
   order by signed_at_utc desc limit 1;
  if v_id is null then
    -- Surface the most recent completed contract (is_active=false) so a
    -- day-91 client learns the contract ended instead of re-arming it.
    select id into v_id from public.contracts
     where user_id = auth.uid() order by signed_at_utc desc limit 1;
  end if;
  if v_id is null then
    raise exception 'CONTRACT_NOT_FOUND: no active contract' using errcode = 'P0002';
  end if;
  return public.get_contract(v_id, p_device_id);
end;
$$;

-- Shared tighten bookkeeping: bump version + hash + ledger, return contract.
create or replace function public.ratchet90_finish_tighten(
  p_contract_id uuid, p_event_type text, p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
begin
  update public.contracts set version = version + 1
   where id = p_contract_id returning * into v_contract;
  update public.contracts
     set agreement_hash = public.ratchet90_agreement_hash(p_contract_id)
   where id = p_contract_id returning * into v_contract;
  perform public.ratchet90_append_event(p_contract_id, p_event_type,
    p_payload || jsonb_build_object('version', v_contract.version,
                                    'agreement_hash', v_contract.agreement_hash));
  return public.get_contract(p_contract_id);
end;
$$;
revoke all on function public.ratchet90_finish_tighten(uuid, text, jsonb)
  from public, anon, authenticated;

create or replace function public.tighten_contract(
  p_contract_id uuid, p_new_policy jsonb, p_expected_version int)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
  v_old jsonb;
  v_new jsonb;
  v_app text;
  v_window jsonb;
begin
  select * into v_contract from public.contracts
   where id = p_contract_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  if v_contract.status <> 'ACTIVE' or now() >= v_contract.end_date_utc then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: contract is not active'
      using errcode = 'P0001';
  end if;
  if v_contract.version <> p_expected_version then
    raise exception 'VERSION_CONFLICT: expected %, current %',
      p_expected_version, v_contract.version using errcode = '40001';
  end if;
  perform public.ratchet90_validate_policy(p_new_policy);
  v_old := public.ratchet90_policy_projection(p_contract_id);
  v_new := public.ratchet90_canonical_policy(p_new_policy, v_contract.locked_config);
  perform public.ratchet90_assert_tightening(v_old, v_new);

  -- Apply as rule inserts/updates only; nothing is ever deleted, so the
  -- locked_rules trigger re-validates every row change independently.
  -- BE-10: apply app blocks without breaking windowed rows. An app the
  -- new policy lists with a window stays windowed (unrelated tightening
  -- must not silently upgrade OR fail); an app listed without a window
  -- is all-day — upgrading its windowed row in place.
  for v_app in select jsonb_array_elements_text(v_new -> 'blocked_apps') loop
    if exists (select 1
                 from jsonb_array_elements(
                   coalesce(v_new -> 'app_block_windows', '[]'::jsonb)) w
                where w ->> 'target' = v_app) then
      for v_window in select * from jsonb_array_elements(
                        coalesce(v_new -> 'app_block_windows', '[]'::jsonb)) w
                       where w ->> 'target' = v_app loop
        insert into public.locked_rules
          (contract_id, rule_type, target_identifier,
           window_start_anchor, window_end_anchor)
        values (p_contract_id, 'APP_BLOCK', v_app,
                'minute:' || (v_window ->> 'start_minute'),
                'minute:' || (v_window ->> 'end_minute'))
        on conflict do nothing;
      end loop;
    else
      update public.locked_rules
         set window_start_anchor = null, window_end_anchor = null
       where contract_id = p_contract_id and rule_type = 'APP_BLOCK'
         and target_identifier = v_app
         and window_start_anchor is not null;
      insert into public.locked_rules (contract_id, rule_type, target_identifier)
      values (p_contract_id, 'APP_BLOCK', v_app)
      on conflict do nothing;
    end if;
  end loop;
  for v_window in select * from jsonb_array_elements(v_new -> 'notification_windows') loop
    insert into public.locked_rules
      (contract_id, rule_type, target_identifier, window_start_anchor, window_end_anchor)
    values (p_contract_id, 'NOTIF_BLOCK', v_window ->> 'target',
            'minute:' || (v_window ->> 'start_minute'),
            'minute:' || (v_window ->> 'end_minute'))
    on conflict do nothing;
  end loop;
  for v_app in select jsonb_array_elements_text(
                 coalesce(v_new -> 'gaming_apps', '[]'::jsonb)) loop
    insert into public.locked_rules (contract_id, rule_type, target_identifier)
    values (p_contract_id, 'GAMING_APP', v_app)
    on conflict do nothing;
  end loop;
  if (v_new ->> 'gaming_limit_minutes')::int
       < (v_old ->> 'gaming_limit_minutes')::int then
    update public.locked_rules
       set daily_limit_minutes = (v_new ->> 'gaming_limit_minutes')::int
     where contract_id = p_contract_id and rule_type = 'GAMING_CAP'
       and target_identifier in ('gaming:all', 'gaming:daily');
  end if;
  if coalesce((v_new ->> 'gaming_weekly_limit_minutes')::int, 10080)
       < coalesce((v_old ->> 'gaming_weekly_limit_minutes')::int, 10080) then
    update public.locked_rules
       set daily_limit_minutes =
             (v_new ->> 'gaming_weekly_limit_minutes')::int
     where contract_id = p_contract_id and rule_type = 'GAMING_CAP'
       and target_identifier = 'gaming:weekly';
    if not found then
      insert into public.locked_rules
        (contract_id, rule_type, target_identifier, daily_limit_minutes)
      values (p_contract_id, 'GAMING_CAP', 'gaming:weekly',
              (v_new ->> 'gaming_weekly_limit_minutes')::int);
    end if;
  end if;
  if coalesce((v_new ->> 'block_short_video')::boolean, false)
     and not coalesce((v_old ->> 'block_short_video')::boolean, false) then
    insert into public.locked_rules (contract_id, rule_type, target_identifier)
    values (p_contract_id, 'SHORT_VIDEO_BLOCK', 'short_video:all')
    on conflict do nothing;
  end if;
  if (v_new ->> 'strictness')::int > v_contract.strictness then
    update public.contracts set strictness = (v_new ->> 'strictness')::int
     where id = p_contract_id;
  end if;
  return public.ratchet90_finish_tighten(p_contract_id, 'tightened',
    jsonb_build_object('policy', v_new));
end;
$$;
comment on function public.tighten_contract(uuid, jsonb, int) is
  'Increase-only policy mutation. Weakening raises CONTRACT_LOCKED_NO_WEAKENING (HTTP 403 at the API).';

create or replace function public.add_locked_rule(
  p_contract_id uuid,
  p_rule_type text,
  p_target_identifier text,
  p_daily_limit_minutes int default null,
  p_window_start_anchor text default null,
  p_window_end_anchor text default null,
  p_expected_version int default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
  v_start text := p_window_start_anchor;
  v_end text := p_window_end_anchor;
begin
  select * into v_contract from public.contracts
   where id = p_contract_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  if v_contract.status <> 'ACTIVE' or now() >= v_contract.end_date_utc then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: contract is not active'
      using errcode = 'P0001';
  end if;
  if p_expected_version is not null and v_contract.version <> p_expected_version then
    raise exception 'VERSION_CONFLICT: expected %, current %',
      p_expected_version, v_contract.version using errcode = '40001';
  end if;
  -- Normalise clock: refs to the one canonical minute: encoding.
  if v_start like 'clock:%' then
    v_start := 'minute:' || public.ratchet90_ref_minute(v_start);
  end if;
  if v_end like 'clock:%' then
    v_end := 'minute:' || public.ratchet90_ref_minute(v_end);
  end if;

  if p_rule_type = 'GAMING_CAP' then
    -- Tightening a cap updates its row (trigger-checked). 'gaming:all' is
    -- the legacy alias of the daily cap; 'gaming:weekly' is the weekly cap.
    if p_target_identifier = 'gaming:weekly' then
      update public.locked_rules set daily_limit_minutes = p_daily_limit_minutes
       where contract_id = p_contract_id and rule_type = 'GAMING_CAP'
         and target_identifier = 'gaming:weekly';
      if not found then
        insert into public.locked_rules
          (contract_id, rule_type, target_identifier, daily_limit_minutes)
        values (p_contract_id, 'GAMING_CAP', 'gaming:weekly', p_daily_limit_minutes);
      end if;
    else
      update public.locked_rules set daily_limit_minutes = p_daily_limit_minutes
       where contract_id = p_contract_id and rule_type = 'GAMING_CAP'
         and target_identifier in ('gaming:all', 'gaming:daily');
      if not found then
        insert into public.locked_rules
          (contract_id, rule_type, target_identifier, daily_limit_minutes)
        values (p_contract_id, 'GAMING_CAP', 'gaming:daily', p_daily_limit_minutes);
      end if;
    end if;
  elsif p_rule_type = 'APP_BLOCK' and v_start is null then
    -- BE-10: windowed -> all-day upgrade updates the existing row.
    update public.locked_rules
       set window_start_anchor = null, window_end_anchor = null
     where contract_id = p_contract_id and rule_type = 'APP_BLOCK'
       and target_identifier = p_target_identifier
       and window_start_anchor is not null;
    insert into public.locked_rules (contract_id, rule_type, target_identifier)
    values (p_contract_id, 'APP_BLOCK', p_target_identifier)
    on conflict do nothing;
  else
    insert into public.locked_rules
      (contract_id, rule_type, target_identifier, daily_limit_minutes,
       window_start_anchor, window_end_anchor)
    values (p_contract_id, p_rule_type, p_target_identifier,
            p_daily_limit_minutes, v_start, v_end)
    on conflict do nothing;
    -- DEEP_WORK inserts are rejected by the trigger (locked at signing);
    -- APP_BLOCK/NOTIF_BLOCK inserts are tightenings and pass.
  end if;
  return public.ratchet90_finish_tighten(p_contract_id, 'rule_added',
    jsonb_build_object('rule_type', p_rule_type,
                       'target_identifier', p_target_identifier,
                       'daily_limit_minutes', p_daily_limit_minutes,
                       'window_start_anchor', v_start,
                       'window_end_anchor', v_end));
end;
$$;

-- BE-01: persist generated anchors — SERVER-SIDE ONLY. EXECUTE is revoked
-- from authenticated/anon; only the Edge Function (service role, after it
-- verified contract ownership with the caller's JWT and generated anchors
-- deterministically from the locked lat/lng/faith/timezone/config) may
-- call this. Clients supply only contract_id + date range to the Edge
-- route and can never inject anchor names, times or is_required flags.
-- Defence in depth below also validates names/seasonal/windows and FORCES
-- is_required server-side, ignoring the client's flag entirely.
-- Idempotent and immovable: an existing row is always kept; if
-- recomputation disagrees by >120s the whole call raises ANCHOR_CONFLICT.
create or replace function public.persist_daily_anchors(
  p_contract_id uuid, p_anchors jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
  v_item jsonb;
  v_existing public.daily_anchors%rowtype;
  v_inserted int := 0;
  v_kept int := 0;
  v_allowed text[];
  v_required boolean;
  v_day_start timestamptz;
begin
  if coalesce(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '')
       <> 'service_role'
     and current_user <> 'service_role' then
    raise exception 'PERSIST_FORBIDDEN: anchors are generated and persisted server-side only'
      using errcode = '42501';
  end if;
  select * into v_contract from public.contracts
   where id = p_contract_id for update;
  if not found then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  if jsonb_typeof(p_anchors) <> 'array'
     or jsonb_array_length(p_anchors) > 92 * 16 then
    raise exception 'INVALID_ANCHORS: expected a JSON array of at most 1472 anchors'
      using errcode = '22023';
  end if;
  v_allowed := public.ratchet90_anchor_names(v_contract.faith_mode);
  for v_item in select * from jsonb_array_elements(p_anchors) loop
    if not ((v_item ->> 'anchor_name') = any (v_allowed)
            or (v_item ->> 'anchor_name') like 'deep\_work\_%') then
      raise exception 'INVALID_ANCHORS: % is not an anchor for %',
        v_item ->> 'anchor_name', v_contract.faith_mode using errcode = '22023';
    end if;
    if coalesce(v_item ->> 'seasonal_mode', 'none') not in
         ('none','ramadan','jumuah','ramadan+jumuah','fasting','digital_fast',
          'sabbath','lent','sabbath+lent') then
      raise exception 'INVALID_ANCHORS: unknown seasonal_mode %',
        v_item ->> 'seasonal_mode' using errcode = '22023';
    end if;
    v_day_start := ((v_item ->> 'date_local')::date::timestamp
                      at time zone v_contract.timezone);
    if (v_item ->> 'start_utc')::timestamptz < v_day_start - interval '12 hours'
       or (v_item ->> 'start_utc')::timestamptz >= v_day_start + interval '36 hours'
       or (v_item ->> 'end_utc')::timestamptz
            - (v_item ->> 'start_utc')::timestamptz > interval '12 hours' then
      raise exception 'INVALID_ANCHORS: % window outside its local day',
        v_item ->> 'anchor_name' using errcode = '22023';
    end if;
    -- is_required is server-derived, never client-chosen: registry
    -- anchors required, deep-work blocks not.
    v_required := (v_item ->> 'anchor_name') = any (v_allowed)
      and (v_item ->> 'anchor_name') not in ('fast_break','lent_fast','digital_fast');
    if (v_item ->> 'date_local')::date
         < (v_contract.start_date_utc at time zone v_contract.timezone)::date
       or (v_item ->> 'date_local')::date
         >= (v_contract.end_date_utc at time zone v_contract.timezone)::date then
      raise exception 'INVALID_ANCHORS: date_local % outside the contract',
        v_item ->> 'date_local' using errcode = '22023';
    end if;
    select * into v_existing from public.daily_anchors
     where contract_id = p_contract_id
       and date_local = (v_item ->> 'date_local')::date
       and anchor_name = v_item ->> 'anchor_name';
    if found then
      if abs(extract(epoch from
               (v_existing.start_utc - (v_item ->> 'start_utc')::timestamptz))) > 120
         or abs(extract(epoch from
               (v_existing.end_utc - (v_item ->> 'end_utc')::timestamptz))) > 120 then
        raise exception 'ANCHOR_CONFLICT: % on % already persisted at %..%; anchors never move',
          v_item ->> 'anchor_name', v_item ->> 'date_local',
          v_existing.start_utc, v_existing.end_utc using errcode = 'P0001';
      end if;
      v_kept := v_kept + 1;
    else
      insert into public.daily_anchors
        (user_id, contract_id, date_local, faith_mode, anchor_name,
         start_utc, end_utc, seasonal_mode, is_required)
      values (v_contract.user_id, p_contract_id,
              (v_item ->> 'date_local')::date, v_contract.faith_mode,
              v_item ->> 'anchor_name',
              (v_item ->> 'start_utc')::timestamptz,
              (v_item ->> 'end_utc')::timestamptz,
              coalesce(v_item ->> 'seasonal_mode', 'none'),
              v_required);
      v_inserted := v_inserted + 1;
    end if;
  end loop;
  perform public.ratchet90_append_event(p_contract_id, 'anchors_generated',
    jsonb_build_object('inserted', v_inserted, 'kept', v_kept));
  return jsonb_build_object('inserted', v_inserted, 'kept', v_kept);
end;
$$;

create or replace function public.complete_anchor(
  p_contract_id uuid, p_anchor_name text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
  v_now timestamptz := now();
  v_today date;
  v_anchor public.daily_anchors%rowtype;
  v_log public.daily_logs%rowtype;
begin
  select * into v_contract from public.contracts
   where id = p_contract_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  if v_contract.status <> 'ACTIVE' or v_now >= v_contract.end_date_utc then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: contract is not active'
      using errcode = 'P0001';
  end if;
  -- No client date/time is accepted: server clock + locked timezone only.
  v_today := (v_now at time zone v_contract.timezone)::date;
  select * into v_anchor from public.daily_anchors
   where contract_id = p_contract_id and date_local = v_today
     and anchor_name = p_anchor_name;
  if not found then
    -- BE-02: no fallback-name completion. Anchors must exist as
    -- server-generated rows (Edge generate route) before completion.
    raise exception 'ANCHORS_NOT_GENERATED: % on % has no server-generated window',
      p_anchor_name, v_today using errcode = '22023';
  end if;
  select * into v_log from public.daily_logs
   where contract_id = p_contract_id and date_local = v_today
     and anchor_name = p_anchor_name;
  if v_log.id is not null and v_log.status = 'MISSED' then
    raise exception 'CONTRACT_LOCKED_NO_WEAKENING: % on % is already recorded MISSED and cannot flip',
      p_anchor_name, v_today using errcode = 'P0001';
  end if;
  if not (v_log.id is not null and v_log.status = 'COMPLETED')
     and (v_now < v_anchor.start_utc or v_now > v_anchor.end_utc) then
    raise exception 'OUTSIDE_ANCHOR_WINDOW: % window is %..%, server time %',
      p_anchor_name, v_anchor.start_utc, v_anchor.end_utc, v_now
      using errcode = 'P0001';
  end if;
  insert into public.daily_logs
    (contract_id, date_local, anchor_id, anchor_name, status)
  values (p_contract_id, v_today, v_anchor.id, p_anchor_name, 'COMPLETED')
  on conflict (contract_id, date_local, coalesce(anchor_name, ''))
  do nothing
  returning * into v_log;
  if v_log.id is null then
    select * into v_log from public.daily_logs
     where contract_id = p_contract_id and date_local = v_today
       and anchor_name = p_anchor_name;
  end if;
  perform public.ratchet90_append_event(p_contract_id, 'anchor_completed',
    jsonb_build_object('anchor_name', p_anchor_name, 'date_local', v_today));
  return jsonb_build_object('anchor_name', p_anchor_name,
                            'date_local', v_today, 'status', 'COMPLETED',
                            'server_time_utc', v_now);
end;
$$;

-- Anti-cheat / tamper log: the client reports a detected tamper kind
-- (clock/timezone spoofing, permission revocation, suspected force-stop,
-- reinstall restore). Server-dated; the counter only increases. The kind
-- is validated against the closed enum; 'clock_drift' is the legacy alias
-- of 'clock_tamper'.
create or replace function public.log_bypass_attempt(
  p_contract_id uuid,
  p_reason text default 'clock_drift',
  p_client_drift_seconds int default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
  v_today date;
  v_attempts int;
  v_kind text := case coalesce(p_reason, 'clock_tamper')
                   when 'clock_drift' then 'clock_tamper'
                   else p_reason end;
begin
  if v_kind not in ('clock_tamper', 'timezone_change', 'permission_revoked',
                    'force_stop_suspected', 'reinstall_restore') then
    raise exception 'INVALID_BYPASS_KIND: %', v_kind using errcode = '22023';
  end if;
  select * into v_contract from public.contracts
   where id = p_contract_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  v_today := (now() at time zone v_contract.timezone)::date;
  insert into public.daily_logs (contract_id, date_local, bypass_attempts)
  values (p_contract_id, v_today, 1)
  on conflict (contract_id, date_local, coalesce(anchor_name, ''))
  do update set bypass_attempts = public.daily_logs.bypass_attempts + 1
  returning bypass_attempts into v_attempts;
  perform public.ratchet90_append_event(p_contract_id, 'bypass_logged',
    jsonb_build_object('kind', v_kind,
                       'client_drift_seconds', p_client_drift_seconds,
                       'date_local', v_today, 'bypass_attempts', v_attempts));
  return jsonb_build_object('date_local', v_today, 'kind', v_kind,
                            'bypass_attempts', v_attempts);
end;
$$;

create or replace function public.record_daily_metrics(
  p_contract_id uuid, p_deep_work_minutes int, p_gaming_minutes int)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
  v_today date;
  v_log public.daily_logs%rowtype;
begin
  select * into v_contract from public.contracts
   where id = p_contract_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  if p_deep_work_minutes not between 0 and 1440
     or p_gaming_minutes not between 0 and 1440 then
    raise exception 'INVALID_METRICS: minutes must be 0..1440' using errcode = '22023';
  end if;
  v_today := (now() at time zone v_contract.timezone)::date;
  -- greatest(): reported minutes can be corrected upward, never rewritten
  -- downward to flatter the scorecard.
  insert into public.daily_logs
    (contract_id, date_local, deep_work_minutes, gaming_minutes)
  values (p_contract_id, v_today, p_deep_work_minutes, p_gaming_minutes)
  on conflict (contract_id, date_local, coalesce(anchor_name, ''))
  do update set
    deep_work_minutes = greatest(public.daily_logs.deep_work_minutes,
                                 excluded.deep_work_minutes),
    gaming_minutes = greatest(public.daily_logs.gaming_minutes,
                              excluded.gaming_minutes)
  returning * into v_log;
  perform public.ratchet90_append_event(p_contract_id, 'metrics_recorded',
    jsonb_build_object('date_local', v_today,
                       'deep_work_minutes', v_log.deep_work_minutes,
                       'gaming_minutes', v_log.gaming_minutes));
  return jsonb_build_object('date_local', v_today,
    'deep_work_minutes', v_log.deep_work_minutes,
    'gaming_minutes', v_log.gaming_minutes);
end;
$$;

create or replace function public.evaluate_streak(p_contract_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_contract public.contracts%rowtype;
  v_today date;
  v_last date;
  v_completed_days int := 0;
  v_missed_days int := 0;
  v_streak int := 0;
  r record;
begin
  select * into v_contract from public.contracts
   where id = p_contract_id and user_id = auth.uid() for update;
  if not found then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  v_today := (now() at time zone v_contract.timezone)::date;
  v_last := least(v_today - 1,
                  (v_contract.end_date_utc at time zone v_contract.timezone)::date - 1);
  perform public.ratchet90_judge_elapsed(p_contract_id);
  select * into v_contract from public.contracts where id = p_contract_id;

  -- Day outcomes + current streak from judged days, newest first.
  for r in
    select date_local,
           bool_and(status = 'COMPLETED') as complete
      from public.daily_logs
     where contract_id = p_contract_id and anchor_name is not null
       and date_local <= v_last
     group by date_local
     order by date_local desc
  loop
    if r.complete then
      v_completed_days := v_completed_days + 1;
      if v_missed_days = 0 then v_streak := v_streak + 1; end if;
    else
      v_missed_days := v_missed_days + 1;
    end if;
  end loop;

  perform public.ratchet90_append_event(p_contract_id, 'streak_evaluated',
    jsonb_build_object('current_streak', v_streak,
                       'completed_days', v_completed_days,
                       'missed_days', v_missed_days));
  return jsonb_build_object(
    'contract_id', p_contract_id, 'status', v_contract.status,
    'today', v_today, 'current_streak', v_streak,
    'completed_days', v_completed_days, 'missed_days', v_missed_days,
    'broken', v_missed_days > 0,
    'start_date_utc', v_contract.start_date_utc,
    'end_date_utc', v_contract.end_date_utc);
end;
$$;

create or replace function public.get_weekly_scorecards(p_contract_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if not exists (select 1 from public.contracts
                  where id = p_contract_id and user_id = auth.uid()) then
    raise exception 'CONTRACT_NOT_FOUND' using errcode = 'P0002';
  end if;
  return coalesce((
    select jsonb_agg(to_jsonb(w) order by w.week_number)
      from public.weekly_scorecards w where w.contract_id = p_contract_id),
    '[]'::jsonb);
end;
$$;

-- FA-10 + P0-5: account deletion. Deletes ALL of the caller's discipline
-- data (contracts, rules, anchors, logs, events, profile) immediately
-- and returns a receipt — store-compliant, no retention of user data.
-- The auth.users record itself is deleted via the Supabase admin API /
-- dashboard (out of RPC scope); its ON DELETE CASCADE then removes
-- anything left. BUT deletion mid-contract is not an escape hatch: a
-- tombstone (sha256(email) + device fingerprint + contract end, no
-- other data) survives and sign_contract rejects the same email/device
-- until the deleted contract would have ended (DELETION_COOLDOWN).
-- This retention is disclosed in Privacy Policy/Terms (docs slice).
-- Reauth (recent sign-in) is enforced by the Edge Function, which can
-- see auth last_sign_in_at; this RPC cannot verify a password.
create or replace function public.delete_account()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user_id uuid := auth.uid();
  v_contracts int;
  v_rules int;
  v_logs int;
  v_events int;
  v_email_hash text;
  v_tombstones int := 0;
  v_cooldown_until timestamptz;
begin
  if v_user_id is null then
    raise exception 'UNAUTHENTICATED' using errcode = '42501';
  end if;
  v_email_hash := encode(digest(lower(btrim(coalesce(
    (select email from auth.users where id = v_user_id),
    (select email from public.users where id = v_user_id), ''))),
    'sha256'), 'hex');
  -- Tombstone per not-yet-ended contract (usually one ACTIVE); if none,
  -- one inert row so the deletion itself is still recorded minimally.
  insert into public.deletion_tombstones (email_hash, device_id, contract_end_utc)
  select v_email_hash, device_id, end_date_utc
    from public.contracts
   where user_id = v_user_id and end_date_utc > now();
  get diagnostics v_tombstones = row_count;
  if v_tombstones = 0 then
    insert into public.deletion_tombstones (email_hash, device_id, contract_end_utc)
    values (v_email_hash, null, now());
    v_tombstones := 1;
  end if;
  select max(contract_end_utc) into v_cooldown_until
    from public.deletion_tombstones
   where email_hash = v_email_hash and contract_end_utc > now();
  select count(*) into v_contracts from public.contracts where user_id = v_user_id;
  select count(*) into v_rules from public.locked_rules lr
    join public.contracts c on c.id = lr.contract_id where c.user_id = v_user_id;
  select count(*) into v_logs from public.daily_logs dl
    join public.contracts c on c.id = dl.contract_id where c.user_id = v_user_id;
  select count(*) into v_events from public.contract_events ce
    join public.contracts c on c.id = ce.contract_id where c.user_id = v_user_id;
  perform set_config('ratchet90.deleting', 'on', true);
  delete from public.contract_events where contract_id in
    (select id from public.contracts where user_id = v_user_id);
  delete from public.daily_logs where contract_id in
    (select id from public.contracts where user_id = v_user_id);
  delete from public.daily_anchors where user_id = v_user_id;
  delete from public.locked_rules where contract_id in
    (select id from public.contracts where user_id = v_user_id);
  delete from public.contracts where user_id = v_user_id;
  delete from public.users where id = v_user_id;
  perform set_config('ratchet90.deleting', 'off', true);
  return jsonb_build_object(
    'deleted', true,
    'user_id', v_user_id,
    'contracts_deleted', v_contracts,
    'locked_rules_deleted', v_rules,
    'daily_logs_deleted', v_logs,
    'contract_events_deleted', v_events,
    'auth_user_deleted', false,
    'tombstones_written', v_tombstones,
    'deletion_cooldown_until', v_cooldown_until,
    'note', 'Discipline data deleted immediately. A minimal tombstone (hashed email + device fingerprint + contract end) is retained until the deleted contract would have ended and blocks re-signing with the same email/device (DELETION_COOLDOWN), as disclosed in the Privacy Policy. The auth record is removed via Supabase admin/dashboard; its cascade clears any remainder.',
    'deleted_at_utc', to_char(now() at time zone 'UTC',
                              'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'));
end;
$$;

grant execute on function
  public.server_time(text),
  public.sign_contract(text, text, text, double precision, double precision, jsonb, jsonb, text),
  public.get_contract(uuid, text),
  public.get_active_contract(text),
  public.tighten_contract(uuid, jsonb, int),
  public.add_locked_rule(uuid, text, text, int, text, text, int),
  public.complete_anchor(uuid, text),
  public.log_bypass_attempt(uuid, text, int),
  public.record_daily_metrics(uuid, int, int),
  public.evaluate_streak(uuid),
  public.get_weekly_scorecards(uuid),
  public.delete_account()
  to authenticated;
revoke execute on function
  public.server_time(text),
  public.sign_contract(text, text, text, double precision, double precision, jsonb, jsonb, text),
  public.get_contract(uuid, text),
  public.get_active_contract(text),
  public.tighten_contract(uuid, jsonb, int),
  public.add_locked_rule(uuid, text, text, int, text, text, int),
  public.persist_daily_anchors(uuid, jsonb),
  public.complete_anchor(uuid, text),
  public.log_bypass_attempt(uuid, text, int),
  public.record_daily_metrics(uuid, int, int),
  public.evaluate_streak(uuid),
  public.get_weekly_scorecards(uuid),
  public.delete_account()
  from public, anon;

-- BE-01: only the server (Edge Function service role) may persist anchors.
revoke all on function public.persist_daily_anchors(uuid, jsonb)
  from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.persist_daily_anchors(uuid, jsonb)
      to service_role;
  end if;
end;
$$;
