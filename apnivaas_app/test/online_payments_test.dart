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
  });
  final bool on;
  final List<Map> replies;
  final List<OnlinePayment> mine;
  final RentRoute? route;
  final List<OwnerOnlineRent> ownerRows;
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
  Future<PayReply> rent(String month, {bool open = false, int? paise, String? email, String? seen}) async {
    await _did([open ? 'open $paise' : 'status', month, ?email, ?seen].join(' '));
    return PayReply.fromJson(replies[calls.length - 1]);
  }

  @override
  Future<OwnerRentSetup> ownerSetup(String id) async => OwnerRentSetup(route: route);
  @override
  Future<List<OwnerOnlineRent>> ownerPayments(String id) async => ownerRows;
  @override
  Future<PayOverview> overview() async =>
      const PayOverview(attention: 1, monthPaise: 1400000, ready: 1, properties: 2);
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

/// Its page stays open until [answer].
class _Sdk extends CashfreeSdk {
  final opened = <String>[];
  var _answer = Completer<PayError?>();
  void answer([PayError? e]) => _answer.complete(e);

  @override
  Future<PayError?> open(PayOrder order) {
    opened.add(order.txnId);
    return (_answer = Completer<PayError?>()).future;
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

/// Taps Pay. Cashfree's page opens at once.
Future<void> _openPage(WidgetTester t) async {
  await t.tap(find.text('Pay ₹6,200'));
  await t.pump();
  await t.pump();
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

    test('opens Cashfree\'s own page for exactly this order', () async {
      phone((c) => c.method == 'response' ? null : jsonEncode({'status': 'success', 'data': {'order_id': _txn}}));
      expect(await const CashfreeSdk().open(order), isNull);
      expect(calls.last.method, 'doWebPayment');
      expect((calls.last.arguments as Map)['session'],
          {'environment': 'PRODUCTION', 'order_id': _txn, 'payment_session_id': 'session_abc'});
    });

    test('a reason is cut to what may be shown, sent and logged', () {
      expect(PayError('payment_failed', 'Not "paid" by\n a.b@okaxis (x)').text, 'payment_failed: Not paid by x');
      expect(PayError('c', 'y' * 500).text, hasLength(160));
    });

    for (final (name, said, reply) in <(String, String, Object? Function())>[
      ('a failure', 'c: m', () => jsonEncode({'status': 'failed', 'data': {'status': 'FAILED', 'message': 'm', 'code': 'c', 'type': 't', 'order_id': _txn}})),
      ('a failure with holes in it', 'sdk_error: the answer could not be read', () => jsonEncode({'status': 'failed', 'data': {'message': null}})),
      ('an exception', 'invalid_request: m', () => jsonEncode({'status': 'exception', 'data': {'message': 'm'}})),
      ('something that is no JSON', 'sdk_error: the answer could not be read', () => 'oops'),
      ('a crash of the plugin', 'sdk_error: the answer could not be read', () => throw PlatformException(code: 'x')),
    ]) {
      test('$name is an answer with a reason, never a crash', () async {
        phone((c) => c.method == 'response' ? null : reply());
        final e = await const CashfreeSdk().open(order).timeout(const Duration(seconds: 3));
        expect(e?.text, said);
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

    testWidgets('one tap opens Cashfree\'s page, and only the server\'s answer counts', (t) async {
      final repo = _Repo(replies: [_ready, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openPage(t);
      expect(sdk.opened, [_txn]);
      expect(find.text('Opening Cashfree…'), findsOneWidget);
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
      await t.pump();
      expect(sdk.opened, hasLength(1));
      expect(repo.calls, ['open 620000 2026-12']);
      sdk.answer();
      await t.pumpAndSettle();
    });

    // Every way the page can end without money: what they read, the reason under it, and what the server is told.
    for (final (error, said, small) in <(PayError?, String, bool)>[
      (null, 'The payment was not finished. You can pay again.', false),
      (PayError('action_cancelled', 'action has been cancelled'), 'The payment was not finished. You can pay again.', false),
      (PayError('order_expired', 'order is no longer active'), 'The payment was not finished. You can pay again.', true),
      (PayError('no_internet_connection', 'check your internet connection'), 'Cashfree did not open. Check your internet, then pay again.', true),
      (
        PayError('installer_package_not_approved', 'com.google.android.packageinstaller is not a trusted source.'),
        'Cashfree takes payments only in the app from Google Play. Delete this app, install Apnivaas from Google Play, then pay.',
        true,
      ),
    ]) {
      testWidgets('Cashfree ends with ${error?.code}', (t) async {
        final repo = _Repo(replies: [_ready, _none, _none]), sdk = _Sdk();
        await _pump(t, repo, _pay, sdk: sdk);
        await _openPage(t);
        sdk.answer(error);
        await t.pump();
        await _wait(t, 4);
        await t.pumpAndSettle();
        expect(repo.calls, ['open 620000 2026-12', ['status 2026-12', ?error?.text].join(' '), 'status 2026-12']);
        expect(find.text(said), findsOneWidget);
        expect(find.textContaining('Cashfree: '), small ? findsOneWidget : findsNothing);
        if (small) expect(find.text('Cashfree: ${error!.text}'), findsOneWidget);
        expect(find.text('Pay ₹6,200'), findsOneWidget);
      });
    }

    testWidgets('an error of the page never hides that the money arrived', (t) async {
      final repo = _Repo(replies: [_ready, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openPage(t);
      sdk.answer(PayError('payment_failed', 'x'));
      await t.pumpAndSettle();
      expect(find.textContaining('marked as paid'), findsOneWidget);
      expect(find.textContaining('Cashfree: '), findsNothing);
    });

    testWidgets('the page closes without a word: coming back is enough', (t) async {
      addTearDown(() => _phone(t, AppLifecycleState.resumed));
      final repo = _Repo(replies: [_ready, {'state': 'waiting'}, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openPage(t);
      // The page lies over the app, then a payment app takes the whole screen.
      await _phone(t, AppLifecycleState.inactive);
      await _wait(t, 40);
      await _phone(t, AppLifecycleState.paused);
      await _wait(t, 60);
      await _phone(t, AppLifecycleState.inactive);
      await _wait(t, 40);
      expect(repo.calls, hasLength(1));
      await _phone(t, AppLifecycleState.resumed);
      await _wait(t, 8);
      await t.pumpAndSettle();
      expect(repo.calls, ['open 620000 2026-12', 'status 2026-12 ${PayError.noAnswer.text}', 'status 2026-12']);
      expect(find.textContaining('marked as paid'), findsOneWidget);
    });

    testWidgets('nothing opens at all: they are told so, can pay again, and a late page is noticed', (t) async {
      addTearDown(() => _phone(t, AppLifecycleState.resumed));
      final repo = _Repo(replies: [_ready, _none, _none, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openPage(t);
      await _wait(t, 36);
      await t.pumpAndSettle();
      expect(repo.calls[1], 'status 2026-12 ${PayError.nothingOpened.text}');
      expect(find.text('Cashfree did not open. Check your internet, then pay again.'), findsOneWidget);
      expect(find.text('Pay ₹6,200'), findsOneWidget);

      await _phone(t, AppLifecycleState.paused);
      await _phone(t, AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(repo.calls, hasLength(4));
      expect(find.textContaining('marked as paid'), findsOneWidget);
    });

    testWidgets('no internet after paying: never invited to pay twice', (t) async {
      final repo = _Repo(replies: [_ready, _received, _received]), sdk = _Sdk();
      await _pump(t, repo, _pay, sdk: sdk);
      await _openPage(t);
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
      await _openPage(t);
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

  // A small phone with the largest text: nothing may overflow.
  for (final (name, home) in <(String, Widget)>[
    ('pay', _pay),
    ('online rent', const OnlineRentScreen(hostelId: 'h1')),
  ]) {
    testWidgets('$name fits a 320dp phone at 2x text', (t) async {
      await _pump(
        t,
        _Repo(
          route: RentRoute.owner,
          ownerRows: [
            OwnerOnlineRent(txnId: 'a', tenant: 'Tenant With A Long Name', month: '2026-12', paise: 1234550, money: RentMoney.directWaiting, paidAt: DateTime(2026)),
          ],
        ),
        home,
        size: const Size(320, 640),
        text: 2,
      );
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('a reason from Cashfree fits a 320dp phone at 2x text', (t) async {
    final sdk = _Sdk();
    await _pump(t, _Repo(replies: [_ready, _none, _none]), _pay, sdk: sdk, size: const Size(320, 640), text: 2);
    await _openPage(t);
    sdk.answer(PayError('installer_package_not_approved', 'com.google.android.packageinstaller ' * 5));
    await t.pump();
    await _wait(t, 4);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.textContaining('Cashfree: installer_package_not_approved'), findsOneWidget);
  });
}
