/// Online payments. Cashfree is the only provider. The server decides every state after asking
/// Cashfree; the app only shows what it is told. Amounts are whole paise.
library;

int _int(Object? v) => v is num ? v.toInt() : 0;
String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// What `pay-checkout` says about a month's rent.
enum PayStep {
  none, notReady, planEnded, noStay, noRent, paid, changed, needEmail, needPhone,
  ready, waiting, received, checking, failed, unknown;

  static PayStep of(Object? wire) => switch (wire) {
    'none' => none,
    'not_ready' => notReady,
    'plan_ended' => planEnded,
    'no_stay' => noStay,
    'no_rent' => noRent,
    'paid' => paid,
    'changed' => changed,
    'need_email' => needEmail,
    'need_phone' => needPhone,
    'ready' => ready,
    'waiting' => waiting,
    'received' => received,
    'checking' => checking,
    'failed' => failed,
    _ => unknown,
  };
}

class PayReply {
  const PayReply(this.step, {this.paise, this.note, this.data = const {}});
  final PayStep step;
  final int? paise;
  final String? note;

  /// The whole reply; a `ready` one carries the order to pay.
  final Map data;

  factory PayReply.fromJson(Map j) => PayReply(
    PayStep.of(j['state']),
    paise: j['amount_paise'] is num ? _int(j['amount_paise']) : null,
    note: _str(j['note']),
    data: j,
  );
}

/// One of the tenant's own online payments (`st_online_payments`).
class OnlinePayment {
  const OnlinePayment({
    required this.txnId,
    required this.month,
    required this.paise,
    required this.state,
    this.openedAt,
    this.paidAt,
    this.posted = false,
    this.cfPaymentId,
    this.refundState,
    this.refundedPaise = 0,
  });
  final String txnId, month, state;
  final int paise, refundedPaise;
  final DateTime? openedAt, paidAt;

  /// False on a captured payment means a person still has to decide about it.
  final bool posted;
  final String? cfPaymentId, refundState;

  /// The bank has not answered, or the money is here but in no rent book yet. Ask before offering to pay.
  bool get unsettled =>
      state == 'open' ||
      state == 'review' ||
      (state == 'captured' && !posted && refundState != 'requested' && refundedPaise < paise);

  factory OnlinePayment.fromJson(Map j) => OnlinePayment(
    txnId: '${j['txn_id']}',
    month: '${j['period_month']}',
    paise: _int(j['amount_paise']),
    state: '${j['state']}',
    openedAt: _time(j['opened_at']),
    paidAt: _time(j['paid_at']),
    posted: j['posted'] == true,
    cfPaymentId: _str(j['cf_payment_id']),
    refundState: _str(j['refund_state']),
    refundedPaise: _int(j['refunded_paise']),
  );
}

/// Whose bank account a property's online rent goes to.
enum RentRoute {
  /// Cashfree pays Apnivaas, and Apnivaas sends the full rent on to the owner.
  platform('platform', 'Through Apnivaas'),
  owner('owner', 'Owner\'s Cashfree account'),
  own('own', 'My own property'),
  off('off', 'Off');

  const RentRoute(this.wire, this.label);
  final String wire, label;
  static RentRoute? of(Object? wire) => values.where((r) => r.wire == wire).firstOrNull;
}

/// `ow_online_status`: whether online rent is on for a property, and where the owner wants it sent.
class OwnerRentSetup {
  const OwnerRentSetup({this.route, this.upi, this.payee});

  /// Null or [RentRoute.off] while online rent is off.
  final RentRoute? route;
  final String? upi, payee;

  factory OwnerRentSetup.fromJson(Map j) =>
      OwnerRentSetup(route: RentRoute.of(j['route']), upi: _str(j['send_to_upi']), payee: _str(j['send_to_name']));
}

/// Where an online rent payment's money is now.
enum RentMoney {
  withCashfree('with_cashfree', 'With Cashfree'),
  inTransit('in_transit', 'With Apnivaas'),

  /// A refund was started, or the bank disputes the payment. It is not sent on.
  held('held', 'On hold'),
  sent('sent', 'Sent to you'),
  received('received', 'Received'),
  own('own', 'In your Cashfree account'),
  directWaiting('direct_waiting', 'On its way to you'),
  direct('direct', 'Sent to your account'),
  refunded('refunded', 'Returned to the tenant');

  const RentMoney(this.wire, this.label);
  final String wire, label;
  static RentMoney of(Object? wire) => values.firstWhere((m) => m.wire == wire, orElse: () => withCashfree);
}

