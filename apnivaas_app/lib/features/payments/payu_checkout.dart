/// PayU's own payment page, inside the app. The server signs the order; this file checks that the
/// order is the one the tenant agreed to and only ever posts it to PayU. Closing the page says
/// nothing about the money: the caller asks the server afterwards.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/config/env.dart';
import '../../core/i18n/i18n.dart';
import '../../core/theme/tokens.dart';
import '../student/widgets/format.dart' show rupees;

final class PayuOrder {
  PayuOrder._(this.action, this.fields, this.paise);

  final Uri action;
  final Map<String, String> fields;
  final int paise;

  /// Where PayU sends the page when the payment ends. It is our own server function.
  static const callback = '${Env.supabaseUrl}/functions/v1/payu-return';

  /// Reads a `ready` reply. Throws when the order is not for [month] and [paise], or would be sent
  /// anywhere other than PayU.
  static PayuOrder parse(Map data, {required String month, required int paise}) {
    final raw = data['fields'];
    final action = Uri.tryParse('${data['action']}');
    if (data['month'] != month || data['amount_paise'] != paise || raw is! Map || !isPayu(action) || action!.path != '/_payment') {
      throw const FormatException('Not this PayU order');
    }
    final fields = {for (final e in raw.entries) '${e.key}': '${e.value}'};
    if (fields['amount'] != (paise / 100).toStringAsFixed(2) ||
        fields['txnid'] != data['txn_id'] ||
        fields['surl'] != callback ||
        fields['furl'] != callback ||
        !RegExp(r'^[a-f0-9]{128}$').hasMatch(fields['hash'] ?? '')) {
      throw const FormatException('Not this PayU order');
    }
    return PayuOrder._(action, Map.unmodifiable(fields), paise);
  }

  static bool isPayu(Uri? uri) =>
      uri != null &&
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      uri.port == 443 &&
      (uri.host == 'payu.in' || uri.host.endsWith('.payu.in'));

  /// A link from PayU's page to a UPI app. The amount may be higher than the rent when PayU adds its
  /// own fee for the payer, but never lower.
  bool isUpiLink(Uri uri) {
    final q = uri.queryParametersAll;
    String? one(String k) => q[k]?.length == 1 ? q[k]!.first : null;
    final amount = one('am') ?? '';
    return (uri.scheme == 'upi' || uri.scheme == 'intent') &&
        uri.authority == 'pay' &&
        uri.path.isEmpty &&
        one('cu') == 'INR' &&
        RegExp(r'^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+$').hasMatch(one('pa') ?? '') &&
        RegExp(r'^[0-9]{1,8}(\.[0-9]{1,2})?$').hasMatch(amount) &&
        (double.parse(amount) * 100).round() >= paise;
  }
}

class PayuCheckoutPage extends StatefulWidget {
  const PayuCheckoutPage({super.key, required this.order, required this.title});
  final PayuOrder order;
  final String title;

  static Route<void> route(PayuOrder order, {required String title}) =>
      MaterialPageRoute(builder: (_) => PayuCheckoutPage(order: order, title: title));

  @override
  State<PayuCheckoutPage> createState() => _PayuCheckoutPageState();
}

class _PayuCheckoutPageState extends State<PayuCheckoutPage> {
  static const _apps = MethodChannel('apnivaas/payu');
  final _web = WebViewController();
  Timer? _limit;
  bool _loading = true, _closing = false, _launching = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _limit = Timer(const Duration(seconds: 40), () {
      if (_loading) _fail();
    });
    unawaited(_start());
  }

  @override
  void dispose() {
    _limit?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await _web.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _web.setNavigationDelegate(NavigationDelegate(
        onPageStarted: (url) {
          if (url == PayuOrder.callback) {
            if (mounted) setState(() => _loading = true);
          } else if (!PayuOrder.isPayu(Uri.tryParse(url))) {
            _fail();
          }
        },
        // The return page is only closed once it has loaded, so the server has PayU's message.
        onPageFinished: (url) {
          if (url == PayuOrder.callback) return _close();
          if (mounted) setState(() => _loading = false);
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && e.errorCode != -3) _fail();
        },
        onNavigationRequest: _navigate,
      ));
      if (!mounted) return;
      await _web.loadRequest(
        widget.order.action,
        method: LoadRequestMethod.post,
        body: Uint8List.fromList(utf8.encode(Uri(queryParameters: widget.order.fields).query)),
      );
    } catch (_) {
      _fail();
    }
  }

  Future<NavigationDecision> _navigate(NavigationRequest request) async {
    if (!mounted || _closing || _failed) return NavigationDecision.prevent;
    final uri = Uri.tryParse(request.url);
    if (PayuOrder.isPayu(uri) || (request.isMainFrame && request.url == PayuOrder.callback)) {
      return NavigationDecision.navigate;
    }
    if (request.isMainFrame && !_launching) {
      if (uri != null && widget.order.isUpiLink(uri)) {
        await _openUpiApp(request.url);
      } else {
        _fail();
      }
    }
    return NavigationDecision.prevent;
  }

  Future<void> _openUpiApp(String url) async {
    _launching = true;
    var opened = false;
    try {
      if (PayuOrder.isPayu(Uri.tryParse(await _web.currentUrl() ?? '')) && mounted && !_closing) {
        opened = await _apps.invokeMethod<bool>('openUpi', {'uri': url}) ?? false;
      }
    } on PlatformException {
      opened = false;
    } on MissingPluginException {
      opened = false;
    } finally {
      _launching = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('That UPI app is not on this phone. Choose another one.'))),
      );
    }
  }

  void _close() {
    if (!mounted || _closing || ModalRoute.of(context)?.isCurrent != true) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  void _fail() {
    if (!mounted || _closing) return;
    setState(() {
      _loading = false;
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: SafeArea(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.lock_outline_rounded),
            title: Text(rupees(widget.order.paise / 100)),
            subtitle: Text(context.tr('Secure payment by PayU')),
          ),
          SizedBox(height: 4, child: _loading ? const LinearProgressIndicator() : null),
          Expanded(
            child: _failed
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Space.lg),
                      child: Text(
                        context.tr('The payment page stopped. Go back and we will check whether any money was taken.'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : WebViewWidget(controller: _web),
          ),
          TextButton(onPressed: _close, child: Text(context.tr('Close and check the payment'))),
        ],
      ),
    ),
  );
}
