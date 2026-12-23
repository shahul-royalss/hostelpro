import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/auth/authenticator_keypad.dart';

void main() {
  for (final focusCode in [true, false]) {
    testWidgets('resuming restores only the active authenticator field (focused: $focusCode)', (tester) async {
      const ime = MethodChannel('apnivaas/authenticator-ime');
      final nativeCalls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(ime, (call) async { nativeCalls.add(call.method); return null; });
      addTearDown(() => messenger.setMockMethodCallHandler(ime, null));
      final controller = TextEditingController();
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [
        AuthenticatorKeypad(enabled: true, builder: (node) => TextField(
          key: const Key('code'), focusNode: node, controller: controller, keyboardType: TextInputType.number,
        )),
        const TextField(key: Key('other')),
      ]))));
      final code = find.byKey(const Key('code'));
      await tester.enterText(code, '123');
      if (!focusCode) await tester.tap(find.byKey(const Key('other')));
      await tester.pump();
      expect(tester.widget<TextField>(code).keyboardType, TextInputType.number);
      expect(find.widgetWithText(TextButton, '1'), findsNothing);
      tester.testTextInput.log.clear();
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
          AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(controller.text, '123');
      expect(nativeCalls, focusCode ? ['showWhenWindowFocused'] : isEmpty);
      expect(tester.testTextInput.log.any((entry) => entry.method == 'TextInput.show'), focusCode);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
