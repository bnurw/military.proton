/// Single source of truth for every cross-layer constant: platform
/// channel name, method names, API routes, and build-time configuration
/// keys. Native Kotlin/Swift and the Supabase schema mirror these exact
/// strings; change them here and everywhere follows.
library;

/// App display name.
const String appName = 'Military Proton';

/// Apps that can never be put in any user list (Nur): Military
/// Proton itself and system essentials (Settings, phone/dialer,
/// clock/alarm, SMS, launcher, System UI, installer). Blocking any of
/// these could trap the user with no way back, so pickers exclude
/// them and every layer below ignores them if an old draft or
/// contract still names one. Settings variants across OEMs end in
/// `.settings`, which [isProtectedPackage] also catches.
const Set<String> protectedPackages = <String>{
  'com.military.proton',
  'com.android.settings',
  'com.android.systemui',
  'android',
  // Installer / launcher hosts.
  'com.android.packageinstaller',
  'com.google.android.packageinstaller',
  'com.android.launcher',
  'com.android.launcher3',
  'com.google.android.apps.nexuslauncher',
  'com.sec.android.app.launcher',
  'com.miui.home',
  'com.coloros.launcher',
  'com.oppo.launcher',
  'com.vivo.launcher',
  'com.bbk.launcher2',
  'com.oneplus.launcher',
  'com.huawei.android.launcher',
  'com.transsion.launcher',
  // Dialer / phone call.
  'com.android.dialer',
  'com.google.android.dialer',
  'com.samsung.android.dialer',
  'com.sec.android.app.dialertab',
  'com.miui.dialer',
  'com.android.contacts',
  'com.coloros.dialer',
  'com.oppo.dialer',
  'com.vivo.dialer',
  'com.bbk.dialer',
  'com.oneplus.dialer',
  'com.huawei.contacts',
  'com.transsion.dialer',
  'com.motorola.dialer',
  'com.android.phone',
  'com.android.server.telecom',
  'com.android.emergency',
  'com.google.android.emergency',
  'com.samsung.android.emergency',
  'com.miui.emergency',
  'com.coloros.emergency',
  'com.vivo.emergency',
  // Clock / alarm.
  'com.android.deskclock',
  'com.google.android.deskclock',
  'com.sec.android.app.clockpackage',
  'com.miui.clock',
  'com.coloros.alarmclock',
  'com.oppo.alarmclock',
  'com.vivo.alarmclock',
  'com.bbk.alarmclock',
  'com.oneplus.deskclock',
  'com.huawei.deskclock',
  'com.hihonor.deskclock',
  'com.transsion.deskclock',
  'com.itel.deskclock',
  'com.motorola.deskclock',
  'com.sonyericsson.organizer',
  'com.asus.deskclock',
  'com.lge.clock',
  // SMS (OTP path).
  'com.google.android.apps.messaging',
  'com.samsung.android.messaging',
  'com.miui.mms',
  'com.android.mms',
  'com.coloros.mms',
  'com.vivo.mms',
  'com.oneplus.mms',
  'com.huawei.message',
};

/// True for own app / Settings / System UI, any OEM spelling.
bool isProtectedPackage(String packageName) {
  final String pkg = packageName.trim().toLowerCase();
  return protectedPackages.contains(pkg) ||
      pkg.endsWith('.settings') ||
      pkg.endsWith('.packageinstaller');
}

/// MethodChannel shared with the native policy/blocker layer.
const String policyChannelName = 'com.military.proton/policy';

/// Platform-channel method names.
abstract final class PolicyMethod {
  /// Persist the full contract JSON plus its native projection.
  /// Arguments: `{json: String, signed: bool, nativeJson: String}`.
  /// `json` restores the Dart contract after restart; `nativeJson` is
  /// what the blocker enforces. Both shapes come from the one adapter
  /// in `data/policy_adapter.dart`.
  static const String savePolicy = 'savePolicy';

  /// Load the persisted policy JSON string, or null if none exists.
  static const String loadPolicy = 'loadPolicy';

  /// Clear an unsigned onboarding draft. The native layer must refuse to
  /// clear a signed contract through this method.
  static const String clearDraftOnly = 'clearDraftOnly';

  /// Blocker permission/service status map.
  static const String getStatus = 'getStatus';

  /// Open the system accessibility settings for the blocker service.
  static const String requestAccessibility = 'requestAccessibility';

  /// Open this app's system App info page, where the three-dot menu
  /// holds "Allow restricted settings" (Android 13+ sideload gate).
  static const String openAppInfo = 'openAppInfo';

