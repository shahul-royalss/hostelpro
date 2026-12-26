// Widget tests for the owner dashboard.
//
// WHAT THESE ARE FOR. The unit tests in owner_test.dart prove the sentences are right; these
// prove they reach the screen. Between the two sits everything a compiler cannot see — a
// provider read that never resolves, a card that throws on an empty list, a loading state that
// replaces the page with a spinner, an error that offers a retry button for a permission
// refusal. Each of those looks fine in an analyzer and is the first thing a user hits.
//
// No network: every provider the screen reads is overridden with a fixed value, which is
// exactly what lib/data/providers.dart was shaped for.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/auth/auth_controller.dart';
import 'package:mobile/core/auth/session.dart';
import 'package:mobile/data/models/models.dart';
import 'package:mobile/data/models/workspace_category.dart';
import 'package:mobile/data/people_providers.dart' show pendingJoinCountProvider;
import 'package:mobile/data/providers.dart';
import 'package:mobile/features/owner/owner_dashboard_screen.dart';
import 'package:mobile/features/owner/owner_providers.dart';
import 'package:mobile/features/shell/role_shell.dart';
import 'package:mobile/shared/clay/clay.dart';

const _period = '2026-08';
const _hostelId = 'h-sunrise';

final _session = const ApnivaasSession(
  userId: 'owner-1',
  role: UserRole.owner,
  fullName: 'Ananya Rao',
  status: 'active',
  mustChangePassword: false,
  hostelId: _hostelId,
);

final _sunrise = Hostel(
  id: _hostelId,
  name: 'Sunrise Residency',
  ownerUserId: 'owner-1',
  totalFloors: 3,
  totalRooms: 12,
  bedsPerRoomDefault: 3,
  status: HostelStatus.active,
  createdAt: DateTime.utc(2026, 3, 1),
  updatedAt: DateTime.utc(2026, 3, 1),
);

HostelStats _stats({
  int totalBeds = 36,
  int occupiedBeds = 12,
  int activeStudents = 12,
  int openComplaints = 3,
  double feesCollected = 50200,
  double feesPending = 33800,
  int studentsPaid = 6,
  int studentsUnpaid = 6,
  int pendingLeaves = 0,
  int pendingTasks = 1,
  double revenueMonth = 45200,
  double expensesMonth = 50400,
  SubscriptionState subscriptionState = SubscriptionState.active,
  int? subscriptionDaysLeft = 300,
}) {
  return HostelStats(
    totalBeds: totalBeds,
    occupiedBeds: occupiedBeds,
    activeStudents: activeStudents,
    openComplaints: openComplaints,
    feesCollected: feesCollected,
    feesPending: feesPending,
    studentsPaid: studentsPaid,
    studentsUnpaid: studentsUnpaid,
    pendingLeaves: pendingLeaves,
    visitorsToday: 0,
    pendingTasks: pendingTasks,
    revenueToday: 0,
    expensesToday: 0,
    revenueMonth: revenueMonth,
    expensesMonth: expensesMonth,
    subscriptionState: subscriptionState,
    subscriptionDaysLeft: subscriptionDaysLeft,
  );
}

final _window = FinanceRangeQuery(
  hostelId: _hostelId,
  from: DateTime(2026, 7, 26),
  to: DateTime(2026, 8, 24),
);

List<FinanceDay> _series() => [
  for (var i = 0; i < 30; i++)
    FinanceDay(
      day: DateTime(2026, 7, 26 + i),
      revenue: i.isEven ? 1500 : 0,
      expense: i % 3 == 0 ? 900 : 0,
    ),
];

