library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../core/i18n/i18n.dart';
import '../../data/models/models.dart';
import '../../data/models/payments.dart' show DirectRent, OnlinePayment, RentWay;
import '../../data/models/stay.dart' show monthBeforeCheckIn;
import '../../data/providers.dart';
import '../../data/repositories/payments_repository.dart' show myOnlinePaymentsProvider, rentWayProvider;
import '../../shared/clay/clay.dart' show SectionHeader, StatusChip, StatusTone;
import '../../shared/glass/glass.dart' show FlatSurface;
import '../../shared/illustrations.dart';
import '../payments/direct_pay.dart' show DirectPay, DirectWaiting;
import 'student_providers.dart';
import 'widgets/common.dart';
import 'widgets/format.dart' show dayLabel, monthLabel, rupees;
import 'widgets/rent.dart';

/// Rent: what is owed this month, every month that came before, and the receipt for each.
///
/// READS
///   public.rpc_fee_ledger  — this month, via `myRentThisMonthProvider`. The only source that
///                            answers for a month with no payment row yet (see that provider).
///   public.fee_payments    — the history, via `studentFeeHistoryProvider`. The select policy
///                            admits `student_id = app.current_student_id()`, so this is the
///                            resident's own history and no one else's.
///   public.rent_refunds     — money that went BACK, via `studentRefundsProvider`.
///   public.st_payu_payments — the resident's own online payments, with PayU's reference.
///
/// ═══ WHY THE REFUND READ CANNOT BLOCK THIS SCREEN ═══
/// The server subtracts a refund from `fee_payments.amount_paid`, and the status trigger then
/// recomputes PAID into PARTLY PAID. A resident seeing that with no
/// explanation concludes the app lost their money — which is the entire reason the refund read
/// exists. But it is a THIRD read decorating the first two, so it is taken as
/// `.value ?? RefundIndex.empty` and never given a loading state, a retry or an error of its
/// own: if it fails, this screen is exactly the screen it was before the feature shipped. A
/// rent figure must not be unavailable because a qualifier on it was.
///
/// ═══ WHERE THE RECEIPT COMES FROM ═══
/// A warden takes cash at the desk, `wd_record_payment` writes a `fee_payments` row, and the
/// resident's side of that is this screen. The status word flipping to "Paid" is not enough on
/// its own — the owner asked for a receipt the resident can actually see — so the row itself
/// travels down to the cards: the rent card gets THIS month's row and every history tile is its
/// own. Both hand it to `Receipt.forFeePayment`, which refuses to build anything from a month
/// with nothing received against it, and both open the same printed document with the same
/// receipt number the warden's copy carries.
///
/// THE LEDGER ROW CANNOT DO THIS AND IS NOT ASKED TO. `rpc_fee_ledger` returns figures without a
/// payment id; a receipt built from it would have no number to look up in a dispute, which is
/// the one thing a receipt is for.
///
/// A RESIDENT WITH NOTHING PAID HAS AN EMPTY HISTORY AND A NON-ZERO BALANCE AT THE SAME TIME.
/// That is not a contradiction and the screen must not present it as one: `fee_payments` only
/// gains a row when money is recorded. Verified against the live project — a resident on
/// ₹6,200 with no payments returns zero history rows and a ledger row reading
/// `amount_due 6200, amount_paid 0, status unpaid`.
///
/// AND THE HISTORY IS PERMANENT. Nothing in `app.apply_retention()` names `fee_payments`, so no
/// month ever ages out of this list server-side. This screen used to shorten it anyway — one
/// page, then a line telling the resident to ask their warden for anything older — which made
/// the client the only place a permanent record got cut off. It pages now.
class StudentFeesScreen extends StatelessWidget {
  const StudentFeesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ResidentBuilder(builder: (context, ref, me) => _Fees(me: me));
  }
}

