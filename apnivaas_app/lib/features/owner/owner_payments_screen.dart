library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/models.dart';
import '../../data/providers.dart';
import '../../shared/clay/clay.dart';
import '../../shared/glass/glass.dart';
import 'owner_format.dart';
import 'owner_providers.dart';
import 'widgets/owner_header.dart';
import 'widgets/states.dart' show ErrorNote, whenAsync;
import '../../shared/finance/expense_stats_screen.dart';
import '../warden/data/warden_providers.dart' show feeFilterProvider, selectedMonthProvider;
import '../warden/fees/warden_fees_screen.dart' show WardenFeesScreen;
import 'owner_insights.dart';
import 'payments/cashflow_screen.dart';
import 'payments/online_rent_screen.dart' show OnlineRentScreen;

/// WHO PAID.
///
/// The dashboard already answers "how much came in this month" — `rpc_hostel_stats` gives the
/// collected figure and the count of residents still owing. It cannot answer the question an
/// owner actually asks on the phone to their warden, which is WHO: which resident, for which
/// month, how much, and which member of staff took it.
///
/// READS: public.rpc_recent_payments(hostel) — one row per resident per month that has received
/// money, most recently touched first, with the resident's name, their room, and the NAME of
/// the staff account that recorded it. That last join is why this is an RPC and not a select:
/// `fee_payments.recorded_by` is a uuid, and the `users` row behind it is not readable to every
/// role that needs the name.
///
/// ── WHAT THIS LIST IS NOT ──────────────────────────────────────────────────────────────────
///
/// IT IS NOT A TRANSACTION LOG, and it does not pretend to be one. `wd_record_payment` upserts
/// and ADDS, so the schema keeps one row per resident per month carrying a cumulative total —
/// a resident who paid ₹3,000 and then ₹3,200 is ONE row reading ₹6,200, not two rows. Drawing
/// this as a feed of individual handovers would be inventing events the database does not hold.
/// So each row is a MONTH, and the figure on it is what that month has received in total.
///
/// IT SHOWS ONLY MONTHS THAT RECEIVED SOMETHING. Who has NOT paid is the warden's collections
/// screen and the dashboard's "still owing" count; a list of payments containing rows for
/// people who paid nothing would answer neither question.
///
/// A row recorded at the desk names the person who took the money. Rent paid online was written by
/// the server, so it has no person and says so.
///
/// THE MONEY TAB: the month's rent, then the ways into every other money page, then this list.
class OwnerPaymentsScreen extends ConsumerWidget {
  const OwnerPaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hostelId = ref.watch(activeHostelIdProvider);
    final owned = ref.watch(myHostelsProvider);

    // The same triage the dashboard does, and for the same reason: "no PG resolved yet" is
    // three different facts and only one of them is an error.
    if (hostelId == null) {
      return switch (owned) {
        AsyncError(:final error) => _Page(
            child: ErrorNote(error: error, onRetry: () => ref.invalidate(myHostelsProvider)),
          ),
        AsyncData() => const _Page(
            child: EmptyState(
              icon: ClayIcons.rooms,
              title: 'No PG on your account yet',
              body: 'Payments appear here once a PG is registered against your account.',
            ),
          ),
        _ => const _Page(child: _PaymentsSkeleton()),
      };
    }

    final payments = ref.watch(recentPaymentsProvider(hostelId));

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(recentPaymentsProvider(hostelId));
        ref.invalidate(hostelStatsProvider);
        // Same gesture, both reads. The spinner still waits only on the payments — a refund
        // annotation is not worth holding a refresh open for.
        ref.invalidate(hostelRefundsProvider);
        try {
          await ref
              .read(recentPaymentsProvider(hostelId).future)
              .timeout(ownerRefreshTimeout);
        } catch (_) {
          // Rendered by the body below; rethrowing would turn a handled failure into a crash.
        }
      },
      child: whenAsync(
        payments,
        loading: () => _Page(hostelId: hostelId, child: const _PaymentsSkeleton()),
        error: (error) => _Page(
          hostelId: hostelId,
          child: ErrorNote(
            error: error,
            onRetry: () => ref.invalidate(recentPaymentsProvider(hostelId)),
          ),
        ),
        data: (page) => page.isEmpty
            ? _Page(
                hostelId: hostelId,
                child: const EmptyState(
                  compact: true,
                  icon: ClayIcons.collectPayment,
                  title: 'No payments recorded yet',
                  body: 'Rent recorded at the desk and rent paid online appear here, newest first.',
                ),
              )
            : _PaymentRows(hostelId: hostelId, page: page),
      ),
    );
  }
}

