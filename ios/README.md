# Military Proton — iOS

iOS blocking uses Apple's Screen Time frameworks only. There is no
AccessibilityService equivalent, and other apps' notifications cannot be
cancelled the way Android allows. Feature parity with Android is therefore
impossible by OS design; iOS gets shields + schedules + gaming thresholds.

## What is here

`Extensions/` holds real Swift sources, ready to add as app-extension targets:

- `DeviceActivityMonitorExtension.swift` — applies/removes `ManagedSettings`
  shields at block-window boundaries and at the gaming-limit threshold.
- `ShieldConfigurationExtension.swift` — the calm shield UI (contract day,
  next anchor, one "Return" button).
- `ShieldActionExtension.swift` — shield button handling; closes the app.
  No defer/skip/unlock action exists, by design.
- `MilitaryProtonPolicy.swift` — reads the signed policy JSON the main app writes
  into the App Group `group.com.military.proton` (key `policy_json`), plus the
  `FamilyActivitySelection` tokens under `family_activity_selection`.

## Required before an iOS build can exist

1. Generate the Xcode project: `flutter create --platforms=ios .`
   (kept out of this repo until then so no stale generated project drifts).
2. Add the three extension targets in Xcode and drop these sources in.
3. Enable the **Family Controls** capability on the app and extensions.
   `com.apple.developer.family-controls` is a restricted entitlement:
   request it from Apple (developer account → Certificates, Identifiers &
   Profiles → entitlement request) and wait for approval. Without it,
   `AuthorizationCenter.requestAuthorization` fails on device.
4. Enable the App Group `group.com.military.proton` on app + extensions.
5. In the main app, request authorization, present `FamilyActivityPicker`,
   persist the selection to the App Group, and register one
   `DeviceActivityCenter` schedule per signed block window.

Until steps 1–4 are done, iOS is source-complete but not buildable or
device-verifiable. Android is the first shipping platform.
