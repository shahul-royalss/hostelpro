import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile/core/auth/auth_controller.dart';
import 'package:mobile/core/auth/session.dart';
import 'package:mobile/core/version/app_release.dart';
import 'package:mobile/core/version/release_check.dart';
import 'package:mobile/data/device/apps_launcher.dart';
import 'package:mobile/data/models/models.dart';
import 'package:mobile/data/models/payments.dart';
import 'package:mobile/data/models/people.dart';
import 'package:mobile/data/people_providers.dart';
import 'package:mobile/data/providers.dart';
import 'package:mobile/data/repositories/payments_repository.dart';
import 'package:mobile/data/repositories/people_repository.dart';
import 'package:mobile/features/super_admin/data/sa_models.dart';
import 'package:mobile/features/super_admin/data/sa_providers.dart';
import 'package:mobile/features/super_admin/data/sa_repository.dart' show SaPlatformWrites;
import 'package:mobile/features/super_admin/data/sa_round3.dart';

/// A Super Admin console without a server. Every list can be set; every write is in [calls], and
/// [refuse] makes the next ones fail.
class SaFake {
  final calls = <String>[];
  Object? refuse;

  /// Makes every read fail, or never answer.
  Object? broken;
  bool silent = false;

  Map<String, Object> homeRow = {
    'payments_attention': 1, 'to_send_paise': 2450000, 'to_send_owners': 2, 'signups_waiting': 3,
    'demo_requests_open': 1, 'deletions_waiting': 1, 'plans_ending': 2, 'plans_ended': 1,
    'security_alerts_open': 1, 'rent_month_paise': 18650000, 'properties_active': 11, 'properties_total': 12,
    'owners': 9, 'tenants': 418, 'plan_income_month': 14997,
  };

  PaySetup connection = const PaySetup(
    keysSet: true, live: true, works: true, webhook: 'https://example.supabase.co/functions/v1/pay-webhook',
  );
  Map overview = {
    'attention': 1, 'waiting': 0, 'month_paise': 18650000, 'routes_ready': 11, 'properties': 12,
    'to_send_paise': 2450000, 'to_send_owners': 2, 'in_bank_paise': 1800000, 'collect_for_all': true,
  };

  List<Map> payments = [
    {'txn_id': 'AP1', 'purpose': 'rent', 'hostel_name': 'Green View PG', 'owner_name': 'Ramesh Kumar', 'payer_name': 'Asha Rao', 'period_month': '2026-12', 'amount_paise': 800000, 'state': 'captured', 'posted': false, 'needs_admin': true, 'route': 'platform', 'captured_at': '2026-12-26T09:20:00Z', 'cf_payment_id': '5114920000', 'note': 'The tenant had already paid this month at the desk.'},
    {'txn_id': 'AP2', 'purpose': 'rent', 'hostel_name': 'Lake Side Boys Hostel', 'owner_name': 'Meena Iyer', 'payer_name': 'Kiran S', 'period_month': '2026-12', 'amount_paise': 650000, 'state': 'captured', 'posted': true, 'route': 'platform', 'captured_at': '2026-12-25T07:00:00Z'},
    {'txn_id': 'AP3', 'purpose': 'plan', 'plan_id': 'Growth', 'hostel_name': 'Sunrise Residency', 'owner_name': 'Farhan Ali', 'payer_name': 'Farhan Ali', 'amount_paise': 499900, 'state': 'captured', 'posted': true, 'captured_at': '2026-12-24T07:00:00Z'},
    {'txn_id': 'AP4', 'purpose': 'rent', 'hostel_name': 'Green View PG', 'owner_name': 'Ramesh Kumar', 'payer_name': 'Divya N', 'period_month': '2026-12', 'amount_paise': 900000, 'state': 'captured', 'posted': true, 'route': 'platform', 'payout_id': 'p1', 'payout_ref': 'UTR635001', 'payout_on': '2026-12-22', 'settled_on': '2026-12-21', 'settled_paise': 882300, 'fee_paise': 17700, 'captured_at': '2026-12-20T07:00:00Z'},
  ];

