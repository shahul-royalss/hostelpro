import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/auth/session.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/features/shell/role_shell.dart';
import 'package:mobile/shared/clay/clay.dart';

import 'support/role_fakes.dart';

/// "Remove duplicates in every role to make it so clear": every thing has one place. These hold
/// the tenant's, owner's, warden's and manager's shells to it, whole, tab by tab.

Future<void> _frames(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(WidgetTester t, UserRole role,
    {bool quiet = false, Size size = const Size(390, 3000), double scale = 1}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    retry: (_, _) => null,
    overrides: roleOverrides(role, quiet: quiet),
    child: MaterialApp(
      theme: ApnivaasTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: RoleShell(role: role),
    ),
  ));
  await _frames(t);
}

Finder _tab(String label) =>
    find.descendant(of: find.byType(ClayNavBar), matching: find.text(label));

List<ClayNavDestination> _tabs(WidgetTester t) =>
    t.widget<ClayNavBar>(find.byType(ClayNavBar)).destinations;

/// The titles of the rows on the tab that is showing.
List<String> _rows(WidgetTester t) =>
    [for (final row in t.widgetList<ListRow>(find.byType(ListRow))) row.title];

const _bars = {
  UserRole.student: ['Home', 'Fees', 'Complaints', 'Notices', 'Profile'],
  UserRole.owner: ['Home', 'Money', 'People', 'Property'],
  UserRole.warden: ['Home', 'Residents', 'Rooms', 'Payments', 'Complaints'],
  UserRole.manager: ['Home', 'Money', 'Menu'],
};

/// Where each thing is. A row that is missing here, or that shows up twice, fails.
const _places = {
  UserRole.owner: {
    'Home': [
      'Join requests',
      'Staff requests',
      'Check-outs',
      '2 residents without a bed',
      'Complaints',
      'Tasks',
      'Notices',
      'Leave requests',
    ],
    'Money': ['Who has paid', 'Online rent', 'Money in and out', 'Expenses month by month'],
    'People': ['Staff accounts'],
    'Property': ['Rooms & beds', 'Profile & photos', 'Plan & billing'],
  },
  UserRole.warden: {
    'Home': [
      'Join requests',
      'Set rent for 1 new resident',
      'Assign bed',
      'Leave requests',
      'Check-out requests',
      'Visitors',
      'Notices',
    ],
  },
  UserRole.manager: {
    'Home': ['Notices'],
    'Money': ['Spent this month', 'Expenses month by month'],
  },
};

void main() {
  for (final MapEntry(key: role, value: bar) in _bars.entries) {
    group(role.name, () {
      testWidgets('the bar, and Home repeats none of it', (t) async {
        await _open(t, role);
        expect(_tabs(t).map((d) => d.label), bar);
        for (final label in bar.skip(1)) {
          expect(_rows(t), isNot(contains(label)), reason: '$label is a tab');
        }
      });

      testWidgets('every row is in one place', (t) async {
        await _open(t, role);
        final seen = <String>[];
        for (final label in bar) {
          await t.tap(_tab(label));
          await _frames(t);
          final rows = _rows(t);
          for (final want in _places[role]?[label] ?? const <String>[]) {
            expect(rows, contains(want), reason: '$want belongs on $label');
          }
          seen.addAll(rows);
        }
        for (final want in (_places[role] ?? const {}).values.expand((r) => r)) {
          expect(seen.where((r) => r == want), hasLength(1), reason: '$want has one place');
        }
      });

      testWidgets('a day with nothing to do is quiet', (t) async {
        await _open(t, role, quiet: true);
        expect(_tabs(t).every((d) => d.badgeCount == null && !d.hasBadge), isTrue);
        expect(
          find.text(switch (role) {
            UserRole.student => 'Rent paid',
            UserRole.manager => 'Nothing waiting on you',
            _ => 'Nothing is waiting on you',
          }),
          findsOneWidget,
        );
      });

      testWidgets('320dp with text twice the size', (t) async {
        await _open(t, role, size: const Size(320, 640), scale: 2);
        for (final label in bar) {
          await t.tap(_tab(label));
          await _frames(t);
          for (var i = 0; i < 6; i++) {
            await t.drag(find.byType(Scrollable).first, const Offset(0, -400), warnIfMissed: false);
            await t.pump(const Duration(milliseconds: 100));
          }
          expect(t.takeException(), isNull, reason: label);
        }
      });
    });
  }

  testWidgets('the tenant has one door to the account: the Profile tab', (t) async {
    await _open(t, UserRole.student);
    expect(find.bySemanticsLabel('Your account'), findsNothing);
    await t.tap(_tab('Profile'));
    await _frames(t);
    for (final row in ['Change password', 'Security', 'Delete my account and data', 'Sign out']) {
      expect(_rows(t).where((r) => r == row), hasLength(1), reason: row);
    }
  });

  for (final role in [UserRole.owner, UserRole.warden, UserRole.manager]) {
    testWidgets('${role.name}: the photo is the one door to the account', (t) async {
      await _open(t, role);
      await t.tap(find.bySemanticsLabel('Your account').first);
      await _frames(t);
      for (final row in ['Language', 'Change password', 'Delete my account and data', 'Sign out']) {
        expect(_rows(t), contains(row));
      }
    });
  }

  testWidgets('the badges say where people wait', (t) async {
    await _open(t, UserRole.owner);
    expect(_tabs(t).map((d) => d.badgeCount), [4, 9, null, null]);
    await t.pumpWidget(const SizedBox());
    await _open(t, UserRole.warden);
    expect(_tabs(t).map((d) => d.badgeCount), [4, null, null, 9, 3]);
  });
}
