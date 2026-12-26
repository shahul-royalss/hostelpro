library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/perf/tab_warmer.dart';
import '../../data/providers.dart';
import '../../shared/clay/clay_icons.dart';
import 'owner_dashboard_screen.dart';
import 'owner_payments_screen.dart';
import 'owner_pg_list_screen.dart';
import 'owner_providers.dart';
import 'owner_students_screen.dart';
import 'staff/staff_providers.dart';
import '../../shared/motion/tab_swap.dart';

/// The owner's four tabs, one subject each: Home (who waits for an answer, and complaints, tasks
/// and notices, which have no tab), Money, People (residents and staff) and Property (rooms, the
/// public page and the plan of each PG). The account is behind the photo in every header.
///
/// The bar itself is drawn by features/shell/role_shell.dart from [ownerTabs]; this file supplies
/// the labels, the clay art and the bodies.
enum OwnerTab {
  home('Home', ClayIcons.navHome),
  money('Money', ClayIcons.navMoney),
  people('People', ClayIcons.navPeople),
  property('Property', ClayIcons.navProperty);

  const OwnerTab(this.label, this.icon);

  /// One word, sentence case, under the tab's art.
  final String label;

  /// The tab's [ClayIcons] path.
  final String icon;
}

/// The bar's tabs, in order.
const ownerTabs = OwnerTab.values;

/// How many destinations the owner's bar draws.
const ownerTabCount = 4;

/// Which tab the owner is on. Keyed on the user id like the PG switcher, so a different person
/// signing in on this phone starts on Home.
class OwnerTabIndex extends Notifier<int> {
  @override
  int build() {
    ref.watch(sessionProvider.select((s) => s?.userId));
    return 0;
  }

  void select(int index) => state = index.clamp(0, ownerTabCount - 1);
}

final ownerTabProvider = NotifierProvider<OwnerTabIndex, int>(OwnerTabIndex.new);

/// The body for one tab, or null for a tab slot nothing has claimed.
/// The shell supplies the "not built yet" placeholder for those, so this file cannot pretend
/// to cover them.
Widget? ownerTabScreen(int index) => switch (index) {
  0 => const OwnerDashboardScreen(),
  1 => const OwnerPaymentsScreen(),
  2 => const OwnerStudentsScreen(),
  3 => const OwnerPgListScreen(),
  _ => null,
};

/// Hosts the owner's tab bodies for the shell, and keeps every one of them warm.
///
/// Wired in `_RoleShellState._body` as one line, the same shape as StudentSection:
///
///     if (widget.role == UserRole.owner) {
///       return OwnerSection(tabIndex: index, placeholder: ...);
///     }
///
/// TWO JOBS, BOTH IN SERVICE OF THE SAME CONTRACT — a tab tap must never show a skeleton once
/// the shell has been up for a moment (the performance contract in core/perf/tab_warmer.dart):
///
///  1. WARM-UP. `initState` starts a [TabWarmer] over the tabs the owner has not tapped yet,
///     in the bar's order, staggered so Home's own first-paint requests — stats, notices, the
///     hostel list, all dispatched during its build — win the network. Each warmer is
///     `ref.read(provider.future)` on the exact provider the tab's screen watches, under the
///     same RLS, so warming cannot widen a read. Every warmed provider calls `holdForSession`,
///     so the fetched value stays for the shell's lifetime.
///
///  2. KEEPING VISITED TABS BUILT. An [IndexedStack] over the tabs actually visited (the
///     StudentSection pattern): nothing builds before it is asked for, nothing is torn down on
///     the way out, and scroll positions survive the round trip. Unbuilt tabs get the shell's
///     placeholder only while selected and a [SizedBox.shrink] otherwise.
class OwnerSection extends ConsumerStatefulWidget {
  const OwnerSection({super.key, required this.tabIndex, required this.placeholder});

  /// Which tab the shell's bar is on.
  final int tabIndex;

