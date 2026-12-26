/// Money in and out, day by day. Opened from the Money tab.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/tokens.dart';
import '../../../shared/clay/clay.dart';
import '../data/manager_models.dart';
import '../data/manager_providers.dart';
import '../widgets/in_out_bars.dart';
import '../widgets/manager_ui.dart';

class ManagerCashflowScreen extends ConsumerWidget {
  const ManagerCashflowScreen({super.key, required this.hostelId});
  final String hostelId;

  static Route<void> route(String hostelId) =>
      MaterialPageRoute<void>(builder: (_) => ManagerCashflowScreen(hostelId: hostelId));

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        body: Column(
          children: [
            const AppHeader(title: 'Money in and out', leading: HeaderBackButton()),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(Space.md),
                children: [
                  _MoneySection(
                    hostelId: hostelId,
                    finance: ref.watch(managerFinanceProvider(hostelId)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

/// The month's money: the difference between what came in and what went out, over the daily
/// bars it is the sum of — the only aggregate this role can actually read beyond the tiles.
///
/// The difference is never called profit: rent is collected into public.fee_payments by the
/// warden, which this role cannot read, so "in minus out" here is the hand-kept ledgers' balance
/// and nothing more. It turns red only when the month is under water, which is a state; a
/// positive difference stays in the ink, because it is not a claim of anything.
///
/// THE MOCKUP'S BUDGET METER IS NOT DRAWN: there is no budget column to be the denominator,
/// and the percentage would have to be invented.
class _MoneySection extends ConsumerWidget {
  const _MoneySection({required this.hostelId, required this.finance});

  final String hostelId;
  final AsyncValue<FinanceWindow> finance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    return AsyncSection<FinanceWindow>(
      value: finance,
      onRetry: () => ref.invalidate(managerFinanceProvider(hostelId)),
      loading: const _MoneySkeleton(),
      builder: (window) {
        final net = window.monthNet;
        return SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, box) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Difference this month',
                              style: t.textTheme.titleSmall?.copyWith(fontFeatures: const []),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis),
                          const SizedBox(height: Space.hair),
                          Text(
                            monthTitle(window.monthStart),
                            style: t.textTheme.bodySmall
                                ?.copyWith(color: t.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: Space.xs),
                    // CAPPED AND SCALED, NEVER CUT. A hostel that books in lakhs plus a phone
                    // at 1.6x text is ₹12,34,567 at 35px, wider than a 320dp card has left
                    // beside its label. The figure takes up to three fifths of the row and
                    // shrinks inside that rather than ellipsising — `₹12,34…` is a different
                    // number — and the label gives way first.
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerEnd,
                        child: Text(
                          money(net),
                          // Tabular, so a refreshing figure does not shuffle sideways.
                          style: t.textTheme.headlineMedium?.copyWith(
                            color: net < 0 ? context.tones.error : t.colorScheme.onSurface,
                          ),
                          maxLines: 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Space.md),
              InOutBars(window: window),
            ],
          ),
        );
      },
    );
  }
}

/// The money card's outline: the heading line, the figure, and the plot.
class _MoneySkeleton extends StatelessWidget {
  const _MoneySkeleton();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SkeletonPulse(
      semanticLabel: 'Loading the money in and out',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: t.colorScheme.surface,
          borderRadius: Radii.rSurface,
          border: Border.all(color: t.colorScheme.outlineVariant, width: Strokes.hairline),
        ),
        child: const Padding(
          padding: EdgeInsets.all(Space.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Skeleton(widthFactor: 0.5),
              SizedBox(height: Space.xs),
              Skeleton(widthFactor: 0.3),
              SizedBox(height: Space.lg),
              Skeleton(height: Space.huge * 2, radius: Radii.rControl),
            ],
          ),
        ),
      ),
    );
  }
}
