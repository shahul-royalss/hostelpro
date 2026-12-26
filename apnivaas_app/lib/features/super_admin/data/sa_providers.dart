library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/perf/session_keep_alive.dart';
import '../../../data/models/models.dart';
import '../../../data/providers.dart';
import '../../../data/repositories/payments_repository.dart' show propertyRoutesProvider, saHomeProvider;
import 'sa_models.dart';
import 'sa_repository.dart';

/// Providers for the platform console.
///
/// HAND-WRITTEN, matching lib/data/providers.dart — no codegen, nothing to regenerate. Two
/// things the shared file already exposes are used from there and NOT redeclared:
/// `saStatsProvider` (public.rpc_sa_dashboard) and `hostelStatsProvider`
/// (public.rpc_hostel_stats, which is `security invoker` and therefore returns any hostel to a
/// Super Admin because `hostels_select` admits them). `saHostelsProvider` in that file is the
/// unfiltered list; the console needs a searchable one, so [saHostelListProvider] supersedes it
/// here rather than the shared one growing a query object only one role uses.

final saRepositoryProvider = Provider<SaRepository>(
  (ref) => SaRepository(ref.watch(supabaseClientProvider)),
);

/// The two calls that change something, TYPED BY THE INTERFACE rather than by the class.
///
/// Everything else here is a read, and a screen that reads is tested by overriding the provider
/// holding the answer. These two are not: one mints a credential that exists exactly once, the
/// other is the only mutation the database permits on an evidence table. Their interesting
/// states are worth holding down in `flutter test`, which needs a fake in this slot. See
/// SaPlatformWrites — and RentDesk, which is in this shape for the same reason.
final saPlatformWritesProvider = Provider<SaPlatformWrites>(
  (ref) => ref.watch(saRepositoryProvider),
);

/// The property screen's controls, typed by the interface for the same reason as above.
final saHostelControlsProvider = Provider<SaHostelControls>(
  (ref) => ref.watch(saRepositoryProvider),
);

// ─────────────────────────────────────────────────────────────────────────────
// HOSTEL CONTROLS
// ─────────────────────────────────────────────────────────────────────────────

/// The changes a Super Admin can make from one hostel's screen.
enum SaHostelAction { resetPassword, changeEmail, suspend, reactivate, grantAccess, cancelPlan, rename }

/// Which control, if any, is in flight for one hostel. Null when idle.
///
/// A PROVIDER RATHER THAN A `_busy` FIELD ON EACH DIALOG, for two reasons. One flag for the
/// whole hostel means a second change cannot start while the first is still on the wire — a
/// rename racing a suspension would each audit and notify the owner out of order. And the
/// refresh that follows success belongs to the hostel, not to the sheet that asked for it: a
/// sheet dragged shut mid-request is gone, and the lists would otherwise keep the old name.
final saHostelActionProvider = NotifierProvider.autoDispose
    .family<SaHostelActionNotifier, SaHostelAction?, String>(SaHostelActionNotifier.new);

class SaHostelActionNotifier extends Notifier<SaHostelAction?> {
  SaHostelActionNotifier(this.hostelId);
  final String hostelId;

  @override
  SaHostelAction? build() => null;

  /// Refreshes nothing: a new password changes nothing this console draws.
  Future<IssuedCredentials> resetOwnerPassword() => _run(
        SaHostelAction.resetPassword,
        (c) => c.resetOwnerPassword(hostelId),
        (_) {},
      );

  Future<OwnerEmailOutcome> setOwnerEmail(String email) => _run(
        SaHostelAction.changeEmail,
        (c) => c.setOwnerEmail(hostelId, email),
        (outcome) {
          if (outcome is! OwnerEmailChanged) return;
          _refreshHostel();
          // The create wizard's owner picker shows the address too.
          ref.invalidate(saOwnersProvider);
        },
      );

  Future<HostelStatus> setStatus(HostelStatus status) => _run(
        status == HostelStatus.suspended ? SaHostelAction.suspend : SaHostelAction.reactivate,
        (c) => c.setHostelStatus(hostelId, status),
        (_) => _refreshHostel(stats: true),
      );

  Future<String> grantAccess(DateTime end) => _run(
    SaHostelAction.grantAccess, (c) => c.grantAccess(hostelId, end),
    (_) { _refreshHostel(stats: true); ref.invalidate(saSubscriptionHistoryProvider(hostelId)); },
  );

