/// Paying an order with Cashfree's SDK. This is the only file that touches the SDK. What the SDK
/// answers proves nothing, and sometimes it answers nothing at all: when a payment app does not open
/// it only writes to its log. So the sheet also watches the phone itself, always closes, and the
/// caller asks the server what happened.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfupi.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfupipayment.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfwebcheckoutpayment.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpaymentgateway/cfpaymentgatewayservice.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfsession/cfsession.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfupi/cfupiutils.dart';
import 'package:flutter_cashfree_pg_sdk/utils/cfenums.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n/i18n.dart';
import '../../core/theme/tokens.dart';
import '../../shared/clay/clay.dart';
import '../student/widgets/format.dart' show rupees;

/// The Cashfree order the server opened.
final class PayOrder {
  PayOrder._(this.txnId, this.session, this.paise, {required this.sandbox});
  final String txnId, session;
  final int paise;
  final bool sandbox;

  /// Reads a `ready` reply. Throws when the order is not for [month] and [paise].
  static PayOrder parse(Map data, {required String month, required int paise}) {
    final txnId = data['txn_id'], session = data['session'], environment = data['environment'];
    if (data['month'] != month ||
        data['amount_paise'] != paise ||
        txnId is! String ||
        !RegExp(r'^AP[0-9A-Fa-f]{22}$').hasMatch(txnId) ||
        session is! String ||
        session.trim().isEmpty ||
        (environment != 'production' && environment != 'sandbox')) {
      throw const FormatException('Not this order');
    }
    return PayOrder._(txnId, session, paise, sandbox: environment == 'sandbox');
  }
}

typedef PayApp = ({String id, String name, Uint8List? icon});

class CashfreeSdk {
  const CashfreeSdk();

  /// PhonePe, Google Pay, Paytm and BHIM come first, then the others by name.
  static final _first = [
    RegExp('phonepe'),
    RegExp('google pay|gpay|paisa|tez'),
    RegExp('paytm'),
    RegExp(r'npci\.upiapp|bhim$'),
  ];

  /// The payment apps on this phone. Empty when there are none or the phone does not say.
  Future<List<PayApp>> apps() async {
    try {
      final found = await CFUPIUtils().getUPIApps().timeout(const Duration(seconds: 5));
      final apps = <String, PayApp>{};
      for (final a in (found ?? const []).whereType<Map>()) {
        final id = '${a['id'] ?? ''}', name = '${a['displayName'] ?? ''}';
        if (id.isNotEmpty) apps.putIfAbsent(id, () => (id: id, name: name.isEmpty ? id : name, icon: _icon(a['base64Icon'])));
      }
      int rank(PayApp a) {
        final i = _first.indexWhere((r) => r.hasMatch('${a.id} ${a.name}'.toLowerCase()));
        return i < 0 ? _first.length : i;
      }

      return apps.values.toList()
        ..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } catch (_) {
      return const [];
    }
  }

  static Uint8List? _icon(Object? text) {
    if (text is! String) return null;
    try {
      final bytes = base64Decode(text.replaceAll(RegExp(r'\s'), ''));
      return bytes.isEmpty ? null : bytes;
    } on FormatException {
      return null;
    }
  }

  /// Opens [app] on the filled-in payment, or Cashfree's own page without one. Completes when the
  /// SDK answers, whatever it says. It may never complete, and it never fails.
  Future<void> open(PayOrder order, {PayApp? app}) {
    final answered = Completer<void>();
    var listening = false;
    void answer() {
      if (listening && !answered.isCompleted) answered.complete();
    }

    // The SDK reads its answers without catching what goes wrong there.
    runZonedGuarded(() async {
      final service = CFPaymentGatewayService()..setCallback((_) => answer(), (_, _) => answer());
      // First it hands over an answer left from an earlier payment. That one is not for this order.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      listening = true;
      final session = CFSessionBuilder()
          .setEnvironment(order.sandbox ? CFEnvironment.SANDBOX : CFEnvironment.PRODUCTION)
          .setOrderId(order.txnId)
          .setPaymentSessionId(order.session)
          .build();
      service.doPayment(app == null
          ? CFWebCheckoutPaymentBuilder().setSession(session).build()
          : CFUPIPaymentBuilder()
              .setSession(session)
              .setUPI(CFUPIBuilder().setChannel(CFUPIChannel.INTENT).setUPIID(app.id).build())
              .build());
    }, (_, _) => answer());
    return answered.future;
  }
}

final cashfreeSdkProvider = Provider<CashfreeSdk>((_) => const CashfreeSdk());

/// How the sheet closed. It says nothing about the money.
enum PayEnd {
  /// Closed before a payment app or page was asked for.
  dismissed,

  /// The payer was in a payment app or on Cashfree's page and is back.
  returned,

  /// Nothing opened, as far as this phone shows.
  silent,
}