  List<Map> payables = [
    {
      'hostel_id': 'h1', 'hostel_name': 'Green View PG', 'owner_name': 'Ramesh Kumar', 'owner_phone': '+91 90000 00001',
      'send_to_upi': 'owner@example', 'send_to_name': 'Ramesh Kumar',
      'items': [
        {'txn_id': 'AP5', 'tenant': 'Neha Gupta', 'month': '2026-12', 'amount_paise': 900000, 'settled_on': '2026-12-24'},
        {'txn_id': 'AP6', 'tenant': 'Rahul Verma', 'month': '2026-12', 'amount_paise': 900000, 'settled_on': '2026-12-24'},
      ],
    },
    {
      'hostel_id': 'h2', 'hostel_name': 'Lake Side Boys Hostel', 'owner_name': 'Meena Iyer', 'owner_phone': '+91 90000 00002',
      'items': [
        {'txn_id': 'AP2', 'tenant': 'Kiran S', 'month': '2026-12', 'amount_paise': 650000},
      ],
    },
  ];

  List<Map> payouts = [
    {'id': 'p2', 'hostel_name': 'Sunrise Residency', 'owner_name': 'Farhan Ali', 'amount_paise': 2700000, 'bank_ref': 'UTR635777', 'paid_on': '2026-12-24', 'payments': 3},
    {'id': 'p1', 'hostel_name': 'Green View PG', 'owner_name': 'Ramesh Kumar', 'amount_paise': 900000, 'bank_ref': 'UTR635001', 'paid_on': '2026-12-22', 'received_at': '2026-12-22T14:00:00Z', 'payments': 1},
  ];

  List<Map> routes = [
    {'hostel_id': 'h1', 'hostel_name': 'Green View PG', 'owner_name': 'Ramesh Kumar', 'route': 'platform', 'setting': 'general', 'tenants': 41},
    {'hostel_id': 'h2', 'hostel_name': 'Lake Side Boys Hostel', 'owner_name': 'Meena Iyer', 'route': 'platform', 'setting': 'general', 'tenants': 28},
    {'hostel_id': 'h3', 'hostel_name': 'Sunrise Residency for Working Women', 'owner_name': 'Farhan Ali', 'route': 'owner', 'vendor_id': 'vendor_1', 'setting': 'own setting', 'tenants': 60},
  ];

  HostelStats? month = const HostelStats(
    totalBeds: 48, occupiedBeds: 41, activeStudents: 41, openComplaints: 2, feesCollected: 284000, feesPending: 44000,
    studentsPaid: 36, studentsUnpaid: 5, pendingLeaves: 1, visitorsToday: 0, pendingTasks: 0, revenueToday: 0,
    expensesToday: 0, revenueMonth: 0, expensesMonth: 0, subscriptionState: SubscriptionState.active,
  );

  List<SaHostelRow> places = [
    saPlace('h1', 'Green View PG', 'Ramesh Kumar', days: 121, tenants: 41, beds: 48),
    saPlace('h2', 'Lake Side Boys Hostel', 'Meena Iyer', days: 9, tenants: 28, beds: 40),
    saPlace('h3', 'Sunrise Residency for Working Women', 'Farhan Ali', days: -3, tenants: 60, beds: 64),
    saPlace('h4', 'City Nest', 'Anita Das', days: 40, tenants: 0, beds: 20, status: HostelStatus.suspended),
  ];

  List<SaStaff> staff = [
    (name: 'Suresh Babu', role: 'Manager', phone: '+91 90000 00003'),
    (name: 'Lakshmi P', role: 'Warden', phone: null),
  ];

  List<SubscriptionRecord> history = [
    saPeriod('s2', DateTime(2026, 4, 27), DateTime(2027, 4, 26), 4999),
    saPeriod('s1', DateTime(2026, 4, 12), DateTime(2026, 4, 26), 0, notes: 'Trial'),
  ];

