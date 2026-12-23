import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Reattach the system number keyboard to the same field after visiting an authenticator.
class AuthenticatorKeypad extends StatefulWidget {
  const AuthenticatorKeypad({super.key, required this.enabled, this.focusNode, required this.builder});
  final bool enabled;
  final FocusNode? focusNode;
  final Widget Function(FocusNode) builder;

  @override
  State<AuthenticatorKeypad> createState() => _AuthenticatorKeypadState();
}

class _AuthenticatorKeypadState extends State<AuthenticatorKeypad> with WidgetsBindingObserver {
  final _ownedFocus = FocusNode();
  FocusNode get _focus => widget.focusNode ?? _ownedFocus;
  bool _restore = false;
  int _generation = 0;
  static const _ime = MethodChannel('apnivaas/authenticator-ime');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (state != AppLifecycleState.resumed) {
      _generation++;
      _restore |= widget.enabled && _focus.hasFocus;
      return;
    }
    if (!_restore) return;
    _restore = false;
    final generation = ++_generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation || !widget.enabled ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final current = FocusManager.instance.primaryFocus;
      if (current != null && current != _focus && current is! FocusScopeNode) return;
      _focus.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || generation != _generation || !_focus.hasFocus ||
            !widget.enabled || ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        // A focused EditableText may still have an input connection while Android hides the IME.
        await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
        if (!mounted || generation != _generation || !_focus.hasFocus) return;
        try {
          await _ime.invokeMethod<void>('showWhenWindowFocused');
        } on MissingPluginException {
          // Flutter's normal show request has already been issued.
        } on PlatformException {
          // The Android window may have closed between frames.
        }
      });
      WidgetsBinding.instance.scheduleFrame();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ownedFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_focus);
}
