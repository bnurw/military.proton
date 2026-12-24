# Military Proton — iOS

iOS blocking uses Apple's Screen Time frameworks only. There is no
AccessibilityService equivalent, and other apps' notifications cannot be
cancelled the way Android allows. Feature parity with Android is therefore
impossible by OS design; iOS gets shields + schedules + gaming thresholds.

## What is here

`Runner/` — the main-app side:

- `AppDelegate.swift` — registers the bridge on the Flutter engine.
- `MilitaryProtonBridge.swift` — `FlutterMethodChannel`
  `com.military.proton/policy` (method names/payloads owned by Dart
  `lib/foundation/constants.dart` + `lib/data/policy_adapter.dart`,
  projection v2): `savePolicy` / `loadPolicy` / `clearDraftOnly`
  (a signed contract can never be cleared or overwritten by a draft),
  `syncPolicy` (writes the v2 projection to the App Group and registers
  DeviceActivity schedules), `getStatus` (`authorizationStatus`,
  `shieldsActive`, plus the shared Dart status keys),
  `requestFamilyControlsAuthorization`, `presentFamilyActivityPicker`
  (`purpose: blocked | gaming`, selection stored in the App Group),
  `openDialer`, Keychain-backed `saveSession`/`loadSession`/
  `saveDayRecords`/`loadDayRecords`, tamper-event queue drain.
  Android-only permission methods route to FamilyControls authorization.
- `Runner.entitlements` — `com.apple.developer.family-controls` +
  App Group `group.com.military.proton`.
- `Info.plist` — display name, `NSFamilyControlsUsageDescription`,
  location purpose string.

`Extensions/` — app-extension sources (each with its own
`.entitlements`: family-controls + the same App Group):

- `DeviceActivityMonitorExtension.swift` — shields the blocked selection
  at locked-window (anchor/deep-work) boundaries, shields the gaming
  selection when the daily/weekly gaming threshold is reached, lifts a
  window shield only when no other locked window is active.
- `ShieldConfigurationExtension.swift` — calm shield: contract day,
  active anchor/deep-work label, remaining minutes, emergency note.
  iOS shields cannot place calls; emergency calls remain available from
  the Lock Screen and the Phone app is never shielded.
- `ShieldActionExtension.swift` — "Return" closes the app. No
  defer/skip/unlock action exists, by design.
- `MilitaryProtonPolicy.swift` — v2 projection reader (locked windows
  with kind/label, gaming daily/weekly caps, short-video flag, expiry).

Scheduling, from `syncPolicy`: one repeating daily `DeviceActivity`
schedule per locked window (`locked-<kind>-<label>-<startMinute>`), a
daily gaming schedule with a threshold event at
`gamingDailyLimitMinutes`, and a Monday-start weekly gaming schedule
with a threshold event at `gamingWeeklyLimitMinutes`. Weekly-cap
measurement/reset semantics are Apple's (schedule-scoped thresholds);
that granularity limit is documented, not hidden. Short-video
(Reels/Shorts) interception inside hybrid apps has **no iOS
equivalent** — `blockShortVideo` is carried in the projection but on
iOS the whole selected app shields instead.

## Entitlement request — exact steps

`com.apple.developer.family-controls` is a **restricted entitlement**.
Without Apple's approval, `AuthorizationCenter.requestAuthorization`
fails on device and the app cannot be distributed with Screen Time
blocking. Steps:

1. Enrol in the Apple Developer Program (paid) with the account that
   will ship the app; register App ID `com.military.proton` and the
   three extension bundle IDs under it.
2. Request the entitlement: Apple Developer account →
   *Certificates, Identifiers & Profiles* → your App ID → *Additional
   Capabilities* / the Family Controls entitlement request form
   (developer.apple.com/contact/request/family-controls-distribution).
   State: individual (self) authorisation, not parental/child
   management; the user shields their own selected apps under a
   self-signed 90-day contract.
3. Wait for Apple's approval email (no guaranteed timeline; days to
   weeks). Development builds can use the entitlement with a
   development provisioning profile before distribution approval, but
   TestFlight/App Store distribution needs the approval on the App ID.
4. In Xcode, add the Family Controls capability to Runner + all three
   extension targets (the `.entitlements` files here already carry the
   keys) and the App Group `group.com.military.proton` to all four.
5. Generate the Xcode project (`flutter create --platforms=ios .` — kept
   out of this repo so no stale generated project drifts), add the
   three extension targets, drop these sources in, set bundle IDs and
   signing, and point each target at its `.entitlements` file.

Until steps 1–5 are done, iOS is source-complete but not buildable or
device-verifiable. Android is the first shipping platform.

## App Store review justification (paste-ready)

> Military Proton is a self-discipline app. The user — an adult, on
> their own device, with individual FamilyControls authorisation —
> selects apps/categories in Apple's FamilyActivityPicker and signs a
> 90-day contract during which those selections are shielded during
> prayer/deep-work windows and after daily/weekly gaming limits the
> user set for themselves. Rules can only be tightened during the
> contract; this is the product's stated purpose, disclosed before
> signing. Selection tokens are opaque (the app never learns which
> apps were chosen), are stored only in the on-device App Group, and
> never leave the device. No child accounts, no parental monitoring,
> no usage data is collected from Screen Time. Emergency calls, the
> dialer and alarms are never shielded. The user can revoke Screen
> Time authorisation or delete the app at any time in iOS Settings.

Review notes should also state: shields show a calm contract screen
with a single Return action; there is no unlock/defer path in the app
by design, and revocation remains possible at OS level.
