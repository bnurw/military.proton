/// Deep-work placement anchored between spiritual windows.
///
/// The contract locks deep-work *durations and order* at signing. Their
/// daily placement is generated deterministically from the day's anchor
/// schedule: each block is placed inside a spiritual window (the gap
/// between two consecutive anchors), never overlapping an anchor, with
/// a fixed buffer after the preceding anchor. As prayer/sunrise/sunset
/// times move through the year, placement follows the anchors — the
/// user cannot shift a block after signing, and there is no input to
/// this function other than the locked contract and the date.
library;

import 'anchors.dart';
import 'contract.dart';

/// Buffer kept between an anchor and the deep-work block that follows
/// it, in minutes.
const int deepWorkBufferMinutes = 15;

/// A gap between two consecutive anchors in which deep work may sit.
class SpiritualWindow {
  /// Creates a window from [startMinute] to [endMinute] (exclusive,
  /// may wrap past midnight).
  const SpiritualWindow({
    required this.afterAnchorId,
    required this.beforeAnchorId,
    required this.startMinute,
    required this.endMinute,
  });

  /// Anchor that opens the window.
  final String afterAnchorId;

  /// Anchor that closes the window.
  final String beforeAnchorId;

  /// Window start, minute of day.
  final int startMinute;

  /// Window end (exclusive), minute of day; wraps if earlier than start.
  final int endMinute;

  /// Window length in minutes.
  int get durationMinutes {
    final int diff = (endMinute - startMinute) % minutesPerDay;
    return diff == 0 ? minutesPerDay : diff;
  }

  /// Usable minutes after the post-anchor buffer.
  int get usableMinutes => durationMinutes - deepWorkBufferMinutes;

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
  });

  /// Block label from the contract.
  final String label;

  /// Placed start, minute of day.
  final int startMinute;

  /// Placed duration (equals the locked duration unless [truncated]).
  final int durationMinutes;

  /// Anchor preceding the block.
  final String afterAnchorId;

  /// Anchor following the block.
  final String beforeAnchorId;

  /// True when no spiritual window could hold the full locked duration
  /// and the block was shortened to fit the largest window. This is a
  /// deterministic consequence of the locked rules, never a user choice.
  final bool truncated;

  /// Exclusive end, minute of day (wraps past midnight).
  int get endMinute => normaliseMinute(startMinute + durationMinutes);

  @override
  String toString() {
    return 'PlacedDeepWork($label ${formatMinute(startMinute)} '
        '+${durationMinutes}m between $afterAnchorId/$beforeAnchorId'
        '${truncated ? ' truncated' : ''})';
  }
}

/// The spiritual windows of a day: gaps between consecutive anchors,
/// including the overnight gap from the last anchor to the first.
List<SpiritualWindow> spiritualWindows(AnchorSchedule schedule) {
  final List<Anchor> anchors = schedule.anchors;
  if (anchors.isEmpty) {
    return const <SpiritualWindow>[];
  }
  final List<SpiritualWindow> windows = <SpiritualWindow>[];
  for (int i = 0; i < anchors.length; i++) {
    final Anchor current = anchors[i];
    final Anchor next = anchors[(i + 1) % anchors.length];
    windows.add(
      SpiritualWindow(
        afterAnchorId: current.id,
        beforeAnchorId: next.id,
        startMinute: current.minuteOfDay,
        endMinute: next.minuteOfDay,
      ),
    );
  }
  return List<SpiritualWindow>.unmodifiable(windows);
}

/// Generates today's deep-work placement from the locked contract.
///
/// Deterministic algorithm:
/// 1. Compute the day's anchors and spiritual windows.
/// 2. For each locked block, in contract order, choose the earliest
///    window (starting the search after the previous block's window)
///    whose usable minutes can hold the full duration; place it at
///    window start + [deepWorkBufferMinutes].
/// 3. If no remaining window fits, fall back to the largest window of
///    the day and truncate to its usable minutes (flagged).
///
/// Same contract + same date always yields the same placement, on
/// client and server alike.
List<PlacedDeepWork> generateAnchoredDeepWork(
  DisciplineContract contract,
  DateTime date,
) {
  final AnchorSchedule schedule = scheduleFor(contract, date);
  final List<SpiritualWindow> windows = spiritualWindows(schedule);
  if (windows.isEmpty || contract.deepWorkBlocks.isEmpty) {
    return const <PlacedDeepWork>[];
  }

  SpiritualWindow largest = windows.first;
  for (final SpiritualWindow window in windows) {
    if (window.usableMinutes > largest.usableMinutes) {
      largest = window;
    }
  }

  final List<PlacedDeepWork> placed = <PlacedDeepWork>[];
  int searchFrom = 0;
  for (final DeepWorkBlock block in contract.deepWorkBlocks) {
    SpiritualWindow? chosen;
    int chosenIndex = -1;
    for (int offset = 0; offset < windows.length; offset++) {
      final int index = (searchFrom + offset) % windows.length;
      if (windows[index].usableMinutes >= block.durationMinutes) {
        chosen = windows[index];
        chosenIndex = index;
        break;
      }
    }
    if (chosen != null) {
      placed.add(
        PlacedDeepWork(
          label: block.label,
          startMinute:
              normaliseMinute(chosen.startMinute + deepWorkBufferMinutes),
          durationMinutes: block.durationMinutes,
          afterAnchorId: chosen.afterAnchorId,
          beforeAnchorId: chosen.beforeAnchorId,
          truncated: false,
        ),
      );
      searchFrom = chosenIndex + 1;
    } else {
      final int fitted = largest.usableMinutes < 1
          ? 1
          : largest.usableMinutes;
      placed.add(
        PlacedDeepWork(
          label: block.label,
          startMinute:
              normaliseMinute(largest.startMinute + deepWorkBufferMinutes),
          durationMinutes: fitted,
          afterAnchorId: largest.afterAnchorId,
          beforeAnchorId: largest.beforeAnchorId,
          truncated: true,
        ),
      );
    }
  }
  return List<PlacedDeepWork>.unmodifiable(placed);
}
