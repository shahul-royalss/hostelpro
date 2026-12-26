/// Money in and out: the last 30 days as a chart, today and the month so far in figures. Opened
/// from the Money tab.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/i18n.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models/models.dart';
import '../../../data/providers.dart';
import '../../../shared/clay/clay.dart';
import '../../../shared/glass/glass.dart';
import '../owner_format.dart';
import '../owner_providers.dart';
import '../widgets/cashflow_chart.dart';
import '../widgets/owner_header.dart';
import '../widgets/states.dart' show ErrorNote, whenAsync;

class OwnerCashflowScreen extends ConsumerWidget {
  const OwnerCashflowScreen({super.key, required this.hostelId});
  final String hostelId;

  static Route<void> route(String hostelId) =>
      MaterialPageRoute<void>(builder: (_) => OwnerCashflowScreen(hostelId: hostelId));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(currentPeriodMonthProvider);
    final stats = ref.watch(hostelStatsProvider(StatsQuery(hostelId: hostelId, periodMonth: period)));
    return Scaffold(
      body: Column(
        children: [
          OwnerSubpageHeader(title: 'Money in and out', subtitle: 'The last $financeWindowDays days'),
          Expanded(
            child: ListView(
              padding: OwnerRhythm.pagePadding,
              children: [_Cashflow(period: period, stats: stats.value)],
            ),
          ),
        ],
      ),
    );
  }
}

class _Cashflow extends ConsumerWidget {
  const _Cashflow({required this.period, required this.stats});

  final String period;
  final HostelStats? stats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final window = ref.watch(ownerFinanceWindowProvider);
    final series = window == null
        ? const AsyncValue<List<FinanceDay>>.loading()
        : ref.watch(dailyFinanceProvider(window));

    final days = series.value;
    final plotted = days != null && CashflowChart.hasPlot(days);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Said in words, because these are NOT the rent figures: revenues and expenses are a
        // separate ledger, and adding the two would count rent twice for a PG that books both.
        const InfoNote(message: 'What was written down as money in and money out. Rent is counted separately.'),
        const SizedBox(height: Space.md),
        FlatSurface(
          borderRadius: Radii.rSurface,
          padding: const EdgeInsets.all(Space.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The key sits inside the card, over the plot it names, rather than beside the
              // heading: a heading row with a legend in it has nowhere to go at large text on a
              // 320dp phone, and a key that has to wrap under its heading is a key nobody finds.
              if (plotted) ...[
                const Align(alignment: AlignmentDirectional.centerEnd, child: CashflowLegend()),
                const SizedBox(height: Space.xs),
              ],
              whenAsync(
                series,
                loading: () => const Skeleton(
                  height: CashflowChart.plotHeight,
                  radius: Radii.rControl,
                ),
                error: (error) => ErrorNote(
                  error: error,
                  compact: true,
                  onRetry:
                      window == null ? null : () => ref.invalidate(dailyFinanceProvider(window)),
                ),
                data: (days) => CashflowChart(days: days),
              ),
            ],
          ),
        ),
        if (stats != null) ...[
          const SizedBox(height: Space.md),
          _Totals(
            title: 'Today',
            moneyIn: stats!.revenueToday,
            moneyOut: stats!.expensesToday,
          ),
          const SizedBox(height: Space.md),
          _Totals(
            title: '${monthNameOnly(period)} so far',
            moneyIn: stats!.revenueMonth,
            moneyOut: stats!.expensesMonth,
          ),
        ],
      ],
    );
  }
}

/// One period's money in, money out and the difference, spelled out under the chart.
class _Totals extends StatelessWidget {
  const _Totals({required this.title, required this.moneyIn, required this.moneyOut});

  final String title;
  final double moneyIn;
  final double moneyOut;

  /// At 1.0x, the width a rupee figure of this app's size needs before it starts ellipsing.
  static const _figureWidth = 96.0;

  @override
  Widget build(BuildContext context) {
    final net = moneyIn - moneyOut;
    return FlatSurface(
      borderRadius: Radii.rSurface,
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(title: title, size: SectionHeaderSize.form),
          const SizedBox(height: Space.sm),
          // Three money figures side by side need about 96dp each before the rupee amount
          // starts ellipsing, and a truncated ledger figure is worse than no figure at all.
          // Below that the same three become stacked label/value rows.
          //
          // THE THRESHOLD SCALES WITH THE TEXT. 96 was measured at 1.0x, so at 1.4x on a 320dp
          // phone three 96dp columns would pass and then ellipsise a crore down to `₹4,52,0…`.
          // The figures grow with the type; the width they need has to grow with it too.
          LayoutBuilder(
            builder: (context, constraints) {
              final figures = [
                (label: 'Money in', value: money(moneyIn), tone: null),
                (label: 'Money out', value: money(moneyOut), tone: null),
                (
                  label: 'Difference',
                  value: money(net),
                  tone: net < 0 ? ApnivaasColors.error : ApnivaasColors.success,
                ),
              ];
              final needed = MediaQuery.textScalerOf(context).scale(_figureWidth);
              final wide = constraints.maxWidth / figures.length >= needed;
              if (wide) {
                return Row(
                  children: [
                    for (final f in figures)
                      Expanded(child: _Figure(label: f.label, value: f.value, tone: f.tone)),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final f in figures) ...[
                    if (f != figures.first) const SizedBox(height: Space.xs),
                    _Figure(label: f.label, value: f.value, tone: f.tone, inline: true),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, this.tone, this.inline = false});

  final String label;
  final String value;

  /// Canonical, resolved here. Null for a figure whose colour would mean nothing.
  final Color? tone;

  /// Label and value on one line, for the narrow layout.
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final accent = tone == null ? null : context.tones.resolve(tone!);
    final labelStyle = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final valueText = Text(
      value,
      style: t.textTheme.headlineSmall?.copyWith(color: accent),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (inline) {
      return Row(
        children: [
          Expanded(child: Text(context.tr(label), style: labelStyle)),
          const SizedBox(width: Space.sm),
          valueText,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr(label), style: labelStyle),
        const SizedBox(height: Space.xxs),
        valueText,
      ],
    );
  }
}
