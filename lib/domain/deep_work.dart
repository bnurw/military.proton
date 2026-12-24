/// Deep-work placement — the single canonical algorithm (FA-05).
///
/// Full specification: `spec/deep-work.md`. In short, Dart and the
/// backend TS engine (`generateDeepWorkBlocks` in
/// `supabase/functions/_shared/anchors.ts`) implement ONE placement
/// rule: a locked block has a desired start and duration — encoded
/// in the Dart contract as a clock start + duration, and on the
/// backend as anchor refs (`fajr+90`, `clock:09:00`, `minute:540`)
/// with an optional daily limit. Placement is deterministic:
///
/// 1. Sabbath: on a Christian Sunday (schedule flag `sabbath`) no
///    deep-work blocks are placed — rest, no deep-work pressure.
/// 2. Otherwise each block, in locked-start order, is placed at its
///    desired start. A start inside a required anchor's window
///    (start..window-end, FA-07) or an already-placed block shifts
///    to that interval's end. The block's end is truncated at the
///    next required-anchor window or placed block (collision
///    truncation, per the shared golden fixture
///    `dhaka-islam-deep-work-single-algorithm`), flagged
///    [PlacedDeepWork.truncated] when shortened. A block may cross
///    midnight, carried by [PlacedDeepWork.startDayOffset].
///
/// The previous Dart-only algorithm (ignore the locked clock start,
/// drop blocks into spiritual windows) diverged from the backend
/// and is removed; [spiritualWindows] remains as a display helper.
library;

import 'anchors.dart';
import 'contract.dart';

/// A gap between two consecutive anchors in which deep work may sit.
class SpiritualWindow {
  /// Creates a window from [startMinute] to [endMinute] (exclusive,
  /// may wrap past midnight via the day offsets).
  const SpiritualWindow({
    required this.afterAnchorId,
    required this.beforeAnchorId,
    required this.startMinute,
    required this.endMinute,
    this.startDayOffset = 0,
    this.endDayOffset = 0,
  });

  /// Anchor that opens the window.
  final String afterAnchorId;

  /// Anchor that closes the window.
  final String beforeAnchorId;

  /// Window start, minute of day.
  final int startMinute;

  /// Window end (exclusive), minute of day.
  final int endMinute;

  /// Day offset of [startMinute] relative to the schedule date.
  final int startDayOffset;

  /// Day offset of [endMinute] relative to the schedule date.
  final int endDayOffset;

  /// Absolute start minute relative to schedule-date midnight.
  int get absoluteStartMinute =>
      startDayOffset * minutesPerDay + startMinute;

  /// Absolute end minute; always after [absoluteStartMinute].
  int get absoluteEndMinute => endDayOffset * minutesPerDay + endMinute;

  /// Window length in minutes; always positive.
  int get durationMinutes => absoluteEndMinute - absoluteStartMinute;

  @override
  String toString() {
    return 'SpiritualWindow($afterAnchorId -> $beforeAnchorId, '
        '${formatMinute(startMinute)}-${formatMinute(endMinute)})';
  }
}

/// A deep-work block placed for one specific day.
class PlacedDeepWork {
  /// Creates a placed block.
  const PlacedDeepWork({
    required this.label,
    required this.startMinute,
    required this.durationMinutes,
    required this.afterAnchorId,
    required this.beforeAnchorId,
    required this.truncated,
    this.startDayOffset = 0,
  });

  /// Block label from the contract.
  final String label;

  /// Placed start, minute of day `0..1439`.
  final int startMinute;

  /// Day offset of the start: 1 when placement shifted past
  /// midnight, 0 otherwise.
  final int startDayOffset;

  /// Placed duration (equals the locked duration unless [truncated]).
  final int durationMinutes;

  /// Anchor preceding the block ('' when none precedes it).
  final String afterAnchorId;

  /// Anchor following the block ('' when none follows it).
  final String beforeAnchorId;

  /// True when collision truncation shortened the block at the
  /// next required-anchor window or placed block. A deterministic
  /// consequence of the locked rules, never a user choice.
  final bool truncated;

  /// Absolute start minute relative to schedule-date midnight.
  int get absoluteStartMinute =>
      startDayOffset * minutesPerDay + startMinute;

  /// Absolute exclusive end minute; always after the start.
  int get absoluteEndMinute => absoluteStartMinute + durationMinutes;

  /// Exclusive end, minute of day (wraps past midnight).
  int get endMinute => normaliseMinute(absoluteEndMinute);

  /// Day offset of the exclusive end.
  int get endDayOffset => _floorDiv(absoluteEndMinute, minutesPerDay);

  @override
  String toString() {
    return 'PlacedDeepWork($label ${formatMinute(startMinute)} '
        '+${durationMinutes}m between $afterAnchorId/$beforeAnchorId'
        '${truncated ? ' truncated' : ''})';
  }
}

