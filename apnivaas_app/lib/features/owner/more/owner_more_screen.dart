library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/providers.dart' show workspaceProvider;
import '../../../shared/clay/clay.dart';
import '../../../shared/finance/expense_stats_screen.dart';
import '../../shell/staff_profile_sheet.dart';
import '../notices/owner_notices_screen.dart';
import '../owner_complaints_screen.dart';
import '../owner_providers.dart';
import '../payments/online_rent_screen.dart';
import '../plan/plan_billing_screen.dart';
import '../profile/pg_profile_editor_screen.dart';
import '../staff/owner_staff_screen.dart';
import '../tasks/owner_tasks_screen.dart';
import '../widgets/owner_header.dart';

/// THE OWNER'S FIFTH TAB: everything that is not a daily question, grouped by what it is about.
///
/// It became a menu on 2026-09-12, when Tasks arrived beside Staff accounts. It now also holds
/// the noticeboard and the complaints — reachable from Home as well, but a menu is where an owner
/// looks when they have forgotten where something lives — and the account itself. The rooms are
/// not here: they are the whole of the Property tab, one tap to the left. Booking a call with
/// Apnivaas is on the plan page, where the question that needs one comes up.
///
/// ONE ROW PER DESTINATION, EACH SAYING WHAT IS BEHIND IT. A menu of bare nouns makes somebody
/// tap three things to find the one they meant; the second line is what stops that — and it is
/// kept short enough to stay whole at large text, because a line that ends in "…" says nothing.
///
/// The shell draws the forest header ("More") above it.
class OwnerMoreScreen extends ConsumerWidget {
  const OwnerMoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Null while the owner's hostel list is in flight, and for an owner with no PG at all. The
    // destinations that are about one PG are disabled until there is one; the others handle it
    // themselves — each says which PG it is about.
    final hostelId = ref.watch(activeHostelIdProvider);
    final category = ref.watch(workspaceProvider);
    void push(Route<void> route) => Navigator.of(context).push(route);

    return ListView(
      padding: OwnerRhythm.pagePadding,
      children: [
        const _Group(title: 'Your team'),
        ListGroup(
          children: [
            ListRow(
              icon: ClayIcons.team,
              title: 'Staff accounts',
              subtitle: 'Managers and wardens, each with their own login',
              onTap: () =>
                  push(MaterialPageRoute<void>(builder: (_) => const OwnerStaffScreen())),
            ),
            ListRow(
              icon: ClayIcons.tasks,
              title: 'Tasks',
              subtitle: 'Jobs for your manager, with a due date and a status',
              onTap: () => push(OwnerTasksScreen.route()),
            ),
          ],
        ),
        const SizedBox(height: OwnerRhythm.sectionGap),
        const _Group(title: 'Money'),
        ListGroup(
          children: [
            ListRow(
              key: const Key('owner-online-rent'),
              icon: ClayIcons.routePayment,
              title: 'Online rent',
              subtitle: 'Rent paid in the app, and where it is sent',
              onTap: hostelId == null ? null : () => push(OnlineRentScreen.route(hostelId)),
              showChevron: hostelId != null,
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
        _Group(title: category.place),
        ListGroup(
          children: [
            ListRow(
              icon: ClayIcons.announcement,
              title: 'Notices',
              subtitle: 'Everything you have posted',
              onTap: hostelId == null ? null : () => push(OwnerNoticesScreen.route(hostelId)),
              showChevron: hostelId != null,
            ),
            ListRow(
              icon: ClayIcons.complaint,
              title: 'Complaints',
              subtitle: 'What was raised, and what happened since',
              onTap: () => push(OwnerComplaintsScreen.route()),
            ),
            ListRow(
              icon: ClayIcons.reviews,
              title: category.isPg ? 'PG profile' : 'Public page',
              subtitle: 'Logo, photos and reviews people see before they ask to join',
              onTap: hostelId == null ? null : () => push(PgProfileEditorScreen.route(hostelId)),
              showChevron: hostelId != null,
            ),
          ],
        ),
        const SizedBox(height: OwnerRhythm.sectionGap),
        const _Group(title: 'Account'),
        ListGroup(
          children: [
            ListRow(
              icon: ClayIcons.invoice,
              title: 'Plan & billing',
              subtitle: 'Your current plan and expiry date',
              onTap: hostelId == null ? null : () => push(PlanBillingScreen.route(hostelId)),
              showChevron: hostelId != null,
            ),
            ListRow(
              icon: ClayIcons.security,
              title: 'Your account',
              subtitle: 'Two-factor, password and sign out',
              onTap: () => showStaffProfile(context),
            ),
          ],
        ),
      ],
    );
  }
}

/// A group's heading, with the rhythm under it every owner page uses.
class _Group extends StatelessWidget {
  const _Group({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: OwnerRhythm.headingGap),
        child: SectionHeader(title: title, size: SectionHeaderSize.card),
      );
}
