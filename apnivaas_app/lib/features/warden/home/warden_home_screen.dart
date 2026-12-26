library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models/models.dart';
import '../../../data/providers.dart';
import '../../owner/owner_format.dart' show firstName, greetingFor;
import '../../../data/repositories/stay_repository.dart';
import '../../../data/people_providers.dart' show pendingJoinCountProvider;
import '../checkout/warden_checkouts_screen.dart';
import '../../../shared/clay/clay.dart';
import '../../auth/verify_email_screen.dart';
import '../../common/refresh.dart';
import '../../common/staff_hostel_switcher.dart';
import '../../common/staff_notices.dart' show NoticesRow;
import '../../shell/staff_profile_sheet.dart';
import '../../shell/join_requests.dart';
import '../../../shared/person_avatar.dart';
import '../actions/assign_bed_sheet.dart';
import '../data/warden_models.dart';
import '../data/warden_providers.dart';
import '../notices/warden_notices_screen.dart';
import '../widgets/warden_ui.dart';
import 'desk_sheets.dart';
import 'rent_needed.dart';
import '../../../data/repositories/tenant_admin_repository.dart' show rentlessResidentsProvider;
import '../../common/refresh_all.dart';

/// HOME: who is waiting for this warden, then the two things of the day that have no tab, the
/// visitors and the notices. Residents, rooms, payments and complaints are tabs; the bar carries
/// their counts, so nothing of them is repeated here.
class WardenHomeScreen extends ConsumerWidget {
  const WardenHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hostelId = ref.watch(currentHostelIdProvider);

    if (hostelId == null) {
      return const Column(
        children: [
          _HomeHeader(hostelId: null),
          Expanded(
            child: EmptyState(
              icon: ClayIcons.navProperty,
              title: 'No hostel on this account',
              body: 'Ask the owner to give you access to a PG. Until then there is nothing to '
                  'show.',
            ),
          ),
        ],
      );
    }

    final month = ref.watch(currentPeriodMonthProvider);
    // The same family key the collections screen uses for the current month, so opening that
    // tab reuses this fetch instead of making a second one.
    final stats = ref.watch(hostelStatsProvider(
      StatsQuery(hostelId: hostelId, periodMonth: month),
    ));
    final visitors = ref.watch(visitorsOnSiteProvider(hostelId));

    return Column(
      children: [
        // A fixed object the page passes under, not the first row of the scroll view: a
        // greeting that scrolls off the forest lands in the theme's ink on whatever is under it.
        _HomeHeader(hostelId: hostelId),
        Expanded(
          child: _Body(hostelId: hostelId, month: month, stats: stats, visitors: visitors),
        ),
      ],
    );
  }
}

/// The forest header: the greeting over the PG's name, as on every role's home, the account at
/// the leading edge, the noticeboard at the trailing one, and the resident search under them all.
class _HomeHeader extends ConsumerWidget {
  const _HomeHeader({required this.hostelId});

  final String? hostelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = hostelId;
    final pg = id == null ? null : ref.watch(hostelProvider(id)).value?.name;

    return AppHeader(
      greeting:
          '${greetingFor(DateTime.now())}, ${firstName(ref.watch(sessionProvider)?.fullName)}',
      title: pg ?? 'Apnivaas',
      // Profile, "Change photo", two-factor, Switch PG, change password and sign out.
      leading: MyHeaderAvatar(onTap: () => showStaffProfile(context)),
    );
  }
}

/// The scrolling half of the screen.
class _Body extends ConsumerWidget {
  const _Body({
    required this.hostelId,
    required this.month,
    required this.stats,
    required this.visitors,
  });

  final String hostelId;
  final String month;
  final AsyncValue<HostelStats?> stats;
  final AsyncValue<List<VisitorLog>> visitors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = stats.value;

    return RefreshIndicator(
      // The reads are thrown away together; the WAIT is on the one this screen is named for.
      // Bounded and spoken, because the figures already drawn stay through a failed reload — so
      // without this a pull that did not work looked exactly like a pull that did. See
      // features/common/refresh.dart.
      onRefresh: () {
        final stats = hostelStatsProvider(StatsQuery(
          hostelId: hostelId,
          periodMonth: ref.read(currentPeriodMonthProvider),
        ));
        // Everything the app holds, not only this screen's figures (round 5).
        refreshEverything(ref);
        ref.invalidate(hostelStatsProvider);
        ref.invalidate(visitorsOnSiteProvider(hostelId));
        ref.invalidate(pendingLeavesProvider(hostelId));
        ref.invalidate(roomOccupancyProvider(hostelId));
        // So a PG the owner has just given this warden access to brings the Switch PG control
        // with it on a pull, rather than only after the next sign-in.
        ref.invalidate(myStaffHostelsProvider);
        ref.invalidate(rentlessResidentsProvider);
        return settleRefresh(context, () => ref.read(stats.future));
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: Space.lg, bottom: Space.huge),
        children: [
          // First, and above the PG: an unproved address is this warden's own, and the one
          // thing on the screen about the ACCOUNT rather than the building.
          const _Gutter(child: VerifyEmailBanner()),
          // Which PG every figure below belongs to — and the Switch PG control, for a warden
          // with two or more.
          _Gutter(child: StaffHostelBar(hostelId: hostelId)),
          if (loaded != null && loaded.subscriptionState != SubscriptionState.active)
            _Gutter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: Space.lg),
                child: _SubscriptionBanner(stats: loaded),
              ),
            ),
          const _Gutter(child: SectionHeader(title: 'Needs you', size: SectionHeaderSize.card)),
          _Gutter(top: Space.sm, child: _NeedsYou(hostelId: hostelId, stats: stats)),
          const _Gutter(top: Space.xl, child: SectionHeader(title: 'Every day', size: SectionHeaderSize.card)),
          _Gutter(top: Space.sm, child: _EveryDay(hostelId: hostelId, stats: loaded, visitors: visitors)),
        ],
      ),
    );
  }
}

