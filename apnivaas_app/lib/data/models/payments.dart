/// Online payments. PayU is the only provider. The server decides every state after asking PayU;
/// the app only shows what it is told. Amounts are whole paise.
library;

int _int(Object? v) => v is num ? v.toInt() : 0;
String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// What `payu-checkout` says about a month's rent.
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
  const PayReply(this.step, {this.paise, this.note, this.canRestart = false, this.data = const {}});
  final PayStep step;
  final int? paise;
  final String? note;
  final bool canRestart;

  /// The whole reply; [PayuForm.parse] reads the signed form out of it.
  final Map data;

  factory PayReply.fromJson(Map j) => PayReply(
    PayStep.of(j['state']),
    paise: j['amount_paise'] is num ? _int(j['amount_paise']) : null,
    note: _str(j['note']),
    canRestart: j['can_restart'] == true,
    data: j,
  );
}

/// One of the tenant's own online payments (`st_payu_payments`).
class OnlinePayment {
  const OnlinePayment({
    required this.txnId,
    required this.month,
    required this.paise,
    required this.state,
    this.openedAt,
    this.paidAt,
    this.posted = false,
    this.payuId,
    this.refundState,
    this.refundedPaise = 0,
  });
  final String txnId, month, state;
  final int paise, refundedPaise;
  final DateTime? openedAt, paidAt;

  /// False on a captured payment means a person still has to decide about it.
  final bool posted;
  final String? payuId, refundState;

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
    payuId: _str(j['payu_id']),
    refundState: _str(j['refund_state']),
    refundedPaise: _int(j['refunded_paise']),
  );
}

/// How a tenant pays rent now (`st_rent_way`): online with PayU, straight to the owner's UPI ID, or
/// at the desk.
enum RentWayKind { payu, direct, desk }

class RentWay {
  const RentWay(this.kind, {this.upi = '', this.payee = '', this.business = false, this.claims = const []});
  final RentWayKind kind;

  /// Where the money goes. Empty unless [kind] is direct.
  final String upi, payee;

  /// A business UPI ID can be opened in a payment app with everything filled in.
  final bool business;

  /// What this tenant told the owner, newest first.
  final List<DirectRent> claims;

  factory RentWay.fromJson(Map j) {
    final upi = _str(j['upi_id']);
    return RentWay(
      switch (j['way']) {
        'payu' => RentWayKind.payu,
        'direct' when upi != null => RentWayKind.direct,
        _ => RentWayKind.desk,
      },
      upi: upi ?? '',
      payee: _str(j['payee']) ?? upi ?? '',
      business: j['business'] == true,
      claims: [for (final c in j['claims'] as List? ?? const []) DirectRent.fromJson(c as Map)],
    );
  }

  /// The payment for [month] the owner still has to look for.
  DirectRent? waitingFor(String month) => claims.where((c) => c.month == month && c.waiting).firstOrNull;

  /// The newest payment for [month], when the owner did not find it.
  DirectRent? missingFor(String month) {
    final last = claims.where((c) => c.month == month).firstOrNull;
    return last?.state == 'missing' ? last : null;
  }
}

/// Rent a tenant says they sent to the owner's UPI ID. Only the owner's answer makes it paid.
class DirectRent {
  const DirectRent({
    required this.id,
    required this.month,
    required this.paise,
    this.state = 'sent',
    this.sentAt,
    this.decidedAt,
    this.utr,
    this.note,
    this.upi,
    this.tenant = '',
    this.hostelId = '',
    this.property = '',
  });

  /// `sent`, `received`, `missing` or `withdrawn`.
  final String id, month, state;
  final int paise;
  final DateTime? sentAt, decidedAt;
  /// [upi] is the UPI ID the tenant paid, which the owner may have changed since.
  final String? utr, note, upi;

  /// Only in the owner's list (`ow_direct_rents`).
  final String tenant, hostelId, property;

  bool get waiting => state == 'sent';

  factory DirectRent.fromJson(Map j) => DirectRent(
    id: '${j['id']}',
    month: '${j['month'] ?? j['period_month']}',
    paise: _int(j['amount_paise']),
    state: '${j['state']}',
    sentAt: _time(j['sent_at']),
    decidedAt: _time(j['decided_at']),
    utr: _str(j['utr']),
    note: _str(j['note']),
    upi: _str(j['upi_id']),
    tenant: _str(j['tenant_name']) ?? 'Tenant',
    hostelId: '${j['hostel_id'] ?? ''}',
    property: _str(j['hostel_name']) ?? '',
  );
}

/// What `st_direct_rent_sent` answered: `sent`, `paid`, `checking` or `changed`.
typedef DirectReply = ({String state, String? id, int? paise});

/// Whose bank account a property's online rent goes to.
enum RentRoute {
  owner('owner', 'Straight to the owner'),
  platform('platform', 'Through Apnivaas'),
  own('own', 'My own property');

