# Military Proton — Privacy Policy

> **Offline-first (owner decision, 2026-12-24):** Military Proton
> requires no account, login, server, or network. Signing, the
> contract, day records, and enforcement all live on the phone in
> encrypted local storage (Android Keystore AES-GCM / iOS Keychain).
> Nothing leaves the device. The Supabase backend in this repo is
> dormant optional/future code, not required and not contacted by
> the shipped build. Honest limit, accepted by the owner: clearing
> app storage or uninstalling removes enforcement and all local
> data — there is no server backstop or restore.

_Last updated: 2026-12-24. Support and privacy questions: use the
contact channel shown on the app's store listing._

Military Proton (`com.military.proton`) is a self-discipline app: you
choose apps to block, set gaming/notification limits and prayer or
routine anchors, and sign a 90-day contract that can only be tightened.
This policy explains exactly what the app accesses, what leaves your
device, and what never does. It describes the code as shipped, including
the parts that are less comfortable to read.

## On-device access that is never uploaded

- **AccessibilityService (Android).** With your explicit consent, the
  service receives window-state-changed and window-content-changed
  accessibility events. Its configuration declares
  `canRetrieveWindowContent="true"`: some devices only deliver the
  window class/description signals needed to detect short-video
  surfaces (Reels/Shorts) inside hybrid apps when that capability is
  declared. To be exact about what the code does with that access: it
  reads only three fields from each event — the **foreground package
  name**, the **activity/window class name**, and the event's
  **content description** (the accessibility label the foreground app
  itself attached to the window). The class name and content
  description are compared in memory against a fixed list of
  short-video hints (for example "Shorts", "Reels", "Clips",
  "Spotlight") solely to decide whether to show the lock screen. The
  service does **not** read page body, message content, passwords, or
  keystrokes. One narrow exception: for blocked-website enforcement
  in browsers it reads only the browser address-bar text (the URL
  you typed) and compares it in memory against your blocked list;
  it is never stored or uploaded. In Facebook, Instagram, YouTube
  and X it also reads node **view ids** (internal view names such
  as a Reels player id, never text) to recognise a short-video
  player. The optional internet block uses a local VPN tunnel
  that only blocked/gaming apps enter; their traffic is dropped,
  never read, inspected, stored or forwarded, and every other
  app keeps normal internet. It does
  not perform taps or actions for you, and none of what it observes —
  package, class name, or content description — is stored or uploaded.
  The only trace kept is in memory while the service runs (the last
  shielded package and reason, to avoid re-shielding in a loop).
- **NotificationListenerService (Android).** With your explicit
  consent, the service is notified when a notification is posted. It
  reads only the **posting app's package name**, whether the
  notification is **ongoing**, and its **category**, and it uses the
  notification's system key to cancel (suppress) it during your locked
  anchor/deep-work windows and notification-block windows.
  Notification **content — title, text, extras — is never read, stored,
  or uploaded**. The only record kept is an on-device aggregate count
  of suppressed notifications. What survives suppression: ongoing
  notifications, notifications in the **call** and **alarm**
  categories, and notifications from whitelisted packages (this app,
  the emergency app, the phone dialer, the system clock/alarm app,
  System UI, and your default SMS app — so an OTP that arrives by SMS
  in your default SMS app is not suppressed). Honest limit: **a bank
  app's own push notification, including a bank-app push OTP, is not
  whitelisted** — unless it is ongoing or in the call/alarm category,
  it can be suppressed during a locked or notification-block window,
  like any other non-whitelisted app's notification. If your bank
  sends OTPs only as app push, expect them to be suppressed during
  those windows and plan accordingly (for example, use SMS OTP).
- **Usage access (Android, UsageStats).** With your explicit consent,
  the app queries Android's usage statistics for **foreground duration
  per package** for today and this week, to enforce your daily/weekly
  gaming caps and to show your own per-app usage breakdown. Per-app
  usage history is not uploaded; only the daily totals you see in the
  app (deep-work minutes, gaming minutes) are synced as part of your
  contract record. If you revoke usage access while gaming apps are
  listed, gaming stays locked (the cap fails closed) until you grant
  it again.
- **Location (Android, one-shot at setup only).** If you tap "Detect
  my location" during onboarding, the app requests coarse-location
  permission and reads the device's last-known location from the
  network/GPS/passive providers. There is no background location
  tracking and no location trail. What happens to the coordinate is
  described under "What is collected" below — it is not purely
  on-device.
- **Screen Time (iOS).** Apps/categories you pick in Apple's
  FamilyActivityPicker are opaque tokens. The app never learns which
  apps you selected, and the tokens never leave the device.
- **Device Admin (Android, optional).** If you activate it, it only
  makes uninstalling require deactivating the admin first — a speed
  bump against impulsive uninstalls. The admin policy file declares a
  single policy, `force-lock`; the app never invokes it (it does not
  lock your device), and it requests no wipe, password, or camera
  policies and grants no data access. You can deactivate it at any
  time in Android Settings → Security → Device admin apps (exact path
  varies by device), then uninstall. Deactivating it is recorded as a
  tamper event (below).

## What is stored on the device (nothing is synced)

In the shipped offline build, no data is collected by us and
nothing leaves the phone. The items below are stored only in
encrypted local storage on your device. (The dormant optional
backend code in the source repo is not contacted.)

Contract data, stored encrypted on your device:

