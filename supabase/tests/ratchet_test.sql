-- ============================================================================
-- Military Proton — Phase 1 ratchet rejection tests (plain psql, no pgTAP)
-- ----------------------------------------------------------------------------
-- Run against a DISPOSABLE database with the migration applied:
--   psql "$DATABASE_URL" -f supabase/tests/ratchet_test.sql
-- NEVER run against production: fixtures are append-only by design and are
-- not cleaned up. Every check raises on failure (ON_ERROR_STOP -> non-zero).
-- ============================================================================

\set ON_ERROR_STOP on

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
    "block_short_video": true
  }'::jsonb;
  v_config jsonb := '{
    "anchor_offsets": {"fajr": 0, "dhuhr": 0, "asr": 0, "maghrib": 0, "isha": 0},
    "emergency_contacts": [{"name": "Test Contact", "phone": "+8801000000000"}],
    "whitelist": {"emergency_calls": true, "dialer": true, "alarms": true, "otp": true},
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
  insert into auth.users (id, email)
  values (v_user_id, 'ratchet-test-' || v_user_id::text || '@example.invalid');
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', v_user_id, 'role', 'authenticated')::text, false);

  v_signed := public.sign_contract('islam', 'Test goal', 'Asia/Dhaka',
    23.8103, 90.4125, v_policy, v_config);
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

  begin
    perform public.sign_contract('islam', 'Second', 'Asia/Dhaka', 23.8103, 90.4125, v_policy, v_config);
    raise exception 'TEST FAILED: second active contract allowed';
  exception when unique_violation then
    raise notice 'PASS: second active contract rejected';
  end;

  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, false);
  begin
    perform public.sign_contract('universal', 'x', 'UTC', 0, 0, v_policy,
      jsonb_set(v_config, '{emergency_contacts}',
        '[{"name":"a","phone":"+8801000000001"},{"name":"b","phone":"+8801000000002"},
          {"name":"c","phone":"+8801000000003"}]'::jsonb));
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

  v_result := public.persist_daily_anchors(v_contract, jsonb_build_array(
    jsonb_build_object('date_local', v_today, 'anchor_name', 'fajr',
      'start_utc', (v_today::timestamp + interval '5 hours') at time zone 'Asia/Dhaka',
      'end_utc', (v_today::timestamp + interval '6 hours') at time zone 'Asia/Dhaka',
      'seasonal_mode', 'none', 'is_required', true)));
  if (v_result ->> 'inserted')::int <> 1 then
    raise exception 'TEST FAILED: anchor not inserted';
  end if;
  v_result := public.persist_daily_anchors(v_contract, jsonb_build_array(
    jsonb_build_object('date_local', v_today, 'anchor_name', 'fajr',
      'start_utc', (v_today::timestamp + interval '5 hours') at time zone 'Asia/Dhaka',
      'end_utc', (v_today::timestamp + interval '6 hours') at time zone 'Asia/Dhaka',
      'seasonal_mode', 'none', 'is_required', true)));
  if (v_result ->> 'kept')::int <> 1 then
    raise exception 'TEST FAILED: anchor re-persist not idempotent';
  end if;
  begin
    perform public.persist_daily_anchors(v_contract, jsonb_build_array(
      jsonb_build_object('date_local', v_today, 'anchor_name', 'fajr',
        'start_utc', (v_today::timestamp + interval '7 hours') at time zone 'Asia/Dhaka',
        'end_utc', (v_today::timestamp + interval '8 hours') at time zone 'Asia/Dhaka',
        'seasonal_mode', 'none', 'is_required', true)));
    raise exception 'TEST FAILED: moved anchor accepted';
  exception when others then
    if sqlerrm like 'ANCHOR_CONFLICT:%' then
      raise notice 'PASS: anchors persist idempotently and never move';
    else raise; end if;
  end;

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

  raise notice 'ALL RATCHET TESTS PASSED';
end;
$$;