class _Fees extends ConsumerWidget {
  const _Fees({required this.me});
  final Student me;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final month = ref.watch(currentPeriodMonthProvider);
    final rent = ref.watch(myRentThisMonthProvider);
    final history = ref.watch(studentFeeHistoryProvider(me.id));
    // See the class doc: decoration, never a gate.
    final refunds = ref.watch(studentRefundsProvider(me.id)).value ?? RefundIndex.empty;

    // `.value` and not `.requireValue`: this is a read of a SECOND provider used to decorate
    // the first, and every state it can be in — in flight, failed, empty — means the same
    // thing here, which is that the rent card has no receipt to offer yet. The history section
    // below owns saying what actually happened to that read.
    final thisMonth = _rowFor(history.value, month);
    final way = ref.watch(rentWayProvider).value;

    return RefreshIndicator(
      onRefresh: () {
        refreshStudentData(ref);
        return awaitStudentRefresh(context, ref);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.xxxl),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          AsyncSection<FeeLedgerRow?>(
            value: rent,
            onRetry: () => ref.invalidate(myRentThisMonthProvider),
            loading: const SkeletonCard(lines: 4),
            builder: (row) => RentCard(
              periodMonth: month,
              row: row,
              payment: thisMonth,
              payerName: me.fullName,
              refunds: refunds.forMonth(me.id, month),
            ),
          ),

          // Money the owner has not answered for yet, when the card above does not already say so.
          for (final sent in way?.claims ?? const <DirectRent>[])
            if (sent.waiting && (sent.month != month || (rent.value?.balance ?? 0) <= 0)) ...[
              const SizedBox(height: Space.sm),
              DirectWaiting(key: ValueKey(sent.id), rent: sent),
            ],

          // Another month the owner did not find. It is not paid here: the ledger that a payment is
          // checked against is this month's.
          for (final (:rent, :paise) in _missing(way, history, month)) ...[
            const SizedBox(height: Space.sm),
            FlatSurface(
              key: ValueKey(rent.id),
              borderRadius: Radii.rSurface,
              padding: const EdgeInsets.all(Space.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(monthLabel(rent.month), style: t.textTheme.titleMedium),
                  const SizedBox(height: Space.xs),
                  DirectPay(way: way!, paise: paise, month: rent.month, instead: const SizedBox.shrink()),
                ],
              ),
            ),
          ],

          const SizedBox(height: Space.xl),
          // Every month on record, newest first. Not a promise this screen invented: no
          // retention step touches fee_payments, so a month recorded here stays here.
          const SectionHeader(title: 'Payment history'),
          const SizedBox(height: Space.sm),

