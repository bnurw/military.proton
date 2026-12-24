/// Single source of truth for every cross-layer constant: platform
/// channel name, method names, API routes, and build-time configuration
/// keys. Native Kotlin/Swift and the Supabase schema mirror these exact
/// strings; change them here and everywhere follows.
library;

/// App display name.
const String appName = 'Military Proton';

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
}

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
  /// Supabase project URL; empty means local-only mode.
  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');

  /// Supabase anon/publishable key.
  static const String supabaseAnonKey =
      String.fromEnvironment('SUPABASE_ANON_KEY');

  /// Optional user access token (JWT) for authenticated API calls.
  static const String supabaseAccessToken =
      String.fromEnvironment('SUPABASE_ACCESS_TOKEN');

  /// HMAC secret for verifying server-time attestations, when provisioned
  /// at build time. Tamper-evidence only; Postgres re-derives server
  /// time for every state-changing call regardless.
  static const String timeAttestationSecret =
      String.fromEnvironment('RATCHET90_TIME_ATTESTATION_SECRET');

  /// Whether a backend is configured for this build.
  static bool get hasBackend => supabaseUrl.isNotEmpty;
}

/// The exact phrase the user types to sign the agreement.
const String signingPhrase = 'SIGN';

/// Safety whitelist copy, shown identically on every surface that
/// mentions blocking. One string, one meaning.
const String whitelistSummary =
    'Always allowed: emergency calls, the phone dialer, system alarms, '
    'bank/SMS one-time codes, and your emergency contacts.';
