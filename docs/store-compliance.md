# Military Proton — Store Compliance

> **Offline-first (owner decision, 2026-12-24):** Military Proton
> requires no account, login, server, or network. Signing, the
> contract, day records, and enforcement all live on the phone in
> encrypted local storage (Android Keystore AES-GCM / iOS Keychain).
> Nothing leaves the device. The Supabase backend in this repo is
> dormant optional/future code, not required and not contacted by
> the shipped build. Honest limit, accepted by the owner: clearing
> app storage or uninstalling removes enforcement and all local
> data — there is no server backstop or restore.

Military Proton uses some of the most heavily reviewed APIs on both stores. This
document records what is used, why, and what must be declared. Nothing here
is legal advice; final declarations are the responsibility of whoever
submits the app.

## Google Play (Android)

### AccessibilityService
- **Use:** detect when a blocked app comes to the foreground and present the
  shield. This is the core functionality of the app, not an add-on.
- **Configuration, stated exactly:** the service config declares
  `canRetrieveWindowContent="true"` and subscribes to
  window-state-changed **and** window-content-changed events. Some OEM
  builds only deliver the window class/description signals used to
  detect short-video surfaces (Reels/Shorts) inside hybrid apps when
  that capability is declared. Do not declare otherwise — a
  `canRetrieveWindowContent=false` claim would be false for this build
  and is itself a rejection risk.
- **What the code reads:** only three event fields — foreground package
  name, activity/window class name, and the event's content
  description (the accessibility label the foreground app attached to
  the window). Class name and content description are compared in
  memory against a fixed short-video hint list ("Shorts", "Reels",
  "Clips", "Spotlight", …) to decide whether to show the shield. The
  service never traverses the accessibility node tree, never reads
  screen text, passwords or keystrokes, performs no taps/actions, and
  stores/uploads nothing it observes.
- **Declaration:** Play Console → App content → Accessibility declaration.
  State plainly: the service is used, with the user's explicit consent,
  solely to enforce the user's own self-imposed app-blocking contract;
  `canRetrieveWindowContent` is declared true for the reason above, but
  only package/class/content-description are read, in memory, for
  foreground and Reels/Shorts detection; no screen content is read,
  collected or shared, and no actions are performed on the user's
  behalf. In-app, the permission request must be preceded by a clear
  disclosure screen (what it does, what it never does).
- **Risk:** accessibility-based blockers are a known review-sensitive
  category, and the declared `canRetrieveWindowContent=true` will draw
  scrutiny. Keep the service minimal as above; the disclosure video
  should show the shield triggering on a blocked app and on a
  Reels/Shorts surface. If review rejects, the fallback is UsageStats
  polling, which is slower but declaration-free (and loses in-app
  short-video detection).

### Notification listener
- **Use:** `NotificationListenerService` suppresses (cancels)
  notifications during locked anchor/deep-work windows and
  notification-block windows.
- **What the code reads:** only the posting package name, the ongoing
  flag, and the notification category; the system key is used to cancel.
  Notification content (title/text/extras) is never read, stored or
  uploaded. The only record is an on-device aggregate suppressed count.
- **Declaration:** notification access is user-granted in system settings;
  disclose in-app before sending the user there. Notifications are
  filtered on-device only; content is never read or uploaded.
- **What survives, exactly:** ongoing notifications, call- and
  alarm-category notifications, and whitelisted packages (this app,
  emergency app, dialer, system clock/alarm app, System UI, default
  SMS app — so SMS OTPs in the default SMS app survive). A bank app's
  own push notification, including a bank-app push OTP, is **not**
  whitelisted and can be suppressed during those windows; store copy
  and in-app disclosure must say so rather than claim OTPs are never
  suppressed.

### Exact alarms, overlay, location, battery
- `SCHEDULE_EXACT_ALARM` is the only exact-alarm permission declared
  (no `USE_EXACT_ALARM`): anchor reminders and block window start/end
  must fire on time; declare the use case (user-scheduled
  routine/alarm functionality) in Play Console.
- No foreground service is declared or used; do not declare one.
  Enforcement persistence relies on the accessibility/notification
  services, exact alarms, boot receiver and a periodic worker.
- `SYSTEM_ALERT_WINDOW` is declared and its grant state is checked,
  but the shield itself is a full-screen **activity** launched on
  foreground detection, not a drawn overlay. The permission is
  review-sensitive; be ready to justify or drop it.
- `ACCESS_COARSE_LOCATION` only (no fine location): one-shot,
  user-tapped detection of the last-known location at setup. The
  coordinate on the setup form — detected (shown to four decimal
  places) or manually entered at whatever precision the user typed —
  is synced to the backend and locked with the contract. Declare
  location collection accordingly in the data-safety form (see
  below); never describe the stored coordinate as approximate-only.