/// Lets the payer choose how to pay [order]. Unless it was [PayEnd.dismissed], ask the server next.
Future<PayEnd> showPaySheet(BuildContext context, {required CashfreeSdk sdk, required PayOrder order, String? subtitle}) async {
  var asked = false;
  final end = await showApnivaasSheet<PayEnd>(
    context: context,
    builder: (_) => _PaySheet(sdk: sdk, order: order, subtitle: subtitle, onAsked: () => asked = true),
  );
  return end ?? (asked ? PayEnd.returned : PayEnd.dismissed);
}

class _PaySheet extends StatefulWidget {
  const _PaySheet({required this.sdk, required this.order, required this.subtitle, required this.onAsked});
  final CashfreeSdk sdk;
  final PayOrder order;
  final String? subtitle;
  final VoidCallback onAsked;

  @override
  State<_PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends State<_PaySheet> with WidgetsBindingObserver {
  List<PayApp>? _apps;

  /// What is being opened now.
  String? _opening;
  Timer? _watch;

  /// Whether something was drawn over the app, whether the app left the screen, and for how many
  /// seconds the app has been in front: since then, and in all.
  bool _covered = false, _left = false;
  int _front = 0, _inAll = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watch?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final apps = await widget.sdk.apps();
    if (!mounted) return;
    setState(() => _apps = apps);
    // Without a payment app there is nothing to choose here: Cashfree's page has the other ways.
    if (apps.isEmpty && _opening == null) _open(null);
  }

  void _open(PayApp? app) {
    if (_opening != null) return;
    setState(() => _opening = app?.name ?? 'Cashfree');
    widget.onAsked();
    unawaited(widget.sdk.open(widget.order, app: app).then((_) {
      // An answer while nothing was ever drawn over the app: Cashfree refused, no payment app opened.
      _close(app != null && !_covered ? PayEnd.silent : PayEnd.returned);
    }));
    _watch = Timer.periodic(const Duration(seconds: 1), (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      _front++;
      _inAll++;
      if (_left) {
        _close(PayEnd.returned);
      } else if ((_covered && _front >= 4) || _inAll >= 20) {
        // The SDK's own spinner covers the app too, just before the payment app opens.
        _close(PayEnd.silent);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_opening == null || state == AppLifecycleState.resumed) return;
    _covered = true;
    _front = 0;
    if (state != AppLifecycleState.inactive && !_left) setState(() => _left = true);
  }

  void _close(PayEnd end) {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    _watch?.cancel();
    Navigator.of(context).pop(end);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final apps = _apps;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetTitle(
              title: context.tr('Pay {amount}', {'amount': rupees(widget.order.paise / 100)}),
              subtitle: widget.subtitle,
            ),
            const SizedBox(height: Space.md),
            if (_opening case final name?) ...[
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: Space.md),
              Semantics(
                liveRegion: true,
                child: Text(
                  _left ? context.tr('Checking…') : context.tr('Opening {app}…', {'app': name}),
                  style: t.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
              ),
              // Back from the payment app, maybe with the money sent: never ask for another way to pay.
              if (!_left) ...[
                const SizedBox(height: Space.xxs),
                Text(
                  context.tr('If nothing opens, go back and choose another way to pay.'),
                  style: muted,
                  textAlign: TextAlign.center,
                ),
              ],
            ] else if (apps == null)
              const Center(child: CircularProgressIndicator())
            else ...[
              Text(context.tr('Choose your payment app'), style: t.textTheme.titleMedium),
              const SizedBox(height: Space.xxs),
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [for (final app in apps) _AppTile(app: app, onTap: () => _open(app))],
              ),
              const SizedBox(height: Space.md),
              OutlinedButton(
                onPressed: () => _open(null),
                child: Text(context.tr('Other ways to pay'), textAlign: TextAlign.center),
              ),
              const SizedBox(height: Space.xxs),
              Text(context.tr('On Cashfree\'s own page.'), style: muted, textAlign: TextAlign.center),
            ],
            const SizedBox(height: Space.sm),
          ],
        ),
      ),
    );
  }
}

class _AppTile extends StatelessWidget {
  const _AppTile({required this.app, required this.onTap});
  final PayApp app;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    const glyph = SizedBox.square(dimension: 48, child: Icon(Icons.account_balance_wallet_outlined));
    return Semantics(
      button: true,
      label: app.name,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: Radii.rControl,
          child: SizedBox(
            width: 80 * math.min(MediaQuery.textScalerOf(context).scale(1), 1.6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.xs),
              child: Column(
                children: [
                  if (app.icon case final icon?)
                    Image.memory(icon, width: 48, height: 48, gaplessPlayback: true, errorBuilder: (_, _, _) => glyph)
                  else
                    glyph,
                  const SizedBox(height: Space.xxs),
                  Text(
                    app.name,
                    style: t.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
