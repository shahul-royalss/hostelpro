// A DEV TOOL, not a test (the name does not end in _test): draws the Super Admin's screens with the
// real fonts, icons and pictures, to look at them without a phone.
//   flutter test --no-pub test/_sa_shot.dart --dart-define=SHOTS=C:/some/folder
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/features/super_admin/data/sa_providers.dart';
import 'package:mobile/features/super_admin/sa_hostel_detail_screen.dart';
import 'package:mobile/features/super_admin/sa_more_screen.dart';
import 'package:mobile/features/super_admin/sa_security_screen.dart';
import 'package:mobile/features/super_admin/sa_shell.dart';

import 'support/sa_fakes.dart';

const _out = String.fromEnvironment('SHOTS', defaultValue: 'build/shots');

void main() {
  setUpAll(() async {
    // The runner lives in <flutter>/bin/cache/artifacts/engine/...; the icon font next to it.
    final cache = Platform.resolvedExecutable.replaceAll(r'\', '/').split('/artifacts/').first;
    final icons = File('$cache/artifacts/material_fonts/materialicons-regular.otf').readAsBytesSync();
    await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons)))).load();
    Directory(_out).createSync(recursive: true);
  });

  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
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

  Future<void> open(WidgetTester t, Widget home, {Size size = const Size(390, 844), SaFake? fake}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RepaintBoundary(
      key: const Key('shot'),
      child: (fake ?? SaFake()).app(MaterialApp(
        theme: ApnivaasTheme.light(),
        debugShowCheckedModeBanner: false,
        home: home,
      )),
    ));
    await frames(t);
  }

  Future<void> go(WidgetTester t, String label) async {
    await t.tap(find.text(label).last);
    await frames(t);
  }

  testWidgets('home', (t) async {
    await open(t, const SaShell());
    await shoot(t, '01-home');
    await t.drag(find.byType(ListView).first, const Offset(0, -600));
    await shoot(t, '02-home-below');
  });
  testWidgets('home, nothing to do', (t) async {
    await open(t, const SaShell(), fake: SaFake()..quiet());
    await shoot(t, '03-home-all-done');
  });
  testWidgets('properties', (t) async {
    await open(t, const SaShell());
    await go(t, 'Properties');
    await shoot(t, '04-properties');
  });
  testWidgets('money', (t) async {
    await open(t, const SaShell());
    await go(t, 'Money');
    await shoot(t, '07-money-payments');
    await go(t, 'To send');
    await shoot(t, '08-money-to-send');
    await go(t, 'I sent ₹18,000');
    await shoot(t, '09-money-transfer');
    await t.tapAt(const Offset(200, 60));
    await frames(t);
    await go(t, 'Sent');
    await shoot(t, '10-money-sent');
    await go(t, 'Plans');
    await shoot(t, '11-money-plans');
  });
  testWidgets('one payment', (t) async {
    await open(t, const SaShell());
    await go(t, 'Money');
    await go(t, 'Asha Rao');
    await shoot(t, '12-payment');
  });
  testWidgets('requests', (t) async {
    await open(t, const SaShell());
    await go(t, 'Requests');
    await shoot(t, '13-requests-sign-ups');
    await go(t, 'Demos');
    await shoot(t, '14-requests-demos');
    await go(t, 'Deletions');
    await shoot(t, '15-requests-deletions');
  });
  testWidgets('more', (t) async {
    await open(t, const SaShell());
    await go(t, 'More');
    await shoot(t, '16-more');
  });
  testWidgets('one property', (t) async {
    await open(t, const SaHostelDetailScreen(hostelId: 'h1'));
    await shoot(t, '05-property');
    await open(t, const SaHostelDetailScreen(hostelId: 'h1'), size: const Size(390, 2100));
    await shoot(t, '06-property-whole');
  });
  testWidgets('where the rent goes', (t) async {
    await open(t, const SaHostelDetailScreen(hostelId: 'h1'), size: const Size(390, 1400));
    await go(t, 'Change');
    await shoot(t, '19-property-rent-route');
  });
  testWidgets('cashfree', (t) async {
    await open(t, const SaCashfreeScreen());
    await shoot(t, '17-cashfree');
  });
  testWidgets('security', (t) async {
    await open(t, const SaSecurityScreen());
    await shoot(t, '18-security');
  });
  testWidgets('small phone, large text', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await open(t, const SaShell(), size: const Size(320, 700));
    await shoot(t, '20-small-home');
    await t.element(find.byType(SaShell)).goTo(SaTabs.money);
    await shoot(t, '21-small-money');
  });
}
