/// Auth session, sign-up, device identity, and startup-gate decisions
/// (UI-01, UI-04, UI-06, UI-07, BE-03 counterpart).
///
/// Pure logic only: parsing, expiry/refresh decisions, validation,
/// and the restore-gate verdict. HTTP and persistence live in
/// `data/contract_store.dart`; screens render these verdicts.
library;

import 'dart:convert';

/// A parsed Supabase Auth session.
class AuthSession {
  /// Creates a session from its parts.
  const AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAtUtc,
    required this.emailConfirmed,
    required this.userId,
  });

  /// Parses a Supabase Auth token response / persisted session JSON.
  /// Null when it carries no usable access token.
  static AuthSession? tryParse(String sessionJson) {
    try {
      final Object? decoded = jsonDecode(sessionJson);
      if (decoded is! Map<Object?, Object?>) {
        return null;
      }
      final Object? accessToken = decoded['access_token'];
      if (accessToken is! String || accessToken.isEmpty) {
        return null;
      }
      final Object? refreshToken = decoded['refresh_token'];
      final Object? expiresAt = decoded['expires_at'];
      final Object? expiresIn = decoded['expires_in'];
      DateTime? expiry;
      if (expiresAt is num) {
        expiry = DateTime.fromMillisecondsSinceEpoch(
          expiresAt.toInt() * 1000,
          isUtc: true,
        );
      } else if (expiresIn is num) {
        // No absolute expiry stored: treat as already due for refresh
        // rather than trusting a stale token (UI-06).
        expiry = DateTime.utc(1970);
      }
      final Object? user = decoded['user'];
      String userId = '';
      bool emailConfirmed = false;
      if (user is Map<Object?, Object?>) {
        final Object? id = user['id'];
        userId = id is String ? id : '';
        emailConfirmed = user['email_confirmed_at'] != null ||
            user['confirmed_at'] != null;
      }
      return AuthSession(
        accessToken: accessToken,
        refreshToken: refreshToken is String ? refreshToken : '',
        expiresAtUtc: expiry,
        emailConfirmed: emailConfirmed,
        userId: userId,
      );
    } on FormatException {
      return null;
    }
  }

  /// Bearer access token (short-lived, ~1h).
  final String accessToken;

  /// Rotating refresh token; empty when the server issued none.
  final String refreshToken;

  /// Access-token expiry (UTC), when known.
  final DateTime? expiresAtUtc;

  /// Whether the account email is confirmed. Contract activation
  /// requires a verified account (BE-03); the server enforces it too.
  final bool emailConfirmed;

  /// Supabase user id, when present.
  final String userId;

  /// Whether the access token is expired (or within [skew] of expiry)
  /// at [nowUtc]. Unknown expiry counts as expired: refresh first,
  /// never fire requests with a possibly-dead token (UI-06).
  bool needsRefresh(DateTime nowUtc, {Duration skew = const Duration(minutes: 2)}) {
    final DateTime? expiry = expiresAtUtc;
    if (expiry == null) {
      return true;
    }
    return !nowUtc.toUtc().add(skew).isBefore(expiry);
  }

  /// Whether a refresh is even possible.
  bool get canRefresh => refreshToken.isNotEmpty;
}

/// What startup must do about auth before any backend call.
enum SessionAction {
  /// Token fresh: proceed.
  useToken,

  /// Token expired/expiring with a refresh token: refresh, persist
  /// the rotated session, then proceed.
  refresh,

  /// No usable session: user must log in (or sign up) again.
  reauthenticate,
}

/// Decides the [SessionAction] for a restored [session] at [nowUtc].
SessionAction sessionActionFor(AuthSession? session, DateTime nowUtc) {
  if (session == null) {
    return SessionAction.reauthenticate;
  }
  if (!session.needsRefresh(nowUtc)) {
    return SessionAction.useToken;
  }
  return session.canRefresh
      ? SessionAction.refresh
      : SessionAction.reauthenticate;
}

/// Sign-up form validation (UI-07). Returns every problem, empty when
/// the input may be submitted.
List<String> validateSignUpInput(String email, String password) {
  final List<String> errors = <String>[];
  final String trimmedEmail = email.trim();
  final bool emailShape = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
      .hasMatch(trimmedEmail);
  if (!emailShape) {
    errors.add('Enter a valid email address.');
  }
  if (password.length < 8) {
    errors.add('Password must be at least 8 characters.');
  }
  return errors;
}

