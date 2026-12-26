library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/notify/opened_link.dart';
import '../../core/perf/tab_warmer.dart';
import '../../data/models/payments.dart' show SaHome;
import '../../data/repositories/payments_repository.dart';
import '../../shared/clay/clay.dart';
import '../../shared/motion/tab_swap.dart';
import 'data/sa_providers.dart';
import 'sa_home_screen.dart';
import 'sa_hostels_screen.dart';
import 'sa_money_screen.dart';
import 'sa_more_screen.dart';
import 'sa_requests_screen.dart';
import 'sa_security_screen.dart';

/// The Super Admin's five places: Home, Properties, Money, Requests, More.
///
/// An IndexedStack, so each place keeps its scroll position and its search while another one is
/// open. A place is built the first time it is tapped; the data of the busiest lists is read in the
/// background before that by a [TabWarmer], after Home has had the network to itself.
class SaShell extends ConsumerStatefulWidget {
  const SaShell({super.key});

  @override
  ConsumerState<SaShell> createState() => _SaShellState();
}

class _SaShellState extends ConsumerState<SaShell> {
  final _visited = <int>{SaTabs.home};
  TabWarmer? _warmer;

  @override
  void initState() {
    super.initState();
    _warmer = TabWarmer([
      () => ref.read(saHostelListProvider(const SaHostelQuery()).future),
      () => ref.read(saHostelCountsProvider.future),
    ])..start();
    // A notification that started the app was tapped before this shell existed.
    WidgetsBinding.instance.addPostFrameCallback((_) => _open(ref.read(openedLinkProvider)));
  }

  @override
  void dispose() {
    _warmer?.cancel();
    super.dispose();
  }

  /// Opens the place a notification is about. The links are the website's addresses, also those of
  /// screens that were called something else in earlier versions.
  Future<void> _open(String? link) async {
    if (link == null || !mounted) return;
    ref.read(openedLinkProvider.notifier).done();
    // Closes what is open above the console, but never a dialog that refuses to be closed.
    final navigator = Navigator.of(context);
    for (var i = 0; i < 5 && mounted && !(ModalRoute.of(context)?.isCurrent ?? true); i++) {
      await navigator.maybePop();
    }
    if (!mounted) return;
    final page = Uri.parse(link).pathSegments.elementAtOrNull(1);
    if (page == 'security') {
      ref.read(saTabProvider.notifier).go(SaTabs.more);
      await navigator.push(SaSecurityScreen.route());
      return;
    }
    final (tab, inside) = switch (page) {
      'hostels' || 'create' => (SaTabs.properties, null),
      'payments' => (SaTabs.money, (saMoneyTabProvider, SaMoneyTabs.payments)),
      'subscriptions' => (SaTabs.money, (saMoneyTabProvider, SaMoneyTabs.plans)),
      'signups' => (SaTabs.requests, (saRequestTabProvider, SaRequestTabs.signups)),
      'demo-requests' => (SaTabs.requests, (saRequestTabProvider, SaRequestTabs.demos)),
      'deletions' => (SaTabs.requests, (saRequestTabProvider, SaRequestTabs.deletions)),
      _ => (SaTabs.home, null),
    };
    if (inside != null) ref.read(inside.$1.notifier).go(inside.$2);
    ref.read(saTabProvider.notifier).go(tab);
  }

  static const _places = <Widget>[
    SaHomeScreen(),
    SaHostelsScreen(),
    SaMoneyScreen(),
    SaRequestsScreen(),
    SaMoreScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final index = ref.watch(saTabProvider).clamp(0, SaTabs.count - 1);
    ref.listen(openedLinkProvider, (_, link) => _open(link));
    _visited.add(index);

    return Scaffold(
      body: TabSwap(
        index: index,
        child: IndexedStack(
          index: index,
          children: [
            for (var i = 0; i < SaTabs.count; i++)
              if (_visited.contains(i)) _places[i] else const SizedBox.shrink(),
          ],
        ),
      ),
      bottomNavigationBar: ClayNavBar(
        selectedIndex: index,
        onDestinationSelected: (i) => ref.read(saTabProvider.notifier).go(i),
        destinations: saDestinations(ref.watch(saHomeProvider).value),
      ),
    );
  }
}

/// The bottom bar. A number on a place is what waits there; no number while it is not known.
@visibleForTesting
List<ClayNavDestination> saDestinations(SaHome? h) {
  ClayNavDestination place(String icon, String label, int waiting) => waiting > 0
      ? ClayNavDestination(icon: icon, label: label, badgeCount: waiting, badgeLabel: '$waiting waiting')
      : ClayNavDestination(icon: icon, label: label);
  return [
    const ClayNavDestination(icon: ClayIcons.navHome, label: 'Home'),
    const ClayNavDestination(icon: ClayIcons.navProperty, label: 'Properties'),
    place(ClayIcons.navMoney, 'Money', h == null ? 0 : h.attention + h.toSendOwners),
    place(ClayIcons.navPeople, 'Requests', h == null ? 0 : h.signups + h.demos + h.deletions),
    place(ClayIcons.settings, 'More', h?.alerts ?? 0),
  ];
}
