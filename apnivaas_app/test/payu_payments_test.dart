import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/auth/auth_controller.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/data/models/payments.dart';
import 'package:mobile/data/repositories/payments_repository.dart';
import 'package:mobile/data/repositories/signup_repository.dart' show SignupFailure;
import 'package:mobile/features/owner/payments/online_rent_screen.dart';
import 'package:mobile/features/payments/payu_checkout.dart';
import 'package:mobile/features/student/pay_rent.dart';
import 'package:mobile/features/super_admin/sa_rent_payments_screen.dart';
import 'package:mobile/features/super_admin/widgets/sa_ui.dart' show SaCopyButton;

class _OfflineAuth extends AuthController {
  @override
  Future<AuthPhase> build() async => const AuthSignedOut();
  @override
  Future<void> reload() async {}
}

/// Answers from [replies] in order and writes down every call.
class _Repo implements PaymentsRepository {
  _Repo({
    this.on = true,
    this.replies = const [],
    this.mine = const [],
    this.rentSetup = const OwnerRentSetup(),
    this.ownerRows = const [],
    this.connection = const PayuSetup(keysSet: true, live: true, works: true),
    this.admin = const [],
    this.owed = const [],
    this.places = const [],
  });
  final bool on;
  final List<Map> replies;
  final List<OnlinePayment> mine;
  final OwnerRentSetup rentSetup;
  final List<OwnerOnlineRent> ownerRows;
  final PayuSetup connection;
  final List<AdminPayment> admin;
  final List<Payable> owed;
  final List<PropertyRoute> places;
  final calls = <String>[];
  Object? refuse;

  /// The owner changes how rent is paid while the tenant's app is open.
  RentWay? wayAfterCall;

  Future<void> _did(String what) async {
    calls.add(what);
    if (refuse case final e?) throw e;
  }

  @override
  Future<RentWay> rentWay() async =>
      wayAfterCall != null && calls.isNotEmpty ? wayAfterCall! : RentWay(on ? RentWayKind.payu : RentWayKind.desk);
  @override
  Future<List<DirectRent>> directRents() async => const [];
  @override
  Future<List<OnlinePayment>> myPayments() async => mine;
  @override
  Future<PayReply> rent(String month, {bool open = false, int? paise, String? email, bool restart = false}) async {
    await _did([open ? 'open $paise' : 'status', month, ?email, if (restart) 'restart'].join(' '));
    return PayReply.fromJson(replies[calls.length - 1]);
  }

  @override
  Future<OwnerRentSetup> ownerSetup(String id) async => rentSetup;
  @override
  Future<List<OwnerOnlineRent>> ownerPayments(String id) async => ownerRows;
  @override
  Future<void> transferArrived(String id) => _did('arrived $id');
  @override
  Future<void> saveSendTo(String id, {required String upi, required String payee}) => _did('send to $upi $payee');
  @override
  Future<PayuSetup> setup() async => connection;
  @override
  Future<PayOverview> overview() async =>
      const PayOverview(attention: 1, toSendPaise: 900000, monthPaise: 1400000, ready: 1, properties: 2);
  @override
  Future<List<PropertyRoute>> routes() async => places;
  @override
  Future<List<Payable>> payables() async => owed;
  @override
  Future<List<AdminPayment>> payments(String view, {int limit = 50}) async => admin.take(limit).toList();
  @override
  Future<AdminPayment?> payment(String id) async => admin.where((p) => p.txnId == id).firstOrNull;
  @override
  Future<void> setRoute(String id, RentRoute? route, {String? childKey, String? approvalRef}) =>
      _did('route $id ${route?.wire} $childKey $approvalRef');
  @override
  Future<void> recordTransfer(List<String> ids, {required String bankRef, required int paise, required DateTime on}) =>
      _did('sent ${ids.join(',')} $bankRef $paise');
  @override
  Future<void> undoTransfer(String id) => _did('undo $id');
  @override
  Future<void> closeReview(String id, String note, {bool lost = false}) => _did('close $id $note${lost ? ' lost' : ''}');
  @override
  Future<void> act(String action, String id, {String? reason}) => _did([action, id, ?reason].join(' '));
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<void> _pump(WidgetTester t, _Repo repo, Widget home, {Size size = const Size(390, 844), double text = 1}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        authControllerProvider.overrideWith(_OfflineAuth.new),
        paymentsRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(
        theme: ApnivaasTheme.light(),
        builder: (c, child) =>
            MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)), child: child!),
        home: home,
      ),
    ),
  );
  await t.pumpAndSettle();
}