/// Outcome of a sign-up attempt.
enum SignUpOutcome {
  /// Session issued immediately (email confirmation disabled
  /// server-side): proceed to login state.
  sessionIssued,

  /// Account created, email confirmation pending: user must confirm,
  /// then log in. Signing is blocked until verified (BE-03).
  confirmationPending,
}

/// Classifies a Supabase sign-up response body. A response with an
/// access token is a live session; a user object without one means
/// confirmation is pending.
SignUpOutcome signUpOutcomeFor(String responseJson) {
  final AuthSession? session = AuthSession.tryParse(responseJson);
  return session == null
      ? SignUpOutcome.confirmationPending
      : SignUpOutcome.sessionIssued;
}

/// Device fingerprint id format: `mp-` + 32 lowercase hex chars,
/// generated once with a secure RNG and persisted natively. Sent at
/// sign/restore so the backend can bind the contract to this device
/// (BE-03 counterpart).
bool isValidDeviceId(String deviceId) {
  return RegExp(r'^mp-[0-9a-f]{32}$').hasMatch(deviceId);
}

/// Formats 16 secure-random bytes as a device fingerprint id.
String formatDeviceId(List<int> randomBytes) {
  final String hex = randomBytes
      .take(16)
      .map((int byte) => (byte & 0xff).toRadixString(16).padLeft(2, '0'))
      .join();
  return 'mp-$hex';
}

/// Startup gate verdict (UI-04/OS-05).
enum StartupGate {
  /// Signed contract loaded: normal app.
  contractActive,

  /// Genuinely no contract anywhere: onboarding may run.
  onboarding,

  /// A signed policy exists/existed but is unreadable, corrupt, or
  /// was cleared: mandatory restore-from-server gate. Fresh
  /// onboarding is forbidden — it would be a clean-slate escape.
  restoreRequired,
}

/// Decides the startup gate. [contractLoaded] is whether Dart parsed
/// a local contract; [signedPolicyPresent] / [restoreRequired] come
/// from the native policy state; [loadFailed] marks a corrupt/
/// unreadable local policy.
StartupGate startupGateFor({
  required bool contractLoaded,
  required bool signedPolicyPresent,
  required bool restoreRequired,
  required bool loadFailed,
}) {
  if (contractLoaded) {
    return StartupGate.contractActive;
  }
  if (restoreRequired || signedPolicyPresent || loadFailed) {
    return StartupGate.restoreRequired;
  }
  return StartupGate.onboarding;
}

/// Signing readiness verdict (UI-01/UI-07/BE-03).
enum SigningReadiness {
  /// Backend configured + verified session: signing may proceed.
  ready,

  /// Backend dart-defines missing: signing must fail loudly. There
  /// is no local-only signing mode.
  backendMissing,

  /// No live session: log in / sign up first.
  loginRequired,

  /// Session exists but email unconfirmed: verify first.
  emailUnverified,
}

/// Decides whether signing may proceed. Order matters: a missing
/// backend is reported even before auth, so a misconfigured build is
/// diagnosed as a build problem, not a user problem.
SigningReadiness signingReadinessFor({
  required bool backendConfigured,
  required AuthSession? session,
}) {
  if (!backendConfigured) {
    return SigningReadiness.backendMissing;
  }
  if (session == null) {
    return SigningReadiness.loginRequired;
  }
  if (!session.emailConfirmed) {
    return SigningReadiness.emailUnverified;
  }
  return SigningReadiness.ready;
}

/// User-facing message for a non-ready [SigningReadiness].
String signingBlockedMessage(SigningReadiness readiness) {
  return switch (readiness) {
    SigningReadiness.ready => '',
    SigningReadiness.backendMissing =>
      'This build has no backend configured '
          '(SUPABASE_URL / SUPABASE_ANON_KEY missing). Signing is '
          'disabled — a contract without the server witness would '
          'not be a one-way contract. Reinstall a correctly '
          'configured build.',
    SigningReadiness.loginRequired =>
      'Create an account or log in before signing. The contract is '
          'bound to your verified account and this device.',
    SigningReadiness.emailUnverified =>
      'Verify your email first, then log in. Contract activation '
          'requires a verified account.',
  };
}
