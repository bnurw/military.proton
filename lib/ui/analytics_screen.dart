/// Gaming & Screen Analytics: cap meters, per-app usage breakdown,
/// and the weekly discipline scorecard.
///
/// Numbers come from the native usage layer and recorded history only;
/// missing data renders as an honest empty state.
library;

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/analytics.dart';
import '../domain/contract.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Gaming caps, usage breakdown, and weekly scorecard.
class AnalyticsScreen extends StatefulWidget {
  /// Creates the analytics screen.
  const AnalyticsScreen({
    required this.contract,
    required this.platform,
    required this.scorecard,
    super.key,
  });

  /// The signed contract (caps + gaming apps).
  final DisciplineContract contract;

  /// Native bridge for usage data.
  final BlockerPlatform platform;

  /// Weekly scorecard derived by the app root from recorded data.
  final WeeklyScorecard scorecard;

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  List<UsageEntry>? _entries;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<UsageEntry> entries =
        await widget.platform.getUsageBreakdown();
    if (!mounted) {
      return;
    }
    setState(() => _entries = entries);
  }

  @override
  Widget build(BuildContext context) {
    final DisciplineContract contract = widget.contract;
    final List<UsageEntry>? entries = _entries;
    final List<UsageEntry> sorted = entries == null
        ? const <UsageEntry>[]
        : (List<UsageEntry>.of(entries)
          ..sort(
            (UsageEntry a, UsageEntry b) =>
                b.minutesToday.compareTo(a.minutesToday),
          ));
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: <Widget>[
        const Text('Gaming & screen', style: AppType.title),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Caps are hard: at 100% the gaming apps lock for the rest of '
          'the day (daily cap) or week (weekly cap).',
          style: AppType.bodySecondary,
        ),
        const SectionHeader('Gaming caps'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (entries == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
                  child:
                      CircularProgressIndicator(color: AppColors.accent),
                )
              else ...<Widget>[
                CapMeter(
                  label: 'Gaming today',
                  usedMinutes: gamingMinutesToday(entries),
                  capMinutes: contract.gamingLimitMinutes,
                ),
                CapMeter(
                  label: 'Gaming this week',
                  usedMinutes: gamingMinutesWeek(entries),
                  capMinutes: contract.gamingWeeklyLimitMinutes,
                ),
                if (contract.gamingApps.isEmpty)
                  const Text(
                    'No gaming apps categorised yet. Add them from '
                    'Locked Settings — the cap then measures their '
                    'combined foreground time.',
                    style: AppType.caption,
                  ),
              ],
            ],
          ),
        ),
        const SectionHeader('Per-app usage today'),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (entries != null && sorted.isEmpty)
                const Text(
                  'No usage data. Grant usage access from the Blocker '
                  'tab; nothing is estimated or invented here.',
                  style: AppType.bodySecondary,
                ),
              for (final UsageEntry entry in sorted)
                RuleRow(
                  label: entry.packageName,
                  value: '${entry.minutesToday} min today · '
                      '${entry.minutesWeek} min week'
                      '${entry.isGaming ? ' · gaming' : ''}',
                ),
            ],
          ),
        ),
        const SectionHeader('Weekly scorecard'),
        AppCard(
          child: Column(
            children: <Widget>[
              if (!widget.scorecard.hasData)
                const Text(
                  'No recorded days this week yet. The scorecard '
                  'appears from real records only.',
                  style: AppType.bodySecondary,
                )
              else ...<Widget>[
                RuleRow(
                  label: 'Week',
                  value: '${widget.scorecard.weekNumber}',
                ),
                RuleRow(
                  label: 'Consistency',
                  value:
                      '${widget.scorecard.consistencyPct.toStringAsFixed(0)}%',
                ),
                RuleRow(
                  label: 'Bypass attempts',
                  value: '${widget.scorecard.bypassAttempts}',
                ),
                RuleRow(
                  label: 'Weakest window',
                  value: widget.scorecard.weakestWindowLabel ??
                      'None recorded',
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.huge),
      ],
    );
  }
}
