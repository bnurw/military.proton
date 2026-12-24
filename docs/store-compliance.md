# Military Proton — Store Compliance

Military Proton uses some of the most heavily reviewed APIs on both stores. This
document records what is used, why, and what must be declared. Nothing here
is legal advice; final declarations are the publisher's responsibility.

## Google Play (Android)

### AccessibilityService
- **Use:** detect when a blocked app comes to the foreground and present the
  shield. This is the core functionality of the app, not an add-on.
- **Declaration:** Play Console → App content → Accessibility declaration.
  State plainly: the service is used, with the user's explicit consent at
  onboarding, solely to enforce the user's own self-imposed app-blocking
  contract; it does not read screen content, collect personal data, or
  perform actions on the user's behalf. In-app, the permission request must
  be preceded by a clear disclosure screen (what it does, what it never
  does) and only requested when the user signs the contract.
- **Risk:** accessibility-based blockers are a known review-sensitive
  category. Keep the service minimal: window-state changes only, no
  `canRetrieveWindowContent`, no text capture. If review rejects, the
  fallback is UsageStats polling, which is slower but declaration-free.

### Notification listener
- **Use:** `NotificationListenerService` suppresses notifications from
  blocked apps during notification-block windows.
- **Declaration:** notification access is user-granted in system settings;
  disclose in-app before sending the user there. Notifications are filtered
  on-device only; content is never uploaded. Whitelist categories (OTP,
  alarms, emergency) are never suppressed — see below.

### Exact alarms, foreground service, overlay
- `SCHEDULE_EXACT_ALARM` / `USE_EXACT_ALARM`: anchor reminders and block
  window start/end must fire on time; declare the use case (user-scheduled
  routine/alarm functionality) in Play Console. `USE_EXACT_ALARM` is
  restricted to alarm-clock/calendar-type apps — expect scrutiny and be
  ready to fall back to `SCHEDULE_EXACT_ALARM` with a user grant.
- Foreground service (with a persistent, honest notification) keeps the
  blocker alive; declare the foreground-service type that matches the
  implementation.
- `SYSTEM_ALERT_WINDOW` (shield overlay) is also review-sensitive; prefer a
  full-screen shield **activity** launched on foreground detection, which
  needs no overlay permission.

### Device Admin, usage access, battery exemption
- **Device Admin (optional):** uninstall deterrent only. Declare no
  device-owner/wipe policies; the admin receiver must request no
  password/wipe capabilities. In-app disclosure must state how to
  deactivate (Settings → Security → Device admin apps). Play scrutinises
  device-admin use — the justification is impulsive-uninstall deterrence
  for a self-imposed contract the user signed, nothing more.
- **Usage access (`PACKAGE_USAGE_STATS`):** gaming-cap measurement and
  the user's own usage breakdown. Special-access permission; disclose
  in-app before sending the user to Settings. Per-app history stays
  on-device; only daily totals sync.
- **Battery-optimisation exemption:** requested so alarms/blockers
  survive OEM battery killers; declare the core-functionality reason.
  Must remain optional — the app degrades honestly without it.
- **Play declaration answers (summary):** Accessibility = core
  functionality, foreground package/activity class only, no content
  (`canRetrieveWindowContent=false`), explicit in-app consent before
  the system screen; Notification listener = suppress-only, content
  never read/stored/uploaded; exact alarm = user-scheduled routine
  windows; foreground service = blocker persistence with honest
  notification. Privacy policy: `docs/privacy-policy.md`; terms:
  `docs/terms.md`; release steps: `docs/release.md`.

### Other Play requirements
- **Data safety form:** account email, contract policy, anchor/streak
  records are collected and stored in Supabase; blocked-app package names
  are user-selected data. Declare accurately; nothing is sold or shared.
- **Account deletion:** Play requires an in-app and web account-deletion
  path. Deleting the *account* ends the contract with it — that is the
  user's right and the honest escape hatch; there is no in-contract
  "delete my rules but keep my account" path.
- **Target API level, 64-bit, signing:** follow current Play requirements;
  release signing keys stay out of the repo (CI secrets only).

## Apple App Store (iOS)

### Family Controls entitlement (blocking gate)
- App blocking on iOS requires the **Family Controls** capability
  (`com.apple.developer.family-controls`), which Apple grants per-app after
  a request explaining the use case. Without it, `FamilyControls`,
  `ManagedSettings` shields and `DeviceActivity` monitoring do not work in
  distribution builds.
- **This is an external approval with no guaranteed timeline.** iOS release
  is blocked on it; Android is not. The entitlement request should describe
  Military Proton accurately: adult self-discipline / digital-wellbeing, the user
  selects apps themselves via `FamilyActivityPicker`, shields enforce the
  user's own signed contract.
- With the entitlement: app selection is opaque tokens — the app cannot know
  which apps the user picked, and must not try to infer it. Shield UI comes
  from the ShieldConfiguration extension; schedules from DeviceActivity.
- Exact request steps and paste-ready App Store review justification:
  `ios/README.md`. Individual (self) authorisation only — no child
  accounts, no parental monitoring, tokens never leave the device.
- **Notification suppression of other apps is not possible on iOS.** Do not
  promise it in store copy; offer Focus-mode guidance instead.
- Screen Time authorisation can be revoked by the user at any time in
  Settings. The app detects this and shows a repair screen; the server-side
  contract and streak are unaffected.

### Other App Store requirements
- Privacy nutrition labels: account, contract and usage records as declared
  for Play. No tracking, no ads, no third-party analytics SDKs by default.
- Account deletion in-app (Guideline 5.1.1(v)).
- No placeholder/"coming soon" functionality in the submitted build: if iOS
  ships before the entitlement lands, the blocker surfaces must not be
  present-but-broken.

## Safety whitelist rationale (both stores)

Always allowed, above every block rule: **emergency calls, phone dialer,
system alarms, critical bank/SMS OTP notifications, and up to 2
user-designated emergency contacts.** Rationale, for reviewers and users:

- A discipline tool must never stand between a user and an emergency, a
  wake-up alarm, or a banking one-time passcode. Blocking those would be
  dangerous and would rightly fail review.
- The categories are fixed in code and validated in the database (policy
  validation rejects any whitelist category set to `false`); neither the
  user nor a corrupted policy can disable them.
- The two named contacts are chosen at signing and locked with the contract,
  so the whitelist cannot be quietly widened into a social loophole
  mid-contract. The system categories, which carry no loophole risk, are
  unconditional.

## Honest limits to state in store copy

- The app cannot prevent uninstall, permission revocation, Safe Mode, or use
  of another device. It removes in-app escape routes and keeps the contract
  on the server; it does not override the operating system.
- iOS notification blocking is not equivalent to Android's.
- A broken streak is permanent by design; account deletion is the only exit,
  and it deletes everything.
