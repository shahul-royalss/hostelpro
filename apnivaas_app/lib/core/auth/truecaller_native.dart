import 'dart:async';

import 'package:flutter/services.dart';

import 'social_sign_in.dart';

abstract final class TruecallerWords {
  static const needsApp = 'Open Truecaller and sign in on this phone, then try again.';
  static const tryAgain = 'Truecaller could not sign you in. Try again, or use another way.';
  static const timeout = 'Truecaller did not respond. Reopen Truecaller and try again.';
}

/// The Android SDK checks the returned OAuth state and sends the code and its
/// matching PKCE verifier to the existing server exchange.
class TruecallerNativeSource implements SocialCredentialSource {
  TruecallerNativeSource({bool? enabled})
      : isAvailable = enabled ?? SocialSignInConfig.truecallerEnabled;

  @override
  final bool isAvailable;

  static const _channel = MethodChannel('apnivaas/truecaller');

  @override
  Future<SocialCredentialOutcome> request() async {
    if (!isAvailable) return const SocialCredentialFailed(SocialSignInWords.truecallerNotSetUp);
    try {
      final data = await _channel.invokeMapMethod<String, String>('authorize')
          .timeout(const Duration(seconds: 65));
      return switch (data?['status']) {
        'authorized' when (data?['code'] ?? '').isNotEmpty && (data?['verifier'] ?? '').isNotEmpty =>
          SocialCredentialIssued(token: data!['code']!, codeVerifier: data['verifier']),
        'cancelled' => const SocialCredentialCancelled(),
        'needs_app' => const SocialCredentialFailed(TruecallerWords.needsApp),
        'invalid_partner' => const SocialCredentialFailed('Truecaller rejected this app registration. Contact Apnivaas support.'),
        'unsupported' => const SocialCredentialFailed('Truecaller sign-in is unavailable on this device. Use another sign-in option.'),
        'timeout' => const SocialCredentialFailed(TruecallerWords.timeout),
        _ => const SocialCredentialFailed(TruecallerWords.tryAgain),
      };
    } on TimeoutException {
      return const SocialCredentialFailed(TruecallerWords.timeout);
    } on MissingPluginException {
      return const SocialCredentialFailed(SocialSignInWords.truecallerNotSetUp);
    } on PlatformException {
      return const SocialCredentialFailed(TruecallerWords.tryAgain);
    }
  }
}
