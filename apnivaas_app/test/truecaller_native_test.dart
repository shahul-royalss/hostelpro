import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/auth/social_sign_in.dart';
import 'package:mobile/core/auth/truecaller_native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('apnivaas/truecaller');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final source = TruecallerNativeSource(enabled: true);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('one native consent request returns the credential or a recoverable outcome', () async {
    for (final status in ['authorized', 'needs_app', 'cancelled', 'timeout', 'failed']) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'authorize');
        return {'status': status, 'code':'sample', 'verifier':'sample-verifier'};
      });
      final outcome = await source.request();
      if (status == 'authorized') {
        expect((outcome as SocialCredentialIssued).codeVerifier,'sample-verifier');
      } else if (status == 'cancelled') {
        expect(outcome,isA<SocialCredentialCancelled>());
      } else {
        expect(outcome,isA<SocialCredentialFailed>());
      }
    }
  });
  testWidgets('a lost platform response releases sign-in', (tester) async {
    messenger.setMockMethodCallHandler(channel, (_) => Completer<dynamic>().future);
    final attempt = source.request();
    await tester.pump(const Duration(seconds: 66));
    expect((await attempt as SocialCredentialFailed).message, TruecallerWords.timeout);
  });
}
