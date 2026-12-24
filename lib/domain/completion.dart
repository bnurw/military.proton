/// Checklist completion gating (UI-02).
///
/// A "Done" tap is honoured only while authoritative contract-local
/// time is inside the item's window. Before the window it is too
/// early, after it the window is closed (the server judges the day
/// MISSED — see BE-02, which enforces the same rule server-side with
/// HTTP 403 `OUTSIDE_ANCHOR_WINDOW`). Pure logic, one definition used
/// by the Today screen (disable + reason) and the app root (refuse).
library;

import 'contract.dart';

/// How long after an anchor instant completion stays open. Mirrors
/// the backend anchor windows (30–90 minutes); 60 is the client gate,
/// the server remains the final authority.
const int anchorCompletionWindowMinutes = 60;

/// Verdict for one checklist completion attempt.
class CompletionGate {
  /// Creates a gate verdict.
  const CompletionGate({required this.allowed, required this.reason});

  /// Whether completion may be recorded now.
  final bool allowed;

  /// Human reason when not allowed; empty when allowed.
  final String reason;
}

/// Gate for an anchor at [anchorMinute] evaluated at contract-local
/// [nowMinute]. Window: `[anchorMinute, anchorMinute + 60)`, wrapping
/// past midnight for late-night anchors.
CompletionGate anchorCompletionGate({
  required int anchorMinute,
  required int nowMinute,
  required bool timeTrusted,
}) {
  if (!timeTrusted) {
    return const CompletionGate(
      allowed: false,
      reason: 'Server time not verified — completion is locked.',
    );
  }
  final int elapsed =
      (normaliseMinute(nowMinute) - normaliseMinute(anchorMinute)) %
          minutesPerDay;
  if (elapsed < anchorCompletionWindowMinutes) {
    return const CompletionGate(allowed: true, reason: '');
  }
  final int untilStart = minutesPerDay - elapsed;
  if (untilStart <= anchorCompletionWindowMinutes) {
    return CompletionGate(
      allowed: false,
      reason: 'Opens at ${formatMinute(anchorMinute)}.',
    );
  }
  return const CompletionGate(
    allowed: false,
    reason: 'Window closed — the server records this as missed.',
  );
}

/// Gate for a deep-work block `[startMinute, endMinute)` at
/// contract-local [nowMinute]. Completion opens only once the block
/// has actually run: the final minute of the block through 60 minutes
/// after it ends (grace to tap Done, never before the work).
CompletionGate deepWorkCompletionGate({
  required int startMinute,
  required int endMinute,
  required int nowMinute,
  required bool timeTrusted,
}) {
  if (!timeTrusted) {
    return const CompletionGate(
      allowed: false,
      reason: 'Server time not verified — completion is locked.',
    );
  }
  final BlockWindow block =
      BlockWindow(startMinute: startMinute, endMinute: endMinute);
  final int now = normaliseMinute(nowMinute);
  final int sinceEnd =
      (now - normaliseMinute(endMinute)) % minutesPerDay;
  if (sinceEnd < anchorCompletionWindowMinutes) {
    return const CompletionGate(allowed: true, reason: '');
  }
  if (block.containsMinute(now)) {
    return CompletionGate(
      allowed: false,
      reason: 'Deep work runs until ${formatMinute(endMinute)}.',
    );
  }
  return CompletionGate(
    allowed: false,
    reason: 'Opens after the block ends at ${formatMinute(endMinute)}.',
  );
}
