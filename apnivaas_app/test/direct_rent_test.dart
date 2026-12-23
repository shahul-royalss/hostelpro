import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/auth/auth_controller.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/data/models/fee.dart';
import 'package:mobile/data/models/payments.dart';
import 'package:mobile/data/models/upi.dart';
import 'package:mobile/data/repositories/payments_repository.dart';
import 'package:mobile/data/repositories/signup_repository.dart' show SignupFailure;
import 'package:mobile/features/owner/payments/online_rent_screen.dart';
import 'package:mobile/features/student/pay_rent.dart';
import 'package:mobile/features/student/student_providers.dart' show myRentThisMonthProvider;
import 'package:qr_flutter/qr_flutter.dart';

class _OfflineAuth extends AuthController {
  @override
  Future<AuthPhase> build() async => const AuthSignedOut();
  @override
  Future<void> reload() async {}
}

const _personal = RentWay(RentWayKind.direct, upi: 'ravi@okaxis', payee: 'Ravi Kumar');
const _business = RentWay(RentWayKind.direct, upi: 'q123@ybl', payee: 'Lake & Co', business: true);
final _sent = DirectRent(id: 'd1', month: '2026-12', paise: 620000, sentAt: DateTime(2026, 12, 5, 16, 10), utr: '123456789012', tenant: 'Asha', hostelId: 'h1', property: 'Lake PG');

RentWay _with(RentWay w, List<DirectRent> claims) =>
    RentWay(w.kind, upi: w.upi, payee: w.payee, business: w.business, claims: claims);

/// The server: [way] and [rows] are what it says now, and every write is written down in [calls].
class _Repo implements PaymentsRepository {
  _Repo({this.way = _personal, this.rows = const [], this.mode = const OwnerRentSetup(), this.mine = const []});
  RentWay way;
  List<DirectRent> rows;
  OwnerRentSetup mode;
  List<OnlinePayment> mine;
  DirectReply reply = (state: 'sent', id: 'd1', paise: null);
  Object? refuse;
  final calls = <String>[];

  Future<void> _did(String what) async {
    calls.add(what);
    if (refuse case final e?) throw e;
  }

  @override
  Future<RentWay> rentWay() async => way;
  @override
  Future<List<OnlinePayment>> myPayments() async => mine;
  @override
  Future<PayReply> rent(String month, {bool open = false, int? paise, String? email, bool restart = false}) async {
    await _did(open ? 'payu open' : 'payu status');
    return const PayReply(PayStep.waiting);
  }

  @override
  Future<DirectReply> directRentSent(String month, {required int paise, required String upi, String? utr}) async {
    await _did('sent $month $paise $upi $utr');
    return reply;
  }

  @override
  Future<void> withdrawDirectRent(String id) async {
    await _did('withdraw $id');
    way = _with(way, const []);
  }

  @override
  Future<OwnerRentSetup> ownerSetup(String id) async => mode;
  @override
  Future<List<OwnerOnlineRent>> ownerPayments(String id) async => const [];
  @override
  Future<List<DirectRent>> directRents() async => rows;
  @override
  Future<void> decideDirectRent(String id, {required bool received, String? note}) async {
    await _did('decide $id $received $note');
    rows = [
      for (final r in rows)
        r.id != id ? r : DirectRent(id: id, month: r.month, paise: r.paise, state: received ? 'received' : 'missing', note: note, tenant: r.tenant, hostelId: r.hostelId, sentAt: r.sentAt),
    ];
  }

  @override
  Future<void> setDirectRent(String id, {required bool on, required bool business}) async {
    await _did('direct $on $business');
    mode = OwnerRentSetup(upi: mode.upi, payee: mode.payee, directOn: on, business: business);
  }