          AsyncSection<PagedResult<FeePayment>>(
            value: history,
            onRetry: () => ref.invalidate(studentFeeHistoryProvider(me.id)),
            loading: const Column(
              children: [
                SkeletonCard(lines: 3),
                SizedBox(height: Space.sm),
                SkeletonCard(lines: 3),
              ],
            ),
            builder: (page) {
              if (page.isEmpty) {
                return const EmptyNote(
                  illustration: EmptyArt.payments,
                  icon: Icons.receipt_long_outlined,
                  title: 'Nothing recorded yet',
                  message: 'A month appears here once the hostel records a payment for it. '
                      'Until then, what you owe is shown above.',
                );
              }
              return Column(
                children: [
                  // R2: no month before check-in is shown as owed.
                  for (final payment in page.items.where((p) =>
                      p.amountPaid > 0 || !monthBeforeCheckIn(p.periodMonth, me.dateOfJoining))) ...[
                    FeePaymentTile(
                      payment: payment,
                      payerName: me.fullName,
                      refunds: refunds.forMonth(me.id, payment.periodMonth),
                    ),
                    const SizedBox(height: Space.sm),
                  ],
                  // The rest of the record, on request. This list grows by one row a month
                  // forever and a resident of two years has more than one page of it; the
                  // screen used to apologise for that in a sentence and now goes and gets it.
                  if (page.hasMore)
                    MoreMonths(
                      onLoadMore: () =>
                          ref.read(studentFeeHistoryProvider(me.id).notifier).loadMore(),
                    )
                  else if (page.items.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.xs),
                      child: Text(
                        'That is every month on your record.',
                        style: t.textTheme.bodySmall
                            ?.copyWith(color: t.colorScheme.onSurfaceVariant),
                        textAlign: TextAlign.center,
                      ),
                    ),
                ],
              );
            },
          ),
          const _OnlinePayments(),
        ],
      ),
    );
  }

  /// Months other than [current] whose last payment the owner did not find, with what is still owed.
  /// Nothing until the history has answered: a month the desk settled since must not be shown.
  static Iterable<({DirectRent rent, int paise})> _missing(
      RentWay? way, AsyncValue<PagedResult<FeePayment>> history, String current) sync* {
    if (way == null || (!history.hasValue && !history.hasError)) return;
    for (final rent in way.claims) {
      if (rent.month == current || !identical(way.missingFor(rent.month), rent)) continue;
      final row = _rowFor(history.value, rent.month);
      final paise = row == null ? rent.paise : (row.balance * 100).round();
      if (paise > 0) yield (rent: rent, paise: paise);
    }
  }

  /// The resident's own `fee_payments` row for [periodMonth], or null if this device has not
  /// got it. A loop rather than a `firstWhere`: null is an ordinary answer here — the first
  /// month a resident lives in the building has no payment row until the desk records one —
  /// and `firstWhere` would need a sentinel to say so.
  static FeePayment? _rowFor(PagedResult<FeePayment>? history, String periodMonth) {
    for (final row in history?.items ?? const <FeePayment>[]) {
      if (row.periodMonth == periodMonth) return row;
    }
    return null;
  }
}

/// What the resident paid in the app, with the reference PayU knows it by. Hidden until there is one.
class _OnlinePayments extends ConsumerStatefulWidget {
  const _OnlinePayments();
  @override
  ConsumerState<_OnlinePayments> createState() => _OnlinePaymentsState();
}

class _OnlinePaymentsState extends ConsumerState<_OnlinePayments> {
  bool _all = false;

  static (String, StatusTone) _status(OnlinePayment p) => switch (p.state) {
        'captured' when p.refundedPaise > 0 => ('Refunded', StatusTone.neutral),
        'captured' when p.refundState == 'requested' || !p.posted => ('Coming back to you', StatusTone.info),
        'captured' => ('Paid', StatusTone.success),
        'closed' => ('Not paid', StatusTone.neutral),
        _ => ('Waiting for the bank', StatusTone.warning),
      };

  @override
  Widget build(BuildContext context) {
    final rows = ref.watch(myOnlinePaymentsProvider).value ?? const <OnlinePayment>[];
    if (rows.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: Space.xl),
        SectionHeader(title: context.tr('Paid in the app')),
        const SizedBox(height: Space.sm),
        for (final p in _all ? rows : rows.take(3)) ...[
          FlatSurface(
            borderRadius: Radii.rSurface,
            padding: const EdgeInsets.all(Space.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(monthLabel(p.month), style: t.textTheme.titleMedium),
                      Text(
                        [
                          if (p.paidAt ?? p.openedAt case final day?) dayLabel(day),
                          if (p.payuId != null) 'PayU ${p.payuId}',
                        ].join(' · '),
                        style: muted,
                      ),
                      const SizedBox(height: Space.xs),
                      StatusChip(label: context.tr(_status(p).$1), tone: _status(p).$2),
                    ],
                  ),
                ),
                const SizedBox(width: Space.sm),
                Text(rupees(p.paise / 100), style: t.textTheme.titleMedium),
              ],
            ),
          ),
          const SizedBox(height: Space.xs),
        ],
        if (!_all && rows.length > 3)
          TextButton(onPressed: () => setState(() => _all = true), child: Text(context.tr('Show all'))),
      ],
    );
  }
}