  /// What to draw for a tab slot nothing has built yet. The copy belongs to role_shell.dart,
  /// which knows the tab's label; this widget only knows where to put it.
  final WidgetBuilder placeholder;

  @override
  ConsumerState<OwnerSection> createState() => _OwnerSectionState();
}

class _OwnerSectionState extends ConsumerState<OwnerSection> {
  final _visited = <int>{};
  TabWarmer? _warmer;

  @override
  void initState() {
    super.initState();
    // Home is NOT in this list: it is the first thing built, so its own requests are already on
    // the wire before the first warmer fires. Order:
    //  1. Money — one page of rpc_recent_payments.
    //  2. People — the roster's first page.
    //  3. Property — every owned PG's per-card stats. The active PG's stats are already in
    //     flight from Home; reading the same provider joins that request rather than
    //     repeating it.
    //  4. Staff, behind People — rarely opened, so it warms last, but "rarely" is exactly when
    //     it is opened in a hurry.
    _warmer = TabWarmer([_warmPayments, _warmStudents, _warmPgCards, _warmStaff])..start();
  }

  @override
  void dispose() {
    _warmer?.cancel();
    super.dispose();
  }

  /// The PG the owner screens are on, waiting for the owned list if the default has not
  /// resolved yet. Errors (including a dispose mid-await) surface to the TabWarmer, which
  /// swallows them — that tab simply cold-loads, which is today's behaviour.
  Future<String?> _activeHostelId() async {
    final current = ref.read(activeHostelIdProvider);
    if (current != null) return current;
    // Resolving the owned list is what resolves the default choice.
    await ref.read(myHostelsProvider.future);
    return ref.read(activeHostelIdProvider);
  }

  Future<void> _warmPgCards() async {
    final owned = await ref.read(myHostelsProvider.future);
    final period = ref.read(currentPeriodMonthProvider);
    // One rpc_hostel_stats per PG — the same deliberate ceiling the Property tab itself has
    // (see OwnerPgListScreen: a handful of PGs, each answer cached by its own provider).
    await Future.wait([
      for (final h in owned)
        ref.read(hostelStatsProvider(StatsQuery(hostelId: h.id, periodMonth: period)).future),
    ]);
  }

  /// The roster's FIRST page only, with no search term — the same StudentQuery the screen
  /// builds when it opens cold. A term-scoped warm would be a different family key and would
  /// warm a cache the screen never reads.
  Future<void> _warmStudents() async {
    final hostelId = await _activeHostelId();
    if (hostelId == null) return;
    await ref.read(studentsProvider(StudentQuery(hostelId: hostelId)).future);
  }

  Future<void> _warmPayments() async {
    final hostelId = await _activeHostelId();
    if (hostelId == null) return;
    await ref.read(recentPaymentsProvider(hostelId).future);
  }

  Future<void> _warmStaff() async {
    final hostelId = await _activeHostelId();
    if (hostelId == null) return;
    await ref.read(ownerStaffProvider(hostelId).future);
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.tabIndex.clamp(0, ownerTabCount - 1);
    _visited.add(index);
    // The bar animated its own indicator and the page it commands did not, which reads as
    // the two being unconnected. TabSwap keeps this ONE IndexedStack — swapping it out for
    // an AnimatedSwitcher would change its key and throw away every tab's scroll position,
    // which is the whole reason an IndexedStack is here. See shared/motion/tab_swap.dart.
    return TabSwap(
      index: index,
      child: IndexedStack(
        index: index,
        children: [for (var i = 0; i < ownerTabCount; i++) _child(context, i, index)],
      ),
    );
  }

  Widget _child(BuildContext context, int i, int selected) {
    final screen = ownerTabScreen(i);
    if (screen == null) {
      // A placeholder holds no state worth keeping, so it is only ever built while selected —
      // and built fresh each time, because its copy shows the selected tab's label.
      return i == selected ? widget.placeholder(context) : const SizedBox.shrink();
    }
    return _visited.contains(i) ? screen : const SizedBox.shrink();
  }
}