  @override
  Future<void> saveSendTo(String id, {required String upi, required String payee}) => _did('send to $upi $payee');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

FeeLedgerRow _ledger(double due) => FeeLedgerRow.fromJson({
  'student_id': 's1', 'full_name': 'Asha', 'phone': '9000000000', 'photo_url': null, 'room_number': '1', 'bed_number': 1,
  'monthly_fee': due, 'amount_due': due, 'amount_paid': 0, 'status': 'unpaid', 'paid_on': null, 'mode': null, 'total_count': 1,
});

/// What the phone was asked to do.
final _phone = <String>[];

Future<void> _pump(
  WidgetTester t,
  _Repo repo,
  Widget home, {
  List<Map> apps = const [
    {'package': 'org.other', 'name': 'Other', 'icon': null},
    {'package': 'com.phonepe.app', 'name': 'PhonePe', 'icon': null},
  ],
  bool opens = true,
  bool linkOpens = true,
  double owed = 6200,
  Size size = const Size(390, 1400),
  double text = 1,
}) async {
  _phone.clear();
  final messenger = t.binding.defaultBinaryMessenger;
  const channel = MethodChannel('apnivaas/upi');
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'apps') return apps;
    final a = call.arguments as Map;
    _phone.add('open ${a['package']} ${a['link']}');
    return opens && (linkOpens || a['link'] == null);
  });
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') _phone.add('copy ${(call.arguments as Map)['text']}');
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        authControllerProvider.overrideWith(_OfflineAuth.new),
        paymentsRepositoryProvider.overrideWithValue(repo),
        myRentThisMonthProvider.overrideWith((ref) async => _ledger(owed)),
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

const _pay = Scaffold(body: SingleChildScrollView(child: PayNowButton(amount: 6200, periodMonth: '2026-12')));
const _owner = OnlineRentScreen(hostelId: 'h1');

Future<void> _tap(WidgetTester t, String text) async {
  await t.ensureVisible(find.text(text).last);
  await t.tap(find.text(text).last);
  await t.pumpAndSettle();
}

