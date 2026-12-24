/// Persistent offline sync queue model (UI-03).
///
/// Operations that must reach the server — anchor completions, daily
/// metrics, bypass reports, tightenings — are queued here and
/// persisted through the native encrypted blob channel, never held in
/// RAM only. The queue survives process death and reboot; flushing is
/// ordered and deduped by [SyncOperation.dedupeKey], so a completion
/// queued offline and re-queued after restart is sent once.
library;

import 'dart:convert';

/// Kinds of queued server operations. One list, one meaning; the API
/// route for each lives in `foundation/constants.dart`.
abstract final class SyncOpKind {
  /// POST /contracts/anchors/complete
  static const String completeAnchor = 'complete_anchor';

  /// POST /contracts/metrics
  static const String dailyMetrics = 'daily_metrics';

  /// POST /contracts/bypass-attempt
  static const String bypassAttempt = 'bypass_attempt';

  /// POST /contracts/tighten
  static const String tighten = 'tighten';
}

/// One queued server operation.
class SyncOperation {
  /// Creates an operation. [dedupeKey] identifies the logical effect:
  /// enqueueing the same key twice keeps one entry.
  const SyncOperation({
    required this.kind,
    required this.dedupeKey,
    required this.payload,
    required this.queuedAtUtc,
  });

  /// Decodes one persisted operation; null when malformed (a corrupt
  /// entry is dropped, never guessed — the rest of the queue lives).
  static SyncOperation? tryFromJson(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      return null;
    }
    final Object? kind = raw['kind'];
    final Object? dedupeKey = raw['dedupeKey'];
    final Object? payload = raw['payload'];
    final Object? queuedAt = raw['queuedAtUtc'];
    if (kind is! String || dedupeKey is! String || payload is! Map) {
      return null;
    }
    return SyncOperation(
      kind: kind,
      dedupeKey: dedupeKey,
      payload: payload.map(
        (Object? key, Object? value) => MapEntry<String, Object?>('$key', value),
      ),
      queuedAtUtc: queuedAt is String
          ? DateTime.tryParse(queuedAt) ?? DateTime.utc(1970)
          : DateTime.utc(1970),
    );
  }

  /// One of [SyncOpKind].
  final String kind;

  /// Logical identity for dedupe, e.g.
  /// `complete_anchor:<contractId>:<date>:fajr`.
  final String dedupeKey;

  /// Request body for the operation's API route.
  final Map<String, Object?> payload;

  /// When first queued (device UTC; display/audit only).
  final DateTime queuedAtUtc;

  /// JSON for the persisted queue blob.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'kind': kind,
      'dedupeKey': dedupeKey,
      'payload': payload,
      'queuedAtUtc': queuedAtUtc.toUtc().toIso8601String(),
    };
  }
}

/// Ordered, deduped queue of [SyncOperation]s with JSON persistence.
class SyncQueue {
  /// Creates an empty queue, or one seeded with [operations] (deduped,
  /// first occurrence wins so original ordering is preserved).
  SyncQueue([List<SyncOperation> operations = const <SyncOperation>[]]) {
    for (final SyncOperation operation in operations) {
      enqueue(operation);
    }
  }

  /// Decodes the persisted queue blob. Corrupt entries are dropped
  /// individually; a wholly corrupt blob yields an empty queue rather
  /// than crashing startup (the server remains the truth and
  /// evaluate_streak re-judges elapsed days regardless).
  factory SyncQueue.fromJsonString(String? json) {
    if (json == null || json.isEmpty) {
      return SyncQueue();
    }
    try {
      final Object? decoded = jsonDecode(json);
      if (decoded is List<Object?>) {
        return SyncQueue(<SyncOperation>[
          for (final Object? raw in decoded)
            if (SyncOperation.tryFromJson(raw) != null)
              SyncOperation.tryFromJson(raw)!,
        ]);
      }
    } on FormatException {
      return SyncQueue();
    }
    return SyncQueue();
  }

  final List<SyncOperation> _operations = <SyncOperation>[];

  /// Queued operations, oldest first.
  List<SyncOperation> get operations {
    return List<SyncOperation>.unmodifiable(_operations);
  }

  /// Whether nothing is waiting to sync.
  bool get isEmpty => _operations.isEmpty;

  /// Number of queued operations.
  int get length => _operations.length;

  /// Adds [operation] unless its dedupe key is already queued.
  /// Returns true when it was added.
  bool enqueue(SyncOperation operation) {
    final bool exists = _operations.any(
      (SyncOperation queued) => queued.dedupeKey == operation.dedupeKey,
    );
    if (exists) {
      return false;
    }
    _operations.add(operation);
    return true;
  }

  /// Removes the operation with [dedupeKey] (after server acceptance
  /// or a final rejection that can never succeed unchanged).
  void remove(String dedupeKey) {
    _operations.removeWhere(
      (SyncOperation queued) => queued.dedupeKey == dedupeKey,
    );
  }

  /// Serialises the whole queue for the native blob channel.
  String toJsonString() {
    return jsonEncode(
      _operations.map((SyncOperation operation) => operation.toJson()).toList(),
    );
  }
}

/// What queue flushing should do after a failed submission (UI-03).
enum SyncFlushDecision {
  /// Final rejection (4xx other than 401): drop the entry, continue.
  /// It can never succeed unchanged (e.g. OUTSIDE_ANCHOR_WINDOW).
  dropFinal,

  /// Keep the entry queued and stop flushing (offline, 5xx, or a 401
  /// that survived a token refresh). Never discard on auth failure —
  /// the operation is still owed to the server.
  keepAndStop,

  /// HTTP 401 with a refresh still available: refresh the token once
  /// and retry the same entry before deciding anything.
  refreshAndRetry,
}

/// Decides the fate of a queued operation after HTTP [statusCode]
/// (null = no response). [alreadyRefreshed] is whether this flush
/// already spent its one refresh-and-retry on this entry.
SyncFlushDecision syncFlushDecisionFor(
  int? statusCode, {
  required bool alreadyRefreshed,
}) {
  if (statusCode == 401) {
    return alreadyRefreshed
        ? SyncFlushDecision.keepAndStop
        : SyncFlushDecision.refreshAndRetry;
  }
  if (statusCode != null && statusCode >= 400 && statusCode < 500) {
    return SyncFlushDecision.dropFinal;
  }
  return SyncFlushDecision.keepAndStop;
}
