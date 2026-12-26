import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/notify/opened_link.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/data/models/models.dart';
import 'package:mobile/data/models/payments.dart';
import 'package:mobile/data/repositories/signup_repository.dart' show SignupFailure;
import 'package:mobile/features/super_admin/create/create_wizard_screen.dart';
import 'package:mobile/features/super_admin/data/sa_providers.dart';
import 'package:mobile/features/super_admin/data/sa_round3.dart' show SaDeletedAccount;
import 'package:mobile/features/super_admin/sa_deletions_screen.dart';
import 'package:mobile/features/super_admin/sa_hostel_detail_screen.dart';
import 'package:mobile/features/super_admin/sa_hostels_screen.dart';
import 'package:mobile/features/super_admin/sa_more_screen.dart';
import 'package:mobile/features/super_admin/sa_security_screen.dart';
import 'package:mobile/features/super_admin/sa_shell.dart';
import 'package:mobile/features/super_admin/widgets/sa_ui.dart';
import 'package:mobile/shared/clay/clay.dart';

import 'support/sa_fakes.dart';

Future<void> _frames(WidgetTester t, [int n = 14]) async {
  // Not pumpAndSettle: a skeleton never stops moving.
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(
  WidgetTester t,
  SaFake f, {
  Widget home = const SaShell(),
  Size size = const Size(390, 2200),
  double text = 1,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
  await t.pumpWidget(f.app(MaterialApp(theme: ApnivaasTheme.light(), home: home)));
  await _frames(t);
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.tap(f);
  await _frames(t);
}

Finder _place(String label) => find.descendant(of: find.byType(ClayNavBar), matching: find.text(label));

ProviderContainer _box(WidgetTester t) => ProviderScope.containerOf(t.element(find.byType(SaShell)));

void main() {
  group('Home', () {
    testWidgets('lists what needs the Super Admin, most urgent first, then the figures', (t) async {
      await _open(t, SaFake());
      const order = [
        'Needs you', 'Payments to decide', 'Rent to send to owners', 'Plans that ended', 'Plans ending soon',
        'New sign-ups', 'Account deletions', 'Demo requests', 'Security alerts', 'This month', 'Rent collected',
        'Plan income', 'Owners', 'Tenants',
      ];
      final tops = [for (final s in order) t.getTopLeft(find.text(s)).dy];
      expect(tops, [...tops]..sort());
      for (final figure in ['₹24,500 for 2 owners', '₹1,86,500', '₹14,997', '12', '9', '418']) {
        expect(find.text(figure), findsOneWidget, reason: figure);
      }
    });

    testWidgets('one calm line when nothing waits, and no number in the bar', (t) async {
      await _open(t, SaFake()..quiet());
      expect(find.text('All done'), findsOneWidget);
      expect(find.text('Payments to decide'), findsNothing);
      expect(find.byType(CountBadge), findsNothing);
    });

    testWidgets('each row opens exactly its list', (t) async {
      final f = SaFake();
      for (final (row, tab, seen) in [
        ('Payments to decide', SaTabs.money, 'Refund this'),
        ('Rent to send to owners', SaTabs.money, 'I sent ₹18,000'),
        ('Plans that ended', SaTabs.money, 'Sunrise Residency for Working Women'),
        ('Plans ending soon', SaTabs.money, 'Lake Side Boys Hostel'),
        ('New sign-ups', SaTabs.requests, 'Arjun Singh'),
        ('Account deletions', SaTabs.requests, 'Mohan Lal'),
        ('Demo requests', SaTabs.requests, 'Palm Grove · Kochi · 21-50 beds'),
        ('Properties', SaTabs.properties, 'City Nest'),
      ]) {
        await t.pumpWidget(const SizedBox());
        await _open(t, f);
        await _tap(t, find.text(row).first);
        expect(_box(t).read(saTabProvider), tab, reason: row);
        expect(find.text(seen), findsOneWidget, reason: row);
      }
      expect(f.calls, containsAll(['payments attention', 'list ended', 'list ending']));
      await t.pumpWidget(const SizedBox());
      await _open(t, f);
      await _tap(t, find.text('Security alerts'));
      expect(find.byType(SaSecurityScreen), findsOneWidget);
    });

    testWidgets('a failed read is not a platform without properties', (t) async {
      final f = SaFake()..broken = Exception('offline');
      await _open(t, f);
      expect(find.text("This didn't load"), findsOneWidget);
      expect(find.text('0'), findsNothing);
      f.broken = null;
      await _tap(t, find.text('Try again'));
      expect(find.text('Rent collected'), findsOneWidget);
    });

    testWidgets('shows that it is loading', (t) async {
      await _open(t, SaFake()..silent = true);
      expect(find.byType(ListSkeleton), findsWidgets);
      expect(find.text('All done'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(days: 2));
    });

  });

  group('The bottom bar', () {
    test('has five places in this order, with what waits in each', () {
      final bar = saDestinations(SaHome.fromJson(SaFake().homeRow));
      expect([for (final d in bar) d.label], ['Home', 'Properties', 'Money', 'Requests', 'More']);
      expect([for (final d in bar) d.badgeCount], [null, null, 3, 5, 1]);
      expect([for (final d in saDestinations(null)) d.badgeCount], everyElement(isNull));
    });

    testWidgets('a list keeps its filter while another place is open', (t) async {
      await _open(t, SaFake());
      await _tap(t, _place('Properties'));
      await t.ensureVisible(find.text('Suspended 1'));
      await _tap(t, find.text('Suspended 1'));
      await _tap(t, _place('More'));
      await _tap(t, _place('Properties'));
      expect(find.text('City Nest'), findsOneWidget);
      expect(find.text('Green View PG'), findsNothing);
    });

    testWidgets('Properties is read in the background, so it opens without waiting', (t) async {
      final f = SaFake();
      await _open(t, f);
      await _frames(t, 40);
      expect(f.calls, contains('list all'));
      await t.tap(_place('Properties'));
      await t.pump();
      expect(find.text('Green View PG'), findsOneWidget);
    });
  });

  group('A notification', () {
    for (final (link, tab, seen) in [
      ('/super-admin/payments', SaTabs.money, 'Collect rent for all properties'),
      ('/super-admin/hostels', SaTabs.properties, 'Green View PG'),
      ('/super-admin/subscriptions', SaTabs.money, 'All types of property'),
      ('/super-admin/demo-requests', SaTabs.requests, 'Palm Grove · Kochi · 21-50 beds'),
      ('/super-admin/something-new', SaTabs.home, 'Needs you'),
    ]) {
      testWidgets('$link opens its place, also from another page', (t) async {
        await _open(t, SaFake());
        await _tap(t, _place('More'));
        await _tap(t, find.text('Cashfree'));
        expect(find.byType(SaCashfreeScreen), findsOneWidget);
        final box = ProviderScope.containerOf(t.element(find.byType(SaCashfreeScreen)));
        box.read(openedLinkProvider.notifier).open(link);
        await _frames(t, 20);
        expect(find.byType(SaCashfreeScreen), findsNothing);
        expect(_box(t).read(saTabProvider), tab);
        expect(find.text(seen), findsOneWidget);
        expect(_box(t).read(openedLinkProvider), isNull);
      });
    }

    testWidgets('/super-admin/security opens the alerts', (t) async {
      await _open(t, SaFake());
      _box(t).read(openedLinkProvider.notifier).open('/super-admin/security');
      await _frames(t, 20);
      expect(find.byType(SaSecurityScreen), findsOneWidget);
    });

    testWidgets('a link of another role is ignored', (t) async {
      await _open(t, SaFake());
      _box(t).read(openedLinkProvider.notifier).open('/owner/fees');
      _box(t).read(openedLinkProvider.notifier).open('/super-administrator');
      expect(_box(t).read(openedLinkProvider), isNull);
    });
  });

  group('Properties', () {
    test('every property is in exactly one of active, read-only and suspended', () {
      for (final status in HostelStatus.values) {
        for (final days in [null, -1, 0, 14, 15, 200]) {
          final inLists = [SaPropertyFilter.active, SaPropertyFilter.readOnly, SaPropertyFilter.suspended]
              .where((f) => f.matches(status, days));
          expect(inLists, hasLength(1), reason: '$status $days');
        }
      }
      expect(SaPropertyFilter.ending.matches(HostelStatus.active, 14), isTrue);
      expect(SaPropertyFilter.ending.matches(HostelStatus.active, 15), isFalse);
      expect(SaPropertyFilter.ended.matches(HostelStatus.suspended, -1), isFalse);
    });

    testWidgets('a card says owner, tenants, state, plan and where the rent goes', (t) async {
      await _open(t, SaFake(), home: const SaHostelsScreen());
      expect(find.text('Ramesh Kumar · 41 tenants'), findsOneWidget);
      expect(find.text('9 days left'), findsOneWidget);
      expect(find.text('Read-only'), findsOneWidget);
      expect(find.text('Suspended'), findsOneWidget);
      expect(find.text('Online rent: through Apnivaas'), findsNWidgets(2));
      expect(find.text('Online rent: to the owner\'s Cashfree'), findsOneWidget);
      for (final chip in ['All 4', 'Active 2', 'Plan ending 1', 'Read-only 1', 'Suspended 1']) {
        expect(find.text(chip), findsOneWidget, reason: chip);
      }
    });

    testWidgets('searches once for a word, and clears again', (t) async {
      final f = SaFake();
      await _open(t, f, home: const SaHostelsScreen());
      f.calls.clear();
      await t.enterText(find.byType(TextField), 'm');
      await t.enterText(find.byType(TextField), 'meena');
      await _frames(t);
      expect(f.calls, ['list all meena']);
      expect(find.text('Lake Side Boys Hostel'), findsOneWidget);
      expect(find.text('Green View PG'), findsNothing);
      await t.enterText(find.byType(TextField), 'nobody');
      await _frames(t);
      expect(find.text('No property found'), findsOneWidget);
      await _tap(t, find.text('Show all'));
      expect(find.text('Green View PG'), findsOneWidget);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    });

    testWidgets('the main button adds an owner or property', (t) async {
      await _open(t, SaFake(), home: const SaHostelsScreen());
      await _tap(t, find.byType(FloatingActionButton));
      expect(find.byType(CreateWizardScreen), findsOneWidget);
    });

    testWidgets('an empty list is believed only when the platform answered', (t) async {
      await _open(t, SaFake()..places = [], home: const SaHostelsScreen());
      expect(find.text('No properties yet'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await _open(t, SaFake()..places = []..stats = null, home: const SaHostelsScreen());
      expect(find.byType(SaNotPermitted), findsOneWidget);
      expect(find.text('No properties yet'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await _open(t, SaFake()..broken = Exception('offline'), home: const SaHostelsScreen());
      expect(find.byType(SaError), findsOneWidget);
    });

    test('the verdict tells a failed read from a refused one', () {
      expect(saEmptyVerdict(const AsyncValue<SaStats?>.loading()), SaEmptyVerdict.pending);
      expect(saEmptyVerdict(AsyncValue<SaStats?>.error(Exception('x'), StackTrace.empty)), SaEmptyVerdict.unverified);
      expect(saEmptyVerdict(const AsyncValue<SaStats?>.data(null)), SaEmptyVerdict.refused);
    });
  });

  group('One property', () {
    testWidgets('keeps the order: summary, plan, online rent, people, and danger at the end', (t) async {
      await _open(t, SaFake(), home: const SaHostelDetailScreen(hostelId: 'h1'), size: const Size(390, 3000));
      final order = ['Ramesh Kumar', 'Plan', 'Online rent', 'People', 'This month', 'Danger', 'Suspend property'];
      final tops = [for (final s in order) t.getTopLeft(find.text(s)).dy];
      expect(tops, [...tops]..sort());
      expect(find.text('Suresh Babu'), findsOneWidget);
      expect(find.text('₹2,84,000 by 36 tenants'), findsOneWidget);
    });

    testWidgets('calls the owner', (t) async {
      final f = SaFake();
      await _open(t, f, home: const SaHostelDetailScreen(hostelId: 'h1'));
      await _tap(t, find.byTooltip('Call Ramesh Kumar'));
      expect(f.calls, contains('dial +91 90000 00001'));
      expect(find.byTooltip('Copy phone number'), findsOneWidget);
    });

    testWidgets('one that is gone, and one that did not load', (t) async {
      await _open(t, SaFake(), home: const SaHostelDetailScreen(hostelId: 'none'));
      expect(find.text('Property not found'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await _open(t, SaFake()..broken = Exception('offline'), home: const SaHostelDetailScreen(hostelId: 'h1'));
      expect(find.byType(SaError), findsOneWidget);
    });
  });

  group('Requests', () {
    Future<void> requests(WidgetTester t, SaFake f, int tab) async {
      await _open(t, f);
      _box(t).read(saRequestTabProvider.notifier).go(tab);
      _box(t).read(saTabProvider.notifier).go(SaTabs.requests);
      await _frames(t);
    }

    testWidgets('sign-ups: the one who waited longest comes first', (t) async {
      await requests(t, SaFake(), SaRequestTabs.signups);
      expect(t.getTopLeft(find.text('Arjun Singh')).dy, lessThan(t.getTopLeft(find.text('Priya Menon')).dy));
      await _tap(t, find.text('Paid'));
      expect(find.text('No sign-ups here'), findsOneWidget);
    });

    testWidgets('sign-ups: says when the server has more', (t) async {
      await requests(t, SaFake()..signupsTotal = 230, SaRequestTabs.signups);
      expect(find.textContaining('the newest 200'), findsOneWidget);
    });

    testWidgets('demos: a status is saved, a refusal is said', (t) async {
      final f = SaFake();
      await requests(t, f, SaRequestTabs.demos);
      await _tap(t, find.text('Set status'));
      await _tap(t, find.widgetWithText(ChoiceChip, 'Confirmed').last);
      await _tap(t, find.text('Save'));
      expect(f.calls, contains('demo d1 confirmed'));
      f.refuse = const SignupFailure('Not allowed.');
      await _tap(t, find.text('Set status'));
      await _tap(t, find.text('Save'));
      expect(find.text('Not allowed.'), findsOneWidget);
    });

    testWidgets('deletions: only those who asked wait, and erasing needs the word', (t) async {
      final f = SaFake();
      f.deletions.add({'id': 'x2', 'user_id': 'u8', 'full_name': 'Old Warden', 'kind': 'owner_deleted_staff', 'can_purge': true});
      await requests(t, f, SaRequestTabs.deletions);
      expect(find.text('Old Warden'), findsNothing);
      await _tap(t, find.text('Permanently delete'));
      await t.enterText(find.byType(TextField).first, 'They asked for it');
      await _frames(t, 2);
      await _tap(t, find.text('Delete permanently'));
      expect(f.calls.where((c) => c.startsWith('purge')), isEmpty);
      await t.enterText(find.byType(TextField).last, purgeConfirmWord);
      await _frames(t, 2);
      await _tap(t, find.text('Delete permanently'));
      expect(f.calls, contains('purge u9 They asked for it'));
    });

    testWidgets('deletions: a long refusal is shown in full, also on a small phone', (t) async {
      const said = 'Rent of this owner is still to be sent. Send it first, under Money, To send. '
          'Then you can delete the account.';
      final f = SaFake();
      f.refuse = const SignupFailure(said);
      final account = SaDeletedAccount.tryParse(f.deletions.first)!;
      await _open(t, f, size: const Size(320, 640), text: 1.3, home: PurgeAccountDialog(account: account));
      await t.enterText(find.byType(TextField).first, 'They asked for it');
      await t.enterText(find.byType(TextField).last, purgeConfirmWord);
      await _frames(t, 2);
      await _tap(t, find.text('Delete permanently'));
      final box = t.getRect(find.text(said));
      expect(box.bottom, lessThanOrEqualTo(t.getRect(find.byType(SingleChildScrollView).first).bottom));
      expect(box.top, greaterThanOrEqualTo(t.getRect(find.byType(SingleChildScrollView).first).top));
      expect(find.text('Delete permanently').hitTestable(), findsOneWidget);
    });

    testWidgets('nobody waits, and lists that did not load', (t) async {
      for (final tab in [0, 1, 2]) {
        await t.pumpWidget(const SizedBox());
        await requests(t, SaFake()..quiet(), tab);
        expect(find.text('Nobody is waiting'), findsOneWidget, reason: '$tab');
        await t.pumpWidget(const SizedBox());
        await requests(t, SaFake()..broken = Exception('offline'), tab);
        expect(find.text('Nobody is waiting'), findsNothing, reason: '$tab');
        expect(find.text('Try again'), findsOneWidget, reason: '$tab');
      }
    });
  });

  group('More', () {
    testWidgets('has everything else, and the account only behind the photo', (t) async {
      await _open(t, SaFake());
      await _tap(t, _place('More'));
      for (final s in ['Security alerts', 'Connected', '1.12.0 (build 37)']) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(find.text('Sign out'), findsNothing);
      await _tap(t, find.bySemanticsLabel('Your account').first);
      for (final s in ['Change password', 'Two-factor authentication', 'Language', 'Sign out']) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      Navigator.of(t.element(find.text('Sign out'))).pop();
      await _frames(t);
      await _tap(t, find.text('Cashfree'));
      expect(find.textContaining('pay-webhook'), findsOneWidget);
      expect(find.text('Copy webhook address'), findsOneWidget);
    });

    testWidgets('an alert is marked as seen and stays on the screen', (t) async {
      final f = SaFake();
      await _open(t, f, home: const SaSecurityScreen());
      await _tap(t, find.text('Mark as seen'));
      expect(f.calls, contains('seen 7'));
      expect(find.textContaining('Nine wrong passwords'), findsOneWidget);
      expect(find.text('Mark as seen'), findsNothing);
    });

    testWidgets('no alerts, no permission, and no answer are three things', (t) async {
      await _open(t, SaFake()..alerts = [], home: const SaSecurityScreen());
      expect(find.text('Nothing to check'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await _open(t, SaFake()..alerts = []..stats = null, home: const SaSecurityScreen());
      expect(find.byType(SaNotPermitted), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await _open(t, SaFake()..broken = Exception('offline'), home: const SaSecurityScreen());
      expect(find.byType(SaError), findsOneWidget);
    });
  });

  group('fits a 320dp phone with 2x text', () {
    for (final (name, tab, section, inner) in [
      ('Home', SaTabs.home, null, 0),
      ('Properties', SaTabs.properties, null, 0),
      for (var i = 0; i < 4; i++) ('Money $i', SaTabs.money, saMoneyTabProvider, i),
      for (var i = 0; i < 3; i++) ('Requests $i', SaTabs.requests, saRequestTabProvider, i),
      ('More', SaTabs.more, null, 0),
    ]) {
      testWidgets(name, (t) async {
        await _open(t, SaFake(), size: const Size(320, 640), text: 2);
        if (section != null) _box(t).read(section.notifier).go(inner);
        _box(t).read(saTabProvider.notifier).go(tab);
        await _frames(t);
        expect(t.takeException(), isNull);
        for (var i = 0; i < 12; i++) {
          final lists = find.byType(Scrollable).hitTestable().evaluate().where(
            (e) => (e.widget as Scrollable).axisDirection == AxisDirection.down && (e.widget as Scrollable).controller is! TrackingScrollController,
          );
          if (lists.isEmpty) break;
          await t.dragFrom(const Offset(160, 480), const Offset(0, -300));
          await _frames(t, 3);
          expect(t.takeException(), isNull);
        }
      });
    }

    for (final (name, home) in <(String, Widget)>[
      ('One property', const SaHostelDetailScreen(hostelId: 'h3')),
      ('Cashfree', const SaCashfreeScreen()),
      ('Security', const SaSecurityScreen()),
    ]) {
      testWidgets(name, (t) async {
        // Tall: every part is laid out at once.
        await _open(t, SaFake(), home: home, size: const Size(320, 6000), text: 2);
        expect(t.takeException(), isNull);
      });
    }
  });
}