/// A section of the page, held off the screen edge.
class _Gutter extends StatelessWidget {
  const _Gutter({required this.child, this.top = 0});
  final Widget child;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(Space.md, top, Space.md, 0),
        child: child,
      );
}

/// Everything that waits for this warden, or one line that says nothing does. Unpaid rent and
/// complaints are not here: they are tabs, and the bar carries their counts.
class _NeedsYou extends ConsumerWidget {
  const _NeedsYou({required this.hostelId, required this.stats});

  final String hostelId;
  final AsyncValue<HostelStats?> stats;

  static const _gap = EdgeInsets.only(bottom: Space.sm);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = stats.value;
    final leaves = s?.pendingLeaves ?? 0;
    final noBed = s == null ? 0 : s.activeStudents - s.occupiedBeds;
    final isPg = ref.watch(workspaceProvider).isPg;
    final clear = leaves == 0 &&
        noBed <= 0 &&
        (ref.watch(pendingJoinCountProvider).value ?? 0) == 0 &&
        (ref.watch(pendingCheckoutCountProvider) ?? 0) == 0 &&
        !(ref.watch(rentlessResidentsProvider).value ?? const []).any((r) => r.hostelId == hostelId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const JoinRequestsEntry(padding: _gap),
        RentNeededEntry(hostelId: hostelId, padding: _gap),
        if (noBed > 0)
          Padding(
            padding: _gap,
            child: ListRowCard(
              icon: ClayIcons.beds,
              title: isPg ? 'Assign bed' : 'Assign place',
              subtitle: '${countOf(noBed, 'resident')} without a bed',
              trailing: CountBadge(count: noBed, semanticLabel: '$noBed without a bed'),
              onTap: () => showPlaceResidentSheet(context, ref, hostelId: hostelId),
            ),
          ),
        if (leaves > 0)
          Padding(
            padding: _gap,
            child: ListRowCard(
              icon: ClayIcons.leave,
              title: 'Leave requests',
              subtitle: 'Waiting for your decision',
              trailing: CountBadge(count: leaves, semanticLabel: '$leaves waiting'),
              onTap: () => showLeavesSheet(context, hostelId: hostelId),
            ),
          ),
        const CheckoutRequestsEntry(padding: _gap),
        if (stats.hasError && !stats.hasValue)
          FailureState(error: stats.error!, onRetry: () => ref.invalidate(hostelStatsProvider))
        else if (clear)
          stats.hasValue
              ? const EmptyState(
                  compact: true,
                  icon: ClayIcons.success,
                  title: 'Nothing is waiting on you',
                  body: 'New requests appear here.',
                )
              : const ListSkeleton(rows: 1, semanticLabel: 'Loading what is waiting'),
      ],
    );
  }
}

/// The two things of the day that have no tab: who is visiting, and what the owner posted.
class _EveryDay extends ConsumerWidget {
  const _EveryDay({required this.hostelId, required this.stats, required this.visitors});

  final String hostelId;
  final HostelStats? stats;
  final AsyncValue<List<VisitorLog>> visitors;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // ON SITE is not TODAY: somebody who left at noon was logged today and is not inside.
    final inside = visitors.value?.length;
    final today = stats?.visitorsToday;
    return ListGroup(
      children: [
        if (ref.watch(workspaceProvider).isPg)
          ListRow(
            icon: ClayIcons.visitor,
            title: 'Visitors',
            subtitle: inside == null || today == null
                ? 'Who comes in and goes out'
                : '$inside inside now · $today logged today',
            onTap: () => showVisitorsSheet(context, hostelId: hostelId),
          ),
        NoticesRow(
          hostelId: hostelId,
          onTap: () => Navigator.of(context).push(WardenNoticesScreen.route(hostelId)),
        ),
      ],
    );
  }
}

/// Says the subscription is in trouble BEFORE a write fails.
///
/// Hard rule §4.4: once a subscription expires, Postgres refuses every write for the hostel
/// with 42501. A warden who has typed a whole registration form and then been refused has lost
/// the work and learned nothing; a banner at the top of the home screen is the difference
/// between a policy and an ambush. It does not disable anything — the server is still the one
/// deciding — and it carries no button, because renewing is the owner's call, not a control in
/// this app.
class _SubscriptionBanner extends StatelessWidget {
  const _SubscriptionBanner({required this.stats});
  final HostelStats stats;

  @override
  Widget build(BuildContext context) {
    final expired = stats.subscriptionState == SubscriptionState.expired;
    final days = stats.subscriptionDaysLeft;

    // The screen's one gold task banner: it is the deadline on this PG.
    return ActionBanner(
      icon: expired ? ClayIcons.security : ClayIcons.calendar,
      title: expired ? 'This hostel is read-only' : 'Subscription ending',
      message: expired
          // days_left is returned unclamped, so a negative number is days EXPIRED and is
          // reported as such rather than rounded up to zero.
          ? 'The subscription lapsed${days != null && days < 0 ? ' ${-days} days ago' : ''}. '
              'Registrations, payments and complaint updates will be refused until '
              'the owner renews it.'
          : 'Renewal is due${days != null ? ' in $days days' : ' soon'}. '
              'Everything keeps working until then.',
    );
  }
}