/// One scrollable page with a single thing on it. Scrollable even when it holds one card, or
/// pull-to-refresh is the one gesture that cannot rescue a screen that failed to load.
class _Page extends StatelessWidget {
  const _Page({required this.child, this.hostelId});
  final Widget child;

  /// Null while there is no PG to show the month of.
  final String? hostelId;

  @override
  Widget build(BuildContext context) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: OwnerRhythm.pagePadding,
        children: [if (hostelId case final id?) _Month(hostelId: id), child],
      );
}

/// This month's rent, and one row for each money page.
class _Month extends ConsumerWidget {
  const _Month({required this.hostelId});
  final String hostelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final period = ref.watch(currentPeriodMonthProvider);
    final stats = ref.watch(hostelStatsProvider(StatsQuery(hostelId: hostelId, periodMonth: period)));
    final s = stats.value;
    void push(Route<void> route) => Navigator.of(context).push(route);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        whenAsync(
          stats,
          loading: () => const TileSkeleton(semanticLabel: 'Loading the month'),
          error: (error) => ErrorNote(
            error: error,
            compact: true,
            onRetry: () => ref.invalidate(hostelStatsProvider),
          ),
          data: (s) {
            if (s == null) return const SizedBox.shrink();
            final share = collectedShare(s);
            return StatTile(
              style: StatTileStyle.hero,
              icon: ClayIcons.money,
              label: 'Collected in ${monthNameOnly(period)}',
              value: money(s.feesCollected),
              caption: share == null
                  ? collectionsCaption(s)
                  : 'of ${money(s.feesCollected + s.feesPending)} billed · ${percentLabel(share)}',
              progress: share,
            );
          },
        ),
        const SizedBox(height: Space.sm),
        ListGroup(
          children: [
            ListRow(
              icon: ClayIcons.collectPayment,
              title: 'Who has paid',
              subtitle: s == null || collectedShare(s) == null
                  ? 'This month, resident by resident'
                  : collectionsCaption(s),
              onTap: () {
                ref.read(feeFilterProvider.notifier).set(null);
                ref.read(selectedMonthProvider.notifier).set(period);
                push(WardenFeesScreen.ownerRoute(hostelId));
              },
            ),
            ListRow(
              key: const Key('owner-online-rent'),
              icon: ClayIcons.routePayment,
              title: 'Online rent',
              subtitle: 'Rent paid in the app',
              onTap: () => push(OnlineRentScreen.route(hostelId)),
            ),
            ListRow(
              icon: ClayIcons.analytics,
              title: 'Money in and out',
              subtitle: 'Today, this month and the last 30 days',
              onTap: () => push(OwnerCashflowScreen.route(hostelId)),
            ),
            ListRow(
              icon: ClayIcons.expense,
              title: 'Expenses month by month',
              subtitle: 'What you spend, beside the months before',
              onTap: () => push(ExpenseStatsScreen.route(hostelId)),
            ),
          ],
        ),
        const SizedBox(height: OwnerRhythm.sectionGap),
      ],
    );
  }
}

class _PaymentRows extends ConsumerStatefulWidget {
  const _PaymentRows({required this.hostelId, required this.page});

  final String hostelId;
  final PagedResult<RecentPayment> page;

  @override
  ConsumerState<_PaymentRows> createState() => _PaymentRowsState();
}

class _PaymentRowsState extends ConsumerState<_PaymentRows> {
  bool _loadingMore = false;
  AppFailure? _loadMoreError;

