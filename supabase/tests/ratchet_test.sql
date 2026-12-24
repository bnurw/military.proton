-- ============================================================================
-- Military Proton — Phase 1 ratchet rejection tests (plain psql, no pgTAP)
-- ----------------------------------------------------------------------------
-- Run against a DISPOSABLE database with the migration applied:
--   psql "$DATABASE_URL" -f supabase/tests/ratchet_test.sql
-- NEVER run against production: fixtures are append-only by design and are
-- not cleaned up. Every check raises on failure (ON_ERROR_STOP -> non-zero).
-- ============================================================================

\set ON_ERROR_STOP on

-- Disposable-cluster auth stub compatibility (real Supabase already has it).
alter table auth.users add column if not exists email_confirmed_at timestamptz;

do $$
declare
  v_user_id uuid := gen_random_uuid();
  v_policy jsonb := '{
    "blocked_apps": ["com.example.game", "com.example.social"],
    "notification_windows": [{"start_minute": 1320, "end_minute": 420}],
    "deep_work_blocks": [{"label": "Deep work",
                          "window_start_anchor": "fajr+90",
                          "window_end_anchor": "dhuhr-30",
                          "daily_limit_minutes": 120}],
    "strictness": 3,
    "gaming_limit_minutes": 30,
    "gaming_apps": ["com.example.game", "com.example.racer"],
    "gaming_weekly_limit_minutes": 210,
    "block_short_video": true,
    "whitelist_apps": ["com.example.bank"]
  }'::jsonb;
  v_config jsonb := '{
    "anchor_offsets": {"fajr": 0, "dhuhr": 0, "asr": 0, "maghrib": 0, "isha": 0},
    "emergency_contacts": [{"name": "Test Contact", "phone": "+8801000000000"}],
    "whitelist": {"emergency_calls": true, "dialer": true, "alarms": true, "otp": true},
    "whitelist_apps": ["com.example.bank"],
    "islam_method": "karachi", "asr_factor": 2
  }'::jsonb;
  v_signed jsonb;
  v_contract uuid;
  v_version int;
  v_bad jsonb;
  v_today date;
  v_result jsonb;
  v_score record;
