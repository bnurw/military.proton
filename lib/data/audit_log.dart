/// Structured audit logging and crash reporting.
///
/// One in-memory queue of categorised events (no PII: no goal text, no
/// contacts, no package lists). Events export as JSON for support, and
/// crashes optionally POST to the `CRASH_REPORT_URL` dart-define when
/// provisioned. The encrypted on-device cache itself is native
/// (Keystore/Keychain); Dart only ever talks to it through the policy
/// channel — see `contract_store.dart`.
library;

import 'dart:convert';
import 'dart:io';

import '../foundation/constants.dart';

/// Audit event categories. Stable strings, shared with any log sink.
abstract final class AuditCategory {
  /// App lifecycle (launch, resume).
  static const String lifecycle = 'lifecycle';

  /// Contract signing / tightening / restore.
  static const String contract = 'contract';

  /// Tamper detection and bypass reporting.
  static const String tamper = 'tamper';

  /// Permission state changes.
  static const String permission = 'permission';

  /// Backend sync outcomes.
  static const String sync = 'sync';

  /// Uncaught errors and crashes.
  static const String crash = 'crash';
}

/// One structured audit event.
class AuditEvent {
  /// Creates an audit event.
  const AuditEvent({
    required this.category,
    required this.event,
    required this.atUtc,
    this.detail = '',
  });

  /// One of [AuditCategory].
  final String category;

  /// Short event name, e.g. `contract_signed`, `tamper_synced`.
  final String event;

  /// When it happened (UTC).
  final DateTime atUtc;

  /// Non-PII detail (counts, codes, versions — never user content).
  final String detail;

  /// JSON encoding for export / crash POST.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'category': category,
      'event': event,
      'at_utc': atUtc.toUtc().toIso8601String(),
      'detail': detail,
    };
  }

  @override
  String toString() => 'AuditEvent($category/$event $detail)';
}

/// Bounded structured audit queue.
class AuditLog {
  /// Creates an audit log keeping at most [capacity] events.
  AuditLog({this.capacity = 500});

  /// Maximum retained events; oldest drop first.
  final int capacity;

  final List<AuditEvent> _events = <AuditEvent>[];

  /// Recorded events, oldest first.
  List<AuditEvent> get events => List<AuditEvent>.unmodifiable(_events);

  /// Records one event.
  void record(String category, String event, {String detail = ''}) {
    _events.add(
      AuditEvent(
        category: category,
        event: event,
        atUtc: DateTime.now().toUtc(),
        detail: detail,
      ),
    );
    while (_events.length > capacity) {
      _events.removeAt(0);
    }
  }

  /// Records a crash/error with its type only — messages may contain
  /// user content, so they are truncated and never include stack
  /// locals. The full stack goes only to the optional crash endpoint.
  void recordCrash(Object error, StackTrace stackTrace) {
    record(
      AuditCategory.crash,
      error.runtimeType.toString(),
      detail: 'stack_lines=${stackTrace.toString().split('\n').length}',
    );
  }

  /// Whole log as pretty JSON, for the Locked Settings export.
  String exportJson() {
    return const JsonEncoder.withIndent('  ').convert(
      <Map<String, Object?>>[
        for (final AuditEvent event in _events) event.toJson(),
      ],
    );
  }

  /// POSTs a crash report to `CRASH_REPORT_URL` when configured.
  /// Best-effort: failures are swallowed (and themselves audited),
  /// because crash reporting must never crash the app.
  Future<void> reportCrash(Object error, StackTrace stackTrace) async {
    recordCrash(error, stackTrace);
    const String url = BuildConfig.crashReportUrl;
    if (url.isEmpty) {
      return;
    }
    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest request =
          await client.postUrl(Uri.parse(url));
      request.headers.contentType = ContentType.json;
      request.write(
        jsonEncode(<String, Object?>{
          'app': appName,
          'error_type': error.runtimeType.toString(),
          'stack': stackTrace.toString(),
          'at_utc': DateTime.now().toUtc().toIso8601String(),
        }),
      );
      final HttpClientResponse response = await request.close();
      await response.drain<void>();
    } on SocketException {
      record(AuditCategory.sync, 'crash_report_failed');
    } on HttpException {
      record(AuditCategory.sync, 'crash_report_failed');
    } finally {
      client.close(force: true);
    }
  }
}