const _pay = Scaffold(
  body: SingleChildScrollView(child: PayNowButton(amount: 6200, periodMonth: '2026-12')),
);

Map<String, dynamic> _ready() => {
  'state': 'ready',
  'txn_id': 'PUaaaaaaaaaaaaaaaaaaaaaa',
  'month': '2026-12',
  'amount_paise': 620000,
  'action': 'https://secure.payu.in/_payment',
  'fields': {
    'key': 'parent',
    'txnid': 'PUaaaaaaaaaaaaaaaaaaaaaa',
    'amount': '6200.00',
    'surl': PayuOrder.callback,
    'furl': PayuOrder.callback,
    'hash': 'b' * 128,
    'splitRequest': '{}',
  },
};

void main() {
  group('the signed order', () {
    PayuOrder parse(Map m) => PayuOrder.parse(m, month: '2026-12', paise: 620000);

    test('is only ever posted to PayU, for the agreed month and amount', () {
      expect(parse(_ready()).action.host, 'secure.payu.in');
      expect(parse({..._ready(), 'action': 'https://test.payu.in/_payment'}).action.host, 'test.payu.in');
      for (final bad in <Map>[
        {..._ready(), 'action': 'https://payu.in.example.com/_payment'},
        {..._ready(), 'action': 'http://secure.payu.in/_payment'},
        {..._ready(), 'action': 'https://secure.payu.in/other'},
        {..._ready(), 'action': null},
        {..._ready(), 'month': '2026-11'},
        {..._ready(), 'amount_paise': 610000},
        {..._ready(), 'fields': null},
        for (final e in {'amount': '6100.00', 'surl': 'https://example.org', 'furl': 'https://example.org', 'hash': 'bad', 'txnid': 'x'}.entries)
          {..._ready(), 'fields': {..._ready()['fields'] as Map, e.key: e.value}},
      ]) {
        expect(() => parse(bad), throwsFormatException, reason: '$bad');
      }
    });

    test('only PayU pages load, and only a real UPI link opens an app', () {
      for (final ok in ['https://secure.payu.in/x', 'https://api.payu.in', 'https://payu.in/a']) {
        expect(PayuOrder.isPayu(Uri.parse(ok)), isTrue, reason: ok);
      }
      for (final no in ['https://secure.payu.in.attacker.com', 'https://a@secure.payu.in', 'http://secure.payu.in', 'https://evilpayu.in', 'https://secure.payu.in:8443']) {
        expect(PayuOrder.isPayu(Uri.parse(no)), isFalse, reason: no);
      }
      final o = parse(_ready());
      const good = 'upi://pay?pa=someone@bank&cu=INR&am=6200.00';
      for (final ok in [good, good.replaceFirst('upi:', 'intent:'), good.replaceFirst('6200.00', '6349.12')]) {
        expect(o.isUpiLink(Uri.parse(ok)), isTrue, reason: ok);
      }
      for (final no in ['$good&am=1', good.replaceFirst('6200', '62'), good.replaceFirst('INR', 'USD'), good.replaceFirst('upi', 'https'), good.replaceFirst('//pay', '//mandate'), 'upi://pay?cu=INR&am=6200']) {
        expect(o.isUpiLink(Uri.parse(no)), isFalse, reason: no);
      }
    });
  });

  group('the tenant', () {
    testWidgets('sees no pay button while online rent is off', (t) async {
      await _pump(t, _Repo(on: false), _pay);
      expect(find.textContaining('Pay at the desk'), findsOneWidget);
      expect(find.textContaining('6,200'), findsNothing);
    });

    // Every answer the server can give, what the tenant reads, and whether they may still pay.
    for (final (reply, said, canPay) in <(Map, String, bool)>[
      ({'state': 'received', 'amount_paise': 620000}, 'marked as paid', false),
      ({'state': 'waiting'}, 'do not pay again', false),
      ({'state': 'checking'}, 'Do not pay again', false),
      ({'state': 'paid'}, 'already paid', false),
      ({'state': 'failed', 'note': 'The bank did not approve it.'}, 'The bank did not approve it. If money left your account, it will come back', true),
      ({'state': 'changed', 'amount_paise': 500000}, 'changed to ₹5,000', true),
      ({'state': 'not_ready'}, 'Pay at the desk', false),
      ({'state': 'plan_ended'}, 'plan has ended', false),
      ({'state': 'need_phone'}, 'phone number', true),
      ({'state': 'no_rent'}, 'no rent to pay', false),
      ({'state': 'something new'}, 'Update the app', false),
    ]) {
      testWidgets('reads "$said" for ${reply['state']}', (t) async {
        final repo = _Repo(replies: [reply]);
        await _pump(t, repo, _pay);
        await t.tap(find.textContaining('6,200'));
        await t.pumpAndSettle();
        expect(repo.calls, ['open 620000 2026-12']);
        expect(find.textContaining(said), findsOneWidget);
        expect(find.textContaining('Pay ₹6,200 now'), canPay ? findsOneWidget : findsNothing);
        expect(find.byType(PayuCheckoutPage), findsNothing);
      });
    }

    // Version 1.10.0 showed nothing at all here, and the tenant could not tell why.
    testWidgets('when PayU is not connected, free UPI takes over as soon as the owner has it on', (t) async {
      final repo = _Repo(replies: [{'state': 'not_ready'}])
        ..wayAfterCall = const RentWay(RentWayKind.direct, upi: 'ravi@ptyes', payee: 'Ravi');
      await _pump(t, repo, _pay);
      await t.tap(find.text('Pay ₹6,200 now'));
      await t.pumpAndSettle();
      expect(find.textContaining('Pay at the desk'), findsNothing);
      expect(find.text('Pay ₹6,200'), findsOneWidget);
    });

    testWidgets('an answer without a reason is never silent', (t) async {
      await _pump(t, _Repo(replies: [{'state': 'none'}]), _pay);
      await t.tap(find.textContaining('6,200'));
      await t.pumpAndSettle();
      expect(find.text('This payment could not be started. Please try again.'), findsOneWidget);
    });

    testWidgets('gives an e-mail once when their record has none', (t) async {
      final repo = _Repo(replies: [{'state': 'need_email'}, {'state': 'paid'}]);
      await _pump(t, repo, _pay);
      await t.tap(find.textContaining('6,200'));
      // The button behind the sheet keeps its spinner, so the screen never settles here.
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.enterText(find.byType(TextField), 'asha');
      await t.tap(find.text('Continue'));
      await t.pump();
      expect(find.text('Enter a valid email address'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'asha@example.com');
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect(repo.calls, ['open 620000 2026-12', 'open 620000 2026-12 asha@example.com']);
    });

    testWidgets('starts again only after saying no money left the account', (t) async {
      final repo = _Repo(replies: [{'state': 'waiting', 'can_restart': true}, {'state': 'paid'}]);
      await _pump(t, repo, _pay);
      await t.tap(find.textContaining('6,200'));
      await t.pumpAndSettle();
      await t.tap(find.text('Money was not taken'));
      await t.pumpAndSettle();
      await t.tap(find.text('Wait'));
      await t.pumpAndSettle();
      expect(repo.calls, hasLength(1));
      await t.tap(find.text('Money was not taken'));
      await t.pumpAndSettle();
      await t.tap(find.text('Pay again'));
      await t.pumpAndSettle();
      expect(repo.calls.last, 'open 620000 2026-12 restart');
    });

    testWidgets('an unfinished payment is looked up once, not paid again', (t) async {
      final repo = _Repo(
        replies: [{'state': 'waiting'}],
        mine: const [OnlinePayment(txnId: 'PU1', month: '2026-12', paise: 620000, state: 'open')],
      );
      await _pump(t, repo, _pay);
      expect(repo.calls, ['status 2026-12']);
      expect(find.textContaining('Pay ₹6,200 now'), findsNothing);
      expect(find.text('Money was not taken'), findsNothing);
    });

    for (final (name, extra, asks) in <(String, Map, bool)>[
      ('money that is in no rent book yet is asked about first', {'posted': false}, true),
      ('a payment on its way back does not hold the month', {'posted': false, 'refund_state': 'requested'}, false),
      ('nor does one that is in the rent book', {'posted': true}, false),
    ]) {
      testWidgets(name, (t) async {
        final repo = _Repo(
          replies: [{'state': 'checking'}],
          mine: [OnlinePayment.fromJson({'txn_id': 'PU1', 'period_month': '2026-12', 'amount_paise': 900000, 'state': 'captured', ...extra})],
        );
        await _pump(t, repo, _pay);
        expect(repo.calls, asks ? ['status 2026-12'] : isEmpty);
        expect(find.textContaining('Pay ₹6,200 now'), asks ? findsNothing : findsOneWidget);
      });
    }

    testWidgets('a server refusal is shown in the server\'s words', (t) async {
      final repo = _Repo()..refuse = const SignupFailure('Could not reach PayU. Do not pay again.');
      await _pump(t, repo, _pay);
      await t.tap(find.textContaining('6,200'));
      await t.pumpAndSettle();
      expect(find.text('Could not reach PayU. Do not pay again.'), findsOneWidget);
    });
  });

  group('the owner', () {
    const screen = OnlineRentScreen(hostelId: 'h1');
    OwnerOnlineRent rent(String txn, RentMoney money, {String? payout}) => OwnerOnlineRent(
      txnId: txn, tenant: 'Asha', month: '2026-12', paise: 500000, money: money,
      payoutId: payout, bankRef: payout == null ? null : 'UTR123456', paidAt: DateTime(2026, 12, 5), sentOn: DateTime(2026, 12, 7),
      sentPaise: payout == null ? 0 : 1000000, transferOpen: payout != null && money != RentMoney.received,
    );

    testWidgets('adds the UPI ID their rent goes to', (t) async {
      final repo = _Repo();
      await _pump(t, repo, screen);
      expect(find.text('Off'), findsOneWidget);
      await t.tap(find.text('Add UPI ID'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'wrong');
      await t.enterText(find.byType(TextField).last, 'Ravi');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.calls, isEmpty);
      await t.enterText(find.byType(TextField).first, 'ravi@okaxis');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.calls, ['send to ravi@okaxis Ravi']);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('confirms one bank transfer that covers two payments', (t) async {
      final repo = _Repo(
        rentSetup: const OwnerRentSetup(route: RentRoute.platform, upi: 'ravi@okaxis', payee: 'Ravi'),
        // One of the two was refunded after the transfer: the bank still shows the whole amount.
        ownerRows: [
          rent('a', RentMoney.refunded, payout: 'p1'),
          rent('b', RentMoney.sent, payout: 'p1'),
          rent('c', RentMoney.withPayu),
          rent('d', RentMoney.received, payout: 'p0'),
        ],
      );
      await _pump(t, repo, screen, size: const Size(390, 1600));
      expect(find.text('₹10,000 was sent to you'), findsOneWidget);
      expect(find.text('With PayU'), findsOneWidget);
      await t.tap(find.text('It is in my bank'));
      await t.pumpAndSettle();
      expect(repo.calls, ['arrived p1']);
    });

    testWidgets('reads where PayU sends the rent, and can still choose free UPI', (t) async {
      await _pump(t, _Repo(rentSetup: const OwnerRentSetup(route: RentRoute.owner)), screen);
      expect(find.textContaining('your own PayU account'), findsOneWidget);
      expect(find.text('Add UPI ID'), findsOneWidget);
    });
  });

  group('the Super Admin', () {
    AdminPayment payment(Map extra) => AdminPayment.fromJson({
      'txn_id': 'PU1', 'purpose': 'rent', 'hostel_name': 'Lake PG', 'owner_name': 'Ravi', 'payer_name': 'Asha', 'period_month': '2026-12',
      'amount_paise': 500000, 'state': 'captured', 'route': 'platform', 'captured_at': '2026-12-05T10:00:00Z', 'payu_id': '403993715', 'posted': true, ...extra,
    });

    testWidgets('is told when the PayU keys are missing', (t) async {
      await _pump(t, _Repo(connection: const PayuSetup(keysSet: false, live: false, works: false)), const SaRentPaymentsScreen());
      expect(find.textContaining('merchant key and salt'), findsOneWidget);
      expect(find.text('No payments yet.'), findsOneWidget);
    });

    testWidgets('refunds extra money, with a reason', (t) async {
      final repo = _Repo(admin: [payment({'posted': false, 'note': 'The month was already paid. Refund this payment.'})]);
      await _pump(t, repo, const SaRentPaymentsScreen(), size: const Size(390, 1600));
      await t.tap(find.text('Refund this'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(OutlinedButton, 'Refund'));
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Refund')).onPressed, isNull);
      await t.enterText(find.byType(TextField), 'Paid twice');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Refund'));
      await t.pumpAndSettle();
      expect(repo.calls, ['refund PU1 Paid twice']);
    });

    testWidgets('copies the webhook address, and closes a dispute that is over', (t) async {
      final repo = _Repo(
        connection: const PayuSetup(keysSet: true, live: true, works: true, webhook: 'https://db.test/functions/v1/payu-return/k'),
        admin: [payment({'needs_admin': true, 'disputed_at': '2026-12-20T10:00:00Z'})],
      );
      await _pump(t, repo, const SaRentPaymentsScreen(), size: const Size(390, 1600));
      expect(find.byType(SaCopyButton), findsOneWidget);
      await t.tap(find.text('Disputed'));
      await t.pumpAndSettle();
      for (final (button, note) in [('Dispute won', 'We won'), ('Dispute lost', 'Bank paid back')]) {
        await t.tap(find.text(button));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), note);
        await t.pump();
        await t.tap(find.text('Save'));
        await t.pumpAndSettle();
      }
      expect(repo.calls, ['close PU1 We won', 'close PU1 Bank paid back lost']);
    });

    testWidgets('refunds what is left of a payment, and never sends returned rent to the owner', (t) async {
      final repo = _Repo(admin: [
        payment({'split_state': 'failed', 'refund_state': 'done', 'refunded_paise': 100000, 'route': 'owner'}),
      ]);
      await _pump(t, repo, const SaRentPaymentsScreen(), size: const Size(390, 1600));
      await t.tap(find.text('Not sent to owner'));
      await t.pumpAndSettle();
      expect(find.text('Send to the owner again'), findsNothing);
      await t.tap(find.widgetWithText(OutlinedButton, 'Refund'));
      await t.pumpAndSettle();
      expect(find.text('Refund ₹4,000?'), findsOneWidget);
    });

    testWidgets('can reach payments older than the newest fifty', (t) async {
      final repo = _Repo(admin: [for (var i = 0; i < 60; i++) payment({'txn_id': 'PU$i', 'payer_name': 'Tenant $i'})]);
      await _pump(t, repo, const SaRentPaymentsScreen(), size: const Size(390, 12000));
      expect(find.text('Tenant 49'), findsOneWidget);
      expect(find.text('Tenant 50'), findsNothing);
      await t.tap(find.text('Show more'));
      await t.pumpAndSettle();
      expect(find.text('Tenant 59'), findsOneWidget);
      expect(find.text('Show more'), findsNothing);
    });

    testWidgets('records one transfer for the rent that is already in the bank', (t) async {
      final repo = _Repo(owed: [
        Payable.fromJson({
          'hostel_id': 'h1', 'hostel_name': 'Lake PG', 'owner_name': 'Ravi', 'send_to_upi': 'ravi@okaxis',
          'items': [
            {'txn_id': 'a', 'tenant': 'Asha', 'month': '2026-12', 'amount_paise': 500000, 'settled_on': '2026-12-06'},
            {'txn_id': 'b', 'tenant': 'Bala', 'month': '2026-12', 'amount_paise': 400000, 'settled_on': null},
          ],
        }),
      ]);
      await _pump(t, repo, const SaRentPaymentsScreen(tab: 1));
      await t.tap(find.text('I sent ₹5,000'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'UTR123456');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.calls, ['sent a UTR123456 500000']);
    });

    testWidgets('is warned before choosing PayU while it is not connected', (t) async {
      final repo = _Repo(
        connection: const PayuSetup(keysSet: false, live: true, works: false),
        places: const [PropertyRoute(hostelId: 'h1', property: 'Lake PG', owner: 'Ravi')],
      );
      await _pump(t, repo, const SaRentPaymentsScreen(tab: 2), size: const Size(390, 1200));
      await t.tap(find.text('Lake PG'));
      await t.pumpAndSettle();
      expect(find.textContaining('PayU is not connected yet'), findsNothing);
      await t.tap(find.text('My own property'));
      await t.pumpAndSettle();
      expect(find.textContaining('PayU is not connected yet'), findsOneWidget);
    });

    testWidgets('sets a property\'s route, and sees the server\'s refusal', (t) async {
      final repo = _Repo(places: const [PropertyRoute(hostelId: 'h1', property: 'Lake PG', owner: 'Ravi')])
        ..refuse = const SignupFailure('Enter the reference of PayU\'s written approval.');
      await _pump(t, repo, const SaRentPaymentsScreen(tab: 2), size: const Size(390, 1200));
      await t.tap(find.text('Lake PG'));
      await t.pumpAndSettle();
      await t.tap(find.text('Through Apnivaas'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.textContaining('written approval.'), findsOneWidget);
      repo.refuse = null;
      await t.enterText(find.byType(TextField), 'Ticket 1');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.calls.last, 'route h1 platform  Ticket 1');
    });
  });

  // A small phone with the largest text: nothing may overflow.
  for (final (name, home) in <(String, Widget)>[
    ('pay', _pay),
    ('online rent', const OnlineRentScreen(hostelId: 'h1')),
    for (var i = 0; i < 3; i++) ('admin $i', SaRentPaymentsScreen(tab: i)),
  ]) {
    testWidgets('$name fits a 320dp phone at 2x text', (t) async {
      await _pump(
        t,
        _Repo(
          rentSetup: const OwnerRentSetup(route: RentRoute.platform, upi: 'a.very.long.name.for.a.upi.id@okhdfcbank', payee: 'Owner With A Long Name Gottumukkala'),
          ownerRows: [
            OwnerOnlineRent(txnId: 'a', tenant: 'Tenant With A Long Name', month: '2026-12', paise: 1234550, money: RentMoney.sent, payoutId: 'p', bankRef: 'UTRABCDEF1234567890', sentOn: DateTime(2026), sentPaise: 1234550, transferOpen: true),
          ],
          admin: [AdminPayment.fromJson({'txn_id': 'PU1', 'hostel_name': 'A Property With A Long Name', 'payer_name': 'Tenant With A Long Name', 'period_month': '2026-12', 'amount_paise': 1234550, 'state': 'review'})],
          owed: [Payable.fromJson({'hostel_id': 'h', 'hostel_name': 'A Property With A Long Name', 'owner_name': 'Owner With A Long Name', 'send_to_upi': 'a.very.long.name.for.a.upi.id@okhdfcbank', 'items': [{'txn_id': 'a', 'tenant': 'Tenant With A Long Name', 'month': '2026-12', 'amount_paise': 1234550, 'settled_on': '2026-12-06'}]})],
          places: const [PropertyRoute(hostelId: 'h', property: 'A Property With A Long Name', owner: 'Owner With A Long Name', route: RentRoute.platform)],
        ),
        home,
        size: const Size(320, 640),
        text: 2,
      );
      expect(t.takeException(), isNull);
    });
  }
}