void main() {
  // A payment app that does not take the filled-in link still opens, with the UPI ID copied.
  testWidgets('a refused link falls back to the UPI ID in the same app', (t) async {
    await _pump(t, _Repo(way: _business), const Scaffold(body: SingleChildScrollView(child: PayNowButton(amount: 6200, periodMonth: '2026-12'))), linkOpens: false);
    await t.tap(find.text('Pay ₹6,200'));
    await t.pumpAndSettle();
    await t.tap(find.text('PhonePe'));
    await t.pumpAndSettle();
    expect(_phone, hasLength(3));
    expect(_phone[0], startsWith('open com.phonepe.app upi://pay?pa=q123@ybl'));
    expect(_phone.sublist(1), ['copy q123@ybl', 'open com.phonepe.app null']);
    expect(find.text('Did you pay?'), findsOneWidget);
    expect(find.text('1. Paste the UPI ID'), findsOneWidget);
  });

  group('the link', () {
    test('is percent-encoded, with two decimals and a readable @', () {
      expect(
        upiPayLink(upi: 'q123@ybl', payee: 'Lake & Co', paise: 620050, note: 'Rent Dec 2026'),
        'upi://pay?pa=q123@ybl&pn=Lake%20%26%20Co&am=6200.50&cu=INR&tn=Rent%20Dec%202026',
      );
    });

    test('st_rent_way is read, and anything unclear means the desk', () {
      final w = RentWay.fromJson({
        'way': 'direct', 'upi_id': 'ravi@okaxis', 'payee': 'Ravi', 'business': true,
        'claims': [
          {'id': 'b', 'month': '2026-12', 'amount_paise': 620000, 'state': 'sent', 'sent_at': '2026-12-05T10:00:00Z'},
          {'id': 'a', 'month': '2026-12', 'amount_paise': 620000, 'state': 'missing', 'note': 'No', 'upi_id': 'old@okaxis'},
        ],
      });
      expect(w.claims.last.upi, 'old@okaxis');
      expect((w.kind, w.upi, w.payee, w.business), (RentWayKind.direct, 'ravi@okaxis', 'Ravi', true));
      expect(w.waitingFor('2026-12')?.id, 'b');
      expect(w.waitingFor('2026-11'), isNull);
      expect(w.missingFor('2026-12'), isNull, reason: 'a newer one was sent after it');
      expect(RentWay.fromJson({'way': 'direct', 'upi_id': null}).kind, RentWayKind.desk);
      expect(RentWay.fromJson({'way': 'new'}).kind, RentWayKind.desk);
    });
  });

  group('the UPI ID check', () {
    test('warns about an unknown handle and suggests the closest one', () {
      expect(unknownHandle('ravi@pytes'), (handle: 'pytes', guess: 'ptyes'));
      expect(unknownHandle('ravi@okicic'), (handle: 'okicic', guess: 'okicici'));
      expect(unknownHandle('ravi@ybi')?.guess, 'ybl');
      expect(unknownHandle('ravi@somethingnew'), (handle: 'somethingnew', guess: null));
      for (final fine in ['ravi@ptyes', 'RAVI@OKAXIS', 'ravi', 'ravi@']) {
        expect(unknownHandle(fine), isNull, reason: fine);
      }
      expect(knownUpiHandles.toSet(), hasLength(knownUpiHandles.length));
    });

    test('knows the shape of a business one', () {
      for (final shop in ['paytmqr12ab@paytm', 'paytm.s1a2@pty', 'x@pty', 'x@ptys', 'q123@ybl', 'bharatpe.1@fbpe', 'x@okbizaxis', 'gpay-112@okbizaxis', 'eazypay.1@icici', 'vyapar.1@hdfcbank']) {
        expect(looksLikeBusinessUpi(shop), isTrue, reason: shop);
      }
      for (final person in ['ravi@okaxis', '9000000000@ybl', 'quick@ybl', 'ravi@ptyes', 'paytm@okaxis']) {
        expect(looksLikeBusinessUpi(person), isFalse, reason: person);
      }
    });
  });

  group('the tenant', () {
    testWidgets('pays a personal UPI ID: it is copied, the app opens, and the owner is told', (t) async {
      final repo = _Repo();
      await _pump(t, repo, _pay);
      expect(find.text('Straight to the owner. No fee.'), findsOneWidget);
      expect(find.textContaining('PayU'), findsNothing);
      await _tap(t, 'Pay ₹6,200');
      expect(find.text('Pay ₹6,200 to Ravi Kumar'), findsOneWidget);
      expect(find.text('December 2026. Straight to the owner. No fee.'), findsOneWidget);
      expect(find.text('2. Check that the name is Ravi Kumar'), findsOneWidget);
      expect(find.text('Did the app refuse? Pay with the UPI ID'), findsNothing);
      expect(t.getTopLeft(find.text('PhonePe')).dx, lessThan(t.getTopLeft(find.text('Other')).dx));
      await _tap(t, 'PhonePe');
      expect(_phone, ['copy ravi@okaxis', 'open com.phonepe.app null'], reason: 'a personal ID never gets a link');
      expect(find.text('Did you pay?'), findsOneWidget);
      await _tap(t, 'Not yet');
      expect(find.text('Choose your payment app'), findsOneWidget);
      await _tap(t, 'PhonePe');
      await _tap(t, 'I have paid');
      await t.enterText(find.byType(TextField), '12345');
      await _tap(t, 'Tell the owner');
      expect(find.textContaining('has 12 digits'), findsOneWidget);
      expect(repo.calls, isEmpty);
      await t.enterText(find.byType(TextField), '1234 5678 9012');
      await _tap(t, 'Tell the owner');
      expect(repo.calls, ['sent 2026-12 620000 ravi@okaxis 123456789012']);
      // Shown at once, before the server's own list has it.
      expect(find.text('Waiting for the owner to confirm'), findsOneWidget);
      expect(find.text('Pay ₹6,200'), findsNothing);
      expect(find.text('I have paid'), findsNothing);
    });

    testWidgets('pays a business UPI ID with everything filled in, and can still use the ID', (t) async {
      final repo = _Repo(way: _business);
      await _pump(t, repo, _pay);
      await _tap(t, 'Pay ₹6,200');
      expect(find.text('1. Paste the UPI ID'), findsNothing);
      await _tap(t, 'PhonePe');
      expect(_phone, ['open com.phonepe.app upi://pay?pa=q123@ybl&pn=Lake%20%26%20Co&am=6200.00&cu=INR&tn=Rent%20Dec%202026']);
      await _tap(t, 'Did the app refuse? Pay with the UPI ID');
      expect(find.text('1. Paste the UPI ID'), findsOneWidget);
      await _tap(t, 'PhonePe');
      expect(_phone.skip(1), ['copy q123@ybl', 'open com.phonepe.app null']);
      await _tap(t, 'I have paid');
      await _tap(t, 'Tell the owner');
      expect(repo.calls, ['sent 2026-12 620000 q123@ybl null']);
    });

    testWidgets('copies the ID and the plain amount, and gets a QR for another phone', (t) async {
      await _pump(t, _Repo(), _pay);
      await _tap(t, 'Pay ₹6,200');
      expect(find.byType(QrImageView), findsNothing);
      await t.tap(find.byTooltip('Copy UPI ID'));
      await t.tap(find.byTooltip('Copy amount'));
      await t.pump();
      expect(_phone, ['copy ravi@okaxis', 'copy 6200']);
      expect(find.byTooltip('Copied'), findsNWidgets(2));
      await t.pump(const Duration(seconds: 2));
      await _tap(t, 'Pay from another phone');
      expect(find.byType(QrImageView), findsOneWidget);
    });

    testWidgets('without a payment app sees the ID, the amount and the QR', (t) async {
      await _pump(t, _Repo(), _pay, apps: const []);
      await _tap(t, 'Pay ₹6,200');
      expect(find.textContaining('No payment app found'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.text('Choose your payment app'), findsNothing);
      expect(find.text('I have paid').last, findsOneWidget);
    });

    testWidgets('is told when an app does not open', (t) async {
      await _pump(t, _Repo(), _pay, opens: false);
      await _tap(t, 'Pay ₹6,200');
      await _tap(t, 'PhonePe');
      expect(find.text('That app did not open. Choose another one.'), findsOneWidget);
      expect(find.text('Did you pay?'), findsNothing);
    });

    testWidgets('sees the UPI ID as it is now, not as it was when the app opened', (t) async {
      final repo = _Repo();
      await _pump(t, repo, _pay);
      repo.way = const RentWay(RentWayKind.direct, upi: 'new@okaxis', payee: 'New Owner');
      await _tap(t, 'Pay ₹6,200');
      expect(find.text('new@okaxis'), findsOneWidget);
      expect(find.text('ravi@okaxis'), findsNothing);
      await _tap(t, 'I have paid');
      await _tap(t, 'Tell the owner');
      expect(repo.calls, ['sent 2026-12 620000 new@okaxis null']);
    });

    testWidgets('is stopped before paying when the amount changed or the owner stopped this way', (t) async {
      await _pump(t, _Repo(), _pay, owed: 7000);
      await _tap(t, 'Pay ₹6,200');
      expect(find.textContaining('changed to ₹7,000'), findsOneWidget);
      expect(find.text('Choose your payment app'), findsNothing);

      final repo = _Repo();
      await _pump(t, repo, const SizedBox());
      await _pump(t, repo, _pay);
      repo.way = const RentWay(RentWayKind.desk);
      await _tap(t, 'Pay ₹6,200');
      expect(find.textContaining('Pay at the desk'), findsOneWidget);
      expect(find.text('Choose your payment app'), findsNothing);
    });

    for (final (state, said, more) in [
      ('paid', 'This month is already paid.', 'ask for it back'),
      ('checking', 'Another payment is being checked', 'Do not pay again'),
      ('changed', 'Your rent has changed', 'It is now ₹7,000, so the owner was not told. If you already sent ₹6,200'),
      ('something new', 'The owner was not told', 'Update the app'),
    ]) {
      testWidgets('reads "$said" for $state', (t) async {
        final repo = _Repo()..reply = (state: state, id: null, paise: 700000);
        await _pump(t, repo, _pay);
        await _tap(t, 'I have paid');
        await _tap(t, 'Tell the owner');
        expect(find.text(said), findsOneWidget);
        expect(find.textContaining(more), findsOneWidget);
        await _tap(t, 'OK');
        expect(find.text('Waiting for the owner to confirm'), findsNothing);
      });
    }

    testWidgets('keeps the UPI reference when the message did not get through', (t) async {
      final repo = _Repo()..refuse = const SignupFailure('No connection.');
      await _pump(t, repo, _pay);
      await _tap(t, 'I have paid');
      await t.enterText(find.byType(TextField), '123456789012');
      await _tap(t, 'Tell the owner');
      expect(find.textContaining('No connection. The owner was not told yet.'), findsOneWidget);
      repo.refuse = null;
      await _tap(t, 'I have paid');
      await _tap(t, 'Tell the owner');
      expect(repo.calls, List.filled(2, 'sent 2026-12 620000 ravi@okaxis 123456789012'));
      expect(find.text('Waiting for the owner to confirm'), findsOneWidget);
    });

    for (final kind in RentWayKind.values) {
      testWidgets('cannot pay again while the owner looks (${kind.name}), and can take it back', (t) async {
        final repo = _Repo(way: RentWay(kind, upi: 'ravi@okaxis', payee: 'Ravi', claims: [_sent]));
        await _pump(t, repo, _pay);
        expect(find.text('Waiting for the owner to confirm'), findsOneWidget);
        expect(find.text('₹6,200 for December 2026, sent on 5 Dec 2026'), findsOneWidget);
        expect(find.textContaining('Pay ₹6,200'), findsNothing);
        await _tap(t, 'I did not pay');
        await _tap(t, 'Keep it');
        expect(repo.calls, isEmpty);
        await _tap(t, 'I did not pay');
        await _tap(t, 'I did not pay');
        expect(repo.calls, ['withdraw d1']);
        expect(find.text('Waiting for the owner to confirm'), findsNothing);
      });
    }

    testWidgets('sees the owner\'s answer after coming back to the app', (t) async {
      final repo = _Repo(way: _with(_personal, [_sent]));
      await _pump(t, repo, _pay);
      repo.way = _with(_personal, [
        DirectRent(id: 'd1', month: '2026-12', paise: 620000, state: 'missing', sentAt: DateTime(2026, 12, 5), note: 'Nothing on Friday'),
      ]);
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      await t.pumpAndSettle();
      expect(find.textContaining('did not find ₹6,200, sent on 5 Dec 2026'), findsOneWidget);
      expect(find.textContaining('Nothing on Friday'), findsOneWidget);
      expect(find.text('Pay ₹6,200'), findsOneWidget);
      expect(find.text('I have paid'), findsOneWidget);
    });

    for (final kind in RentWayKind.values) {
      testWidgets('can answer a "not received" whatever the owner chose since (${kind.name})', (t) async {
        final repo = _Repo(way: RentWay(kind, upi: kind == RentWayKind.direct ? 'new@okaxis' : '', payee: 'Ravi', claims: [
          DirectRent(id: 'd0', month: '2026-12', paise: 620000, state: 'missing', sentAt: DateTime(2026, 12, 5), note: 'Nothing on Friday', upi: 'old@okaxis'),
        ]));
        await _pump(t, repo, _pay);
        final other = switch (kind) {
          RentWayKind.payu => find.text('Pay ₹6,200 now'),
          RentWayKind.desk => find.textContaining('Pay at the desk'),
          RentWayKind.direct => find.text('Pay ₹6,200'),
        };
        double top(Finder f) => t.getTopLeft(f).dy;
        expect(other, findsOneWidget);
        expect(top(find.textContaining('Nothing on Friday')), lessThan(top(other)));
        if (kind != RentWayKind.direct) {
          expect(top(find.text('I have paid')), lessThan(top(other)));
          expect(find.text('Straight to the owner. No fee.'), findsNothing);
        }
        await _tap(t, 'I have paid');
        await t.enterText(find.byType(TextField), '123456789012');
        await _tap(t, 'Tell the owner');
        expect(repo.calls, ['sent 2026-12 620000 old@okaxis 123456789012'], reason: 'the UPI ID that money went to');
        expect(find.text('Waiting for the owner to confirm'), findsOneWidget);
        expect(other, findsNothing);
      });
    }

    testWidgets('settles an open PayU payment first', (t) async {
      final repo = _Repo(mine: const [OnlinePayment(txnId: 'PU1', month: '2026-12', paise: 620000, state: 'open')]);
      await _pump(t, repo, _pay);
      expect(repo.calls, ['payu status']);
      expect(find.text('Pay ₹6,200'), findsNothing);
      expect(find.text('Check again'), findsOneWidget);
    });
  });

  group('the owner', () {
    testWidgets('confirms what is in the bank, after one question', (t) async {
      final repo = _Repo(rows: [_sent, DirectRent.fromJson({'id': 'x', 'hostel_id': 'h2', 'tenant_name': 'Bala', 'period_month': '2026-12', 'amount_paise': 100000, 'state': 'sent'})]);
      await _pump(t, repo, _owner);
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('Bala'), findsNothing, reason: 'another property has its own screen');
      expect(find.text('UPI reference 123456789012'), findsOneWidget);
      await _tap(t, 'Received');
      expect(find.text('Is ₹6,200 from Asha in your account?'), findsOneWidget);
      await _tap(t, 'Not now');
      expect(repo.calls, isEmpty);
      await _tap(t, 'Received');
      await _tap(t, 'Yes, received');
      expect(repo.calls, ['decide d1 true null']);
      expect(find.text('Check your bank'), findsNothing);
      expect(find.text('Received'), findsOneWidget, reason: 'now a row of the list');
    });

    testWidgets('says it did not come, with a note, and reads the server\'s refusal', (t) async {
      final repo = _Repo(rows: [_sent])..refuse = const SignupFailure('This one is already decided.');
      await _pump(t, repo, _owner);
      await _tap(t, 'Not received');
      await t.enterText(find.byType(TextField), 'Nothing on Friday');
      await _tap(t, 'Not received');
      expect(find.text('This one is already decided.'), findsOneWidget);
      repo.refuse = null;
      await _tap(t, 'Not received');
      await _tap(t, 'Not received');
      expect(repo.calls, ['decide d1 false Nothing on Friday', 'decide d1 false null']);
    });

    testWidgets('switches the free way on, with the business kind suggested', (t) async {
      final repo = _Repo(mode: const OwnerRentSetup(upi: 'q123@ybl', payee: 'Ravi'));
      await _pump(t, repo, _owner);
      expect(find.text('Off'), findsOneWidget);
      expect(find.text('This is a business UPI ID'), findsNothing);
      await _tap(t, 'Tenants can pay my UPI ID');
      expect(find.text('On'), findsOneWidget);
      await _tap(t, 'This is a business UPI ID');
      expect(find.text('Your UPI ID looks like a business one.'), findsOneWidget);
      await _tap(t, 'Tenants can pay my UPI ID');
      expect(repo.calls, ['direct true true', 'direct true false', 'direct false true']);
    });

    testWidgets('cannot switch it on without a UPI ID, or while PayU is on', (t) async {
      await _pump(t, _Repo(), _owner);
      expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged, isNull);
      await _pump(t, _Repo(), const SizedBox());
      // A PayU route never hides the free way: PayU may not even be connected.
      for (final route in RentRoute.values) {
        await _pump(t, _Repo(), const SizedBox());
        await _pump(t, _Repo(mode: OwnerRentSetup(route: route, upi: 'ravi@okaxis')), _owner);
        expect(t.widget<SwitchListTile>(find.byType(SwitchListTile).first).onChanged, isNotNull, reason: route.wire);
      }
    });

    testWidgets('is warned about a mistyped UPI ID but may save it', (t) async {
      final repo = _Repo(mode: const OwnerRentSetup(upi: 'ravi@okaxis', payee: 'Ravi', directOn: true));
      await _pump(t, repo, _owner);
      await _tap(t, 'Change UPI ID');
      await t.enterText(find.byType(TextField).first, 'ravi@pty');
      await t.pump();
      expect(find.textContaining('We do not know'), findsNothing);
      await t.enterText(find.byType(TextField).first, 'ravi@pytes');
      await t.pump();
      expect(find.text('We do not know @pytes. Did you mean @ptyes?'), findsOneWidget);
      await _tap(t, 'Save');
      expect(repo.calls, ['send to ravi@pytes Ravi']);
    });

    testWidgets('sees on the home page how many wait, per property', (t) async {
      const entry = Scaffold(body: DirectRentsEntry());
      await _pump(t, _Repo(rows: [DirectRent.fromJson({'id': 'x', 'state': 'received', 'hostel_id': 'h1'})]), entry);
      expect(find.text('Check your bank'), findsNothing);
      await _pump(t, _Repo(), const SizedBox());
      await _pump(t, _Repo(rows: [_sent, _sent, DirectRent.fromJson({'id': 'x', 'state': 'sent', 'hostel_id': 'h2', 'hostel_name': 'Hill PG', 'amount_paise': 1})]), entry);
      expect(find.text('2 rent payments to confirm · Lake PG'), findsOneWidget);
      await _tap(t, '1 rent payment to confirm · Hill PG');
      expect(t.widget<OnlineRentScreen>(find.byType(OnlineRentScreen)).hostelId, 'h2');
    });
  });

  // A small phone with the largest text: nothing may overflow.
  group('fits a 320dp phone at 2x text:', () {
    const long = 'Owner With A Long Name Gottumukkala';
    final row = DirectRent(id: 'd', month: '2026-12', paise: 1234550, sentAt: DateTime(2026, 12, 5), utr: '123456789012', tenant: 'Tenant With A Long Name', hostelId: 'h1', note: 'A long note about what the owner saw');
    Future<void> small(WidgetTester t, _Repo repo, Widget home) => _pump(t, repo, home, size: const Size(320, 640), text: 2);

    for (final business in [false, true]) {
      testWidgets('the sheet, business $business', (t) async {
        await small(t, _Repo(way: RentWay(RentWayKind.direct, upi: 'a.very.long.name.for.a.upi.id@okhdfcbank', payee: long, business: business)), _pay);
        await _tap(t, 'Pay ₹6,200');
        await _tap(t, 'Pay from another phone');
        await _tap(t, 'PhonePe');
        expect(t.takeException(), isNull);
        await _tap(t, 'I have paid');
        await t.enterText(find.byType(TextField), '1');
        await _tap(t, 'Tell the owner');
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('waiting, and not found', (t) async {
      await small(t, _Repo(way: _with(_personal, [row])), _pay);
      await _tap(t, 'I did not pay');
      expect(t.takeException(), isNull);
      for (final way in [_personal, const RentWay(RentWayKind.payu), const RentWay(RentWayKind.desk)]) {
        await small(t, _Repo(), const SizedBox());
        await small(t, _Repo(way: _with(way, [DirectRent(id: 'd', month: row.month, paise: row.paise, state: 'missing', sentAt: row.sentAt, note: row.note)])), _pay);
        expect(find.textContaining('did not find'), findsOneWidget);
        expect(t.takeException(), isNull);
      }
    });

    testWidgets('the owner', (t) async {
      await small(t, _Repo(rows: [row], mode: const OwnerRentSetup(upi: 'a.very.long.name.for.a.upi.id@okhdfcbank', payee: long, directOn: true)), _owner);
      await _tap(t, 'Received');
      expect(t.takeException(), isNull);
      await _tap(t, 'Not now');
      await _tap(t, 'Not received');
      expect(t.takeException(), isNull);
      await _tap(t, 'Not now');
      await t.drag(find.byType(ListView), const Offset(0, -900));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await small(t, _Repo(), const SizedBox());
      await small(t, _Repo(rows: [row]), const Scaffold(body: SingleChildScrollView(child: DirectRentsEntry())));
      expect(t.takeException(), isNull);
    });
  });
}