  /// Older pages are asked for BY TAP, not by scrolling to the bottom.
  ///
  /// The warden's lists auto-load because a warden scrolls a roster looking for one person and
  /// a button in the way is friction. This list is read from the top — "what has come in
  /// lately" — and the tail of it is last year. A deliberate tap also means the failure has
  /// somewhere to live: it lands on the button that caused it, under rows that stay put.
  Future<void> _loadMore() async {
    if (_loadingMore) return;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    final failure =
        await ref.read(recentPaymentsProvider(widget.hostelId).notifier).loadMore();
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      _loadMoreError = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final items = widget.page.items;
    // A qualifier on figures this list already has, so it is taken as `.value ?? empty`: in
    // flight, or failed outright, the list draws exactly as it always did. See
    // [hostelRefundsProvider]. Not narrowed to a month — this list walks backwards through
    // months as it pages.
    final refunds =
        ref.watch(hostelRefundsProvider(StatsQuery(hostelId: widget.hostelId))).value ??
            RefundIndex.empty;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: OwnerRhythm.pagePadding,
      children: [
        _Month(hostelId: widget.hostelId),
        const SectionHeader(title: 'Recent payments', size: SectionHeaderSize.card),
        const SizedBox(height: Space.xxs),
        Text(
          "Newest first. Each row is one tenant's month.",
          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: OwnerRhythm.headingGap),
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: Space.sm),
          _PaymentCard(
            payment: items[i],
            refunds: refunds.forMonth(items[i].studentId, items[i].periodMonth),
          ),
        ],
        if (widget.page.hasMore) ...[
          const SizedBox(height: Space.md),
          if (_loadMoreError != null) ...[
            ErrorNote(error: _loadMoreError!, onRetry: _loadMore, compact: true),
            const SizedBox(height: Space.xs),
          ],
          OutlinedButton(
            onPressed: _loadingMore ? null : _loadMore,
            child: Text(_loadingMore ? 'Loading…' : 'Show older payments'),
          ),
        ],
      ],
    );
  }
}

/// One resident's month: what came in, against what was owed, and who took it.
class _PaymentCard extends StatelessWidget {
  const _PaymentCard({required this.payment, this.refunds = const []});

  final RecentPayment payment;

  /// This resident's refunds for this month, from `public.rent_refunds`. Empty for very
  /// nearly every row, and empty draws nothing.
  final List<RefundInfo> refunds;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final settled = payment.balance <= 0;
    // Green for a month that is square, amber for one still short. Nothing else on this row is
    // coloured: the figure is the fact, the colour is only whether it finished the job.
    final tone = settled ? StatusTone.success : StatusTone.warning;

    return FlatSurface(
      borderRadius: Radii.rSurface,
      padding: const EdgeInsets.all(Space.md),
      // The refund is spoken immediately after the figure it qualifies, not appended at the
      // end. "Paid ₹8,500 for August, ₹2,000 of it refunded" is one claim; the same words in
      // the other order are two, and the listener has already filed the first before the
      // second arrives.
      semanticLabel: '${payment.fullName} paid ${money(payment.amountPaid)} '
          'for ${monthLabel(payment.periodMonth)}'
          '${refunds.map((r) => ', ${money(r.amount)} '
              '${r.isSettled ? 'refunded' : 'refund pending'}').join()}'
          '${settled ? '' : ', ${money(payment.balance)} still outstanding'}.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InitialsDisc(name: payment.fullName),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      payment.fullName,
                      style: t.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: Space.hair),
                    Text(
                      _placement(payment),
                      style:
                          t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.xs),
              // The status word is the trigger's own (app.fee_status_compute), so this row and
              // the warden's collections screen cannot disagree about the same month.
              ListRowAmount(
                amount: money(payment.amountPaid),
                status: payment.status.label,
                tone: tone,
                amountTone: tone,
              ),
            ],
          ),
          const SizedBox(height: Space.sm),
          Divider(color: t.dividerTheme.color, height: Strokes.hairline),
          const SizedBox(height: Space.sm),
          // ═══ WHAT AN OWNER READS THIS LIST FOR IS INCOME ═══
          //
          // Every other row here is money the hostel kept. A refunded month that showed only
          // its figure and a status word would be counted, by the person reading, as revenue
          // it is not — and this is the screen where that mistake compounds, because it is the
          // one an owner scrolls to answer "what did we take last month".
          //
          // So it is stated ABOVE the facts, not filed among them: a strip across the card
          // rather than another labelled value, because a fact that changes what the headline
          // figure MEANS cannot sit in the same visual rank as the room number.
          if (refunds.isNotEmpty) ...[
            _RefundStrip(refunds: refunds),
            const SizedBox(height: Space.sm),
          ],
          _Fact(label: 'Rent for', value: monthLabel(payment.periodMonth)),
          if (!settled)
            _Fact(label: 'Still outstanding', value: money(payment.balance)),
          _Fact(
            label: 'Received',
            value: payment.paidOn == null
                // Only reachable on a row whose date was cleared by a correction; the RPC
                // already excludes months that received nothing.
                ? 'No date recorded'
                : '${dayLabel(payment.paidOn!)}'
                    '${payment.mode == null ? '' : ' · ${payment.mode!.label}'}',
          ),
          _Fact(label: 'Recorded by', value: _recorder(payment)),
          if (payment.notes != null && payment.notes!.trim().isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            Text(
              payment.notes!.trim(),
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }

  static String _placement(RecentPayment payment) {
    if (payment.roomNumber == null) return 'No room assigned';
    if (payment.bedNumber == null) return 'Room ${payment.roomNumber}';
    return 'Room ${payment.roomNumber} · Bed ${payment.bedNumber}';
  }

  /// Who took the money.
  ///
  /// `recorded_by` is null only when the server posted an online payment. A recorder whose name is
  /// missing is said out loud: an empty line would read as "nobody took this money".
  ///
  /// The role is appended when the server sent one: "Priya Nair (Warden)" and "Priya Nair
  /// (Owner)" are different answers to "who has been taking cash".
  static String _recorder(RecentPayment payment) {
    if (payment.recordedBy == null) return 'Paid online';
    final name = payment.recordedByName?.trim();
    if (name == null || name.isEmpty) return 'No staff account on record';
    final role = payment.recordedByRole;
    if (role == null || role.isEmpty) return name;
    return '$name (${_roleLabel(role)})';
  }

  /// The wire value as a word. Deliberately not a lookup into `UserRole` — the data layer keeps
  /// this as the string Postgres sent (see [RecentPayment.recordedByRole]), and a role this
  /// build does not know about should print as itself rather than disappear.
  static String _roleLabel(String wire) => switch (wire) {
        'owner' => 'Owner',
        'manager' => 'Manager',
        'warden' => 'Warden',
        'super_admin' => 'Apnivaas',
        _ => wire,
      };
}