begin
  insert into auth.users (id, email, email_confirmed_at)
  values (v_user_id, 'ratchet-test-' || v_user_id::text || '@example.invalid', now());
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'authenticated')::text, false);

  v_signed := public.sign_contract('islam', 'Test goal', 'Asia/Dhaka',
    23.8103, 90.4125, v_policy, v_config, 'test-device-0001');
  v_contract := (v_signed ->> 'id')::uuid;
  v_version := (v_signed ->> 'version')::int;
  v_today := (now() at time zone 'Asia/Dhaka')::date;
  if (v_signed ->> 'end_date_utc')::timestamptz
       - (v_signed ->> 'start_date_utc')::timestamptz <> interval '90 days' then
    raise exception 'TEST FAILED: contract window is not exactly 90 days';
  end if;
  if (select count(*) from public.locked_rules where contract_id = v_contract) <> 9 then
    raise exception 'TEST FAILED: expected 9 locked_rules';
  end if;
  if (v_signed -> 'policy' -> 'gaming_apps')
       <> '["com.example.game","com.example.racer"]'::jsonb
     or (v_signed -> 'policy' ->> 'gaming_weekly_limit_minutes')::int <> 210
     or (v_signed -> 'policy' ->> 'block_short_video')::boolean is not true then
    raise exception 'TEST FAILED: v2 policy projection (gaming_apps/weekly/short-video) wrong';
  end if;
  if (v_signed -> 'restore' ->> 'projection_version')::int <> 2
     or (v_signed -> 'restore' ->> 'contract_day')::int <> 1
     or (v_signed -> 'restore' ->> 'is_active')::boolean is not true
     or v_signed ->> 'faith_mode' <> 'islam'
     or v_signed ->> 'timezone' <> 'Asia/Dhaka'
     or jsonb_array_length(v_signed -> 'locked_rules') <> 9
     or v_signed -> 'locked_config' -> 'emergency_contacts' is null then
    raise exception 'TEST FAILED: restore payload shape incomplete';
  end if;
  raise notice 'PASS: v2 projection + reinstall restore payload shape';
  if (v_signed -> 'policy' -> 'blocked_apps') <> '["com.example.game","com.example.social"]'::jsonb then
    raise exception 'TEST FAILED: policy projection does not match locked_rules';
  end if;
  raise notice 'PASS: sign_contract creates 90-day contract with canonical locked_rules';
  -- Wave 2.1: whitelist_apps survives signing end-to-end (was dropped).
  if (v_signed -> 'policy' -> 'whitelist_apps') <> '["com.example.bank"]'::jsonb
     or (v_signed -> 'locked_config' -> 'whitelist_apps')
          <> '["com.example.bank"]'::jsonb then
    raise exception 'TEST FAILED: whitelist_apps dropped at signing: %', v_signed;
  end if;
  raise notice 'PASS: whitelist_apps stored and present in restore payload';

  begin
    perform public.sign_contract('islam', 'Second', 'Asia/Dhaka', 23.8103, 90.4125, v_policy, v_config, 'test-device-0001');
    raise exception 'TEST FAILED: second active contract allowed';
  exception when unique_violation then
    raise notice 'PASS: second active contract rejected';
  end;

  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, false);
  begin
    insert into auth.users (id, email, email_confirmed_at)
    values ((current_setting('request.jwt.claims')::jsonb ->> 'sub')::uuid,
            'contacts-test@example.invalid', now())
    on conflict (id) do update set email_confirmed_at = now();
    perform public.sign_contract('universal', 'x', 'UTC', 0, 0, v_policy,
      jsonb_set(v_config, '{emergency_contacts}',
        '[{"name":"a","phone":"+8801000000001"},{"name":"b","phone":"+8801000000002"},
          {"name":"c","phone":"+8801000000003"}]'::jsonb), 'test-device-0002');
    raise exception 'TEST FAILED: 3 emergency contacts allowed';
  exception when others then
    if sqlerrm like 'INVALID_POLICY:%emergency_contacts%' then
      raise notice 'PASS: >2 emergency contacts rejected';
    else raise; end if;
  end;
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'authenticated')::text, false);

  v_bad := jsonb_set(v_policy, '{blocked_apps}', '["com.example.game"]'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: removing a blocked app allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: remove blocked app rejected (403 code)';
    else raise; end if;
  end;

  v_bad := jsonb_set(v_policy, '{notification_windows}',
    '[{"start_minute": 1380, "end_minute": 420}]'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: shrinking notification window allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: shrink notification window rejected';
    else raise; end if;
  end;

  v_bad := jsonb_set(v_policy, '{gaming_limit_minutes}', '60'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: raising gaming limit allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: raise gaming limit rejected';
    else raise; end if;
  end;

  v_bad := jsonb_set(v_policy, '{gaming_weekly_limit_minutes}', '420'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: raising weekly gaming limit allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: raise weekly gaming limit rejected';
    else raise; end if;
  end;

  v_bad := jsonb_set(v_policy, '{gaming_apps}', '["com.example.game"]'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: removing a gaming app allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: remove gaming app rejected';
    else raise; end if;
  end;

  v_bad := jsonb_set(v_policy, '{block_short_video}', 'false'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: disabling short-video block allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: disable short-video block rejected';
    else raise; end if;
  end;

  v_bad := jsonb_set(v_policy, '{strictness}', '1'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: lowering strictness allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: lower strictness rejected';
    else raise; end if;
  end;

  v_bad := jsonb_set(v_policy, '{deep_work_blocks}',
    '[{"label":"Deep work","window_start_anchor":"fajr+30",
       "window_end_anchor":"dhuhr-30","daily_limit_minutes":120}]'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: moving deep-work block allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: move deep-work block rejected';
    else raise; end if;
  end;

  v_bad := jsonb_set(v_policy, '{whitelist_apps}',
    '["com.example.bank", "com.example.social"]'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: widening whitelist_apps allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: tighten changing whitelist_apps rejected';
    else raise; end if;
  end;
  v_bad := jsonb_set(v_policy, '{whitelist_apps}', '[]'::jsonb);
  begin
    perform public.tighten_contract(v_contract, v_bad, v_version);
    raise exception 'TEST FAILED: clearing whitelist_apps allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: tighten clearing whitelist_apps rejected';
    else raise; end if;
  end;

  begin
    perform public.tighten_contract(v_contract, v_policy, v_version + 99);
    raise exception 'TEST FAILED: stale version accepted';
  exception when others then
    if sqlerrm like 'VERSION_CONFLICT:%' then
      raise notice 'PASS: version conflict rejected';
    else raise; end if;
  end;

  v_bad := v_policy;
  v_bad := jsonb_set(v_bad, '{blocked_apps}',
    '["com.example.game","com.example.social","com.example.video"]'::jsonb);
  v_bad := jsonb_set(v_bad, '{notification_windows}',
    '[{"start_minute":1260,"end_minute":480}]'::jsonb);
  v_bad := jsonb_set(v_bad, '{gaming_limit_minutes}', '15'::jsonb);
  v_bad := jsonb_set(v_bad, '{gaming_apps}',
    '["com.example.game","com.example.racer","com.example.puzzle"]'::jsonb);
  v_bad := jsonb_set(v_bad, '{gaming_weekly_limit_minutes}', '105'::jsonb);
  v_bad := jsonb_set(v_bad, '{strictness}', '4'::jsonb);
  v_result := public.tighten_contract(v_contract, v_bad, v_version);
  v_version := (v_result ->> 'version')::int;
  if (select daily_limit_minutes from public.locked_rules
       where contract_id = v_contract and rule_type = 'GAMING_CAP'
         and target_identifier = 'gaming:daily') <> 15
     or (select daily_limit_minutes from public.locked_rules
       where contract_id = v_contract and rule_type = 'GAMING_CAP'
         and target_identifier = 'gaming:weekly') <> 105
     or (select count(*) from public.locked_rules
       where contract_id = v_contract and rule_type = 'GAMING_APP') <> 3 then
    raise exception 'TEST FAILED: gaming caps/apps not tightened in locked_rules';
  end if;
  raise notice 'PASS: tightening succeeds and lands in locked_rules';

  v_result := public.add_locked_rule(v_contract, 'APP_BLOCK', 'com.example.news',
    null, null, null, v_version);
  v_version := (v_result ->> 'version')::int;
  raise notice 'PASS: add_locked_rule APP_BLOCK succeeds';
  begin
    perform public.add_locked_rule(v_contract, 'DEEP_WORK', 'Extra block',
      60, 'minute:600', 'minute:660', v_version);
    raise exception 'TEST FAILED: adding deep-work rule after signing allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: add DEEP_WORK after signing rejected';
    else raise; end if;
  end;
  begin
    perform public.add_locked_rule(v_contract, 'GAMING_CAP', 'gaming:all',
      90, null, null, v_version);
    raise exception 'TEST FAILED: raising gaming cap via add_locked_rule allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: raise gaming cap via add_locked_rule rejected';
    else raise; end if;
  end;

  v_result := public.add_locked_rule(v_contract, 'GAMING_APP', 'com.example.chess',
    null, null, null, v_version);
  v_version := (v_result ->> 'version')::int;
  raise notice 'PASS: add_locked_rule GAMING_APP succeeds';
  begin
    perform public.add_locked_rule(v_contract, 'GAMING_CAP', 'gaming:weekly',
      600, null, null, v_version);
    raise exception 'TEST FAILED: raising weekly cap via add_locked_rule allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: raise weekly cap via add_locked_rule rejected';
    else raise; end if;
  end;

  begin
    delete from public.locked_rules
     where contract_id = v_contract and rule_type = 'APP_BLOCK';
    raise exception 'TEST FAILED: direct locked_rules DELETE allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: direct locked_rules DELETE rejected';
    else raise; end if;
  end;
  begin
    delete from public.locked_rules
     where contract_id = v_contract and rule_type = 'GAMING_APP';
    raise exception 'TEST FAILED: direct GAMING_APP DELETE allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: direct GAMING_APP DELETE rejected';
    else raise; end if;
  end;
  begin
    delete from public.locked_rules
     where contract_id = v_contract and rule_type = 'SHORT_VIDEO_BLOCK';
    raise exception 'TEST FAILED: direct SHORT_VIDEO_BLOCK DELETE allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: direct SHORT_VIDEO_BLOCK DELETE rejected';
    else raise; end if;
  end;
  begin
    update public.locked_rules set daily_limit_minutes = 900
     where contract_id = v_contract and rule_type = 'GAMING_CAP'
       and target_identifier = 'gaming:weekly';
    raise exception 'TEST FAILED: direct weekly-limit raise allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: direct weekly-limit raise rejected by trigger';
    else raise; end if;
  end;
  begin
    update public.locked_rules set daily_limit_minutes = 120
     where contract_id = v_contract and rule_type = 'GAMING_CAP'
       and target_identifier = 'gaming:daily';
    raise exception 'TEST FAILED: direct gaming-limit raise allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: direct gaming-limit raise rejected by trigger';
    else raise; end if;
  end;
  begin
    -- shrink ALL notification windows (one alone is covered by the wider
    -- window added during tightening, which is correctly not a weakening)
    update public.locked_rules set window_start_anchor = 'minute:1400'
     where contract_id = v_contract and rule_type = 'NOTIF_BLOCK';
    raise exception 'TEST FAILED: direct window shrink allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: direct notification-window shrink rejected by trigger';
    else raise; end if;
  end;
  begin
    delete from public.contracts where id = v_contract;
    raise exception 'TEST FAILED: direct contract DELETE allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: direct contract DELETE rejected';
    else raise; end if;
  end;
  begin
    update public.contracts set timezone = 'UTC' where id = v_contract;
    raise exception 'TEST FAILED: contract timezone change allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: contract timezone change rejected';
    else raise; end if;
  end;
  begin
    update public.users set timezone = 'UTC' where id = v_user_id;
    raise exception 'TEST FAILED: user timezone change during contract allowed';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: user timezone change during active contract rejected';
    else raise; end if;
  end;

  -- BE-01: client (authenticated) can never persist anchors.
  if has_function_privilege('authenticated',
       'public.persist_daily_anchors(uuid,jsonb)', 'execute') then
    raise exception 'TEST FAILED: BE-01 authenticated still has persist EXECUTE';
  end if;
  begin
    perform public.persist_daily_anchors(v_contract, jsonb_build_array(
      jsonb_build_object('date_local', v_today, 'anchor_name', 'fajr',
        'start_utc', now() - interval '30 minutes',
        'end_utc', now() + interval '30 minutes',
        'seasonal_mode', 'none', 'is_required', false)));
    raise exception 'TEST FAILED: BE-01 authenticated persist accepted';
  exception when others then
    if sqlerrm like 'PERSIST_FORBIDDEN:%' then
      raise notice 'PASS: BE-01 client persist_daily_anchors denied';
    else raise; end if;
  end;
  -- Server path (service role, as the Edge Function calls it).
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'service_role')::text, false);
  begin
    perform public.persist_daily_anchors(v_contract, jsonb_build_array(
      jsonb_build_object('date_local', v_today, 'anchor_name', 'fake_anchor',
        'start_utc', now() - interval '30 minutes',
        'end_utc', now() + interval '30 minutes',
        'seasonal_mode', 'none', 'is_required', false)));
    raise exception 'TEST FAILED: BE-01 fake anchor name accepted';
  exception when others then
    if sqlerrm like 'INVALID_ANCHORS:%' then
      raise notice 'PASS: BE-01 fake anchor set rejected server-side';
    else raise; end if;
  end;
  v_result := public.persist_daily_anchors(v_contract, jsonb_build_array(
    jsonb_build_object('date_local', v_today, 'anchor_name', 'fajr',
      'start_utc', now() - interval '30 minutes',
      'end_utc', now() + interval '30 minutes',
      'seasonal_mode', 'none', 'is_required', false)));
  if (v_result ->> 'inserted')::int <> 1 then
    raise exception 'TEST FAILED: anchor not inserted';
  end if;
  if not (select is_required from public.daily_anchors
           where contract_id = v_contract and anchor_name = 'fajr') then
    raise exception 'TEST FAILED: BE-01 is_required not forced server-side';
  end if;
  raise notice 'PASS: BE-01 is_required server-derived, client flag ignored';
  v_result := public.persist_daily_anchors(v_contract, jsonb_build_array(
    jsonb_build_object('date_local', v_today, 'anchor_name', 'fajr',
      'start_utc', (select start_utc from public.daily_anchors
                     where contract_id = v_contract and anchor_name = 'fajr'),
      'end_utc', (select end_utc from public.daily_anchors
                   where contract_id = v_contract and anchor_name = 'fajr'),
      'seasonal_mode', 'none', 'is_required', true)));
  if (v_result ->> 'kept')::int <> 1 then
    raise exception 'TEST FAILED: anchor re-persist not idempotent';
  end if;
  begin
    perform public.persist_daily_anchors(v_contract, jsonb_build_array(
      jsonb_build_object('date_local', v_today, 'anchor_name', 'fajr',
        'start_utc', now() + interval '2 hours',
        'end_utc', now() + interval '3 hours',
        'seasonal_mode', 'none', 'is_required', true)));
    raise exception 'TEST FAILED: moved anchor accepted';
  exception when others then
    if sqlerrm like 'ANCHOR_CONFLICT:%' then
      raise notice 'PASS: anchors persist idempotently and never move';
    else raise; end if;
  end;
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'authenticated')::text, false);

  v_result := public.complete_anchor(v_contract, 'fajr');
  if v_result ->> 'status' <> 'COMPLETED' then
    raise exception 'TEST FAILED: complete_anchor did not complete';
  end if;
  perform public.log_bypass_attempt(v_contract, 'clock_drift', 3600);
  v_result := public.log_bypass_attempt(v_contract, 'clock_drift', 3600);
  if (v_result ->> 'bypass_attempts')::int <> 2 then
    raise exception 'TEST FAILED: bypass_attempts did not increment to 2';
  end if;
  perform public.record_daily_metrics(v_contract, 90, 10);
  v_result := public.record_daily_metrics(v_contract, 30, 5);
  if (v_result ->> 'deep_work_minutes')::int <> 90
     or (v_result ->> 'gaming_minutes')::int <> 10 then
    raise exception 'TEST FAILED: metrics were rewritten downward';
  end if;
  raise notice 'PASS: completion, bypass counter and monotonic metrics';

  insert into public.daily_logs (contract_id, date_local, anchor_name, status)
  values (v_contract, v_today, 'isha', 'MISSED');
  begin
    update public.daily_logs set status = 'COMPLETED'
     where contract_id = v_contract and anchor_name = 'isha';
    raise exception 'TEST FAILED: MISSED flipped to COMPLETED';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: MISSED never flips';
    else raise; end if;
  end;
  begin
    delete from public.daily_logs where contract_id = v_contract;
    raise exception 'TEST FAILED: daily_logs DELETE allowed';
  exception when others then
    if sqlerrm like 'APPEND_ONLY:%' then
      raise notice 'PASS: daily_logs delete rejected';
    else raise; end if;
  end;
  begin
    update public.daily_logs set bypass_attempts = 0
     where contract_id = v_contract and anchor_name is null;
    raise exception 'TEST FAILED: bypass_attempts decreased';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: bypass_attempts cannot decrease';
    else raise; end if;
  end;

  select * into v_score from public.weekly_scorecards
   where contract_id = v_contract and week_number = 1;
  if v_score.consistency_pct <> 50.00 or v_score.missed_anchors <> 1
     or v_score.total_deep_work_mins <> 90 or v_score.total_gaming_mins <> 10
     or v_score.total_bypass_attempts <> 2 then
    raise exception 'TEST FAILED: scorecard derivation wrong: %', row_to_json(v_score);
  end if;
  raise notice 'PASS: weekly scorecard derives from daily_logs';

  -- Tamper kinds: closed enum, server-dated, monotonic. (After the
  -- scorecard check so its bypass total stays the Phase 1 expectation.)
  perform public.log_bypass_attempt(v_contract, 'timezone_change', null);
  perform public.log_bypass_attempt(v_contract, 'permission_revoked', null);
  perform public.log_bypass_attempt(v_contract, 'force_stop_suspected', null);
  v_result := public.log_bypass_attempt(v_contract, 'reinstall_restore', null);
  if (v_result ->> 'kind') <> 'reinstall_restore'
     or (v_result ->> 'bypass_attempts')::int <> 6 then
    raise exception 'TEST FAILED: bypass kinds not logged monotonically';
  end if;
  begin
    perform public.log_bypass_attempt(v_contract, 'made_up_kind', null);
    raise exception 'TEST FAILED: invalid bypass kind accepted';
  exception when others then
    if sqlerrm like 'INVALID_BYPASS_KIND:%' then
      raise notice 'PASS: bypass kinds validated (5 kinds, invalid rejected)';
    else raise; end if;
  end;

  v_result := public.evaluate_streak(v_contract);
  if (v_result ->> 'missed_days')::int <> 0 then
    raise exception 'TEST FAILED: today must not be judged missed yet';
  end if;
  raise notice 'PASS: evaluate_streak does not judge today early';


  -- ===== Wave 1 regression: BE-02 window gate =====
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'service_role')::text, false);
  perform public.persist_daily_anchors(v_contract, jsonb_build_array(
    jsonb_build_object('date_local', v_today, 'anchor_name', 'dhuhr',
      'start_utc', now() - interval '10 minutes',
      'end_utc', now() + interval '50 minutes', 'seasonal_mode', 'none'),
    jsonb_build_object('date_local', v_today, 'anchor_name', 'asr',
      'start_utc', now() + interval '2 hours',
      'end_utc', now() + interval '3 hours', 'seasonal_mode', 'none'),
    jsonb_build_object('date_local', v_today, 'anchor_name', 'maghrib',
      'start_utc', now() - interval '3 hours',
      'end_utc', now() - interval '2 hours', 'seasonal_mode', 'none')));
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'authenticated')::text, false);
  v_result := public.complete_anchor(v_contract, 'dhuhr');
  if v_result ->> 'status' <> 'COMPLETED' then
    raise exception 'TEST FAILED: BE-02 in-window completion rejected';
  end if;
  raise notice 'PASS: BE-02 completion inside window accepted';
  begin
    perform public.complete_anchor(v_contract, 'asr');
    raise exception 'TEST FAILED: BE-02 early completion accepted';
  exception when others then
    if sqlerrm like 'OUTSIDE_ANCHOR_WINDOW:%' then
      raise notice 'PASS: BE-02 completion before window rejected (403)';
    else raise; end if;
  end;
  begin
    perform public.complete_anchor(v_contract, 'maghrib');
    raise exception 'TEST FAILED: BE-02 late completion accepted';
  exception when others then
    if sqlerrm like 'OUTSIDE_ANCHOR_WINDOW:%' then
      raise notice 'PASS: BE-02 completion after window rejected (403)';
    else raise; end if;
  end;
  begin
    perform public.complete_anchor(v_contract, 'isha');
    raise exception 'TEST FAILED: BE-02 fallback-name completion accepted';
  exception when others then
    if sqlerrm like 'ANCHORS_NOT_GENERATED:%' then
      raise notice 'PASS: BE-02 no completion without server-generated anchor';
    else raise; end if;
  end;

  -- ===== Wave 1 regression: BE-03 verified email + device binding =====
  declare
    v_unverified uuid := gen_random_uuid();
    v_verified uuid := gen_random_uuid();
  begin
    insert into auth.users (id, email) values
      (v_unverified, 'unverified-' || v_unverified::text || '@example.invalid');
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_unverified, 'role', 'authenticated')::text, false);
    begin
      perform public.sign_contract('islam', 'x', 'Asia/Dhaka', 23.8103, 90.4125,
        v_policy, v_config, 'test-device-0003');
      raise exception 'TEST FAILED: BE-03 unverified sign accepted';
    exception when others then
      if sqlerrm like 'EMAIL_NOT_VERIFIED:%' then
        raise notice 'PASS: BE-03 unverified email cannot sign';
      else raise; end if;
    end;
    insert into auth.users (id, email, email_confirmed_at) values
      (v_verified, 'verified-' || v_verified::text || '@example.invalid', now());
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_verified, 'role', 'authenticated')::text, false);
    begin
      perform public.sign_contract('islam', 'x', 'Asia/Dhaka', 23.8103, 90.4125,
        v_policy, v_config, null);
      raise exception 'TEST FAILED: BE-03 sign without device accepted';
    exception when others then
      if sqlerrm like 'DEVICE_ID_REQUIRED:%' then
        raise notice 'PASS: BE-03 device fingerprint required to sign';
      else raise; end if;
    end;
  end;
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'authenticated')::text, false);
  v_result := public.get_active_contract('test-device-0001');
  if (v_result -> 'restore' ->> 'device_match')::boolean is not true
     or (v_result ->> 'email_verified')::boolean is not true then
    raise exception 'TEST FAILED: BE-03 device match / email_verified wrong';
  end if;
  v_result := public.get_active_contract('some-other-device');
  if (v_result -> 'restore' ->> 'device_match')::boolean is not false then
    raise exception 'TEST FAILED: BE-03 device mismatch not flagged';
  end if;
  raise notice 'PASS: BE-03 device binding match/mismatch reported on restore';
  begin
    update public.contracts set device_id = 'hijacked-device' where id = v_contract;
    raise exception 'TEST FAILED: BE-03 device_id change accepted';
  exception when others then
    if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
      raise notice 'PASS: BE-03 device_id immutable';
    else raise; end if;
  end;

  -- ===== Wave 1 regression: BE-04 judge + FA-08 completion =====
  declare
    v_old_user uuid := gen_random_uuid();
    v_old_contract uuid;
    v_exp_user uuid := gen_random_uuid();
    v_exp_contract uuid;
    v_start timestamptz;
  begin
    -- Elapsed active contract (day 4): MISSED rows must actually write.
    insert into auth.users (id, email, email_confirmed_at) values
      (v_old_user, 'elapsed-' || v_old_user::text || '@example.invalid', now());
    insert into public.users (id, email, faith_mode, timezone, lat, lng) values
      (v_old_user, 'elapsed@example.invalid', 'islam', 'Asia/Dhaka', 23.8103, 90.4125)
    on conflict (id) do update set faith_mode='islam', timezone='Asia/Dhaka',
      lat=23.8103, lng=90.4125;
    v_start := ((v_today - 3)::timestamp at time zone 'Asia/Dhaka');
    insert into public.contracts (user_id, start_date_utc, end_date_utc, status,
      signed_at_utc, agreement_hash, goal, faith_mode, timezone, lat, lng,
      strictness, version, locked_config, device_id)
    values (v_old_user, v_start, v_start + interval '90 days', 'ACTIVE',
      v_start, repeat('a', 64), 'elapsed', 'islam', 'Asia/Dhaka',
      23.8103, 90.4125, 3, 1, '{}'::jsonb, 'test-device-old1')
    returning id into v_old_contract;
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_old_user, 'role', 'authenticated')::text, false);
    v_result := public.evaluate_streak(v_old_contract);
    if (v_result ->> 'missed_days')::int <> 3
       or (select count(*) from public.daily_logs
            where contract_id = v_old_contract and status = 'MISSED')
          <> (select sum(array_length(
                public.ratchet90_required_anchors('islam', d::date), 1))
                from generate_series(v_today - 3, v_today - 1,
                                     interval '1 day') d) then
      raise exception 'TEST FAILED: BE-04 elapsed MISSED not written: %', v_result;
    end if;
    raise notice 'PASS: BE-04 evaluate_streak writes elapsed MISSED rows';

    -- Expired contract: get_active_contract auto-completes (FA-08), no
    -- client evaluate call needed.
    insert into auth.users (id, email, email_confirmed_at) values
      (v_exp_user, 'expired-' || v_exp_user::text || '@example.invalid', now());
    insert into public.users (id, email, faith_mode, timezone, lat, lng) values
      (v_exp_user, 'expired@example.invalid', 'islam', 'Asia/Dhaka', 23.8103, 90.4125)
    on conflict (id) do update set faith_mode='islam', timezone='Asia/Dhaka',
      lat=23.8103, lng=90.4125;
    v_start := ((v_today - 100)::timestamp at time zone 'Asia/Dhaka');
    insert into public.contracts (user_id, start_date_utc, end_date_utc, status,
      signed_at_utc, agreement_hash, goal, faith_mode, timezone, lat, lng,
      strictness, version, locked_config, device_id)
    values (v_exp_user, v_start, v_start + interval '90 days', 'ACTIVE',
      v_start, repeat('b', 64), 'expired', 'islam', 'Asia/Dhaka',
      23.8103, 90.4125, 3, 1, '{}'::jsonb, 'test-device-exp1')
    returning id into v_exp_contract;
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_exp_user, 'role', 'authenticated')::text, false);
    v_result := public.get_active_contract('test-device-exp1');
    if v_result ->> 'status' <> 'COMPLETED'
       or (v_result -> 'restore' ->> 'is_active')::boolean is not false
       or (select count(*) from public.daily_logs
            where contract_id = v_exp_contract and status = 'MISSED')
          <> (select sum(array_length(
                public.ratchet90_required_anchors('islam', d::date), 1))
                from generate_series(v_today - 100, v_today - 11,
                                     interval '1 day') d) then
      raise exception 'TEST FAILED: FA-08 expired contract not auto-completed/judged';
    end if;
    raise notice 'PASS: FA-08 day-91 auto-completion + full MISSED judging on read';
  end;
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'authenticated')::text, false);


  -- ===== Wave 2.1: BE-10 windowed APP_BLOCK + deep-work ref validation =====
  declare
    v_w_user uuid := gen_random_uuid();
    v_w_contract uuid;
    v_w_version int;
    v_w_policy jsonb;
  begin
    insert into auth.users (id, email, email_confirmed_at) values
      (v_w_user, 'windowed-' || v_w_user::text || '@example.invalid', now());
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_w_user, 'role', 'authenticated')::text, false);
    v_result := public.sign_contract('islam', 'windowed', 'Asia/Dhaka',
      23.8103, 90.4125, v_policy, v_config, 'test-device-win1');
    v_w_contract := (v_result ->> 'id')::uuid;
    v_w_version := (v_result ->> 'version')::int;
    -- Windowed block for a new app.
    v_result := public.add_locked_rule(v_w_contract, 'APP_BLOCK',
      'com.example.windowed', null, 'minute:600', 'minute:660', v_w_version);
    v_w_version := (v_result ->> 'version')::int;
    if (v_result -> 'policy' -> 'app_block_windows')
         @> '[{"target":"com.example.windowed","start_minute":600,"end_minute":660}]'::jsonb
       is not true then
      raise exception 'TEST FAILED: BE-10 windowed block missing from projection';
    end if;
    raise notice 'PASS: BE-10 windowed APP_BLOCK added';
    -- Unrelated tightening while the windowed row exists must WORK and
    -- must not silently upgrade it (policy carries the window).
    v_w_policy := v_policy;
    v_w_policy := jsonb_set(v_w_policy, '{blocked_apps}',
      '["com.example.game","com.example.social","com.example.windowed"]'::jsonb);
    v_w_policy := jsonb_set(v_w_policy, '{app_block_windows}',
      '[{"target":"com.example.windowed","start_minute":600,"end_minute":660}]'::jsonb);
    v_w_policy := jsonb_set(v_w_policy, '{strictness}', '4'::jsonb);
    v_result := public.tighten_contract(v_w_contract, v_w_policy, v_w_version);
    v_w_version := (v_result ->> 'version')::int;
    if not exists (select 1 from public.locked_rules
                    where contract_id = v_w_contract
                      and rule_type = 'APP_BLOCK'
                      and target_identifier = 'com.example.windowed'
                      and window_start_anchor = 'minute:600') then
      raise exception 'TEST FAILED: BE-10 unrelated tighten upgraded/broke windowed block';
    end if;
    raise notice 'PASS: BE-10 tighten with windowed row works, window preserved';
    -- Windowed -> all-day upgrade via tighten (drop the window).
    v_w_policy := jsonb_set(v_w_policy, '{app_block_windows}', '[]'::jsonb);
    v_w_policy := jsonb_set(v_w_policy, '{strictness}', '5'::jsonb);
    v_result := public.tighten_contract(v_w_contract, v_w_policy, v_w_version);
    v_w_version := (v_result ->> 'version')::int;
    if exists (select 1 from public.locked_rules
                where contract_id = v_w_contract
                  and rule_type = 'APP_BLOCK'
                  and target_identifier = 'com.example.windowed'
                  and window_start_anchor is not null)
       or (v_result -> 'policy' -> 'app_block_windows')
            @> '[{"target":"com.example.windowed"}]'::jsonb then
      raise exception 'TEST FAILED: BE-10 windowed->all-day upgrade failed';
    end if;
    raise notice 'PASS: BE-10 windowed -> all-day upgrade via tighten';
    -- All-day -> windowed is still a weakening.
    begin
      perform public.add_locked_rule(v_w_contract, 'APP_BLOCK',
        'com.example.windowed', null, 'minute:600', 'minute:660', v_w_version);
      raise exception 'TEST FAILED: BE-10 all-day block gained a window';
    exception when others then
      if sqlerrm like 'CONTRACT_LOCKED_NO_WEAKENING:%' then
        raise notice 'PASS: BE-10 all-day -> windowed rejected';
      else raise; end if;
    end;
    -- Upgrade via add_locked_rule too.
    v_result := public.add_locked_rule(v_w_contract, 'APP_BLOCK',
      'com.example.windowed2', null, 'minute:700', 'minute:760', v_w_version);
    v_w_version := (v_result ->> 'version')::int;
    v_result := public.add_locked_rule(v_w_contract, 'APP_BLOCK',
      'com.example.windowed2', null, null, null, v_w_version);
    if exists (select 1 from public.locked_rules
                where contract_id = v_w_contract
                  and target_identifier = 'com.example.windowed2'
                  and window_start_anchor is not null) then
      raise exception 'TEST FAILED: BE-10 add_locked_rule upgrade failed';
    end if;
    raise notice 'PASS: BE-10 windowed -> all-day upgrade via add_locked_rule';
  end;

  -- Deep-work anchor refs validated at signing.
  declare
    v_ref_user uuid;
    v_ref_policy jsonb;
    v_ref text;
  begin
    foreach v_ref in array array['not_an_anchor', 'morning_prayer',
                                 'minute:1440', 'clock:25:00', 'fajr+999'] loop
      v_ref_user := gen_random_uuid();
      insert into auth.users (id, email, email_confirmed_at) values
        (v_ref_user, 'ref-' || v_ref_user::text || '@example.invalid', now());
      perform set_config('request.jwt.claims',
        jsonb_build_object('sub', v_ref_user, 'role', 'authenticated')::text, false);
      v_ref_policy := jsonb_set(v_policy, '{deep_work_blocks}',
        jsonb_build_array(jsonb_build_object(
          'label', 'Bad ref', 'window_start_anchor', v_ref,
          'window_end_anchor', 'isha', 'daily_limit_minutes', 60)));
      begin
        perform public.sign_contract('islam', 'bad ref', 'Asia/Dhaka',
          23.8103, 90.4125, v_ref_policy, v_config,
          'test-device-ref-' || substr(v_ref_user::text, 1, 8));
        raise exception 'TEST FAILED: invalid deep-work ref % accepted', v_ref;
      exception when others then
        if sqlerrm like 'INVALID_POLICY:%' then
          raise notice 'PASS: invalid deep-work ref % rejected at signing', v_ref;
        else raise; end if;
      end;
    end loop;
    -- Seasonal refs are valid year-round (Friday/Ramadan-safe).
    v_ref_user := gen_random_uuid();
    insert into auth.users (id, email, email_confirmed_at) values
      (v_ref_user, 'ref-ok-' || v_ref_user::text || '@example.invalid', now());
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_ref_user, 'role', 'authenticated')::text, false);
    v_ref_policy := jsonb_set(v_policy, '{deep_work_blocks}',
      '[{"label":"Seasonal","window_start_anchor":"suhoor",
         "window_end_anchor":"dhuhr-30","daily_limit_minutes":60},
        {"label":"Evening","window_start_anchor":"iftar+60",
         "window_end_anchor":"jumuah","daily_limit_minutes":60}]'::jsonb);
    perform public.sign_contract('islam', 'seasonal refs', 'Asia/Dhaka',
      23.8103, 90.4125, v_ref_policy, v_config, 'test-device-refok');
    raise notice 'PASS: suhoor/iftar/dhuhr/jumuah deep-work refs accepted';
  end;
  -- Judge fallback registry: Friday + Ramadan.
  if not ('jumuah' = any (public.ratchet90_required_anchors(
             'islam', date '2026-12-25')))
     or 'dhuhr' = any (public.ratchet90_required_anchors(
             'islam', date '2026-12-25'))
     or not ('suhoor' = any (public.ratchet90_required_anchors(
             'islam', date '2026-02-20')))
     or not ('iftar' = any (public.ratchet90_required_anchors(
             'islam', date '2026-02-20')))
     or 'suhoor' = any (public.ratchet90_required_anchors(
             'islam', date '2026-12-24')) then
    raise exception 'TEST FAILED: judge fallback registry Friday/Ramadan wrong';
  end if;
  raise notice 'PASS: judge fallback incl. Jumu''ah + Ramadan suhoor/iftar';
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'authenticated')::text, false);

  -- ===== Wave 2 regression: FA-10 account deletion =====
  declare
    v_del_user uuid := gen_random_uuid();
    v_keep_user uuid := gen_random_uuid();
    v_del_contract uuid;
  begin
    insert into auth.users (id, email, email_confirmed_at) values
      (v_del_user, 'delete-' || v_del_user::text || '@example.invalid', now()),
      (v_keep_user, 'keep-' || v_keep_user::text || '@example.invalid', now());
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_del_user, 'role', 'authenticated')::text, false);
    v_result := public.sign_contract('islam', 'to delete', 'Asia/Dhaka',
      23.8103, 90.4125, v_policy, v_config, 'test-device-del1');
    v_del_contract := (v_result ->> 'id')::uuid;
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_keep_user, 'role', 'authenticated')::text, false);
    perform public.sign_contract('islam', 'to keep', 'Asia/Dhaka',
      23.8103, 90.4125, v_policy, v_config, 'test-device-keep');
    perform set_config('request.jwt.claims',
      jsonb_build_object('sub', v_del_user, 'role', 'authenticated')::text, false);
    v_result := public.delete_account();
    if (v_result ->> 'deleted')::boolean is not true
       or (v_result ->> 'contracts_deleted')::int <> 1
       or exists (select 1 from public.contracts where id = v_del_contract)
       or exists (select 1 from public.locked_rules where contract_id = v_del_contract)
       or exists (select 1 from public.contract_events where contract_id = v_del_contract)
       or exists (select 1 from public.users where id = v_del_user) then
      raise exception 'TEST FAILED: FA-10 own data not fully deleted: %', v_result;
    end if;
    if not exists (select 1 from public.contracts where user_id = v_keep_user)
       or not exists (select 1 from public.users where id = v_keep_user) then
      raise exception 'TEST FAILED: FA-10 deletion touched another user';
    end if;
    raise notice 'PASS: FA-10 deletion removes own data only, other user untouched';

    -- P0-5: tombstone survives, cooldown blocks email AND device reuse.
    if (v_result ->> 'tombstones_written')::int <> 1
       or (v_result ->> 'deletion_cooldown_until')::timestamptz <= now()
       or not exists (select 1 from public.deletion_tombstones
                       where device_id = 'test-device-del1'
                         and contract_end_utc > now()
                         and email_hash = encode(digest(
                           'delete-' || v_del_user::text
                             || '@example.invalid', 'sha256'), 'hex')) then
      raise exception 'TEST FAILED: P0-5 tombstone not written correctly';
    end if;
    raise notice 'PASS: P0-5 tombstone (email hash + device + contract end) survives deletion';
    declare
      v_rejoin uuid := gen_random_uuid();
      v_rejoin2 uuid := gen_random_uuid();
      v_fresh uuid := gen_random_uuid();
    begin
      -- Same email, new account, different device -> blocked.
      insert into auth.users (id, email, email_confirmed_at) values
        (v_rejoin, 'delete-' || v_del_user::text || '@example.invalid', now());
      perform set_config('request.jwt.claims',
        jsonb_build_object('sub', v_rejoin, 'role', 'authenticated')::text, false);
      begin
        perform public.sign_contract('islam', 'rejoin', 'Asia/Dhaka',
          23.8103, 90.4125, v_policy, v_config, 'test-device-other');
        raise exception 'TEST FAILED: P0-5 same-email re-sign after deletion allowed';
      exception when others then
        if sqlerrm like 'DELETION_COOLDOWN:%' then
          raise notice 'PASS: P0-5 same email blocked by DELETION_COOLDOWN';
        else raise; end if;
      end;
      -- Different email, same device -> blocked.
      insert into auth.users (id, email, email_confirmed_at) values
        (v_rejoin2, 'fresh-' || v_rejoin2::text || '@example.invalid', now());
      perform set_config('request.jwt.claims',
        jsonb_build_object('sub', v_rejoin2, 'role', 'authenticated')::text, false);
      begin
        perform public.sign_contract('islam', 'rejoin2', 'Asia/Dhaka',
          23.8103, 90.4125, v_policy, v_config, 'test-device-del1');
        raise exception 'TEST FAILED: P0-5 same-device re-sign after deletion allowed';
      exception when others then
        if sqlerrm like 'DELETION_COOLDOWN:%' then
          raise notice 'PASS: P0-5 same device blocked by DELETION_COOLDOWN';
        else raise; end if;
      end;
      -- Expired tombstone does not block.
      insert into public.deletion_tombstones (email_hash, device_id, contract_end_utc)
      values (encode(digest('expired-' || v_fresh::text
                              || '@example.invalid', 'sha256'), 'hex'),
              'test-device-expired', now() - interval '1 day');
      insert into auth.users (id, email, email_confirmed_at) values
        (v_fresh, 'expired-' || v_fresh::text || '@example.invalid', now());
      perform set_config('request.jwt.claims',
        jsonb_build_object('sub', v_fresh, 'role', 'authenticated')::text, false);
      perform public.sign_contract('islam', 'after cooldown', 'Asia/Dhaka',
        23.8103, 90.4125, v_policy, v_config, 'test-device-expired');
      raise notice 'PASS: P0-5 expired tombstone does not block signing';
    end;
  end;

  raise notice 'ALL RATCHET TESTS PASSED';
end;
$$;