/// Everything the dashboard reads, pinned to a fixed value.
///
/// Returned inline rather than as a typed variable: riverpod 3 does not export the `Override`
/// type, so the list has to be inferred at the point it is handed to [ProviderScope].
Future<void> _pumpDashboard(
  WidgetTester tester, {
  HostelStats? stats,
  Object? statsError,
  bool statsPending = false,
  List<Hostel> owned = const [],
  bool throughShell = false,
  int joinRequests = 0,
  WorkspaceCategory category = WorkspaceCategory.pgHostel,
}) async {
  // A phone-sized surface only builds what fits on it, and a ListView does not build what is
  // off screen — so a 600pt window would make "the section below the chart is missing" and
  // "the section below the chart is broken" look identical. The dashboard is one scroll on a
  // real phone; here it is given room to render in one frame.
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWithValue(_session),
        workspaceProvider.overrideWithValue(category),
        pendingJoinCountProvider.overrideWith((ref) => joinRequests),
        currentHostelIdProvider.overrideWithValue(_hostelId),
        currentPeriodMonthProvider.overrideWithValue(_period),
        myHostelsProvider.overrideWith((ref) => owned.isEmpty ? [_sunrise] : owned),
        ownerFinanceWindowProvider.overrideWithValue(_window),
        hostelStatsProvider.overrideWith((ref, query) {
          // Future.error, not a synchronous throw: riverpod 3 swallows a sync throw from an
          // override and leaves the provider loading forever, which would test nothing.
          if (statsError != null) return Future<HostelStats?>.error(statsError);
          if (statsPending) return Completer<HostelStats?>().future;
          return stats ?? _stats();
        }),
        dailyFinanceProvider.overrideWith((ref, query) => _series()),
      ],
      child: MaterialApp(
        // The stock theme: the layout under test does not depend on the typeface or the
        // palette — only on the scale's slot names, which the stock theme also has.
        home: throughShell
            ? const RoleShell(role: UserRole.owner)
            : const Scaffold(body: OwnerDashboardScreen()),
      ),
    ),
  );
  // Never pumpAndSettle here: the skeletons pulse forever by design, so a settle would hang
  // the moment one of them is on screen.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// A frame and a beat — long enough for a sheet or a tab switch to land, without settling.
