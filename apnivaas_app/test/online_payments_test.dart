import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/auth/auth_controller.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/data/models/payments.dart';
import 'package:mobile/data/repositories/payments_repository.dart';
import 'package:mobile/data/repositories/signup_repository.dart' show SignupFailure;
import 'package:mobile/features/owner/payments/online_rent_screen.dart';
import 'package:mobile/features/payments/cashfree_checkout.dart';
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
    this.route,
    this.ownerRows = const [],
    this.connection = const PaySetup(keysSet: true, live: true, works: true),
    this.admin = const [],
    this.places = const [],
  });
  final bool on;
  final List<Map> replies;
  final List<OnlinePayment> mine;
  final RentRoute? route;
  final List<OwnerOnlineRent> ownerRows;
  final PaySetup connection;
  final List<AdminPayment> admin;
  final List<PropertyRoute> places;
  final calls = <String>[];
  Object? refuse;

  Future<void> _did(String what) async {
    calls.add(what);
    if (refuse case final e?) throw e;
  }

  @override
  Future<bool> onlineRent() async => on;
  @override
  Future<List<OnlinePayment>> myPayments() async => mine;
  @override
  Future<PayReply> rent(String month, {bool open = false, int? paise, String? email}) async {
    await _did([open ? 'open $paise' : 'status', month, ?email].join(' '));
    return PayReply.fromJson(replies[calls.length - 1]);
  }

  @override
  Future<RentRoute?> ownerRoute(String id) async => route;
  @override
  Future<List<OwnerOnlineRent>> ownerPayments(String id) async => ownerRows;
  @override
  Future<PaySetup> setup() async => connection;
  @override
  Future<PayOverview> overview() async =>
      const PayOverview(attention: 1, monthPaise: 1400000, ready: 1, properties: 2);
  @override
  Future<List<PropertyRoute>> routes() async => places;
  @override
  Future<List<AdminPayment>> payments(String view, {int limit = 50}) async => admin.take(limit).toList();
  @override
  Future<AdminPayment?> payment(String id) async => admin.where((p) => p.txnId == id).firstOrNull;
  @override
  Future<void> setRoute(String id, RentRoute? route, {String? vendorId}) =>
      _did('route $id ${route?.wire} $vendorId');
  @override
  Future<void> closeReview(String id, String note, {bool lost = false}) => _did('close $id $note${lost ? ' lost' : ''}');
  @override
  Future<void> act(String action, String id, {String? reason}) => _did([action, id, ?reason].join(' '));
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A phone with [phone]'s payment apps. Its SDK stays silent until [answer].
class _Sdk extends CashfreeSdk {
  _Sdk([this.phone = const [(id: 'com.phonepe.app', name: 'PhonePe', icon: null), (id: 'net.one97.paytm', name: 'Paytm', icon: null)]]);
  final List<PayApp> phone;
  final opened = <String>[];
  var _answer = Completer<void>();
  void answer() => _answer.complete();

  @override
  Future<List<PayApp>> apps() async => phone;
  @override
  Future<void> open(PayOrder order, {PayApp? app}) {
    opened.add('${order.txnId} ${app?.id ?? 'page'}');
    return (_answer = Completer<void>()).future;
  }
}

/// The phone's own message about the app leaving and coming back.
Future<void> _phone(WidgetTester t, AppLifecycleState state) async {
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/lifecycle', const StringCodec().encodeMessage('$state'), (_) {});
  await t.pump();
}

Future<void> _wait(WidgetTester t, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await t.pump(const Duration(seconds: 1));
  }
}