  /// Persist the user's restricted-settings confirmation. Android
  /// exposes no API to read that toggle, so this records the user's
  /// own "I allowed it" tap (encrypted native blob).
  static const String saveRestrictedSettingsConfirmed =
      'saveRestrictedSettingsConfirmed';

  /// Load the restricted-settings confirmation, or null.
  static const String loadRestrictedSettingsConfirmed =
      'loadRestrictedSettingsConfirmed';

  /// Open the system notification-listener settings.
  static const String requestNotificationAccess = 'requestNotificationAccess';

  /// Open the system usage-access settings.
  static const String requestUsageAccess = 'requestUsageAccess';

  /// Open the system overlay (draw-over-apps) settings.
  static const String requestOverlay = 'requestOverlay';

  /// Push the native projection of the signed contract to the blocker.
  /// Arguments: `{json: String}` where `json` is the native projection
  /// from `data/policy_adapter.dart`, not the full contract JSON.
  static const String syncPolicy = 'syncPolicy';

  /// Open the system device-admin activation screen (uninstall guard).
  static const String requestDeviceAdmin = 'requestDeviceAdmin';

  /// Long-press shortcut tapped before Dart was ready; returns
  /// 'today' | 'next_lock' | 'motivation' | null, consumed once.
  static const String consumePendingShortcut = 'consumePendingShortcut';

  /// Open battery-optimisation exemption settings.
  static const String requestBatteryExemption = 'requestBatteryExemption';

  /// Open exact-alarm permission settings (Android 12+).
  static const String requestExactAlarm = 'requestExactAlarm';

  /// Request notification posting permission / open its settings.
  static const String requestNotifications = 'requestNotifications';

  /// One-shot device location: `{latitude: double, longitude: double}`
  /// or null when unavailable / not permitted.
  static const String getLocation = 'getLocation';

  /// Launchable installed apps for the onboarding picker:
  /// `[{label, packageName}]`, sorted by label, own package excluded.
  /// No runtime permission; package visibility comes from the
  /// manifest <queries> MAIN/LAUNCHER declaration.
  static const String getInstalledApps = 'getInstalledApps';

  /// Per-app foreground usage:
  /// `[{packageName, minutesToday, minutesWeek, isGaming}]`.
  static const String getUsageBreakdown = 'getUsageBreakdown';

  /// Per-day per-app foreground minutes from the Android system
  /// usage log (UsageStats), last N days (arg `{days: int}`):
  /// `[{date: 'yyyy-mm-dd', minutes: {packageName: minutes}}]`,
  /// oldest first. Real past record even if the app was never
  /// opened; Android/OEM retention may be shorter than N days.
  /// Empty on iOS / without usage access.
  static const String getUsageHistoryDays = 'getUsageHistoryDays';

  /// Distinct notifications suppressed today (contract timezone),
  /// counted natively by the notification listener and persisted
  /// encrypted; resets when the contract-local date changes.
  /// Returns int. Null/unimplemented means unknown, never zero.
  static const String getBlockedNotificationCountToday =
      'getBlockedNotificationCountToday';

  /// Suppressed notifications kept for free-time review (Nur):
  /// `[{id, packageName, title, text, postTimeMs, kept}]`,
  /// newest first, encrypted on-device only. Whitelisted
  /// bank/OTP/alarm/emergency notifications are never stored.
  /// Reels/Shorts scrolls per app, today + this week (Nur):
  /// `[{packageName, today, week}]`, counted natively from
  /// scroll events, encrypted, free time included.
  static const String getReelsScrolled = 'getReelsScrolled';

  /// Scroll plan stats today: sessions/blocked/scrollSeconds/plan.
  static const String getScrollStats = 'getScrollStats';

  /// Walked-away counter (shield "Walk away" taps), encrypted
  /// natively, bucketed by contract-local day:
  /// `{today: int, total: int}`. Null means unknown (iOS /
  /// older build), never zero.
  static const String getWalkedAwayStats = 'getWalkedAwayStats';

  /// Open the system share sheet with plain text (rules export).
  /// Args `{text: String, title: String}`. Returns bool; false /
  /// unimplemented means the caller falls back to Copy.
  static const String shareText = 'shareText';

  static const String getNotificationInbox = 'getNotificationInbox';

  /// Star/unstar one inbox entry. Args `{id: String, kept: bool}`.
  /// Kept entries are never auto-deleted.
  static const String setNotificationKept = 'setNotificationKept';

  /// Delete one inbox entry. Args `{id: String}`.
  static const String deleteNotificationInboxEntry =
      'deleteNotificationInboxEntry';

  /// Clear all unkept inbox entries; kept entries stay.
  static const String clearNotificationInbox = 'clearNotificationInbox';

