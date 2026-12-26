import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/data/models/payments.dart';
import 'package:mobile/data/repositories/signup_repository.dart' show SignupFailure;
import 'package:mobile/features/super_admin/data/sa_providers.dart';
import 'package:mobile/features/super_admin/sa_hostel_detail_screen.dart';
import 'package:mobile/features/super_admin/sa_money_screen.dart';

import 'support/sa_fakes.dart';

/// Money, on a phone tall enough that no list hides its end.
Future<void> _open(WidgetTester t, SaFake f, {int tab = 0, Widget? home}) async {
  t.view.physicalSize = const Size(390, 2600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(f.app(MaterialApp(
    theme: ApnivaasTheme.light(),
    home: home ?? const Scaffold(body: SaMoneyScreen()),
  )));
  await t.pumpAndSettle();
  if (tab > 0) {
    await t.element(find.byType(SaMoneyScreen)).goMoney(tab);
    await t.pumpAndSettle();
  }
  f.calls.clear();
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.tap(f);
  await t.pumpAndSettle();
}

List<String> _writes(SaFake f) => [for (final c in f.calls) if (!c.startsWith('payments ') && !c.startsWith('list ')) c];

void main() {
  Map payment(Map extra) => {
    'txn_id': 'AP1', 'purpose': 'rent', 'hostel_name': 'Lake PG', 'owner_name': 'Ravi', 'payer_name': 'Asha',
    'period_month': '2026-12', 'amount_paise': 500000, 'state': 'captured', 'route': 'platform',
    'captured_at': '2026-12-05T10:00:00Z', 'cf_payment_id': '403993715', 'posted': true, ...extra,
  };

  group('Payments', () {
    testWidgets('says when the Cashfree keys are missing', (t) async {
      final f = SaFake()
        ..payments = []
        ..connection = const PaySetup(keysSet: false, live: false, works: false);
      await _open(t, f);
      expect(find.text('Cashfree is not connected'), findsOneWidget);
      expect(find.text('No payments yet'), findsOneWidget);
    });

    testWidgets('the switch asks first, then changes the general setting', (t) async {
      final f = SaFake();
      await _open(t, f);
      expect(t.widget<Switch>(find.byType(Switch)).value, isTrue);
      await _tap(t, find.byType(Switch));
      await _tap(t, find.text('Cancel'));
      expect(_writes(f), isEmpty);
      await _tap(t, find.byType(Switch));
      await _tap(t, find.widgetWithText(FilledButton, 'Stop'));
      expect(_writes(f), ['collect false']);
      expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
      expect(find.textContaining('Only properties with their own setting'), findsOneWidget);
      await _tap(t, find.byType(Switch));
      expect(find.textContaining('Owners need version 1.12 of the app to give their UPI ID.'), findsOneWidget);
      await _tap(t, find.widgetWithText(FilledButton, 'Collect'));
      expect(_writes(f), ['collect false', 'collect true']);
    });

    testWidgets('a refused switch stays as it was and says why', (t) async {
      final f = SaFake()..refuse = const SignupFailure('Sign in with two steps first.');
      await _open(t, f);
      await _tap(t, find.byType(Switch));
      await _tap(t, find.widgetWithText(FilledButton, 'Stop'));
      expect(find.text('Sign in with two steps first.'), findsOneWidget);
      expect(t.widget<Switch>(find.byType(Switch)).value, isTrue);
    });

    testWidgets('the switch cannot be used while the setting is unknown', (t) async {
      await _open(t, SaFake()..broken = Exception('offline'));
      expect(t.widget<Switch>(find.byType(Switch)).onChanged, isNull);
      expect(find.text("This didn't load"), findsOneWidget);
    });

    testWidgets('filters by what needs a decision', (t) async {
      final f = SaFake();
      await _open(t, f);
      expect(find.text('Kiran S'), findsOneWidget);
      await _tap(t, find.text('Needs you 1'));
      expect(find.text('Asha Rao'), findsOneWidget);
      expect(find.text('Kiran S'), findsNothing);
      await _tap(t, find.text('Waiting'));
      expect(find.text('Nothing is waiting'), findsOneWidget);
    });

    testWidgets('refunds extra money, with a reason', (t) async {
      final f = SaFake()..payments = [payment({'posted': false, 'note': 'The month was already paid.'})];
      await _open(t, f);
      await _tap(t, find.text('Refund this'));
      await _tap(t, find.widgetWithText(OutlinedButton, 'Refund'));
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Refund')).onPressed, isNull);
      await t.enterText(find.byType(TextField), 'Paid twice');
      await t.pump();
      await _tap(t, find.widgetWithText(FilledButton, 'Refund'));
      expect(_writes(f), ['refund AP1 Paid twice']);
    });

    testWidgets('checks a payment with Cashfree and closes one that was not paid', (t) async {
      final f = SaFake()..payments = [payment({'state': 'review', 'posted': false})];
      await _open(t, f);
      await _tap(t, find.text('Check in Cashfree'));
      await _tap(t, find.text('Check with Cashfree'));
      await _tap(t, find.text('Close as not paid'));
      await t.enterText(find.byType(TextField), 'Not paid there');
      await t.pump();
      await _tap(t, find.widgetWithText(FilledButton, 'Close'));
      expect(_writes(f), ['check AP1', 'close AP1 Not paid there false']);
    });

    testWidgets('closes a dispute that is over, won or lost', (t) async {
      final f = SaFake()..payments = [payment({'disputed_at': '2026-12-20T10:00:00Z'})];
      await _open(t, f);
      await _tap(t, find.text('Disputed'));
      for (final (button, note) in [('Dispute won', 'We won'), ('Dispute lost', 'Bank paid back')]) {
        await _tap(t, find.text(button));
        await t.enterText(find.byType(TextField), note);
        await t.pump();
        await _tap(t, find.text('Save'));
      }
      expect(_writes(f), ['close AP1 We won false', 'close AP1 Bank paid back true']);
    });

    testWidgets('sends a failed split again, but never rent that was partly returned', (t) async {
      final f = SaFake()..payments = [payment({'route': 'owner', 'split_state': 'failed'})];
      await _open(t, f);
      await _tap(t, find.text('Not sent to owner'));
      await _tap(t, find.text('Send to the owner again'));
      expect(_writes(f), ['retry_split AP1']);

      final g = SaFake()..payments = [payment({'route': 'owner', 'split_state': 'failed', 'refund_state': 'done', 'refunded_paise': 100000})];
      await t.pumpWidget(const SizedBox());
      await _open(t, g);
      await _tap(t, find.text('Not sent to owner'));
      expect(find.text('Send to the owner again'), findsNothing);
      await _tap(t, find.widgetWithText(OutlinedButton, 'Refund'));
      expect(find.text('Refund ₹4,000?'), findsOneWidget);
    });

    testWidgets('a payment tells where its money is, and its transfer can be undone', (t) async {
      final f = SaFake();
      await _open(t, f);
      await _tap(t, find.text('Divya N'));
      expect(find.text('₹8,823 on 21 Dec 2026'), findsOneWidget);
      expect(find.text('₹177'), findsOneWidget);
      expect(find.text('UTR635001'), findsOneWidget);
      await _tap(t, find.text('Undo the transfer to the owner'));
      await _tap(t, find.widgetWithText(FilledButton, 'Undo'));
      expect(_writes(f), ['undo p1']);
    });

    testWidgets('a refusal stays on the payment', (t) async {
      final f = SaFake()..refuse = const SignupFailure('Cashfree did not answer. Try again.');
      await _open(t, f);
      await _tap(t, find.text('Asha Rao'));
      await _tap(t, find.text('Check with Cashfree'));
      expect(find.text('Cashfree did not answer. Try again.'), findsOneWidget);
    });
  });

  group('To send', () {
    testWidgets('starts with what is in the bank, and records exactly that transfer', (t) async {
      final f = SaFake();
      await _open(t, f, tab: SaMoneyTabs.toSend);
      expect(find.text('₹24,500 to send'), findsOneWidget);
      expect(find.text('₹18,000 is in your bank. The rest is still with Cashfree.'), findsOneWidget);
      expect(find.text('The owner gets the full rent. Cashfree\'s fee is paid by you.'), findsOneWidget);
      expect(find.text('owner@example'), findsOneWidget);
      expect(find.textContaining('The owner has not added a UPI ID'), findsOneWidget);
      // Nothing of the second owner's rent has arrived, so there is nothing ticked to send.
      expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Tick what you sent')).onPressed, isNull);

      await _tap(t, find.textContaining('Neha Gupta'));
      await _tap(t, find.text('I sent ₹9,000'));
      expect(find.textContaining('Make one transfer for each property.'), findsOneWidget);
      await _tap(t, find.text('Save'));
      expect(find.textContaining('Enter the reference'), findsOneWidget);
      expect(_writes(f), isEmpty);
      await t.enterText(find.byType(TextField), ' utr123 ');
      await _tap(t, find.text('Save'));
      final today = DateTime.now().toIso8601String().substring(0, 10);
      expect(_writes(f), ['sent AP6 utr123 900000 $today']);
      expect(find.textContaining('is told that the rent is on its way'), findsOneWidget);
    });

    testWidgets('a refused transfer keeps the sheet and says why', (t) async {
      final f = SaFake()..refuse = const SignupFailure('This bank reference was used before.');
      await _open(t, f, tab: SaMoneyTabs.toSend);
      await _tap(t, find.text('I sent ₹18,000'));
      await t.enterText(find.byType(TextField), 'UTR635001');
      await _tap(t, find.text('Save'));
      expect(find.text('This bank reference was used before.'), findsOneWidget);
      expect(find.text('You sent ₹18,000'), findsOneWidget);
    });

    testWidgets('the owner can be called', (t) async {
      final f = SaFake();
      await _open(t, f, tab: SaMoneyTabs.toSend);
      await _tap(t, find.byTooltip('Call Ramesh Kumar'));
      expect(_writes(f), ['dial +91 90000 00001']);
    });

    testWidgets('nothing to send, and a list that did not load', (t) async {
      await _open(t, SaFake()..payables = [], tab: SaMoneyTabs.toSend);
      expect(find.text('Nothing to send'), findsOneWidget);
      expect(find.textContaining('fee is paid by you'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await _open(t, SaFake()..broken = Exception('offline'), tab: SaMoneyTabs.toSend);
      expect(find.text('Nothing to send'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
    });
  });

  group('Sent', () {
    testWidgets('a transfer can be undone only while the owner has not confirmed it', (t) async {
      final f = SaFake();
      await _open(t, f, tab: SaMoneyTabs.sent);
      expect(find.text('Owner has it'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      await _tap(t, find.text('Undo'));
      expect(find.textContaining('₹27,000 for Farhan Ali goes back'), findsOneWidget);
      await _tap(t, find.text('Keep it'));
      expect(_writes(f), isEmpty);
      await _tap(t, find.text('Undo'));
      await _tap(t, find.widgetWithText(FilledButton, 'Undo'));
      expect(_writes(f), ['undo p2']);
    });

    testWidgets('empty and failed', (t) async {
      await _open(t, SaFake()..payouts = [], tab: SaMoneyTabs.sent);
      expect(find.text('Nothing sent yet'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await _open(t, SaFake()..broken = Exception('offline'), tab: SaMoneyTabs.sent);
      expect(find.text('Try again'), findsOneWidget);
    });
  });

  testWidgets('Plans lists by state, and by type of property', (t) async {
    final f = SaFake();
    await _open(t, f, tab: SaMoneyTabs.plans);
    expect(find.text('Green View PG'), findsOneWidget);
    await _tap(t, find.text('Ended 1'));
    expect(find.text('Sunrise Residency for Working Women'), findsOneWidget);
    expect(find.text('Green View PG'), findsNothing);
    await _tap(t, find.text('All types of property'));
    await _tap(t, find.text('Homes & Flats').last);
    expect(f.calls.last, 'list ended apartments');
  });

  group('A property\'s online rent', () {
    testWidgets('follows the general setting until it gets its own, and shows a refusal', (t) async {
      final f = SaFake();
      await _open(t, f, home: const SaHostelDetailScreen(hostelId: 'h1'));
      expect(find.text('It follows the general setting in Money.'), findsOneWidget);
      await _tap(t, find.text('Change'));
      await _tap(t, find.text('Owner\'s Cashfree account'));
      await t.enterText(find.byType(TextField), 'not a vendor');
      await _tap(t, find.text('Save'));
      expect(find.textContaining('exactly as Cashfree shows it'), findsOneWidget);
      expect(_writes(f), isEmpty);
      f.refuse = const SignupFailure('This owner has no account yet.');
      await t.enterText(find.byType(TextField), 'vendor_1');
      await _tap(t, find.text('Save'));
      expect(find.text('This owner has no account yet.'), findsOneWidget);
      f.refuse = null;
      await _tap(t, find.text('My own property'));
      await _tap(t, find.text('Save'));
      expect(_writes(f), ['route h1 owner vendor_1', 'route h1 own null']);
    });

    testWidgets('goes back to the general setting', (t) async {
      final f = SaFake();
      await _open(t, f, home: const SaHostelDetailScreen(hostelId: 'h3'));
      expect(find.text('This property has its own setting.'), findsOneWidget);
      await _tap(t, find.text('Change'));
      await _tap(t, find.text('General setting'));
      await _tap(t, find.text('Save'));
      expect(_writes(f), ['route h3 null null']);
    });

    testWidgets('warns while Cashfree is not connected', (t) async {
      final f = SaFake()..connection = const PaySetup(keysSet: false, live: true, works: false);
      await _open(t, f, home: const SaHostelDetailScreen(hostelId: 'h1'));
      await _tap(t, find.text('Change'));
      expect(find.textContaining('Cashfree is not connected yet'), findsOneWidget);
    });
  });
}
