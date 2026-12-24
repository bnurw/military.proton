# Military Proton — Privacy Policy

_Last updated: 2026-12-24. Publisher contact: [PUBLISHER EMAIL — replace before store submission]._

Military Proton (`com.military.proton`) is a self-discipline app: you
choose apps to block, set gaming/notification limits and prayer or
routine anchors, and sign a 90-day contract that can only be tightened.
This policy explains exactly what the app accesses, what leaves your
device, and what never does.

## What stays on your device and is never collected

- **AccessibilityService (Android).** With your explicit consent, the
  service observes only *which app/activity is in the foreground*
  (package name and activity class name) so it can show the lock screen
  when a blocked app — or a Reels/Shorts surface inside an app you chose
  to restrict — comes to the front. It does **not** read screen content,
  text, passwords, or keystrokes (`canRetrieveWindowContent` is off),
  does not perform taps or actions for you, and nothing it observes is
  uploaded.
- **NotificationListenerService (Android).** With your explicit
  consent, the service sees that a notification arrived and which app
  posted it, solely to suppress notifications from apps you blocked
  during your locked windows. Notification **content is never read,
  stored, or uploaded**. Emergency, alarm, call and bank/SMS OTP
  notifications are never suppressed.
- **Usage access (Android, UsageStats).** Foreground duration per app is
  measured on-device to enforce your daily/weekly gaming caps and to
  show your own usage breakdown. Per-app usage history is not uploaded;
  only the daily totals you see in the app (deep-work minutes, gaming
  minutes) are synced as part of your contract record.
- **Screen Time (iOS).** Apps/categories you pick in Apple's
  FamilyActivityPicker are opaque tokens. The app never learns which
  apps you selected, and the tokens never leave the device.
- **Device Admin (Android, optional).** If you activate it, it only
  makes uninstalling require deactivating the admin first — a speed
  bump against impulsive uninstalls. It grants no data access, cannot
  wipe or lock your device, and you can deactivate it at any time in
  Android Settings → Security → Device admin apps.

## What is collected and synced to our server

Account and contract data, stored in Supabase (Postgres) under
row-level security so only your account can read it:

- Account email and authentication identifiers (Supabase Auth).
- Your signed contract: faith/spiritual mode, goal text, timezone,
  approximate latitude/longitude you confirm at setup (used to compute
  prayer/sunrise/sunset anchor times), strictness, start/end dates.
- Your locked rules: blocked app package names, gaming app package
  names, notification/deep-work windows, daily/weekly gaming limits,
  short-video blocking on/off, up to 2 emergency contact names/numbers.
- Daily records: anchor completion/missed status, deep-work and gaming
  minute totals, and tamper/bypass event counts with their kind
  (clock change, timezone change, permission revoked, suspected
  force-stop, reinstall restore) and server date.
- An append-only, hash-chained contract event ledger (signed,
  tightened, anchor completed, etc.).

This data exists so the contract survives reinstall and cannot be
weakened by changing your phone's clock. It is never sold, never used
for advertising, and not shared with third parties except the hosting
provider (Supabase) that stores it on our behalf.

## What we do not collect

No advertising identifiers, no third-party analytics or tracking SDKs,
no contacts (beyond the up-to-2 emergency contacts you type in), no
messages, no photos, no browsing history, no precise location tracking
(location is the one setup coordinate above, not a trail), no
biometrics.

## Local storage and encryption

Your contract, policy, session and day records are cached on-device so
blocking works offline: AES-GCM encrypted with a non-exportable Android
Keystore key on Android; Keychain (session/records) and the App Group
container under iOS data protection on iOS.

## Crash reporting and audit logs

Crash reports, if enabled in a release build, contain stack traces and
device/OS version only — no contract content, package lists, or
notification content. Server audit logs record contract events listed
above; they are part of the product's integrity guarantee.

## Children

Military Proton is for adults managing their own device. It is not
directed at children, does not offer parental monitoring of another
person's device, and accounts for users under 13 (or the local minimum
age) must not be created.

## Your choices and deletion

- You can revoke any permission (Accessibility, notification access,
  usage access, Device Admin, Screen Time) at any time in system
  settings, and uninstall the app. Doing so is recorded as a tamper
  event if you later reconnect, but it is always possible — the app
  cannot and does not trap you.
- **Account deletion** is available in-app and by emailing the contact
  above. Deleting your account deletes your contract, rules, daily
  records and ledger with it. There is no "delete my rules but keep my
  account" path during an active contract — that is the product's
  stated purpose, disclosed before signing.
- Data export: email the contact above for a copy of your contract
  record.

## Changes

Material changes to this policy will be announced in-app and the date
above updated. The version in the repository (`docs/privacy-policy.md`)
is the canonical text.