  /// Native tamper events since last clear:
  /// `[{kind, detectedAtEpochMs, detail}]`.
  static const String getTamperEvents = 'getTamperEvents';

  /// Clear native tamper events. Only called after the server accepted
  /// them into `daily_logs.bypass_attempts`.
  static const String clearTamperEvents = 'clearTamperEvents';

  /// Open the phone dialer (emergency shortcut). Arguments:
  /// `{phone: String?}`; null opens the dialer empty.
  static const String openDialer = 'openDialer';

  /// Persist the auth session JSON in native secure storage
  /// (Keystore/Keychain-backed on the native side).
  static const String saveSession = 'saveSession';

  /// Load the persisted auth session JSON, or null.
  static const String loadSession = 'loadSession';

  /// Clear the persisted auth session (sign-out of the account only;
  /// never touches the signed contract).
  static const String clearSession = 'clearSession';

  /// Persist day-record history JSON (encrypted native cache).
  static const String saveDayRecords = 'saveDayRecords';

  /// Load day-record history JSON, or null.
  static const String loadDayRecords = 'loadDayRecords';

  /// Persist the offline sync queue JSON (encrypted native blob).
  /// Survives process death/reboot — never RAM-only (UI-03).
  static const String saveSyncQueue = 'saveSyncQueue';

  /// Load the offline sync queue JSON, or null.
  static const String loadSyncQueue = 'loadSyncQueue';

  /// Persist daily usage-history JSON (encrypted native blob).
  /// Per-day per-app minutes, max 90 days; feeds the Analytics
  /// 1D/7D/30D/50D graph. Recorded only, never invented.
  static const String saveUsageHistory = 'saveUsageHistory';

  /// Load daily usage-history JSON, or null.
  static const String loadUsageHistory = 'loadUsageHistory';

  /// Persist custom-lock end epoch ms (encrypted native blob).
  /// Tighten-only: a later end replaces an earlier one, never reverse.
  static const String saveCustomLock = 'saveCustomLock';

  /// Whether the local-VPN internet block is running.
  static const String getInternetBlock = 'getInternetBlock';

  /// Start it (system VPN consent first if needed; returns
  /// false while consent is pending).
  static const String startInternetBlock = 'startInternetBlock';

  /// Stop the internet block.
  static const String stopInternetBlock = 'stopInternetBlock';

  /// Load custom-lock end epoch ms, or null.
  static const String loadCustomLock = 'loadCustomLock';

  /// Persist Study mode end epoch ms (encrypted native blob).
  /// Study mode is a permission, not a lock: ending early writes 0.
  static const String saveStudyMode = 'saveStudyMode';

  /// Load Study mode end epoch ms, or null.
  static const String loadStudyMode = 'loadStudyMode';
  static const String saveFocus = 'saveFocus';
  static const String loadFocus = 'loadFocus';

  /// Load emergency-key state JSON (encrypted native blob):
  /// `{contractId, keysUsed, useEpochsMs, keyUnlockUntilEpochMs}`.
  /// Native is authoritative: the shield can spend a key with no
  /// Flutter engine running, so Dart refreshes before every sync.
  static const String loadEmergencyKeys = 'loadEmergencyKeys';

  /// Spend one emergency key natively. Args
  /// `{contractId: String, lockEndEpochMs: int}` (0 = no known lock
  /// end). Returns the new state JSON, or null when no key is
  /// left / time is untrusted. The double confirm happens in
  /// the UI before this is ever called.
  static const String useEmergencyKey = 'useEmergencyKey';

  /// Persist the device fingerprint id (BE-03 counterpart).
  static const String saveDeviceId = 'saveDeviceId';

  /// Load the persisted device fingerprint id, or null.
  static const String loadDeviceId = 'loadDeviceId';

  /// Native monotonic milliseconds (Android elapsedRealtime / iOS
  /// mach_continuous_time), paired with server time (OS-01/FA-02).
  static const String getMonotonicMillis = 'getMonotonicMillis';

  /// Native policy state map: `{signedPolicyPresent: bool,
  /// restoreRequired: bool}`. Lets Dart distinguish "no contract"
  /// from "signed policy unreadable/cleared" (OS-05/UI-04).
  static const String getPolicyState = 'getPolicyState';

  /// Present Apple's FamilyActivityPicker (iOS only) so the user can
  /// select blocked/gaming apps/categories. Arguments:
  /// `{purpose: 'blocked' | 'gaming'}`. Returns bool. Android has no
  /// such picker — callers treat missing/false as a graceful no-op.
  /// While signed, native unions previously locked tokens back in
  /// (OS-03): re-selection can only add, never clear.
  static const String presentFamilyActivityPicker =
      'presentFamilyActivityPicker';
}