/// "₹2,000 of this went back on 12 Sep" — across the card, above the facts.
///
/// TONED [ApnivaasColors.info], which is the one colour on this card that is not the settled /
/// short pairing. That is deliberate and it is the same decision taken on the resident's rent
/// card (see [RefundNote] in features/student/widgets/rent.dart): a refund is a fact, not a
/// fault — nobody did anything wrong — so it may not wear `error`, and it must not wear the
/// amber that already means "still owing" or the green that already means "collected". `info`
/// is a canonical token with measured ratios in both themes and no new pairing enters the
/// palette for it; `test/theme_contrast_test.dart` measures what this widget actually paints.
///
/// EVERY VALUE IS A COLUMN. The figure is `amount_paise` and the date is `processed_at` (or
/// `created_at` while an instruction is still pending); a refund whose day the server did not
/// send prints without one rather than with a guess.
///
/// SETTLED AND PENDING READ DIFFERENTLY, because an owner counting last month's income needs
/// "this money has gone" and "this money is about to go" to be two different lines.
class _RefundStrip extends StatelessWidget {
  const _RefundStrip({required this.refunds});

  /// One month's refunds. One line each — two refunds are two facts, and their total is a
  /// figure no column in this schema holds.
  final List<RefundInfo> refunds;

  /// The verb carries the status: only a PROCESSED refund has reduced the figure above it.
  static String _line(RefundInfo r) {
    final amount = money(r.amount);
    final on = r.on;
    if (!r.isSettled) {
      return on == null
          ? '$amount of this is being refunded'
          : '$amount of this is being refunded — requested ${dayLabel(on)}';
    }
    return on == null
        ? '$amount of this was refunded'
        : '$amount of this was refunded on ${dayLabel(on)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final accent = context.tones.resolve(ApnivaasColors.info);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: Space.xs,
      ),
      decoration: BoxDecoration(
        color: context.tones.chipFill(accent),
        borderRadius: Radii.rControl,
        border: Border.all(color: context.tones.chipBorder(accent), width: Strokes.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.assignment_return_rounded, size: IconSize.sm, color: accent),
          const SizedBox(width: Space.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final r in refunds)
                  Text(
                    _line(r),
                    // bodySmall is 12px, which is the tightest case the chip contract covers:
                    // the fill is a 10% tint of this very tone, so the text sits on a ground
                    // made of itself. Measured 4.90:1 dark / 5.31:1 light — see ApnivaasSemantics
                    // and the refund group in test/theme_contrast_test.dart.
                    style: t.textTheme.bodySmall?.copyWith(color: accent),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.xxs / 2),
      // Both halves flex, the 6:5 split used everywhere a labelled value appears in this app —
      // an unbounded value column wraps one character per line at 320dp and 1.3x text.
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 6,
            child: Text(
              label,
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            flex: 5,
            child: Text(value, style: t.textTheme.bodyMedium, textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }
}

/// The list's own shape before the first page lands.
class _PaymentsSkeleton extends StatelessWidget {
  const _PaymentsSkeleton();

  @override
  Widget build(BuildContext context) =>
      const ListSkeleton(rows: 4, semanticLabel: 'Loading payments');
}
