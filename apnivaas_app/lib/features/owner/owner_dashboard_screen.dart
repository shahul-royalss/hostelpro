import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/models.dart';
import '../../data/providers.dart';
import '../../shared/clay/clay.dart';
import '../../core/i18n/i18n.dart';
import '../auth/verify_email_screen.dart';
import 'notices/owner_notices_screen.dart';
import 'owner_complaints_screen.dart';
import 'owner_format.dart' show countLabel;
import 'owner_insights.dart';
import 'owner_pg_detail_screen.dart';
import 'owner_providers.dart';
import '../warden/checkout/warden_checkouts_screen.dart' show CheckoutRequestsScreen;
import '../../data/people_providers.dart' show pendingJoinCountProvider;
import '../../data/repositories/staff_request_repository.dart' show pendingStaffRequestCountProvider;
import 'payments/online_rent_screen.dart' show SendToNeededEntry, rentWithoutUpi;
import 'plan/plan_billing_screen.dart';
import '../shell/join_requests.dart';
import 'requests/staff_requests.dart';
import 'widgets/checkouts_notice.dart';
import '../../data/repositories/stay_repository.dart' show ownerCheckoutSummaryProvider;
import 'profile/pg_profile_editor_screen.dart';
import 'tasks/owner_tasks_screen.dart';
import 'widgets/owner_header.dart';
import 'widgets/states.dart' show ErrorNote, whenAsync;
import '../common/refresh_all.dart';
import '../common/staff_notices.dart' show NoticesRow;

/// HOME: who is waiting for an answer, and the three things an owner checks every day that have no
/// tab of their own. Rent and money are the Money tab, people and staff the People tab, rooms and
/// the plan the Property tab; none of them is repeated here.
class OwnerDashboardScreen extends ConsumerWidget {
  const OwnerDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hostelId = ref.watch(activeHostelIdProvider);
    final owned = ref.watch(myHostelsProvider);

    // No hostel resolved yet. Which of the three reasons it is matters: still loading, the
    // query failed, or this owner genuinely has no PG on the platform — and the last one is
    // not an error, it is a state the Super Admin has to resolve.
    if (hostelId == null) {
      return switch (owned) {
        AsyncError(:final error) => _FullPage(
          child: ErrorNote(error: error, onRetry: () => ref.invalidate(myHostelsProvider)),
        ),
        AsyncData() => const _FullPage(
          child: EmptyState(
            icon: ClayIcons.rooms,
            title: 'No PG on your account yet',
            body:
                'Apnivaas sets up a PG against your account before it appears here. '
                'Contact your account manager if you were expecting one.',
          ),
        ),
        _ => const _FullPage(
            child: ListSkeleton(rows: 3, semanticLabel: 'Loading'),
          ),
      };
    }

    final period = ref.watch(currentPeriodMonthProvider);
    final statsQuery = StatsQuery(hostelId: hostelId, periodMonth: period);
    final stats = ref.watch(hostelStatsProvider(statsQuery));

    return RefreshIndicator(
      onRefresh: () async {
        // Everything the app holds, not only this screen's figures (round 5).
        refreshEverything(ref);
        refreshOwnerDashboard(ref, hostelId: hostelId, period: period);
        ref.invalidate(ownerCheckoutSummaryProvider);
        try {
          // Hold the spinner until the headline figures are actually back, so letting go does
          // not immediately look finished while the numbers are still the old ones. BOUNDED,
          // because riverpod retries a failed provider on its own: `.future` would not complete
          // until one of those retries succeeded, and the spinner would turn all afternoon.
          await ref.read(hostelStatsProvider(statsQuery).future).timeout(ownerRefreshTimeout);
        } catch (_) {
          // The error is already rendered by the section below; rethrowing here would only
          // turn a handled failure into an unhandled one.
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: OwnerRhythm.pagePadding,
        children: [
          // First: the ask is about this ACCOUNT, not about the PG.
          const VerifyEmailBanner(),
          if (stats.value case final s?) _DeadlineBanner(hostelId: hostelId, stats: s),
          const SectionHeader(title: 'Needs you', size: SectionHeaderSize.card),
          const SizedBox(height: OwnerRhythm.headingGap),
          _NeedsYou(hostelId: hostelId, stats: stats, owned: owned.value ?? const []),
          const SizedBox(height: OwnerRhythm.sectionGap),
          const SectionHeader(title: 'Every day', size: SectionHeaderSize.card),
          const SizedBox(height: OwnerRhythm.headingGap),
          _EveryDay(hostelId: hostelId, stats: stats.value),
        ],
      ),
    );
  }
}

/// Everything that waits for this owner's answer, or one line that says nothing does. The entries
/// draw themselves only while somebody is waiting.
class _NeedsYou extends ConsumerWidget {
  const _NeedsYou({required this.hostelId, required this.stats, required this.owned});

  final String hostelId;
  final AsyncValue<HostelStats?> stats;
  final List<Hostel> owned;