/// Bypass / tamper kinds, shared verbatim with the native layer and the
/// backend `daily_logs.bypass_attempts` log. One list, one meaning.
abstract final class BypassKind {
  /// Device wall clock moved against server time.
  static const String clockTamper = 'clock_tamper';

  /// Device timezone changed against the locked contract timezone.
  static const String timezoneChange = 'timezone_change';

  /// A blocker permission/service was revoked.
  static const String permissionRevoked = 'permission_revoked';

  /// The app appears to have been force-stopped.
  static const String forceStopSuspected = 'force_stop_suspected';

  /// Contract restored after reinstall + login.
  static const String reinstallRestore = 'reinstall_restore';

  /// Every known kind, for validation of native payloads.
  static const Set<String> all = <String>{
    clockTamper,
    timezoneChange,
    permissionRevoked,
    forceStopSuspected,
    reinstallRestore,
  };
}

/// Contracts API routes (Supabase Edge Functions), relative to
/// `$SUPABASE_URL/functions/v1`. Shapes are specified in
/// `docs/openapi.yaml`; request bodies are built only in
/// `data/policy_adapter.dart`.
abstract final class ApiRoute {
  /// Sign the 90-day contract. Returns the contract with its backend id.
  static const String signContract = '/contracts/sign';

  /// Tighten the policy (increase-only). Weakening returns HTTP 403
  /// with code `CONTRACT_LOCKED_NO_WEAKENING`.
  static const String tightenContract = '/contracts/tighten';

  /// Report a detected clock-tamper / bypass attempt.
  static const String bypassAttempt = '/contracts/bypass-attempt';

  /// Signed server-time attestation (separate Edge Function).
  static const String serverTime = '/server-time';

  /// Active contract + locked rules for reinstall restore (GET).
  static const String activeContract = '/contracts/active';

  /// Complete today's anchor; server validates the time window and
  /// rejects outside it with HTTP 403 `OUTSIDE_ANCHOR_WINDOW` (BE-02).
  static const String completeAnchor = '/contracts/anchors/complete';

  /// Record today's deep-work/gaming minutes (server-dated).
  static const String recordDailyMetrics = '/contracts/metrics';

  /// Judge elapsed days server-side: writes MISSED rows and runs the
  /// ACTIVE to COMPLETED transition after day 90 (BE-04/FA-08).
  static const String evaluateStreak = '/contracts/streak/evaluate';

  /// Delete the account and all its data (DELETE, FA-10 store policy).
  static const String deleteAccount = '/contracts/account';
}

/// Stable backend error code when an anchor completion is attempted
/// outside its server-validated window (HTTP 403, BE-02).
const String outsideAnchorWindowErrorCode = 'OUTSIDE_ANCHOR_WINDOW';

/// Stable backend error code for a ratchet weakening rejection (HTTP 403).
const String contractLockedErrorCode = 'CONTRACT_LOCKED_NO_WEAKENING';

/// Stable backend error code for an optimistic-concurrency conflict.
const String versionConflictErrorCode = 'VERSION_CONFLICT';

/// Build-time configuration keys, supplied via `--dart-define`.
///
/// Example:
/// `flutter build apk --dart-define=SUPABASE_URL=https://x.supabase.co
///  --dart-define=SUPABASE_ANON_KEY=...`
abstract final class BuildConfig {
  /// Supabase project URL. Empty is a build misconfiguration: signing
  /// fails loudly, never silently local-only (UI-01).
  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');

  /// Supabase anon/publishable key.
  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );

  /// Optional user access token (JWT) for authenticated API calls.
  static const String supabaseAccessToken = String.fromEnvironment(
    'SUPABASE_ACCESS_TOKEN',
  );

  /// HMAC secret for verifying server-time attestations, when provisioned
  /// at build time. Tamper-evidence only; Postgres re-derives server
  /// time for every state-changing call regardless.
  static const String timeAttestationSecret = String.fromEnvironment(
    'RATCHET90_TIME_ATTESTATION_SECRET',
  );

  /// Optional crash-report endpoint. Empty disables crash POSTs; the
  /// structured audit log still records locally.
  static const String crashReportUrl = String.fromEnvironment(
    'CRASH_REPORT_URL',
  );
}

/// The exact phrase the user types to sign the agreement.
const String signingPhrase = 'MILITARY';

/// Phrase typed to confirm account deletion (FA-10).
const String deleteAccountPhrase = 'DELETE';

/// Safety whitelist copy, shown identically on every surface that
/// mentions blocking. One string, one meaning.
const String whitelistSummary =
    'Always allowed: emergency calls, the phone dialer, system alarms, '
    'bank/SMS one-time codes, and your emergency contacts.';