/// One row of `ow_online_payments`.
class OwnerOnlineRent {
  const OwnerOnlineRent({
    required this.txnId,
    required this.tenant,
    required this.month,
    required this.paise,
    required this.money,
    this.paidAt,
    this.payoutId,
    this.bankRef,
    this.sentOn,
    this.sentPaise = 0,
    this.transferOpen = false,
  });
  final String txnId, tenant, month;
  final int paise;

  /// The bank transfer that covered this payment: its whole amount, and whether the owner still has
  /// to say that it arrived. A later refund changes neither.
  final int sentPaise;
  final bool transferOpen;
  final RentMoney money;
  final DateTime? paidAt, sentOn;
  final String? payoutId, bankRef;

  factory OwnerOnlineRent.fromJson(Map j) => OwnerOnlineRent(
    txnId: '${j['txn_id']}',
    tenant: '${j['tenant_name']}',
    month: '${j['period_month']}',
    paise: _int(j['amount_paise']),
    money: RentMoney.of(j['money']),
    paidAt: _time(j['paid_at']),
    payoutId: _str(j['payout_id']),
    bankRef: _str(j['bank_ref']),
    sentOn: _time(j['sent_on']),
    sentPaise: _int(j['sent_paise']),
    transferOpen: j['sent_open'] == true,
  );
}

// ───────────────────────── Super Admin ─────────────────────────

/// `pay-admin` setup: whether Cashfree's keys are saved on the server, and whether Cashfree
/// accepts them. The values themselves never reach the app.
class PaySetup {
  const PaySetup({required this.keysSet, required this.live, required this.works, this.webhook});
  final bool keysSet, live, works;

  /// The address to save in Cashfree, so that it reports payments, refunds and disputes.
  final String? webhook;
  factory PaySetup.fromJson(Map j) => PaySetup(
    keysSet: j['keys_set'] == true,
    live: j['live'] == true,
    works: j['works'] == true,
    webhook: _str(j['webhook']),
  );
}

class PayOverview {
  const PayOverview({
    this.attention = 0,
    this.waiting = 0,
    this.monthPaise = 0,
    this.ready = 0,
    this.properties = 0,
    this.toSendPaise = 0,
    this.toSendOwners = 0,
    this.inBankPaise = 0,
    this.collectForAll = false,
  });
  final int attention, waiting, monthPaise, ready, properties, toSendPaise, toSendOwners;

  /// The part of [toSendPaise] Cashfree has already paid into the bank.
  final int inBankPaise;

  /// A property without its own setting takes rent through Apnivaas.
  final bool collectForAll;
  factory PayOverview.fromJson(Map j) => PayOverview(
    attention: _int(j['attention']),
    waiting: _int(j['waiting']),
    monthPaise: _int(j['month_paise']),
    ready: _int(j['routes_ready']),
    properties: _int(j['properties']),
    toSendPaise: _int(j['to_send_paise']),
    toSendOwners: _int(j['to_send_owners']),
    inBankPaise: _int(j['in_bank_paise']),
    collectForAll: j['collect_for_all'] == true,
  );
}

/// `sa_home`: everything the Super Admin's first screen shows.
class SaHome {
  SaHome.fromJson(Map j)
    : attention = _int(j['payments_attention']),
      toSendPaise = _int(j['to_send_paise']),
      toSendOwners = _int(j['to_send_owners']),
      signups = _int(j['signups_waiting']),
      demos = _int(j['demo_requests_open']),
      deletions = _int(j['deletions_waiting']),
      plansEnding = _int(j['plans_ending']),
      plansEnded = _int(j['plans_ended']),
      alerts = _int(j['security_alerts_open']),
      rentMonthPaise = _int(j['rent_month_paise']),
      active = _int(j['properties_active']),
      properties = _int(j['properties_total']),
      owners = _int(j['owners']),
      tenants = _int(j['tenants']),
      planIncome = j['plan_income_month'] is num ? j['plan_income_month'] as num : 0;

  final int attention, toSendPaise, toSendOwners, signups, demos, deletions, plansEnding, plansEnded, alerts;
  final int rentMonthPaise, active, properties, owners, tenants;

  /// In rupees, like every plan amount.
  final num planIncome;
}

/// One property in `sa_online_routes`.
class PropertyRoute {
  const PropertyRoute({
    required this.hostelId,
    required this.property,
    required this.owner,
    this.route,
    this.vendorId,
    this.needsReview = false,
    this.tenants = 0,
    this.ownSetting = false,
  });
  final String hostelId, property, owner;

  /// The route that counts now: the property's own setting, or else the general one.
  final RentRoute? route;
  final bool ownSetting;

  /// The owner's Easy Split vendor ID at Cashfree.
  final String? vendorId;