Future<void> _beat(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

void main() {
  testWidgets('home greets the owner and leaves the money to the Money tab', (tester) async {
    await _pumpDashboard(tester, throughShell: true);

    // Not asserted against a fixed greeting: "Good morning" depends on the clock the test
    // happens to run under. The greeting and the PG are the forest header's.
    expect(find.textContaining('Ananya'), findsOneWidget);
    expect(find.text('Sunrise Residency'), findsOneWidget);
    expect(find.textContaining('₹'), findsNothing);
    expect(find.text('Beds filled'), findsNothing);
  });

  testWidgets('a first load is a skeleton of the real layout, not a spinner', (tester) async {
    await _pumpDashboard(tester, statsPending: true, throughShell: true);

    // The brief's line, under test: no full-screen spinner. The page keeps its shape and fills
    // in, so nothing jumps when the numbers land.
    expect(find.byType(SkeletonPulse), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // The greeting is not behind the query, so it is readable immediately — and so are the
    // rows, which open screens that load their own data.
    expect(find.textContaining('Ananya'), findsOneWidget);
    expect(find.text('Complaints'), findsOneWidget);
  });

  testWidgets('complaints, tasks and notices are one row each, with where they stand', (tester) async {
    await _pumpDashboard(tester);

    expect(find.text('Every day'), findsOneWidget);
    expect(find.text('Complaints'), findsOneWidget);
    expect(find.text('3 open'), findsOneWidget);
    expect(find.text('Tasks'), findsOneWidget);
    expect(find.text('1 not done'), findsOneWidget);
    expect(find.text('Notices'), findsOneWidget);
    // pending_leaves is zero for this hostel, so it is absent rather than shown as "0".
    expect(find.text('Leave requests'), findsNothing);
  });

  testWidgets('a clear morning gets a real empty state, not a row of zeroes', (tester) async {
    await _pumpDashboard(
      tester,
      stats: _stats(
        openComplaints: 0,
        pendingTasks: 0,
        studentsUnpaid: 0,
        studentsPaid: 12,
        feesPending: 0,
        feesCollected: 84000,
        occupiedBeds: 12,
        activeStudents: 12,
      ),
    );

    expect(find.text('Nothing is waiting on you'), findsOneWidget);
    expect(find.text('None open'), findsOneWidget);
    expect(find.text('Everything is done'), findsOneWidget);
  });

  testWidgets('somebody waiting for an answer comes first', (tester) async {
    await _pumpDashboard(tester, joinRequests: 2);

    expect(find.text('2 people are waiting for your answer'), findsOneWidget);
    expect(find.text('Nothing is waiting on you'), findsNothing);
    expect(tester.getTopLeft(find.text('Join requests')).dy,
        lessThan(tester.getTopLeft(find.text('Every day')).dy));
  });

  testWidgets('a new place is shown how its first person gets in, until somebody has',
      (tester) async {
    final empty = _stats(
      studentsPaid: 0,
      studentsUnpaid: 0,
      feesCollected: 0,
      feesPending: 0,
      occupiedBeds: 0,
      activeStudents: 0,
    );
    await _pumpDashboard(tester, stats: empty);
    expect(find.text('Next: bring people in'), findsOneWidget);
    expect(find.textContaining('choose PG & Hostel, then Tenant, and search for'), findsOneWidget);
    expect(find.text('Add photos'), findsOneWidget);

    // A shop owner reads their own words, not a PG's.
    await tester.pumpWidget(const SizedBox());
    await _pumpDashboard(tester, stats: empty, category: WorkspaceCategory.shops);
    expect(find.textContaining('choose Shops & Offices, then Shopkeeper'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _pumpDashboard(tester);
    expect(find.text('Next: bring people in'), findsNothing);
  });

  testWidgets('a lapsed subscription is stated, and offers no button it cannot honour', (
    tester,
  ) async {
    await _pumpDashboard(
      tester,
      stats: _stats(subscriptionState: SubscriptionState.expired, subscriptionDaysLeft: -3),
    );

    expect(find.text('Subscription expired 3 days ago'), findsOneWidget);
    expect(find.textContaining('read-only'), findsOneWidget);
    // Renewal is a Super Admin write. A "Renew" button here would be a dead end.
    expect(find.widgetWithText(FilledButton, 'Renew'), findsNothing);
    expect(find.text('See your plan'), findsOneWidget);
    // It stops everything else on the page from working, so it comes first.
    expect(tester.getTopLeft(find.text('Subscription expired 3 days ago')).dy,
        lessThan(tester.getTopLeft(find.text('Needs you')).dy));
  });

  testWidgets('being offline says so, and offers the retry that could actually work', (
    tester,
  ) async {
    await _pumpDashboard(tester, statsError: const OfflineFailure('no route to host'));

    expect(find.text('No connection'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Try again'), findsOneWidget);
  });

  testWidgets('a refusal by row-level security offers no retry', (tester) async {
    await _pumpDashboard(tester, statsError: const AccessDeniedFailure('rls said no'));

    expect(find.text('Not your PG'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Try again'), findsNothing);
  });

  testWidgets('an owner with one PG gets a line of text, not a menu of one', (tester) async {
    await _pumpDashboard(tester, throughShell: true);
    expect(find.text('Sunrise Residency'), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
  });

  // Two pumps of two different ProviderScopes in one test would NOT re-run the overridden
  // providers — riverpod keeps the elements it already created — so the second case gets its
  // own test rather than a second pumpWidget.
  testWidgets('an owner with several PGs gets a switcher', (tester) async {
    final second = Hostel(
      id: 'h-moon',
      name: 'Moonlight Stay',
      ownerUserId: 'owner-1',
      totalFloors: 2,
      totalRooms: 8,
      bedsPerRoomDefault: 2,
      status: HostelStatus.active,
      createdAt: DateTime.utc(2026, 4, 1),
      updatedAt: DateTime.utc(2026, 4, 1),
    );
    await _pumpDashboard(tester, owned: [_sunrise, second], throughShell: true);
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsOneWidget);

    await tester.tap(find.text('Sunrise Residency'));
    await _beat(tester);
    expect(find.text('Your PGs'), findsOneWidget);
    expect(find.text('Moonlight Stay'), findsOneWidget);
  });

  testWidgets("the shell puts the dashboard behind the owner's first tab", (tester) async {
    // The one line features/shell/role_shell.dart needs from this feature. Without it the
    // screens below are unreachable, which no analyzer would ever mention.
    await _pumpDashboard(tester, throughShell: true);

    expect(find.text('Needs you'), findsOneWidget);
    expect(find.text('This screen is not built yet.'), findsNothing);
    // The bar is the clay one, Home first.
    expect(find.byType(ClayNavBar), findsOneWidget);
    expect(
      find.descendant(of: find.byType(ClayNavBar), matching: find.text('Home')),
      findsOneWidget,
    );
  });
}
