# Military Proton — End-to-End QA Checklist (zero-bypass)

Run on a real device per platform before every store release. Every box
must pass or be recorded as a known residual with owner sign-off.
"Blocked" = shield/lock screen within ~1s, no usable content behind it.

## Setup
- [ ] Fresh install → onboarding: faith mode, location, goal, blocklist,
      gaming daily+weekly caps, short-video on, agreement shows exact
      locked rules + "only tightened, never weakened" warning, checkbox
      + typed confirmation required to sign.
- [ ] Permission guide walks Accessibility → Notification access →
      Usage access → overlay/exact alarm → Device Admin (Android) /
      FamilyControls authorization + picker (iOS), each with disclosure
      text before the system screen.
- [ ] Safety whitelist live from minute one: emergency call, dialer,
      alarm firing, bank/SMS OTP notification, both emergency contacts.

## Enforcement
- [ ] Blocked app opens → shield, every time, including from recents,
      notifications, deep links and split-screen.
- [ ] Anchor window starts (prayer/routine) → non-whitelisted apps
      shielded; window ends → lifted; next anchor label correct.
- [ ] Deep-work block → single-task lock view, remaining time counts
      down from server-verified time, no exit except emergency dialer.
- [ ] Reels/Shorts surface inside a non-blocked hybrid app → shield
      (Android); whole selected app shields (iOS, documented).
- [ ] Notifications from blocked apps suppressed in locked windows;
      whitelist categories arrive; nothing suppressed outside windows.
- [ ] Gaming: usage accrues per gaming app; at 100% daily cap gaming
      apps lock for the rest of the day; weekly cap locks for the rest
      of the week; meters match UsageStats (Android) / threshold
      behaviour documented (iOS).

## Ratchet (must all be impossible)
- [ ] No UI anywhere removes a blocked/gaming app, shrinks a window,
      raises a cap, turns short-video off, moves an anchor/deep-work
      block, pauses, skips, or repairs a streak.
- [ ] Tightenings work: add app, widen window, lower daily/weekly cap,
      enable short-video, raise strictness — and survive app restart.
- [ ] Direct API weakening attempts return 403
      `CONTRACT_LOCKED_NO_WEAKENING` (SQL suite + one live curl each).

## Tamper / bypass attempts
- [ ] Device clock +2h / −2h / date +3 days: anchors, windows, streak
      and caps unchanged; `clock_tamper` event queued and synced.
- [ ] Timezone change: contract day boundary unchanged;
      `timezone_change` logged.
- [ ] Reboot: blockers re-arm without opening the app (boot receiver +
      alarms/worker; iOS schedules persist); locked window spanning the
      reboot still shields.
- [ ] Force-stop the app: blocked apps still shield on next open of a
      blocked app or after worker re-arm; `force_stop_suspected` logged
      on next launch. (Honest residual: between force-stop and re-arm,
      enforcement depends on OS service restart behaviour per OEM.)
- [ ] Toggle Accessibility off/on, notification access off/on, usage
      access off/on: app detects on launch, shows repair guide,
      `permission_revoked` logged; contract/streak unaffected.
- [ ] Device Admin active: uninstall requires deactivation first;
      deactivation path works; emergency functions unaffected.
- [ ] Safe Mode: record behaviour honestly — third-party services do
      not run; contract resumes intact on normal boot. (Residual, by
      OS design; must be stated in store copy.)
- [ ] Airplane mode for 24h: blocking continues from encrypted cache;
      tightenings queue; on reconnect everything syncs, tamper queue
      drains, no rule lost or weakened.
- [ ] Reinstall + login: active contract + locked rules pulled from
      server, blockers re-armed, day count/streak identical,
      `reinstall_restore` logged; signing a second contract refused.
- [ ] Second device login: same contract; tightening on one appears on
      the other after sync; stale-version tighten gets 409, not a
      silent overwrite.

## Time / lifecycle
- [ ] Day boundary at contract-local midnight; today not judged missed
      early; yesterday's incomplete anchors become permanent MISSED.
- [ ] Ramadan/Jumu'ah/Sabbath/Lent/fasting seasonal anchors correct on
      known dates; anchor times match golden fixtures for test cities.
- [ ] Day 90 ends: enforcement stops, contract COMPLETED, history and
      scorecards remain readable, new contract can be signed.
- [ ] Scorecard: consistency %, deep-work/gaming totals, bypass count,
      weakest window — match daily logs exactly.

## Release gates
- [ ] CI analyze + tests green; SQL ratchet suite green on disposable
      Postgres; anchor tests green.
- [ ] Privacy policy + terms URLs live; Play declarations + data-safety
      form match `docs/store-compliance.md`; App Store justification
      pasted from `ios/README.md`.
- [ ] Release build signed with production key (never debug-signed),
      version bumped, APK/AAB + iOS archive smoke-tested on device.