/// A locked deep-work rule in backend anchor-ref encoding, mirroring
/// `DeepWorkRule` in the TS engine: [windowStartAnchor] and
/// [windowEndAnchor] are `anchor`, `anchor+45`, `anchor-30`,
/// `minute:540` or `clock:09:00`.
class DeepWorkRule {
  /// Creates a rule.
  const DeepWorkRule({
    required this.label,
    required this.windowStartAnchor,
    required this.windowEndAnchor,
    this.dailyLimitMinutes,
  });

  /// Block label.
  final String label;

  /// Start anchor reference.
  final String windowStartAnchor;

  /// End anchor reference; at or before the start it wraps to the
  /// next day (overnight block), exactly as in the TS engine.
  final String windowEndAnchor;

  /// Optional cap: the block ends at start + cap when earlier.
  final int? dailyLimitMinutes;
}

/// The spiritual windows of a day: gaps between consecutive anchors,
/// including the overnight gap from the last anchor to the first
/// anchor of the next day. Display helper; placement itself follows
/// the locked clock/anchor-ref rule above.
List<SpiritualWindow> spiritualWindows(AnchorSchedule schedule) {
  final List<Anchor> anchors = schedule.anchors;
  if (anchors.isEmpty) {
    return const <SpiritualWindow>[];
  }
  final List<SpiritualWindow> windows = <SpiritualWindow>[];
  for (int i = 0; i < anchors.length; i++) {
    final Anchor current = anchors[i];
    final bool last = i == anchors.length - 1;
    final Anchor next = anchors[(i + 1) % anchors.length];
    final int endAbsolute = next.absoluteStartMinute +
        (last ? minutesPerDay : 0);
    windows.add(
      SpiritualWindow(
        afterAnchorId: current.id,
        beforeAnchorId: next.id,
        startMinute: current.minuteOfDay,
        endMinute: next.minuteOfDay,
        startDayOffset: current.dayOffset,
        endDayOffset: _floorDiv(endAbsolute, minutesPerDay),
      ),
    );
  }
  return List<SpiritualWindow>.unmodifiable(windows);
}

/// Resolves an anchor reference to an absolute minute relative to
/// schedule-date midnight, mirroring TS `resolveAnchorRef`:
/// `minute:540`, `clock:09:00`, `fajr`, `fajr+90`, `dhuhr-30`.
/// Throws [ArgumentError] on a malformed or unknown reference.
int resolveAnchorRefMinute(String ref, AnchorSchedule schedule) {
  final String trimmed = ref.trim();
  if (trimmed.startsWith('minute:')) {
    final int? value = int.tryParse(trimmed.substring(7));
    if (value == null || value < 0 || value >= minutesPerDay) {
      throw ArgumentError.value(ref, 'ref', 'invalid minute reference');
    }
    return value;
  }
  if (trimmed.startsWith('clock:')) {
    final RegExpMatch? match =
        RegExp(r'^clock:(\d{2}):(\d{2})$').firstMatch(trimmed);
    if (match == null) {
      throw ArgumentError.value(ref, 'ref', 'invalid clock reference');
    }
    final int hour = int.parse(match.group(1)!);
    final int minute = int.parse(match.group(2)!);
    if (hour > 23 || minute > 59) {
      throw ArgumentError.value(ref, 'ref', 'invalid clock reference');
    }
    return hour * 60 + minute;
  }
  final RegExpMatch? match =
      RegExp(r'^([a-z][a-z0-9_]*)([+-]\d{1,3})?$').firstMatch(trimmed);
  if (match == null) {
    throw ArgumentError.value(ref, 'ref', 'invalid anchor reference');
  }
  final Anchor? anchor = schedule.byId(match.group(1)!);
  if (anchor == null) {
    throw ArgumentError.value(ref, 'ref', 'unknown anchor reference');
  }
  final String? offset = match.group(2);
  return anchor.absoluteStartMinute +
      (offset == null ? 0 : int.parse(offset));
}

class _BlockSpec {
  const _BlockSpec({
    required this.label,
    required this.desiredStartMinute,
    required this.durationMinutes,
    required this.order,
  });

  final String label;
  final int desiredStartMinute;
  final int durationMinutes;
  final int order;
}

/// Places anchor-ref [rules] on [schedule] by the canonical
/// algorithm (see library doc and `spec/deep-work.md`).
List<PlacedDeepWork> generateDeepWorkBlocks(
  AnchorSchedule schedule,
  List<DeepWorkRule> rules,
) {
  final List<_BlockSpec> specs = <_BlockSpec>[];
  for (int i = 0; i < rules.length; i++) {
    final DeepWorkRule rule = rules[i];
    final int start = resolveAnchorRefMinute(rule.windowStartAnchor, schedule);
    int end = resolveAnchorRefMinute(rule.windowEndAnchor, schedule);
    if (end <= start) {
      end += minutesPerDay; // Overnight block wraps past midnight.
    }
    final int? limit = rule.dailyLimitMinutes;
    if (limit != null && start + limit < end) {
      end = start + limit;
    }
    specs.add(
      _BlockSpec(
        label: rule.label,
        desiredStartMinute: start,
        durationMinutes: end - start,
        order: i,
      ),
    );
  }
  return _place(schedule, specs);
}