  const RentRoute(this.wire, this.label);
  final String wire, label;
  static RentRoute? of(Object? wire) => values.where((r) => r.wire == wire).firstOrNull;
}

/// `ow_payu_status`: whether online rent is on for a property, and where the owner wants it sent.
class OwnerRentSetup {
  const OwnerRentSetup({this.route, this.upi, this.payee, this.directOn = false, this.business = false});
  final RentRoute? route;
  final String? upi, payee;

  /// Tenants may pay [upi] themselves, and whether it is a business UPI ID.
  final bool directOn, business;

  factory OwnerRentSetup.fromJson(Map j) => OwnerRentSetup(
    route: RentRoute.of(j['route']),
    upi: _str(j['send_to_upi']),
    payee: _str(j['send_to_name']),
    directOn: j['direct_on'] == true,
    business: j['business'] == true,
  );
}

/// Where an online rent payment's money is now.
enum RentMoney {
  withPayu('with_payu', 'With PayU'),
  inTransit('in_transit', 'With Apnivaas'),
  sent('sent', 'Sent to you'),
  received('received', 'Received'),
  directWaiting('direct_waiting', 'On its way to you'),
  direct('direct', 'Sent to your PayU account'),
  own('own', 'In your PayU account'),
  refunded('refunded', 'Returned to the tenant');

  const RentMoney(this.wire, this.label);
  final String wire, label;
  static RentMoney of(Object? wire) => values.firstWhere((m) => m.wire == wire, orElse: () => withPayu);
}

/// One row of `ow_payu_payments`.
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

/// `payu-admin` setup: whether PayU's key and salt are saved on the server, and whether PayU
/// accepts them. The values themselves never reach the app.
class PayuSetup {
  const PayuSetup({required this.keysSet, required this.live, required this.works, this.webhook});
  final bool keysSet, live, works;

  /// The address to save in PayU, so that it reports payments, refunds and disputes.
  final String? webhook;
  factory PayuSetup.fromJson(Map j) => PayuSetup(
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
    this.toSendPaise = 0,
    this.monthPaise = 0,
    this.ready = 0,
    this.properties = 0,
  });
  final int attention, waiting, toSendPaise, monthPaise, ready, properties;
  factory PayOverview.fromJson(Map j) => PayOverview(
    attention: _int(j['attention']),
    waiting: _int(j['waiting']),
    toSendPaise: _int(j['to_send_paise']),
    monthPaise: _int(j['month_paise']),
    ready: _int(j['routes_ready']),
    properties: _int(j['properties']),
  );
}

/// One property in `sa_payu_routes`.
class PropertyRoute {
  const PropertyRoute({
    required this.hostelId,
    required this.property,
    required this.owner,
    this.route,
    this.childKey,
    this.approvalRef,
    this.needsReview = false,
    this.upi,
    this.payee,
    this.tenants = 0,
  });
  final String hostelId, property, owner;
  final RentRoute? route;
  final String? childKey, approvalRef, upi, payee;

  /// The property changed hands after the route was set, so online rent is off until it is checked.
  final bool needsReview;
  final int tenants;

  factory PropertyRoute.fromJson(Map j) => PropertyRoute(
    hostelId: '${j['hostel_id']}',
    property: '${j['hostel_name']}',
    owner: '${j['owner_name'] ?? 'Owner'}',
    route: RentRoute.of(j['route']),
    childKey: _str(j['child_key']),
    approvalRef: _str(j['approval_ref']),
    needsReview: j['needs_review'] == true,
    upi: _str(j['send_to_upi']),
    payee: _str(j['send_to_name']),
    tenants: _int(j['tenants']),
  );
}

/// One row of `sa_payu_payments`.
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
      payuId = _str(j['payu_id']),
      bankRef = _str(j['bank_ref']),
      posted = j['posted'] == true,
      splitState = _str(j['split_state']),
      settledPaise = j['settled_paise'] is num ? _int(j['settled_paise']) : null,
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
  final String? property, owner, payer, month, planId, note, payuId, bankRef, splitState, settlementRef, payoutId,
      payoutRef, refundState;
  final int paise, refundedPaise;
  final int? settledPaise;
  final RentRoute? route;
  final DateTime? openedAt, capturedAt, settledOn, payoutOn;

  bool get captured => state == 'captured';

  /// What is still here. PayU's dashboard can return a part of a payment.
  int get leftPaise => paise - refundedPaise;
  bool get canRefund => captured && refundState != 'requested' && leftPaise > 0;
  bool get canSplitAgain => splitState == 'failed' && refundState != 'requested' && refundedPaise == 0;
}

/// Rent PayU paid to Apnivaas that still has to go to one property's owner (`sa_payu_payables`).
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

  /// PayU has already deposited this one in Apnivaas's bank account.
  final bool inBank;
}
