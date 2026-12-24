/// The 90-day progress grid model: one cell per contract day.
///
/// Pure derivation from the signed contract, the day-record history, and
/// the authoritative today. A past day with no completed record is
/// missed — silence is not completion, matching `streak.dart`. Future
/// days are locked. There is no freeze, repair, or skip state.
library;

import 'contract.dart';
import 'streak.dart';

/// State of one cell in the 90-day matrix.
enum ProgressCellState {
  /// Day completed (all required anchors done).
  completed,

  /// Day ended without completion. Permanent.
  missed,

  /// Today, still in progress.
  today,

  /// Future day, locked until it arrives.
  lockedFuture,
}

/// One day in the 90-day matrix.
class ProgressCell {
  /// Creates a cell.
  const ProgressCell({
    required this.dayNumber,
    required this.date,
    required this.state,
  });

  /// 1-based contract day number.
  final int dayNumber;

  /// Contract-timezone calendar date (UTC date-only).
  final DateTime date;

  /// Cell state.
  final ProgressCellState state;

  /// Phase (1, 2, or 3) this day belongs to: days 1–30, 31–60, 61–90.
  int get phase => ((dayNumber - 1) ~/ 30) + 1;
}

/// Progress within one 30-day phase.
class PhaseProgress {
  /// Creates phase progress.
  const PhaseProgress({
    required this.phase,
    required this.completedDays,
    required this.elapsedDays,
  });

  /// Phase number, 1..3.
  final int phase;

  /// Completed days in this phase.
  final int completedDays;

  /// Days of this phase that have fully or partly elapsed (<= 30).
  final int elapsedDays;

  /// Fraction of the whole phase completed, 0..1.
  double get fraction => completedDays / 30;
}

/// Builds the full 90-cell grid for [contract] as of [today]
/// (authoritative contract-timezone date).
///
/// [records] may be sparse; missing past days are missed. A today
/// record marked completed shows completed; missed shows missed.
List<ProgressCell> buildProgressGrid({
  required DisciplineContract contract,
  required List<DayRecord> records,
  required DateTime today,
}) {
  final DateTime todayDate = dateOnly(today);
  final Map<DateTime, DayRecord> byDate = <DateTime, DayRecord>{
    for (final DayRecord record in records) record.date: record,
  };
  return List<ProgressCell>.unmodifiable(<ProgressCell>[
    for (int day = 1; day <= contractLengthDays; day++)
      _cellFor(contract, byDate, todayDate, day),
  ]);
}

ProgressCell _cellFor(
  DisciplineContract contract,
  Map<DateTime, DayRecord> byDate,
  DateTime todayDate,
  int day,
) {
  final DateTime date = contract.startDate.add(Duration(days: day - 1));
  final DayRecord? record = byDate[date];
  final ProgressCellState state;
  if (date.isAfter(todayDate)) {
    state = ProgressCellState.lockedFuture;
  } else if (date.isAtSameMomentAs(todayDate)) {
    state = switch (record?.outcome) {
      DayOutcome.completed => ProgressCellState.completed,
      DayOutcome.missed => ProgressCellState.missed,
      DayOutcome.pending || null => ProgressCellState.today,
    };
  } else {
    state = record?.outcome == DayOutcome.completed
        ? ProgressCellState.completed
        : ProgressCellState.missed;
  }
  return ProgressCell(dayNumber: day, date: date, state: state);
}

/// Phase 1–3 progress derived from [cells] (see [buildProgressGrid]).
List<PhaseProgress> phaseProgress(List<ProgressCell> cells) {
  return List<PhaseProgress>.unmodifiable(<PhaseProgress>[
    for (int phase = 1; phase <= 3; phase++)
      PhaseProgress(
        phase: phase,
        completedDays: cells
            .where(
              (ProgressCell cell) =>
                  cell.phase == phase &&
                  cell.state == ProgressCellState.completed,
            )
            .length,
        elapsedDays: cells
            .where(
              (ProgressCell cell) =>
                  cell.phase == phase &&
                  cell.state != ProgressCellState.lockedFuture,
            )
            .length,
      ),
  ]);
}