Future<void> _pump(WidgetTester t, _Repo repo, Widget home, {_Sdk? sdk, Size size = const Size(390, 844), double text = 1}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        authControllerProvider.overrideWith(_OfflineAuth.new),
        paymentsRepositoryProvider.overrideWithValue(repo),
        cashfreeSdkProvider.overrideWithValue(sdk ?? _Sdk()),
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

const _txn = 'APaaaaaaaaaaaaaaaaaaaaaa';
const _ready = {
  'state': 'ready',
  'txn_id': _txn,
  'month': '2026-12',
  'amount_paise': 620000,
  'plan_id': null,
  'session': 'session_abc',
  'environment': 'production',
};
const _none = {'state': 'none'};
const _received = {'state': 'received', 'amount_paise': 620000};

/// Taps Pay and waits for the sheet with the payment apps.
Future<void> _openSheet(WidgetTester t) async {
  await t.tap(find.text('Pay ₹6,200'));
  await t.pump();
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
}

void main() {
  test('an order is only used for the agreed month and amount', () {
    PayOrder parse(Map m) => PayOrder.parse(m, month: '2026-12', paise: 620000);
    expect(parse(_ready).sandbox, isFalse);
    expect(parse({..._ready, 'environment': 'sandbox'}).sandbox, isTrue);
    for (final bad in <Map>[
      {..._ready, 'month': '2026-11'},
      {..._ready, 'amount_paise': 610000},
      {..._ready, 'txn_id': 'PUaaaaaaaaaaaaaaaaaaaaaa'},
      {..._ready, 'txn_id': null},
      {..._ready, 'session': ' '},
      {..._ready, 'session': null},
      {..._ready, 'environment': null},
    ]) {
      expect(() => parse(bad), throwsFormatException, reason: '$bad');
    }
  });

  group('the SDK', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('flutter_cashfree_pg_sdk');
    final order = PayOrder.parse(_ready, month: '2026-12', paise: 620000);
    final calls = <MethodCall>[];
    void phone(FutureOr<Object?> Function(MethodCall) reply) {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c);
        return reply(c);
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    }

    test('lists each app once, the four most used first, and reads an icon with line breaks', () async {
      Map app(String id, String name, [String icon = '']) => {'id': id, 'displayName': name, 'base64Icon': icon};
      phone((_) => [
        app('in.amazon.mShop', 'Amazon', 'not base64!'),
        app('in.org.npci.upiapp', 'BHIM'),
        app('net.one97.paytm', 'Paytm'),
        app('com.google.android.apps.nbu.paisa.user', 'Google Pay'),
        app('com.phonepe.app', 'PhonePe', 'AQID\nBA==\n'),
        app('com.phonepe.app', 'PhonePe'),
      ]);
      final apps = await const CashfreeSdk().apps();
      expect(apps.map((a) => a.name), ['PhonePe', 'Google Pay', 'Paytm', 'BHIM', 'Amazon']);
      expect(apps.first.icon, [1, 2, 3, 4]);
      expect(apps.last.icon, isNull);
    });

    test('a list that fails is an empty list', () async {
      phone((_) => throw PlatformException(code: 'x'));
      expect(await const CashfreeSdk().apps(), isEmpty);
      phone((_) => null);
      expect(await const CashfreeSdk().apps(), isEmpty);
    });

    test('opens exactly the chosen app, or Cashfree\'s page', () async {
      phone((c) => c.method == 'response' ? null : jsonEncode({'status': 'success', 'data': {'order_id': _txn}}));
      await const CashfreeSdk().open(order, app: (id: 'com.phonepe.app', name: 'PhonePe', icon: null));
      expect(calls.last.method, 'doUPIPayment');
      expect(calls.last.arguments, {
        'session': {'environment': 'PRODUCTION', 'order_id': _txn, 'payment_session_id': 'session_abc'},
        'upi': {'channel': 'intent', 'upi_id': 'com.phonepe.app'},
      });
      await const CashfreeSdk().open(order);
      expect(calls.last.method, 'doWebPayment');
    });

    for (final (name, reply) in <(String, Object? Function())>[
      ('a failure', () => jsonEncode({'status': 'failed', 'data': {'status': 'FAILED', 'message': 'm', 'code': 'c', 'type': 't', 'order_id': _txn}})),
      ('a failure with holes in it', () => jsonEncode({'status': 'failed', 'data': {'message': null}})),
      ('an exception', () => jsonEncode({'status': 'exception', 'data': {'message': 'm'}})),
      ('something that is no JSON', () => 'oops'),
      ('a crash of the plugin', () => throw PlatformException(code: 'x')),
    ]) {
      test('$name is an answer, never an error', () async {
        phone((c) => c.method == 'response' ? null : reply());
        await const CashfreeSdk().open(order).timeout(const Duration(seconds: 3));
      });
    }

    test('an answer left from an earlier payment is not taken for this one', () async {
      phone((c) => c.method == 'response'
          ? jsonEncode({'status': 'success', 'data': {'order_id': _txn}})
          : Completer<Object?>().future);
      var answered = false;
      unawaited(const CashfreeSdk().open(order).then((_) => answered = true));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(calls.last.method, 'doWebPayment');
      expect(answered, isFalse);
    });

    test('nor is one that cannot be read', () async {
      phone((c) => c.method == 'response' ? 'oops' : Completer<Object?>().future);
      var answered = false;
      unawaited(const CashfreeSdk().open(order).then((_) => answered = true));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(calls.last.method, 'doWebPayment');
      expect(answered, isFalse);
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
      ({'state': 'waiting'}, 'do not pay again', true),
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
        expect(find.text('Pay ₹6,200'), canPay ? findsOneWidget : findsNothing);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });
    }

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

    testWidgets('pays with the app they tap, and only the server\'s answer counts', (t) async {
      final repo = _Repo(replies: [_ready, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      expect(find.text('Rent for December 2026'), findsOneWidget);
      expect(find.text('Other ways to pay'), findsOneWidget);
      await t.tap(find.text('PhonePe'));
      await t.pump();
      expect(sdk.opened, ['$_txn com.phonepe.app']);
      expect(find.text('Opening PhonePe…'), findsOneWidget);
      expect(find.text('Paytm'), findsNothing);
      sdk.answer();
      await t.pumpAndSettle();
      expect(repo.calls, ['open 620000 2026-12', 'status 2026-12']);
      expect(find.textContaining('marked as paid'), findsOneWidget);
      expect(find.text('Pay ₹6,200'), findsNothing);
    });

    testWidgets('a double tap starts one payment', (t) async {
      final repo = _Repo(replies: [_ready, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await t.tap(find.text('Pay ₹6,200'));
      await t.tap(find.text('Pay ₹6,200'), warnIfMissed: false);
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(find.text('PhonePe'));
      await t.tap(find.text('PhonePe'), warnIfMissed: false);
      await t.tap(find.text('Other ways to pay'), warnIfMissed: false);
      await t.pump();
      expect(sdk.opened, hasLength(1));
      expect(repo.calls, ['open 620000 2026-12']);
      sdk.answer();
      await t.pumpAndSettle();
    });

    testWidgets('"Other ways to pay" opens Cashfree\'s page', (t) async {
      final repo = _Repo(replies: [_ready, _none, _none]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      await t.tap(find.text('Other ways to pay'));
      await t.pump();
      expect(sdk.opened, ['$_txn page']);
      sdk.answer();
      await t.pump();
      await _wait(t, 4);
      await t.pumpAndSettle();
      expect(find.text('The payment was not finished. You can pay again.'), findsOneWidget);
      expect(find.text('Pay ₹6,200'), findsOneWidget);
    });

    testWidgets('without a payment app Cashfree\'s page opens at once', (t) async {
      final repo = _Repo(replies: [_ready, _received]), sdk = _Sdk(const []);
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      expect(sdk.opened, ['$_txn page']);
      expect(find.text('Opening Cashfree…'), findsOneWidget);
      sdk.answer();
      await t.pumpAndSettle();
      expect(find.textContaining('marked as paid'), findsOneWidget);
    });

    testWidgets('the SDK never answers: coming back from the payment app is enough', (t) async {
      addTearDown(() => _phone(t, AppLifecycleState.resumed));
      final repo = _Repo(replies: [_ready, {'state': 'waiting'}, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      await t.tap(find.text('PhonePe'));
      await _phone(t, AppLifecycleState.paused);
      await _wait(t, 60);
      expect(repo.calls, hasLength(1));
      // Cashfree's see-through screen is still over the app: no word about paying another way.
      await _phone(t, AppLifecycleState.inactive);
      await t.pump();
      expect(find.text('Checking…'), findsOneWidget);
      expect(find.textContaining('If nothing opens'), findsNothing);
      await _phone(t, AppLifecycleState.resumed);
      await _wait(t, 6);
      await t.pumpAndSettle();
      expect(repo.calls, ['open 620000 2026-12', 'status 2026-12', 'status 2026-12']);
      expect(find.textContaining('marked as paid'), findsOneWidget);
    });

    testWidgets('nothing opens at all: they are told so, and can pay again', (t) async {
      final repo = _Repo(replies: [_ready, _none, _none]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      await t.tap(find.text('PhonePe'));
      await _wait(t, 26);
      await t.pumpAndSettle();
      expect(find.textContaining('The payment app did not open.'), findsOneWidget);
      expect(find.text('Pay ₹6,200'), findsOneWidget);
    });

    testWidgets('Cashfree refuses before a payment app opens: they are told to choose another way', (t) async {
      final repo = _Repo(replies: [_ready, _none, _none]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      await t.tap(find.text('PhonePe'));
      await t.pump();
      sdk.answer();
      await t.pump();
      await _wait(t, 4);
      await t.pumpAndSettle();
      expect(find.textContaining('The payment app did not open.'), findsOneWidget);
      expect(find.text('Pay ₹6,200'), findsOneWidget);
    });

    testWidgets('an empty SDK screen that they close with Back does not hold them for long', (t) async {
      addTearDown(() => _phone(t, AppLifecycleState.resumed));
      final repo = _Repo(replies: [_ready, _none, _none, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      await t.tap(find.text('PhonePe'));
      await _phone(t, AppLifecycleState.inactive);
      await _wait(t, 30);
      expect(find.textContaining('If nothing opens, go back'), findsOneWidget);
      await _phone(t, AppLifecycleState.resumed);
      await _wait(t, 9);
      await t.pumpAndSettle();
      expect(find.textContaining('The payment app did not open.'), findsOneWidget);

      // It opened late after all: coming back asks the server again.
      await _phone(t, AppLifecycleState.paused);
      await _phone(t, AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(repo.calls, hasLength(4));
      expect(find.textContaining('marked as paid'), findsOneWidget);
    });

    testWidgets('closing the sheet before choosing asks nothing; after choosing it asks the server', (t) async {
      final repo = _Repo(replies: [_ready, _ready, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      expect(repo.calls, hasLength(1));
      await _openSheet(t);
      await t.tap(find.text('Paytm'));
      await t.pump();
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
      expect(repo.calls.last, 'status 2026-12');
      expect(find.textContaining('marked as paid'), findsOneWidget);
    });

    testWidgets('no internet after paying: never invited to pay twice', (t) async {
      final repo = _Repo(replies: [_ready, _received, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      await t.tap(find.text('PhonePe'));
      repo.refuse = const SignupFailure('You are offline.');
      sdk.answer();
      await t.pumpAndSettle();
      expect(find.textContaining('do not pay again'), findsOneWidget);
      expect(find.text('Pay ₹6,200'), findsNothing);
      repo.refuse = null;
      await t.tap(find.text('Check again'));
      await t.pumpAndSettle();
      expect(find.textContaining('marked as paid'), findsOneWidget);
    });

    testWidgets('a bank that stays quiet is asked a few times, then the tenant is told', (t) async {
      final repo = _Repo(replies: [_ready, for (var i = 0; i < 5; i++) {'state': 'waiting'}]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openSheet(t);
      await t.tap(find.text('PhonePe'));
      await t.pump();
      sdk.answer();
      await _wait(t, 16);
      await t.pumpAndSettle();
      expect(repo.calls, hasLength(6));
      expect(find.textContaining('Your bank has not answered yet'), findsOneWidget);
      expect(find.text('Check again'), findsOneWidget);
      // They may only have closed the payment app: the server opens the same order again.
      expect(find.text('Pay ₹6,200'), findsOneWidget);
    });

    testWidgets('an order for another amount is not paid', (t) async {
      final sdk = _Sdk();
      await _pump(t, _Repo(replies: [{..._ready, 'amount_paise': 900000}]), _pay, sdk: sdk);
      await t.tap(find.text('Pay ₹6,200'));
      await t.pumpAndSettle();
      expect(sdk.opened, isEmpty);
      expect(find.textContaining('could not be started'), findsOneWidget);
    });

    testWidgets('an unfinished payment is looked up once, not paid again', (t) async {
      final repo = _Repo(
        replies: [{'state': 'waiting'}],
        mine: const [OnlinePayment(txnId: 'AP1', month: '2026-12', paise: 620000, state: 'open')],
      );
      await _pump(t, repo, _pay);
      expect(repo.calls, ['status 2026-12']);
      expect(find.textContaining('Your bank has not answered yet'), findsOneWidget);
    });

    for (final (name, extra, asks) in <(String, Map, bool)>[
      ('money that is in no rent book yet is asked about first', {'posted': false}, true),
      ('a payment on its way back does not hold the month', {'posted': false, 'refund_state': 'requested'}, false),
      ('nor does one that is in the rent book', {'posted': true}, false),
    ]) {
      testWidgets(name, (t) async {
        final repo = _Repo(
          replies: [{'state': 'checking'}],
          mine: [OnlinePayment.fromJson({'txn_id': 'AP1', 'period_month': '2026-12', 'amount_paise': 900000, 'state': 'captured', ...extra})],
        );
        await _pump(t, repo, _pay);
        expect(repo.calls, asks ? ['status 2026-12'] : isEmpty);
        expect(find.text('Pay ₹6,200'), asks ? findsNothing : findsOneWidget);
      });
    }

    testWidgets('an order nobody paid, left by a closed app, does not stop them', (t) async {
      final repo = _Repo(
        on: false,
        replies: [_none],
        mine: const [OnlinePayment(txnId: 'AP1', month: '2026-12', paise: 620000, state: 'open')],
      );
      await _pump(t, repo, _pay);
      expect(repo.calls, ['status 2026-12']);
      expect(find.textContaining('Pay at the desk'), findsOneWidget);
    });

    testWidgets('a server refusal is shown in the server\'s words', (t) async {
      final repo = _Repo()..refuse = const SignupFailure('Could not reach Cashfree. Do not pay again.');
      await _pump(t, repo, _pay);
      await t.tap(find.textContaining('6,200'));
      await t.pumpAndSettle();
      expect(find.text('Could not reach Cashfree. Do not pay again.'), findsOneWidget);
    });
  });

  group('the owner', () {
    const screen = OnlineRentScreen(hostelId: 'h1');

    for (final (route, said) in [
      (null, 'Ask Apnivaas'),
      (RentRoute.owner, 'Cashfree sends the full rent to your own account'),
      (RentRoute.own, 'The money goes to your Cashfree account'),
    ]) {
      testWidgets('reads "$said"', (t) async {
        await _pump(t, _Repo(route: route), screen);
        expect(find.text(route == null ? 'Off' : 'On'), findsOneWidget);
        expect(find.textContaining(said), findsOneWidget);
        // Nothing to set up here.
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(OutlinedButton), findsNothing);
      });
    }

    testWidgets('sees where each payment is', (t) async {
      await _pump(
        t,
        _Repo(route: RentRoute.owner, ownerRows: [
          for (final money in ['own', 'direct_waiting', 'direct', 'refunded'])
            OwnerOnlineRent.fromJson({
              'txn_id': money, 'tenant_name': 'Asha', 'period_month': '2026-12', 'amount_paise': 500000, 'paid_at': '2026-12-05T10:00:00Z', 'money': money,
            }),
        ]),
        screen,
        size: const Size(390, 1600),
      );
      for (final label in ['In your Cashfree account', 'On its way to you', 'Sent to your account', 'Returned to the tenant']) {
        expect(find.text(label), findsOneWidget);
      }
    });
  });

  group('the Super Admin', () {
    AdminPayment payment(Map extra) => AdminPayment.fromJson({
      'txn_id': 'AP1', 'purpose': 'rent', 'hostel_name': 'Lake PG', 'owner_name': 'Ravi', 'payer_name': 'Asha', 'period_month': '2026-12',
      'amount_paise': 500000, 'state': 'captured', 'route': 'owner', 'captured_at': '2026-12-05T10:00:00Z', 'cf_payment_id': '403993715', 'posted': true, ...extra,
    });

    testWidgets('is told when the Cashfree keys are missing', (t) async {
      await _pump(t, _Repo(connection: const PaySetup(keysSet: false, live: false, works: false)), const SaRentPaymentsScreen());
      expect(find.textContaining('Cashfree is not connected'), findsOneWidget);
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
      expect(repo.calls, ['refund AP1 Paid twice']);
    });

    testWidgets('copies the webhook address, and closes a dispute that is over', (t) async {
      final repo = _Repo(
        connection: const PaySetup(keysSet: true, live: true, works: true, webhook: 'https://db.test/functions/v1/pay-webhook'),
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
      expect(repo.calls, ['close AP1 We won', 'close AP1 Bank paid back lost']);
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

    testWidgets('can ask Cashfree about a paid payment, for a refund whose message was lost', (t) async {
      final repo = _Repo(admin: [payment({})]);
      await _pump(t, repo, const SaRentPaymentsScreen(), size: const Size(390, 1600));
      await t.tap(find.text('Paid'));
      await t.pumpAndSettle();
      await t.tap(find.text('Check with Cashfree'));
      await t.pumpAndSettle();
      expect(repo.calls, ['check AP1']);
    });

    testWidgets('can reach payments older than the newest fifty', (t) async {
      final repo = _Repo(admin: [for (var i = 0; i < 60; i++) payment({'txn_id': 'AP$i', 'payer_name': 'Tenant $i'})]);
      await _pump(t, repo, const SaRentPaymentsScreen(), size: const Size(390, 12000));
      expect(find.text('Tenant 49'), findsOneWidget);
      expect(find.text('Tenant 50'), findsNothing);
      await t.tap(find.text('Show more'));
      await t.pumpAndSettle();
      expect(find.text('Tenant 59'), findsOneWidget);
      expect(find.text('Show more'), findsNothing);
    });

    testWidgets('sends rent again when it did not reach the owner', (t) async {
      final repo = _Repo(admin: [payment({'split_state': 'failed'})]);
      await _pump(t, repo, const SaRentPaymentsScreen(), size: const Size(390, 1600));
      await t.tap(find.text('Not sent to owner'));
      await t.pumpAndSettle();
      await t.tap(find.text('Send to the owner again'));
      await t.pumpAndSettle();
      expect(repo.calls, ['retry_split AP1']);
    });

    testWidgets('is warned before choosing a route while it is not connected', (t) async {
      final repo = _Repo(
        connection: const PaySetup(keysSet: false, live: true, works: false),
        places: const [PropertyRoute(hostelId: 'h1', property: 'Lake PG', owner: 'Ravi')],
      );
      await _pump(t, repo, const SaRentPaymentsScreen(tab: 1), size: const Size(390, 1200));
      await t.tap(find.text('Lake PG'));
      await t.pumpAndSettle();
      expect(find.textContaining('Cashfree is not connected yet'), findsNothing);
      await t.tap(find.text('My own property'));
      await t.pumpAndSettle();
      expect(find.textContaining('Cashfree is not connected yet'), findsOneWidget);
    });

    testWidgets('sets a property\'s route, and sees the server\'s refusal', (t) async {
      final repo = _Repo(places: const [PropertyRoute(hostelId: 'h1', property: 'Lake PG', owner: 'Ravi')])
        ..refuse = const SignupFailure('This owner has no account yet.');
      await _pump(t, repo, const SaRentPaymentsScreen(tab: 1), size: const Size(390, 1200));
      await t.tap(find.text('Lake PG'));
      await t.pumpAndSettle();
      await t.tap(find.text('Owner\'s Cashfree account'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'not a vendor');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.calls, isEmpty);
      expect(find.textContaining('exactly as Cashfree shows it'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'vendor_1');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(find.text('This owner has no account yet.'), findsOneWidget);
      repo.refuse = null;
      await t.tap(find.text('My own property'));
      await t.pumpAndSettle();
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(repo.calls, ['route h1 owner vendor_1', 'route h1 own null']);
    });
  });

  // A small phone with the largest text: nothing may overflow.
  for (final (name, home) in <(String, Widget)>[
    ('pay', _pay),
    ('online rent', const OnlineRentScreen(hostelId: 'h1')),
    for (var i = 0; i < 2; i++) ('admin $i', SaRentPaymentsScreen(tab: i)),
  ]) {
    testWidgets('$name fits a 320dp phone at 2x text', (t) async {
      await _pump(
        t,
        _Repo(
          route: RentRoute.owner,
          ownerRows: [
            OwnerOnlineRent(txnId: 'a', tenant: 'Tenant With A Long Name', month: '2026-12', paise: 1234550, money: RentMoney.directWaiting, paidAt: DateTime(2026)),
          ],
          admin: [AdminPayment.fromJson({'txn_id': 'AP1', 'hostel_name': 'A Property With A Long Name', 'payer_name': 'Tenant With A Long Name', 'period_month': '2026-12', 'amount_paise': 1234550, 'state': 'review'})],
          places: const [PropertyRoute(hostelId: 'h', property: 'A Property With A Long Name', owner: 'Owner With A Long Name', route: RentRoute.owner)],
        ),
        home,
        size: const Size(320, 640),
        text: 2,
      );
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('the sheet fits a 320dp phone at 2x text, with many apps', (t) async {
    final sdk = _Sdk([for (var i = 0; i < 14; i++) (id: 'app$i', name: 'A Payment App With A Long Name $i', icon: null)]);
    await _pump(t, _Repo(replies: [_ready, _received]), _pay, sdk: sdk, size: const Size(320, 640), text: 2);
    await _openSheet(t);
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.text('Other ways to pay'));
    await t.tap(find.text('Other ways to pay'));
    await t.pump();
    expect(t.takeException(), isNull);
    sdk.answer();
    await t.pumpAndSettle();
  });
}