### Device Admin, usage access, battery exemption
- **Device Admin (optional):** uninstall deterrent only. The policy
  file declares a single policy, `force-lock`, which the code never
  invokes; no device-owner, wipe, password or camera policies. In-app
  disclosure must state how to deactivate (Settings → Security →
  Device admin apps), after which uninstall proceeds normally. Play
  scrutinises device-admin use — the justification is
  impulsive-uninstall deterrence for a self-imposed contract the user
  signed, nothing more.
- **Usage access (`PACKAGE_USAGE_STATS`):** foreground duration per
  package (today/week) for gaming-cap measurement and the user's own
  per-app usage breakdown. Special-access permission; disclose in-app
  before sending the user to Settings. Per-app history stays
  on-device; only daily deep-work/gaming minute totals sync. Revoking
  usage access fails the gaming cap closed (gaming stays locked).
- **Battery-optimisation exemption:** requested so alarms/blockers
  survive OEM battery killers; declare the core-functionality reason.
  Must remain optional — the app degrades honestly without it.
- **Play declaration answers (summary):** Accessibility = core
  functionality, `canRetrieveWindowContent=true` declared (OEM
  window class/description signals for Reels/Shorts detection),
  window-state + content-changed events, reads only foreground
  package / activity class / content description in memory, no screen
  text, keystrokes or node-tree traversal, nothing stored/uploaded,
  explicit in-app consent before the system screen; Notification
  listener = suppress-only, reads package/ongoing/category only,
  content never read/stored/uploaded, ongoing + call/alarm categories
  and whitelisted packages survive, bank-app push OTP may be
  suppressed; exact alarm = `SCHEDULE_EXACT_ALARM` for user-scheduled
  routine windows; no foreground service; Device Admin = optional
  uninstall deterrent, `force-lock` declared but never invoked.
  Privacy policy: `docs/privacy-policy.md`; terms: `docs/terms.md`;
  release steps: `docs/release.md`.

### Other Play requirements
- **Data safety form:** collected and stored in Supabase — account
  email; faith/spiritual mode and related settings (religious-belief
  data); goal text; timezone; the exact setup coordinates (detected
  to four decimal places or manually entered — declare as location
  collected, not approximate-only); blocked/gaming app package names;
  emergency contact phone numbers; anchor/streak records; daily
  deep-work/gaming minute totals; tamper/bypass events (kind, short
  detail, device-detected time, clock drift); a random app-generated
  device identifier. On-device only, not collected: accessibility
  event fields, notification package/category, per-app usage history,
  iOS Screen Time tokens. Nothing is sold; sharing is limited to the
  hosting provider (Supabase) as processor. Data is encrypted in
  transit and the on-device cache is encrypted at rest
  (AES-256-GCM/Keystore on Android; Keychain/App Group on iOS).
- **Account deletion:** in-app path — Settings (Locked settings
  screen) → Delete account → type DELETE — plus a request route via
  the store-listing contact channel for users who cannot access the
  app. Deletion removes the account, contract, rules, records,
  ledger, contacts, coordinates and device identifier; nothing is
  retained beyond legal requirements; live-database deletion of
  contract data is immediate on server confirmation, the auth login
  record is removed via the provider admin process within 30 days,
  and residual backup/log copies are purged within 30 days. Deleting
  the *account* during an active
  contract is an account exit that ends the contract and all
  progress — disclosed before signing and at deletion — not a
  weakening path; there is no "delete my rules but keep my account"
  path. After server confirmation the app clears the local session;
  on-device enforcement ends on uninstall (the deletion screen says
  so), and a failed/offline attempt unlocks nothing.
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
- Account deletion in-app (Guideline 5.1.1(v)): Settings (Locked
  settings screen) → Delete account → type DELETE; same deletion
  scope, active-contract disclosure and timeline as Play above.
- No unfinished functionality in the submitted build: if iOS
  ships before the entitlement lands, the blocker surfaces must not be
  present-but-broken.

## Safety whitelist rationale (both stores)

Always allowed, above every block rule: **emergency calls, phone dialer,
system alarms, ongoing and call/alarm-category notifications,
notifications from the default SMS app (including SMS OTPs), and up to
2 user-designated emergency contacts** (reached through the dialer).
Rationale, for reviewers and users:

- A discipline tool must never stand between a user and an emergency or
  a wake-up alarm. Blocking those would be dangerous and would rightly
  fail review.
- Honest boundary: the whitelist is package/category based, so a bank
  app's own push notification — including a bank-app push OTP — is not
  whitelisted and can be suppressed during locked/notification-block
  windows. SMS-delivered OTPs in the default SMS app survive. Store
  copy and onboarding must disclose this instead of claiming banking
  OTPs are always allowed.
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
- A broken streak is permanent by design; account deletion is the only
  in-app exit from an active contract, and it deletes the account,
  contract and all records with it (session clears after server
  confirmation; enforcement ends on uninstall).
- Android accessibility declares `canRetrieveWindowContent=true` with
  window-state + content-changed events (package/class/content-
  description read in memory only) — declare it as-is, never as off.