  static const _gap = EdgeInsets.only(bottom: Space.sm);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final checkouts = ref.watch(ownerCheckoutSummaryProvider).value;
    final s = stats.value;
    final noBed = s == null ? 0 : s.activeStudents - s.occupiedBeds;
    final sendTo = [
      for (final h in owned)
        if (rentWithoutUpi(ref, h.id) > 0) h,
    ];
    final clear = noBed <= 0 &&
        sendTo.isEmpty &&
        (checkouts?.pending ?? 0) == 0 &&
        (ref.watch(pendingJoinCountProvider).value ?? 0) == 0 &&
        (ref.watch(pendingStaffRequestCountProvider).value ?? 0) == 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final h in sendTo)
          SendToNeededEntry(
            key: ValueKey('send-to-${h.id}'),
            hostelId: h.id,
            property: owned.length > 1 ? h.name : null,
            padding: _gap,
          ),
        const JoinRequestsEntry(padding: _gap),
        const StaffRequestsEntry(padding: _gap),
        if ((checkouts?.pending ?? 0) > 0) CheckoutsNotice(hostelId: hostelId, padding: _gap),
        if (noBed > 0)
          Padding(
            padding: _gap,
            child: ListRowCard(
              icon: ClayIcons.beds,
              title: '${countLabel(noBed, 'resident')} without a bed',
              subtitle: 'Registered but not placed in a room',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => OwnerPgDetailScreen(hostelId: hostelId)),
              ),
            ),
          ),
        whenAsync(
          stats,
          loading: () => clear
              ? const ListSkeleton(rows: 1, semanticLabel: 'Loading what is waiting')
              : const SizedBox.shrink(),
          error: (error) => ErrorNote(
            error: error,
            onRetry: () => ref.invalidate(hostelStatsProvider),
          ),
          data: (_) => clear
              ? const EmptyState(
                  compact: true,
                  icon: ClayIcons.success,
                  title: 'Nothing is waiting on you',
                  body: 'New requests appear here.',
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

/// Complaints, tasks and notices: one row each, with where it stands now. Writing a notice and
/// giving a task are on their own pages.
class _EveryDay extends ConsumerWidget {
  const _EveryDay({required this.hostelId, required this.stats});

  final String hostelId;

  /// Null while the figures are out or failed; a row then says what it is instead of a count.
  final HostelStats? stats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = stats;
    final checkouts = ref.watch(ownerCheckoutSummaryProvider).value;
    void push(Route<void> route) => Navigator.of(context).push(route);

    return ListGroup(
      children: [
        ListRow(
          icon: ClayIcons.complaint,
          title: 'Complaints',
          subtitle: switch (s?.openComplaints) {
            null => 'What was raised, and what happened since',
            0 => 'None open',
            final n => '$n open',
          },
          onTap: () => push(OwnerComplaintsScreen.route()),
        ),
        ListRow(
          icon: ClayIcons.tasks,
          title: 'Tasks',
          subtitle: switch (s?.pendingTasks) {
            null => 'Jobs for your manager',
            0 => 'Everything is done',
            final n => '$n not done',
          },
          onTap: () => push(OwnerTasksScreen.route()),
        ),
        NoticesRow(
          hostelId: hostelId,
          onTap: () => push(OwnerNoticesScreen.route(hostelId)),
        ),
        // The warden answers these; the owner only sees that somebody waits.
        if ((s?.pendingLeaves ?? 0) > 0)
          ListRow(
            icon: ClayIcons.leave,
            title: 'Leave requests',
            subtitle: '${s!.pendingLeaves} waiting for your warden',
          ),
        // Leaving soon or just left. While somebody waits for an answer it is above instead.
        if (checkouts != null && !checkouts.isEmpty && checkouts.pending == 0)
          ListRow(
            icon: ClayIcons.moveOut,
            title: 'Check-outs',
            subtitle: CheckoutsNotice.summaryLine(checkouts),
            onTap: () => push(CheckoutRequestsScreen.route(hostelId)),
          ),
      ],
    );
  }
}

/// The one gold banner: the plan while it is running out, or the first step of a place nobody
/// lives in yet, which disappears by itself.
class _DeadlineBanner extends ConsumerWidget {
  const _DeadlineBanner({required this.hostelId, required this.stats});
  final String hostelId;
  final HostelStats stats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = subscriptionNotice(stats);
    final Widget banner;
    if (notice != null) {
      banner = ActionBanner(
        title: notice.title,
        message: notice.detail,
        icon: notice.severe ? ClayIcons.security : ClayIcons.calendar,
        actionLabel: 'See your plan',
        actionSemanticLabel: 'Open plan and billing',
        onAction: () => Navigator.of(context).push(PlanBillingScreen.route(hostelId)),
      );
    } else if (stats.totalBeds > 0 && stats.occupiedBeds == 0) {
      final category = ref.watch(workspaceProvider);
      final name = watchActiveHostelName(ref);
      if (name == null) return const SizedBox.shrink();
      banner = ActionBanner(
        title: 'Next: bring people in',
        message: context.tr(
          'Ask them to install Apnivaas, choose {type}, then {role}, and search for {name}. '
          'Their request comes to you here.',
          {
            'type': context.tr(category.label),
            'role': context.tr(category.payer.title),
            'name': name,
          },
        ),
        icon: category.payer.icon,
        actionLabel: 'Add photos',
        actionSemanticLabel: 'Add a logo and photos so they recognise it',
        onAction: () => Navigator.of(context).push(PgProfileEditorScreen.route(hostelId)),
      );
    } else {
      return const SizedBox.shrink();
    }
    return Padding(padding: const EdgeInsets.only(bottom: OwnerRhythm.sectionGap), child: banner);
  }
}

class _FullPage extends StatelessWidget {
  const _FullPage({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    padding: OwnerRhythm.pagePadding,
    children: [child],
  );
}
