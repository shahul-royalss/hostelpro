import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/data/models/payments.dart';
import 'package:mobile/data/models/upi.dart';
import 'package:mobile/data/repositories/payments_repository.dart';
import 'package:mobile/data/repositories/signup_repository.dart' show SignupFailure;
import 'package:mobile/features/owner/payments/online_rent_screen.dart';

class _Repo implements PaymentsRepository {
  _Repo({this.mode = const OwnerRentSetup(route: RentRoute.platform), this.rows = const []});
  OwnerRentSetup mode;
  List<OwnerOnlineRent> rows;
  final calls = <String>[];
  Object? refuse, broken;

  Future<void> _did(String what) async {
    calls.add(what);
    if (refuse case final e?) throw e;
  }

  @override
  Future<OwnerRentSetup> ownerSetup(String id) async {
    if (broken case final e?) throw e;
    return mode;
  }

  @override
  Future<List<OwnerOnlineRent>> ownerPayments(String id) async => rows;
  @override
  Future<void> saveSendTo(String id, {required String upi, required String payee}) async {
    await _did('send $id to $upi $payee');
    mode = OwnerRentSetup(route: mode.route, upi: upi, payee: payee);
  }

  @override
  Future<void> transferArrived(String id) => _did('arrived $id');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

OwnerOnlineRent _rent(String money, {String id = 'AP1', String? payout, bool open = false}) => OwnerOnlineRent.fromJson({
  'txn_id': id,
  'tenant_name': 'Asha',
  'period_month': '2026-12',
  'amount_paise': 500000,
  'paid_at': '2026-12-05T10:00:00Z',
  'money': money,
  if (payout != null) ...{
    'payout_id': payout,
    'bank_ref': '634512345678',
    'sent_on': '2026-12-07',
    'sent_paise': 1000000,
    'sent_open': open,
  },
});

const _screen = OnlineRentScreen(hostelId: 'h1');
const _known = OwnerRentSetup(route: RentRoute.platform, upi: 'ravi@okaxis', payee: 'Ravi Kumar');

Future<void> _pump(WidgetTester t, _Repo repo, Widget home, {Size size = const Size(390, 844), double text = 1}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      retry: (_, _) => null,
      overrides: [paymentsRepositoryProvider.overrideWithValue(repo)],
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

Future<void> _tap(WidgetTester t, String text) async {
  await t.ensureVisible(find.text(text).last);
  await t.pumpAndSettle();
  await t.tap(find.text(text).last);
  await t.pumpAndSettle();
}

void main() {
  test('a mistyped UPI handle is noticed, a known one is not', () {
    expect(unknownHandle('ravi@pytes'), (handle: 'pytes', guess: 'ptyes'));
    expect(unknownHandle('ravi@okicic'), (handle: 'okicic', guess: 'okicici'));
    expect(unknownHandle('ravi@ybi')?.guess, 'ybl');
    expect(unknownHandle('ravi@somethingnew'), (handle: 'somethingnew', guess: null));
    for (final fine in ['ravi@ptyes', 'RAVI@OKAXIS', 'ravi', 'ravi@']) {
      expect(unknownHandle(fine), isNull, reason: fine);
    }
    expect(knownUpiHandles.toSet(), hasLength(knownUpiHandles.length));
    expect(normalizeVpa(' Ravi @OkAxis '), 'ravi@okaxis');
  });

  for (final (route, chip, said) in [
    (RentRoute.platform, 'On', 'Tenants pay in the app. Apnivaas sends you the full rent.'),
    (RentRoute.owner, 'On', 'Tenants pay in the app. Cashfree sends the full rent to your own account.'),
    (RentRoute.own, 'On', 'Tenants pay in the app. The money goes to your Cashfree account.'),
    (RentRoute.off, 'Off', 'Tenants pay at the desk. Ask Apnivaas to switch on online rent.'),
    (null, 'Off', 'Tenants pay at the desk. Ask Apnivaas to switch on online rent.'),
  ]) {
    testWidgets('route $route: says so, and asks for a UPI ID only when Apnivaas sends the rent', (t) async {
      await _pump(t, _Repo(mode: OwnerRentSetup(route: route)), _screen);
      expect(find.text(chip), findsOneWidget);
      expect(find.text(said), findsOneWidget);
      expect(find.text('Send my rent to'), route == RentRoute.platform ? findsOneWidget : findsNothing);
      expect(find.text('Payments'), chip == 'On' ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('rent collected before the route changed still needs the UPI ID', (t) async {
    await _pump(t, _Repo(mode: const OwnerRentSetup(route: RentRoute.off), rows: [_rent('in_transit')]), _screen);
    expect(find.textContaining('5,000 of rent is waiting to be sent to you. Add your UPI ID'), findsOneWidget);
    expect(find.text('Add UPI ID'), findsOneWidget);
  });

  testWidgets('adds a UPI ID, after the checks', (t) async {
    final repo = _Repo();
    await _pump(t, repo, _screen);
    await _tap(t, 'Add UPI ID');
    await _tap(t, 'Save');
    expect(find.text('Enter a valid UPI ID, like name@okhdfcbank.'), findsOneWidget);
    expect(find.text('Enter the payee name as your UPI app shows it.'), findsOneWidget);
    expect(repo.calls, isEmpty);

    await t.enterText(find.byType(TextField).first, 'Ravi@pty');
    await t.pump();
    expect(find.textContaining('We do not know'), findsNothing, reason: 'still half typed');
    await t.enterText(find.byType(TextField).first, 'Ravi@pytes');
    await t.pump();
    expect(find.text('We do not know @pytes. Did you mean @ptyes?'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Ravi@ptyes');
    await t.enterText(find.byType(TextField).last, ' Ravi Kumar ');
    await _tap(t, 'Save');
    expect(repo.calls, ['send h1 to ravi@ptyes Ravi Kumar']);
    expect(find.text('ravi@ptyes'), findsOneWidget);
    expect(find.text('Change UPI ID'), findsOneWidget);
  });

  testWidgets('an unknown handle may be saved, and a refusal is shown in the server\'s words', (t) async {
    final repo = _Repo(mode: _known)..refuse = const SignupFailure('Confirm it is you first.');
    await _pump(t, repo, _screen);
    await _tap(t, 'Change UPI ID');
    await t.enterText(find.byType(TextField).first, 'ravi@somethingnew');
    await _tap(t, 'Save');
    expect(repo.calls, ['send h1 to ravi@somethingnew Ravi Kumar']);
    expect(find.text('Confirm it is you first.'), findsOneWidget);
  });

  testWidgets('one card per transfer on its way, confirmed once', (t) async {
    final repo = _Repo(mode: _known, rows: [
      _rent('sent', id: 'AP1', payout: 'p1', open: true),
      _rent('sent', id: 'AP2', payout: 'p1', open: true),
      _rent('received', id: 'AP3', payout: 'p0'),
    ]);
    await _pump(t, repo, _screen, size: const Size(390, 1600));
    expect(find.textContaining('10,000 was sent to you'), findsOneWidget);
    expect(find.textContaining('Bank reference 634512345678'), findsOneWidget);

    repo.refuse = const SignupFailure('No connection.');
    await _tap(t, 'It is in my bank');
    expect(find.text('No connection.'), findsOneWidget);

    repo
      ..refuse = null
      ..rows = [_rent('received', id: 'AP1', payout: 'p1')];
    await _tap(t, 'It is in my bank');
    expect(repo.calls, ['arrived p1', 'arrived p1']);
    expect(find.text('It is in my bank'), findsNothing);
    expect(find.text('Received'), findsOneWidget);
  });

  testWidgets('says where every rent is', (t) async {
    await _pump(
      t,
      _Repo(mode: _known, rows: [
        for (final m in RentMoney.values) _rent(m.wire, id: m.wire),
      ]),
      _screen,
      size: const Size(390, 2400),
    );
    for (final m in RentMoney.values) {
      expect(find.text(m.label), findsOneWidget, reason: m.wire);
    }
  });

  testWidgets('empty, and failed with a way to try again', (t) async {
    await _pump(t, _Repo(mode: _known), _screen);
    expect(find.text('Rent your tenants pay in the app will show here.'), findsOneWidget);
    final repo = _Repo(mode: _known)..broken = const SignupFailure('No connection.');
    await _pump(t, repo, _screen);
    expect(find.text('No connection.'), findsOneWidget);
    repo.broken = null;
    await _tap(t, 'Try again');
    expect(find.text('ravi@okaxis'), findsOneWidget);
  });

  testWidgets('the home row shows only while rent waits without a UPI ID', (t) async {
    const entry = Scaffold(body: SendToNeededEntry(hostelId: 'h1', property: 'Lake PG'));
    for (final quiet in [
      _Repo(),
      _Repo(mode: _known, rows: [_rent('in_transit')]),
      _Repo(rows: [_rent('refunded'), _rent('own')]),
      _Repo(rows: [_rent('in_transit')])..broken = const SignupFailure('No connection.'),
    ]) {
      await _pump(t, quiet, entry);
      expect(find.text('Add your UPI ID'), findsNothing);
    }
    await _pump(t, _Repo(rows: [_rent('in_transit'), _rent('with_cashfree', id: 'AP2')]), entry);
    expect(find.textContaining('10,000 of rent is waiting to be sent to you · Lake PG'), findsOneWidget);
    await _tap(t, 'Add your UPI ID');
    expect(find.byType(OnlineRentScreen), findsOneWidget);
  });

  testWidgets('rent the bank disputes or that is going back is on hold, and not counted as waiting', (t) async {
    await _pump(t, _Repo(rows: [_rent('in_transit'), _rent('held', id: 'AP2')]), _screen);
    expect(find.text('On hold'), findsOneWidget);
    expect(find.textContaining('5,000 of rent is waiting'), findsOneWidget);
    expect(find.textContaining('10,000'), findsNothing);
  });

  testWidgets('fits a 320dp phone at 2x text', (t) async {
    const small = Size(320, 640);
    final repo = _Repo(rows: [_rent('in_transit'), _rent('sent', id: 'AP2', payout: 'p1', open: true)]);
    await _pump(t, repo, _screen, size: small, text: 2);
    await t.drag(find.byType(ListView), const Offset(0, -3000));
    await t.pumpAndSettle();
    await t.drag(find.byType(ListView), const Offset(0, 3000));
    await t.pumpAndSettle();
    await _tap(t, 'Add UPI ID');
    await t.enterText(find.byType(TextField).first, 'ravi@pytes');
    await _tap(t, 'Save');
    await _pump(t, repo, const Scaffold(body: SendToNeededEntry(hostelId: 'h1', property: 'Lake View PG')), size: small, text: 2);
    expect(t.takeException(), isNull);
  });
}