  List<Map<String, dynamic>> signups = [
    {'user_id': 'u2', 'full_name': 'Priya Menon', 'phone': '+91 90000 00005', 'email': 'priya@example.com', 'signup_source': 'self_google', 'signed_up_at': '2026-12-25T10:00:00Z', 'plan_status': 'no_pg', 'demo_id': 'd1', 'demo_slot': '2026-12-29T05:30:00Z', 'demo_status': 'requested'},
    {'user_id': 'u1', 'full_name': 'Arjun Singh', 'phone': '+91 90000 00004', 'signup_source': 'self_email', 'signed_up_at': '2026-12-20T10:00:00Z', 'plan_status': 'no_pg'},
  ];
  int? signupsTotal;

  List<Map<String, dynamic>> demos = [
    {'id': 'd1', 'status': 'requested', 'name': 'Priya Menon', 'owner_name': 'Priya Menon', 'phone': '+91 90000 00005', 'pg_name': 'Palm Grove', 'city': 'Kochi', 'bed_band': '21-50', 'slot_start': '2026-12-29T05:30:00Z', 'created_at': '2026-12-25T10:00:00Z'},
  ];

  List<Map<String, dynamic>> deletions = [
    {'id': 'x1', 'user_id': 'u9', 'full_name': 'Mohan Lal', 'kind': 'self_request', 'role': 'student', 'hostel_name': 'Green View PG', 'reason': 'I moved out', 'at': '2026-12-23T10:00:00Z', 'can_purge': true},
  ];

  List<SecurityAlert> alerts = [
    SecurityAlert(id: 7, at: DateTime.utc(2026, 12, 26, 3, 15), severity: AlertSeverity.high, kind: 'failed_login_burst', summary: 'Nine wrong passwords for one account inside five minutes', details: const {}, ip: '203.0.113.7'),
  ];

  SaStats? stats = const SaStats(totalHostels: 12, totalOwners: 9, totalStudents: 418, activeSubs: 9, expiringSubs: 2, expiredSubs: 1, monthlySubscriptionRevenue: 14997);

  /// Nothing waits anywhere.
  void quiet() {
    homeRow = {
      for (final e in homeRow.entries)
        e.key: switch (e.key) {
          'rent_month_paise' || 'properties_active' || 'properties_total' || 'owners' || 'tenants' || 'plan_income_month' => e.value,
          _ => 0,
        },
    };
    payments = [];
    payables = [];
    payouts = [];
    places = [];
    signups = [];
    demos = [];
    deletions = [];
    alerts = [];
  }

  Future<T> read<T>(T Function() value) async {
    if (silent) await Future<void>.delayed(const Duration(days: 1));
    if (broken case final e?) throw e;
    return value();
  }

  Future<void> did(String what) async {
    calls.add(what);
    if (refuse case final e?) throw e;
  }

  Widget app(Widget child, {List<Object> more = const []}) => ProviderScope(
    retry: (_, _) => null,
    overrides: [
      sessionProvider.overrideWithValue(ApnivaasSession(
        userId: '00000000-0000-0000-0000-0000000000aa',
        role: UserRole.superAdmin,
        fullName: 'Anil Sharma',
        status: 'active',
        mustChangePassword: false,
        email: 'admin@example.com',
        emailVerifiedAt: DateTime.utc(2026),
      )),
      myAvatarPathProvider.overrideWith((_) => null),
      installedBuildProvider.overrideWithValue(const InstalledBuild(versionName: '1.12.0', versionCode: 37)),
      latestReleaseProvider.overrideWith((_) => null),
      playUpdateProvider.overrideWith((_) => PlayUpdate.none),
      appsLauncherProvider.overrideWithValue(_Launcher(this)),
      paymentsRepositoryProvider.overrideWithValue(_Payments(this)),
      peopleApiProvider.overrideWithValue(_People(this)),
      saRound3ApiProvider.overrideWithValue(_Round3(this)),
      saPlatformWritesProvider.overrideWithValue(_Writes(this)),
      saStatsProvider.overrideWith((_) => read(() => stats)),
      saHostelListProvider.overrideWith2((q) => _Places(q, this)),
      saHostelCountsProvider.overrideWith((_) => read(() => {
        for (final f in SaPropertyFilter.values) f: places.where((h) => f.matches(h.hostelStatus, h.daysLeft)).length,
      })),
      saHostelProvider.overrideWith((_, id) => read(() => places.where((h) => h.hostelId == id).firstOrNull)),
      saHostelStaffProvider.overrideWith((_, _) => read(() => staff)),
      saSubscriptionHistoryProvider.overrideWith((_, _) => read(() => history)),
      hostelProvider.overrideWith((_, _) => null),
      hostelStatsProvider.overrideWith((_, _) => read(() => month)),
      saAlertsProvider.overrideWith2((open) => _Alerts(open, this)),
      ...more,
    ].cast(),
    child: child,
  );
}