/// Generates today's deep-work placement from the locked contract.
///
/// Each contract block is the clock form of a [DeepWorkRule]
/// (`minute:<start>` for [DeepWorkBlock.durationMinutes]), which is
/// exactly how the adapter encodes it for the backend, so client
/// and server placement cannot diverge (FA-05).
List<PlacedDeepWork> generateAnchoredDeepWork(
  DisciplineContract contract,
  DateTime date,
) {
  final AnchorSchedule schedule = scheduleFor(contract, date);
  final List<_BlockSpec> specs = <_BlockSpec>[
    for (int i = 0; i < contract.deepWorkBlocks.length; i++)
      _BlockSpec(
        label: contract.deepWorkBlocks[i].label,
        desiredStartMinute: contract.deepWorkBlocks[i].startMinute,
        durationMinutes: contract.deepWorkBlocks[i].durationMinutes,
        order: i,
      ),
  ];
  return _place(schedule, specs);
}

List<PlacedDeepWork> _place(AnchorSchedule schedule, List<_BlockSpec> specs) {
  if (specs.isEmpty || schedule.flags.contains('sabbath')) {
    // Sabbath handling (canonical): no deep work on the Sabbath.
    return const <PlacedDeepWork>[];
  }
  final List<_BlockSpec> ordered = List<_BlockSpec>.of(specs)
    ..sort((_BlockSpec a, _BlockSpec b) {
      final int byStart =
          a.desiredStartMinute.compareTo(b.desiredStartMinute);
      return byStart != 0 ? byStart : a.order.compareTo(b.order);
    });

  // Required-anchor windows, with adjacent-day copies so a block
  // near midnight cannot collide with yesterday's Isha window or
  // tomorrow's Fajr window unseen.
  final List<(int, int)> anchorWindows = <(int, int)>[
    for (final Anchor anchor in schedule.requiredAnchors)
      for (final int shift in const <int>[-minutesPerDay, 0, minutesPerDay])
        (
          anchor.absoluteStartMinute + shift,
          anchor.absoluteEndMinute + shift,
        ),
  ]..sort(((int, int) a, (int, int) b) => a.$1.compareTo(b.$1));

  final List<(int, int)> placedIntervals = <(int, int)>[];
  final List<PlacedDeepWork> placed = <PlacedDeepWork>[];

  for (final _BlockSpec spec in ordered) {
    final List<(int, int)> busy = <(int, int)>[
      ...anchorWindows,
      ...placedIntervals,
    ]..sort(((int, int) a, (int, int) b) => a.$1.compareTo(b.$1));
    int start = spec.desiredStartMinute;
    int end = start + spec.durationMinutes;
    // Shift a start that falls inside a busy interval to its end,
    // then truncate the end at the next busy interval. Each shift
    // strictly advances start, so this terminates.
    for (int guard = 0; guard < 256; guard++) {
      int? shiftTo;
      for (final (int, int) interval in busy) {
        if (start >= interval.$1 && start < interval.$2) {
          shiftTo = interval.$2;
          break;
        }
      }
      if (shiftTo == null) {
        break;
      }
      start = shiftTo;
      end = start + spec.durationMinutes;
    }
    for (final (int, int) interval in busy) {
      if (interval.$1 > start && interval.$1 < end) {
        end = interval.$1;
      }
    }
    int duration = end - start;
    if (duration < 1) {
      // Degenerate: start shifted exactly onto a busy start.
      // Place a single minute rather than an empty/invalid block.
      duration = 1;
    }
    final bool truncated = duration < spec.durationMinutes;
    placedIntervals.add((start, start + duration));
    placed.add(
      PlacedDeepWork(
        label: spec.label,
        startMinute: normaliseMinute(start),
        startDayOffset: _floorDiv(start, minutesPerDay),
        durationMinutes: duration,
        afterAnchorId: _anchorBefore(schedule, start),
        beforeAnchorId: _anchorAfter(schedule, start + duration),
        truncated: truncated,
      ),
    );
  }
  placed.sort(
    (PlacedDeepWork a, PlacedDeepWork b) =>
        a.absoluteStartMinute.compareTo(b.absoluteStartMinute),
  );
  return List<PlacedDeepWork>.unmodifiable(placed);
}

String _anchorBefore(AnchorSchedule schedule, int absoluteMinute) {
  String id = '';
  for (final Anchor anchor in schedule.anchors) {
    if (anchor.absoluteStartMinute <= absoluteMinute) {
      id = anchor.id;
    }
  }
  return id;
}

String _anchorAfter(AnchorSchedule schedule, int absoluteMinute) {
  for (final Anchor anchor in schedule.anchors) {
    if (anchor.absoluteStartMinute >= absoluteMinute) {
      return anchor.id;
    }
  }
  return schedule.anchors.isEmpty ? '' : schedule.anchors.first.id;
}

int _floorDiv(int value, int divisor) {
  final int quotient = value ~/ divisor;
  return (value % divisor != 0 && (value < 0) != (divisor < 0))
      ? quotient - 1
      : quotient;
}