  Future<int> cancelPlan(String reason) => _run(
        SaHostelAction.cancelPlan,
        (c) => c.cancelSubscription(hostelId, reason),
        (_) {
          _refreshHostel(stats: true);
          ref.invalidate(saSubscriptionHistoryProvider(hostelId));
        },
      );

  Future<String> rename(String name) => _run(
        SaHostelAction.rename,
        (c) => c.renameHostel(hostelId, name),
        (_) => _refreshHostel(),
      );

  /// The detail row, every list the hostel appears in (all filters — its name, owner and state
  /// are searched and filtered on), and public.hostels, which carries both name and status.
  void _refreshHostel({bool stats = false}) {
    ref.invalidate(saHostelProvider(hostelId));
    ref.invalidate(saHostelListProvider);
    ref.invalidate(saHostelsProvider);
    ref.invalidate(hostelProvider(hostelId));
    ref.invalidate(saHostelCountsProvider);
    if (stats) {
      ref.invalidate(saStatsProvider);
      ref.invalidate(saHomeProvider);
      // A suspended property leaves the list of rent routes.
      ref.invalidate(propertyRoutesProvider);
    }
  }

  Future<T> _run<T>(
    SaHostelAction action,
    Future<T> Function(SaHostelControls controls) body,
    void Function(T result) onSuccess,
  ) async {
    // Set before the first await, so a second tap in the same frame already sees it.
    if (state != null) {
      throw const ConflictFailure(
        'Another change to this property is still being saved. Wait for it to finish.',
      );
    }
    // Held for the length of the request: the screen can be left mid-flight, and the refresh
    // on success still has to happen.
    final link = ref.keepAlive();
    state = action;
    try {
      final result = await body(ref.read(saHostelControlsProvider));
      if (ref.mounted) onSuccess(result);
      return result;
    } finally {
      if (ref.mounted) state = null;
      link.close();
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// NAVIGATION
// ─────────────────────────────────────────────────────────────────────────────

/// The five places in the bottom bar, by index. SaShell draws them in this order.
abstract final class SaTabs {
  static const home = 0;
  static const properties = 1;
  static const money = 2;
  static const requests = 3;
  static const more = 4;
  static const count = 5;
}

abstract final class SaMoneyTabs {
  static const payments = 0;
  static const toSend = 1;
  static const sent = 2;
  static const plans = 3;
}

abstract final class SaRequestTabs {
  static const signups = 0;
  static const demos = 1;
  static const deletions = 2;
}

/// Which place, or which tab inside a place, is open.
///
/// Providers and not local state, because a row on Home opens exactly the list it counted, and so
/// does the link of a notification.
class SaTab extends Notifier<int> {
  @override
  int build() {
    // Back to the first one when somebody else signs in.
    ref.watch(sessionProvider.select((s) => s?.userId));
    return 0;
  }

  void go(int index) => state = index;
}

final saTabProvider = NotifierProvider<SaTab, int>(SaTab.new);
final saMoneyTabProvider = NotifierProvider<SaTab, int>(SaTab.new);
final saRequestTabProvider = NotifierProvider<SaTab, int>(SaTab.new);

/// Which payments the Money list shows: `all`, `attention` or `waiting`.
class SaPaymentsView extends Notifier<String> {
  @override
  String build() {
    ref.watch(sessionProvider.select((s) => s?.userId));
    return 'all';
  }

  void set(String view) => state = view;
}

final saPaymentsViewProvider = NotifierProvider<SaPaymentsView, String>(SaPaymentsView.new);

// ─────────────────────────────────────────────────────────────────────────────
// PROPERTIES
// ─────────────────────────────────────────────────────────────────────────────

/// The states a property is listed under. [ending] and [ended] are counted by `sa_home` with the
/// same rule, so a number on Home and the list it opens agree.
enum SaPropertyFilter {
  all('All'),
  active('Active'),
  ending('Plan ending'),
  ended('Plan ended'),
  readOnly('Read-only'),
  suspended('Suspended');

  const SaPropertyFilter(this.label);
  final String label;

  /// A plan "ends soon" from this many days before its last day.
  static const soon = 14;

  bool matches(HostelStatus status, int? daysLeft) {
    final over = daysLeft == null || daysLeft < 0;
    final suspended = status == HostelStatus.suspended;
    return switch (this) {
      all => true,
      active => status == HostelStatus.active && !over,
      ending => !suspended && !over && daysLeft <= soon,
      ended => !suspended && over,
      readOnly => !suspended && (over || status == HostelStatus.readonly),
      SaPropertyFilter.suspended => suspended,
    };
  }
}

/// Which properties to list. Value equality, so two identical searches share one request.
final class SaHostelQuery {
  const SaHostelQuery({this.search, this.filter = SaPropertyFilter.all, this.category});

  /// Matched by Postgres against property name, owner name, owner email and address.
  final String? search;
  final String? category;
  final SaPropertyFilter filter;

  bool get isFiltered => (search ?? '').trim().isNotEmpty || filter != SaPropertyFilter.all || category != null;

  @override
  bool operator ==(Object other) =>
      other is SaHostelQuery && other.search == search && other.category == category && other.filter == filter;

  @override
  int get hashCode => Object.hash(search, filter, category);
}

/// One list's live query: Properties and Money, Plans each have their own.
class SaHostelFilter extends Notifier<SaHostelQuery> {
  @override
  SaHostelQuery build() {
    // Reset when somebody else signs in: a typed search can hold an owner's name or email.
    ref.watch(sessionProvider.select((s) => s?.userId));
    return const SaHostelQuery();
  }

  void search(String? text) {
    final trimmed = (text ?? '').trim();
    state = SaHostelQuery(search: trimmed.isEmpty ? null : trimmed, filter: state.filter, category: state.category);
  }

  void show(SaPropertyFilter filter) =>
      state = SaHostelQuery(search: state.search, filter: filter, category: state.category);

  void category(String? value) =>
      state = SaHostelQuery(search: state.search, filter: state.filter, category: value);

  void clear() => state = const SaHostelQuery();
}

final saHostelFilterProvider =
    NotifierProvider<SaHostelFilter, SaHostelQuery>(SaHostelFilter.new);
final saPlanFilterProvider =
    NotifierProvider<SaHostelFilter, SaHostelQuery>(SaHostelFilter.new);

/// How many properties each filter lists.
final saHostelCountsProvider = FutureProvider.autoDispose<Map<SaPropertyFilter, int>>((ref) {
  holdForSession(ref);
  return ref.watch(saRepositoryProvider).propertyCounts();
});

/// Managers and wardens who work in one property now.
final saHostelStaffProvider =
    FutureProvider.autoDispose.family<List<SaStaff>, String>((ref, hostelId) {
  return ref.watch(saRepositoryProvider).staff(hostelId);
});

/// Hostels across the platform, paginated and filtered server-side. public.rpc_sa_hostels.
///
/// EMPTY DOES NOT MEAN "NO HOSTELS". The function ends in `where app.is_super_admin()`, so any
/// other role gets zero rows instead of a refusal — see SaRepository. The screen distinguishes
/// the two by whether [saStatsProvider] also came back null.
final saHostelListProvider = AsyncNotifierProvider.autoDispose
    .family<SaHostelListNotifier, PagedResult<SaHostelRow>, SaHostelQuery>(
  SaHostelListNotifier.new,
);

class SaHostelListNotifier extends PagedNotifier<SaHostelRow> {
  SaHostelListNotifier(this.query);
  final SaHostelQuery query;

  /// The lifetime policy at the top of lib/data/providers.dart, applied to this family.
  ///
  /// The filters are few and are held for the session, so a revisit shows at once. A live search is
  /// not: every distinct string is its own family member, so results die with their screen.
  @override
  bool get holdWhileSignedIn => (query.search ?? '').trim().isEmpty;

  @override
  Future<PagedResult<SaHostelRow>> fetchPage(int page) =>
      ref.read(saRepositoryProvider).hostels(
            page: page,
            search: query.search,
            category: query.category,
            filter: query.filter,
          );
}

/// One hostel's summary row, for the detail screen. public.rpc_sa_hostels.
final saHostelProvider =
    FutureProvider.autoDispose.family<SaHostelRow?, String>((ref, hostelId) {
  return ref.watch(saRepositoryProvider).hostel(hostelId);
});

/// Every paid period for one hostel, newest first. public.subscriptions.
final saSubscriptionHistoryProvider =
    FutureProvider.autoDispose.family<List<SubscriptionRecord>, String>((ref, hostelId) {
  return ref.watch(saRepositoryProvider).subscriptionHistory(hostelId);
});

// ─────────────────────────────────────────────────────────────────────────────
// OWNERS
// ─────────────────────────────────────────────────────────────────────────────

/// Owner accounts and how many hostels each holds. public.users + public.hostels.
///
/// SESSION-HELD, NOT PLAIN: the wizard reads it on step one and the review step reads the
/// picked row again three steps later, and refetching between them would let the summary panel
/// disagree with what was chosen — holdForSession keeps that guarantee for as long as the
/// admin is signed in. It used to be a never-disposed FutureProvider, which kept the same
/// promise but also kept every owner's name and email cached PAST sign-out; the hold gives the
/// wizard the identical in-session behaviour and drops the list with the session. Invalidated
/// after a successful create, which is the only thing that changes it from inside this app.
final saOwnersProvider = FutureProvider.autoDispose<List<SaOwnerOption>>((ref) {
  holdForSession(ref);
  return ref.watch(saRepositoryProvider).owners();
});

// ─────────────────────────────────────────────────────────────────────────────
// SECURITY CONSOLE
// ─────────────────────────────────────────────────────────────────────────────

/// Which alerts the console is showing.
enum AlertFilter {
  open('To check'),
  all('All');

  const AlertFilter(this.label);
  final String label;

  bool get openOnly => this == AlertFilter.open;
}

class SaAlertFilter extends Notifier<AlertFilter> {
  @override
  AlertFilter build() {
    // Reset on user change — same reasoning as SaHostelFilter.
    ref.watch(sessionProvider.select((s) => s?.userId));
    return AlertFilter.open;
  }
  void set(AlertFilter value) => state = value;
}

final saAlertFilterProvider =
    NotifierProvider<SaAlertFilter, AlertFilter>(SaAlertFilter.new);

/// Alerts raised by app.detect_suspicious_activity(), newest first. public.security_alerts.
///
/// A NOTIFIER RATHER THAN A FutureProvider, because acknowledging one has to change the row in
/// place. Re-fetching the whole console after each tap would reorder nothing but would flash the
/// list, lose the scroll position, and — with the filter on "Unacknowledged" — make the row the
/// admin just read vanish before they had finished reading it. See [SaAlertsNotifier.acknowledge].
final saAlertsProvider = AsyncNotifierProvider.autoDispose
    .family<SaAlertsNotifier, List<SecurityAlert>, bool>(SaAlertsNotifier.new);

class SaAlertsNotifier extends AsyncNotifier<List<SecurityAlert>> {
  SaAlertsNotifier(this.openOnly);

  /// True for the "Unacknowledged" filter — the server does the filtering, so the two tabs are
  /// two queries rather than one query and a client-side hide.
  final bool openOnly;

  @override
  Future<List<SecurityAlert>> build() {
    // Session-held (two family members at most — openOnly is a bool), so the console the
    // TabWarmer warmed at sign-in is still warm when the Security tab is finally tapped, and
    // an acknowledge-then-revisit renders the stamped list instantly instead of refetching
    // from blank. Dropped outright on sign-out.
    holdForSession(ref);
    return fetch();
  }

  /// The one read, apart from [build] so a test can substitute rows while the lifetime logic
  /// above still runs for real.
  Future<List<SecurityAlert>> fetch() =>
      ref.read(saRepositoryProvider).securityAlerts(openOnly: openOnly);

  /// Marks one alert as seen and stamps the row locally.
  ///
  /// THE ROW IS UPDATED, NOT REMOVED, even under the "Unacknowledged" filter. The alert stays on
  /// screen wearing its new "Acknowledged" state until the console is refreshed — an entry that
  /// disappears the instant it is touched is how a Super Admin loses the one detail they were
  /// about to write down, and the acknowledgement is already durable on the server by then.
  ///
  /// Returns null on success, or the failure to show without disturbing the list. A refusal here
  /// is not hypothetical: ack_security_alert() raises 42501 for anyone who is neither the Super
  /// Admin nor the owner of the alert's hostel.
  Future<AppFailure?> acknowledge(int alertId, String byUserId) async {
    final current = state.value;
    // NOT `return null`. Null is this method's word for "it worked", and returning it without
    // having written anything is how a tap on Acknowledge came back silent and unchanged: the
    // card cleared its spinner, showed no message, and the alert stayed open. There are no rows
    // to stamp because the list is not loaded, which is a state worth saying out loud.
    if (current == null) {
      return const UnexpectedFailure(
        'The alert list is not loaded, so nothing was marked. Pull to refresh and try again.',
      );
    }
    try {
      await ref.read(saPlatformWritesProvider).acknowledgeAlert(alertId);
      state = AsyncData([
        for (final alert in current)
          if (alert.id == alertId && alert.isOpen) alert.acknowledgedNow(byUserId) else alert,
      ]);
      // Home counts open alerts and has just gone stale by one.
      ref.invalidate(saHomeProvider);
      return null;
    } catch (error) {
      return AppFailure.from(error);
    }
  }

  void refresh() => ref.invalidateSelf();
}