- Account email and authentication identifiers (Supabase Auth), plus
  a random app-generated device identifier (generated on the device,
  not a hardware serial or advertising ID) that binds the contract to
  the account and device.
- Your signed contract: faith/spiritual mode and related settings
  (for example calculation method), goal text, timezone, strictness,
  start/end dates, and the **exact latitude/longitude on your setup
  form**. Those coordinates are synced to the backend and locked with
  the contract so anchor (prayer/sunrise/sunset) times can be computed
  and cannot be shifted mid-contract. Be precise about precision: if
  you type coordinates manually, the exact values you typed are
  stored; if you use location detection, the detected coordinate is
  placed on the form to four decimal places (roughly 11 metres) and
  you can edit it before signing — whatever is on the form at signing
  is what is stored, unrounded by the server. It is one fixed setup
  coordinate, not a trail, but it can identify a precise place, so
  enter a nearby city's coordinates instead if you prefer; anchor
  times shift only slightly.
- Your locked rules: blocked app package names, gaming app package
  names, notification/deep-work windows, daily/weekly gaming limits,
  short-video blocking on/off, and up to 2 emergency contact phone
  numbers you type in (stored with generic labels, not names).
- Daily records: anchor completion/missed status, deep-work and
  gaming minute totals, and tamper/bypass events. A tamper event
  records its kind (clock change, timezone change, permission
  revoked, suspected force-stop, reinstall restore), a short detail
  string (for example which permission was revoked, the new timezone
  identifier, or the length of a heartbeat gap), the time the device
  detected it, and any measured clock drift. Events detected offline
  are queued on the device and synced when you reconnect; the server
  dates each event itself and the bypass count can only increase.
- An append-only, hash-chained contract event ledger (signed,
  tightened, anchor completed, etc.).

This data exists so the contract survives reinstall and cannot be
weakened by changing your phone's clock. It is never sold, never used
for advertising, and not shared with third parties except the hosting
provider (Supabase) that stores it on the app's behalf.

## What is not collected

No advertising identifiers, no third-party analytics or tracking SDKs,
no contacts (beyond the up-to-2 emergency contact numbers you type
in), no messages, no photos, no browsing history, no location trail
or background location, no biometrics, no notification content, no
screen content or keystrokes.

## Local storage and encryption

Your contract, policy, session, day records, offline sync queue and
device identifier are cached on-device so blocking works offline:
AES-256-GCM encrypted with a non-exportable Android Keystore key on
Android (app-private files, Android backup disabled); Keychain
(session/records) and the App Group container under iOS data
protection on iOS. Two small on-device records are not encrypted: the
pending tamper-event queue (kind, timestamp and short detail, held
until the server accepts it and then cleared) and the aggregate
suppressed-notification count. Neither contains notification or
screen content.

## Crash reporting and audit logs

Crash reporting is off unless the build was configured with a crash
endpoint. If configured, a crash report contains the app name, the
error type, a stack trace and a timestamp — no contract content,
package lists, coordinates, or notification content. Server audit
logs record the contract events listed above; they are part of the
product's integrity guarantee.

## Children

Military Proton is for adults managing their own device. It is not
directed at children, does not offer parental monitoring of another
person's device, and accounts for users under 13 (or the local minimum
age) must not be created.

## Your choices

- You can revoke any permission (Accessibility, notification access,
  usage access, Device Admin, Screen Time) at any time in system
  settings, and uninstall the app. Doing so is recorded as a tamper
  event if you later reconnect, but it is always possible — the app
  cannot and does not trap you.
- Data export: request a copy of your contract record through the
  contact channel on the app's store listing.

## Deleting your local data (no account exists)

You can delete your account in the app: **Settings (the Locked
settings screen) → Delete local data**, then type **DELETE** to confirm.
Deletion is also available on request through the contact channel on
the app's store listing if you can no longer access the app.

- **What deletion does.** Deleting your account deletes the account
  itself and, with it, your contract (active or completed), locked
  rules, daily records, anchor history, tamper/bypass records, the
  contract event ledger, your emergency contact numbers, your stored
  coordinates and your device identifier. One narrow exception: if
  you delete during an active 90-day contract, we retain only a
  one-way hash of your email address, your device fingerprint, and
  the contract end date until that contract would have ended.
  During that period you cannot sign a new contract with the same
  email address or device. This prevents account deletion from
  being used to escape a signed contract. Nothing else is retained
  beyond what the law requires to be kept.
- **Active-contract disclosure.** Deletion during an active 90-day
  contract is an account exit, not a way to weaken the contract while
  keeping the account: there is no "delete my rules but keep my
  account" path, and support cannot loosen or remove a signed
  contract for you. If you delete the account, the contract and all
  progress end with it, permanently.
- **Shields and timing.** Deletion needs a connection: a failed or
  offline attempt deletes nothing and does not silently unlock the
  device while the account still exists. Once the server confirms,
  your contract data is deleted from the live database immediately
  and the app clears your local session; the login credential record
  itself is removed through the authentication provider's admin
  process, completed within 30 days, as are any residual copies in
  encrypted backups or server logs. On-device enforcement does not
  lift on confirmation alone: the cached policy keeps shielding until
  you uninstall the app after deletion (deactivating Device Admin
  first if you enabled it). Uninstalling always remains possible,
  with or without deletion; without deletion the server account still
  exists.

## Changes

Material changes to this policy will be announced in-app and the date
above updated. The version in the repository (`docs/privacy-policy.md`)
is the canonical text.
