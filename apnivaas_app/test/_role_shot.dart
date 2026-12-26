// A DEV TOOL, not a test (the name does not end in _test): draws the tenant's, owner's, warden's and
// manager's main screens with the real fonts, icons and pictures, to look at them without a phone.
//   flutter test --no-pub test/_role_shot.dart --dart-define=SHOTS=C:/some/folder
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/features/shell/role_shell.dart';
import 'package:mobile/core/auth/session.dart';

import 'support/role_fakes.dart';

const _out = String.fromEnvironment('SHOTS', defaultValue: 'build/shots');

void main() {
  setUpAll(() async {
    final cache = Platform.resolvedExecutable.replaceAll(r'\', '/').split('/artifacts/').first;
    final icons = File('$cache/artifacts/material_fonts/materialicons-regular.otf').readAsBytesSync();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons)))).load();
    Directory(_out).createSync(recursive: true);
  });

  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 14; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shoot(WidgetTester t, String name) async {
    await frames(t);
    await t.runAsync(() async {
      for (final e in find.byType(Image).evaluate().toList()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await frames(t);
    final boundary = t.renderObject<RenderRepaintBoundary>(find.byKey(const Key('shot')));
    await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> open(WidgetTester t, UserRole role,
      {bool quiet = false, Size size = const Size(390, 844), double scale = 1}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RepaintBoundary(
      key: const Key('shot'),
      child: ProviderScope(
        retry: (_, _) => null,
        overrides: roleOverrides(role, quiet: quiet),
        child: MaterialApp(
          theme: ApnivaasTheme.light(),
          debugShowCheckedModeBanner: false,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RoleShell(role: role),
        ),
      ),
    ));
    await frames(t);
  }

  Future<void> go(WidgetTester t, String label) async {
    await t.tap(find.text(label).last);
    await frames(t);
  }

  /// Every tab, and Home again for a person with nothing to do and on a small phone with big text.
  void role(UserRole who, String name, List<String> tabs, {List<String> pages = const []}) {
    testWidgets(name, (t) async {
      await open(t, who);
      await shoot(t, '$name-1-home');
      for (final (i, tab) in tabs.indexed) {
        await go(t, tab);
        await shoot(t, '$name-${i + 2}-${tab.toLowerCase()}');
      }
    });
    testWidgets('$name, nothing to do', (t) async {
      await open(t, who, quiet: true);
      await shoot(t, '$name-9-home-quiet');
    });
    testWidgets('$name, 320dp and 2x text', (t) async {
      await open(t, who, size: const Size(320, 640), scale: 2);
      await shoot(t, '$name-small-1-home');
      for (final (i, tab) in tabs.indexed) {
        await go(t, tab);
        await shoot(t, '$name-small-${i + 2}-${tab.toLowerCase()}');
      }
    });
  }

  role(UserRole.student, 'tenant', ['Fees', 'Complaints', 'Notices', 'Profile']);
  role(UserRole.owner, 'owner', ['Money', 'People', 'Property']);
  role(UserRole.warden, 'warden', ['Residents', 'Rooms', 'Payments', 'Complaints']);
  role(UserRole.manager, 'manager', ['Money', 'Menu']);

  testWidgets('the pages behind the rows', (t) async {
    await open(t, UserRole.student);
    await go(t, 'Your room and roommates');
    await shoot(t, 'tenant-6-room');
  });
  testWidgets('owner, money in and out', (t) async {
    await open(t, UserRole.owner);
    await go(t, 'Money');
    await go(t, 'Money in and out');
    await shoot(t, 'owner-5-money-in-and-out');
  });
  testWidgets('manager, money in and out', (t) async {
    await open(t, UserRole.manager);
    await go(t, 'Money');
    await go(t, 'Spent this month');
    await shoot(t, 'manager-4-money-in-and-out');
  });
  testWidgets('warden, the account', (t) async {
    await open(t, UserRole.warden);
    await t.tap(find.bySemanticsLabel('Your account').first);
    await shoot(t, 'warden-6-account');
  });
}