SubscriptionRecord saPeriod(String id, DateTime from, DateTime to, double amount, {String? notes, DateTime? cancelledAt, String? reason}) =>
    SubscriptionRecord(
      id: id,
      hostelId: 'h1',
      ownerUserId: 'owner-h1',
      startDate: from,
      endDate: to,
      amount: amount,
      status: SubscriptionState.active,
      createdAt: from,
      notes: notes,
      cancelledAt: cancelledAt,
      cancelReason: reason,
    );

SaHostelRow saPlace(
  String id,
  String name,
  String owner, {
  int? days,
  int tenants = 0,
  int beds = 0,
  HostelStatus status = HostelStatus.active,
}) {
  final today = DateTime(2026, 12, 26);
  return SaHostelRow(
    hostelId: id,
    hostelName: name,
    hostelStatus: status,
    ownerId: 'owner-$id',
    ownerName: owner,
    ownerEmail: 'owner.$id@example.com',
    ownerPhone: '+91 90000 00001',
    address: '14, 2nd Cross, Indiranagar, Bengaluru',
    subState: days == null || days < 0
        ? SubscriptionState.expired
        : days <= 15 ? SubscriptionState.expiring : SubscriptionState.active,
    subStart: days == null ? null : DateTime(2026, 4, 27),
    subEnd: days == null ? null : today.add(Duration(days: days)),
    subAmount: days == null ? null : 4999,
    daysLeft: days,
    totalBeds: beds,
    occupiedBeds: tenants,
    activeStudents: tenants,
    openComplaints: 2,
    createdAt: DateTime.utc(2026, 4, 12),
  );
}

/// Opens a place without a tap: with large text a label can be cut or off the screen.
extension SaGo on Element {
  Future<void> goTo(int tab) async =>
      ProviderScope.containerOf(this).read(saTabProvider.notifier).go(tab);
}

class _Places extends SaHostelListNotifier {
  _Places(super.query, this.f);
  final SaFake f;
  @override
  Future<PagedResult<SaHostelRow>> fetchPage(int page) => f.read(() {
    f.calls.add('list ${[query.filter.name, ?query.search, ?query.category].join(' ')}');
    final find = (query.search ?? '').toLowerCase();
    return PagedResult(
      items: [
        for (final h in f.places)
          if (query.filter.matches(h.hostelStatus, h.daysLeft) &&
              '${h.hostelName} ${h.ownerName}'.toLowerCase().contains(find))
            h,
      ],
      page: page,
      pageSize: 20,
      hasMore: false,
    );
  });
}

class _Alerts extends SaAlertsNotifier {
  _Alerts(super.openOnly, this.f);
  final SaFake f;
  @override
  Future<List<SecurityAlert>> fetch() => f.read(() => [for (final a in f.alerts) if (!openOnly || a.isOpen) a]);
}