  /// The property changed hands after its own setting was made, so the general one counts now.
  final bool needsReview;
  final int tenants;

  factory PropertyRoute.fromJson(Map j) => PropertyRoute(
    hostelId: '${j['hostel_id']}',
    property: '${j['hostel_name']}',
    owner: '${j['owner_name'] ?? 'Owner'}',
    route: RentRoute.of(j['route']),
    vendorId: _str(j['vendor_id']),
    needsReview: j['needs_review'] == true,
    tenants: _int(j['tenants']),
    ownSetting: j['setting'] == 'own setting',
  );
}

/// One row of `sa_online_payments`.
class AdminPayment {
  AdminPayment.fromJson(Map j)
    : txnId = '${j['txn_id']}',
      plan = j['purpose'] == 'plan',
      property = _str(j['hostel_name']),
      owner = _str(j['owner_name']),
      payer = _str(j['payer_name']),
      month = _str(j['period_month']),
      planId = _str(j['plan_id']),
      paise = _int(j['amount_paise']),
      state = '${j['state']}',
      note = _str(j['note']),
      needsAdmin = j['needs_admin'] == true,
      route = RentRoute.of(j['route']),
      openedAt = _time(j['opened_at']),
      capturedAt = _time(j['captured_at']),
      cfPaymentId = _str(j['cf_payment_id']),
      bankRef = _str(j['bank_ref']),
      posted = j['posted'] == true,
      splitState = _str(j['split_state']),
      settledPaise = j['settled_paise'] is num ? _int(j['settled_paise']) : null,
      feePaise = j['fee_paise'] is num ? _int(j['fee_paise']) : null,
      settlementRef = _str(j['settlement_ref']),
      settledOn = _time(j['settled_on']),
      payoutId = _str(j['payout_id']),
      payoutRef = _str(j['payout_ref']),
      payoutOn = _time(j['payout_on']),
      refundState = _str(j['refund_state']),
      refundedPaise = _int(j['refunded_paise']),
      disputed = j['disputed_at'] != null;

  final String txnId, state;
  final bool plan, needsAdmin, posted, disputed;
  final String? property, owner, payer, month, planId, note, cfPaymentId, bankRef, splitState, refundState,
      settlementRef, payoutId, payoutRef;
  final int paise, refundedPaise;

  /// What Cashfree paid into the bank, and its charge with tax. Null until Cashfree says so.
  final int? settledPaise, feePaise;
  final RentRoute? route;
  final DateTime? openedAt, capturedAt, settledOn, payoutOn;

  bool get captured => state == 'captured';

  /// What is still here. Cashfree's dashboard can return a part of a payment.
  int get leftPaise => paise - refundedPaise;
  bool get canRefund => captured && refundState != 'requested' && leftPaise > 0;
  bool get canSplitAgain => splitState == 'failed' && refundState != 'requested' && refundedPaise == 0;
}

/// Rent collected by Apnivaas that still has to go to one property's owner (`sa_online_payables`).
class Payable {
  Payable.fromJson(Map j)
    : hostelId = '${j['hostel_id']}',
      property = _str(j['hostel_name']) ?? 'Closed property',
      owner = _str(j['owner_name']) ?? 'Owner',
      phone = _str(j['owner_phone']),
      upi = _str(j['send_to_upi']),
      payee = _str(j['send_to_name']),
      items = [for (final i in j['items'] as List) PayableItem.fromJson(i as Map)];

  final String hostelId, property, owner;
  final String? phone, upi, payee;
  final List<PayableItem> items;
}

class PayableItem {
  PayableItem.fromJson(Map j)
    : txnId = '${j['txn_id']}',
      tenant = '${j['tenant']}',
      month = '${j['month']}',
      paise = _int(j['amount_paise']),
      paidAt = _time(j['paid_at']),
      inBank = j['settled_on'] != null;
  final String txnId, tenant, month;
  final int paise;
  final DateTime? paidAt;

  /// Cashfree has already paid this one into Apnivaas's bank account.
  final bool inBank;
}

/// One bank transfer to an owner (`sa_online_payouts`).
class SentTransfer {
  SentTransfer.fromJson(Map j)
    : id = '${j['id']}',
      property = _str(j['hostel_name']) ?? 'Closed property',
      owner = _str(j['owner_name']) ?? 'Owner',
      paise = _int(j['amount_paise']),
      bankRef = '${j['bank_ref']}',
      paidOn = _time(j['paid_on']),
      receivedAt = _time(j['received_at']),
      payments = _int(j['payments']);
  final String id, property, owner, bankRef;
  final int paise, payments;
  final DateTime? paidOn, receivedAt;
}
