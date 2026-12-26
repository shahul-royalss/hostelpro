library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/models.dart';
import '../../data/providers.dart';
import '../../shared/clay/clay.dart';
import 'menu_screen.dart';
import '../auth/verify_email_screen.dart';
import 'room_screen.dart';
import 'student_providers.dart';
import 'widgets/common.dart';
import 'widgets/format.dart' show monthLabel;
import 'widgets/rent.dart';

/// Home answers one question: what do I need to know or do today?
///
/// READS
///   public.students             — own row (`myStudentProvider`), for the hostel id.
///   public.rpc_fee_ledger       — this month's rent, room and bed (`myRentThisMonthProvider`).
///   public.menus                — today's four meals, out of the week the manager writes. Only in
///                                 a PG: nobody cooks for a shop or a rented flat.
///
/// WHAT THIS SCREEN DELIBERATELY DOES NOT READ: `rpc_hostel_stats`. It is SECURITY INVOKER, so
/// a student CAN call it and it does answer — with occupancy, collections and subscription
/// figures computed over only the rows RLS lets them see. Nothing leaks, but the result looks
/// like a hostel dashboard and is nothing of the kind: "3 beds, 1 resident, ₹3,000 collected"
/// is one person's own room and one person's own rent wearing the clothes of a management
/// report. Verified against the live project, as a signed-in resident. Drawing it would be
/// fabricating a statistic out of a real query, which is the harder kind to notice.
///
/// ── THE SHAPE, TOP TO BOTTOM ─────────────────────────────────────────────────────────────
///
/// The rent while it is owed, then today's food and the room: the two things a resident checks
/// that have no tab. Complaints, notices and the record of every month are tabs, so they are not
/// here. The greeting and the building's name are the shell's.
///
/// Every section is a read this screen already made. Nothing below asks the database for
/// anything new; it draws more of what was already in hand.
class StudentHomeScreen extends StatelessWidget {
  const StudentHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ResidentBuilder(builder: (context, ref, me) => _Home(me: me));
  }
}

class _Home extends ConsumerWidget {
  const _Home({required this.me});
  final Student me;

  static const _gutter = EdgeInsets.symmetric(horizontal: Space.md);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final month = ref.watch(currentPeriodMonthProvider);
    final rent = ref.watch(myRentThisMonthProvider);

    return RefreshIndicator(
      onRefresh: () {
        refreshStudentData(ref);
        return awaitStudentRefresh(context, ref);
      },
      child: ListView(
        padding: const EdgeInsets.only(top: Space.md, bottom: Space.xxxl),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          // Draws nothing for the many residents whose login IS their phone number — there is
          // no address on those accounts to prove. It appears only for a resident whose warden
          // collected a real email, which is then that resident's login id.
          const Padding(padding: _gutter, child: VerifyEmailBanner()),

          // The rent card first, always. It is the reason this app gets opened, it carries the
          // screen's one filled button, and nothing may push "still to pay" off the first view.
          //
          // Once it is paid it steps back to one line; the figures and the receipt are in Fees.
          Padding(
            padding: _gutter,
            child: AsyncSection<FeeLedgerRow?>(
              value: rent,
              onRetry: () => ref.invalidate(myRentThisMonthProvider),
              loading: const SkeletonCard(lines: 4),
              builder: (row) => row != null && row.balance <= 0
                  ? ListRowCard(
                      icon: ClayIcons.success,
                      // About this month only: an earlier one can still be open, in Fees.
                      title: row.amountDue > 0 ? 'Rent paid' : 'Nothing to pay',
                      subtitle: row.amountDue > 0
                          ? 'Your rent for ${monthLabel(month)} is paid.'
                          : 'No rent is due for ${monthLabel(month)}.',
                    )
                  : RentCard(periodMonth: month, row: row, brief: true),
            ),
          ),

          const SizedBox(height: Space.xl),
          Padding(padding: _gutter, child: _Today(me: me, room: rent.value)),
        ],
      ),
    );
  }
}

/// Today's food and the room, as two rows. A row whose read is out or failed still opens its page,
/// and says what is there instead of a figure it does not have.
class _Today extends ConsumerWidget {
  const _Today({required this.me, required this.room});

  final Student me;

  /// The rent row, which is also where the room and bed come from.
  final FeeLedgerRow? room;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final category = ref.watch(workspaceProvider);
    final number = room?.roomNumber;
    final bed = room?.bedNumber;
    void open(String title, Widget child) => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => StudentPushPage(title: title, child: child),
        ));

    if (!category.isPg) {
      // A flat or a shop has nobody to share it with, so there is no page behind the row.
      return number == null
          ? const SizedBox.shrink()
          : ListRowCard(icon: category.unitIcon, title: number, subtitle: category.myUnit);
    }

    // ONE MEAL, NOT FOUR: the one the clock says is next. The week is one tap away.
    final now = DateTime.now();
    final next = _nextMeal(now);
    final menu = ref.watch(weeklyMenuProvider(me.hostelId)).value;
    final dishes = menu?.entryFor(MenuDay.of(now), next)?.items.trim() ?? '';

    return ListGroup(
      children: [
        ListRow(
          icon: ClayIcons.food,
          title: menu == null ? "Today's food" : next.label,
          subtitle: menu == null ? "The week's menu" : (dishes.isEmpty ? 'Not set yet' : dishes),
          onTap: () => open('Mess menu', const StudentMenuScreen()),
        ),
        ListRow(
          icon: category.unitIcon,
          title: number == null
              ? category.myUnit
              : 'Room $number${bed == null ? '' : ' · Bed $bed'}',
          subtitle: 'Your room and roommates',
          onTap: () => open(category.myUnit, const StudentRoomScreen()),
        ),
      ],
    );
  }
}

/// The meal a resident is most likely asking about, by the clock.
///
/// Boundaries are the ones a PG actually runs to rather than clean quarters of the day: after
/// breakfast has been served you want lunch, and from late afternoon onward the only question
/// is dinner. Past dinner it rolls to breakfast, which is correct — at 11pm the next meal IS
/// tomorrow's breakfast, and the menu screen is where a resident goes to see the rest.
Meal _nextMeal(DateTime now) {
  final h = now.hour;
  if (h < 9) return Meal.breakfast;
  if (h < 14) return Meal.lunch;
  if (h < 17) return Meal.snacks;
  return Meal.dinner;
}