class _Writes implements SaPlatformWrites {
  _Writes(this.f);
  final SaFake f;
  @override
  Future<void> acknowledgeAlert(int alertId) => f.did('seen $alertId');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Launcher implements AppsLauncher {
  _Launcher(this.f);
  final SaFake f;
  @override
  Future<bool> dial(String phone) async {
    f.calls.add('dial $phone');
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _People implements PeopleApi {
  _People(this.f);
  final SaFake f;
  @override
  Future<List<DemoRequestRow>> demoRequests({String? status}) => f.read(
    () => [for (final r in f.demos) if (status == null || r['status'] == status) DemoRequestRow.fromJson(r)],
  );
  @override
  Future<void> updateDemoRequest(String id, {required String status, String? note}) =>
      f.did(['demo', id, status, if ((note ?? '').isNotEmpty) note].join(' '));
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Round3 implements SaRound3Api {
  _Round3(this.f);
  final SaFake f;
  @override
  Future<SaPage<SaSignup>> signups(SaSignupQuery q) => f.read(() {
    final rows = [
      for (final r in f.signups)
        if (q.planStatus == null || r['plan_status'] == q.planStatus) ?SaSignup.tryParse(r),
    ];
    return SaPage(rows, f.signupsTotal ?? rows.length);
  });
  @override
  Future<SaPage<SaDeletedAccount>> deletedAccounts(SaDeletionQuery q) => f.read(() {
    final rows = [
      for (final r in f.deletions)
        if (q.kind == null || r['kind'] == q.kind) ?SaDeletedAccount.tryParse(r),
    ];
    return SaPage(rows, rows.length);
  });
  @override
  Future<void> purgeAccount(String userId, {required String reason}) => f.did('purge $userId $reason');
}

class _Payments implements PaymentsRepository {
  _Payments(this.f);
  final SaFake f;
  @override
  Future<SaHome> home() => f.read(() => SaHome.fromJson(f.homeRow));
  @override
  Future<PaySetup> setup() => f.read(() => f.connection);
  @override
  Future<PayOverview> overview() => f.read(() => PayOverview.fromJson(f.overview));
  @override
  Future<List<PropertyRoute>> routes() => f.read(() => [for (final r in f.routes) PropertyRoute.fromJson(r)]);
  @override
  Future<List<Payable>> payables() => f.read(() => [for (final r in f.payables) Payable.fromJson(r)]);
  @override
  Future<List<SentTransfer>> payouts({int limit = 50, int offset = 0}) =>
      f.read(() => [for (final r in f.payouts.take(limit)) SentTransfer.fromJson(r)]);
  @override
  Future<List<AdminPayment>> payments(String view, {int limit = 50}) => f.read(() {
    f.calls.add('payments $view');
    final all = [for (final r in f.payments) AdminPayment.fromJson(r)];
    return [for (final p in all) if (view == 'all' || view == 'attention' && p.needsAdmin || view == 'waiting' && p.state == 'open') p]
        .take(limit)
        .toList();
  });
  @override
  Future<AdminPayment?> payment(String txnId) async =>
      [for (final r in f.payments) AdminPayment.fromJson(r)].where((p) => p.txnId == txnId).firstOrNull;
  @override
  Future<void> setRoute(String hostelId, RentRoute? route, {String? vendorId}) =>
      f.did('route $hostelId ${route?.wire} $vendorId');
  @override
  Future<void> setCollectForAll(bool on) async {
    await f.did('collect $on');
    f.overview = {...f.overview, 'collect_for_all': on};
  }

  @override
  Future<void> recordTransfer(List<String> txnIds, {required String bankRef, required int paise, required DateTime on}) =>
      f.did('sent ${txnIds.join(',')} $bankRef $paise ${on.toIso8601String().substring(0, 10)}');
  @override
  Future<void> undoTransfer(String payoutId) => f.did('undo $payoutId');
  @override
  Future<void> closeReview(String txnId, String note, {bool lost = false}) => f.did('close $txnId $note $lost');
  @override
  Future<void> act(String action, String txnId, {String? reason}) =>
      f.did([action, txnId, ?reason].join(' '));
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

extension SaGoMoney on Element {
  Future<void> goMoney(int tab) async =>
      ProviderScope.containerOf(this).read(saMoneyTabProvider.notifier).go(tab);
}
