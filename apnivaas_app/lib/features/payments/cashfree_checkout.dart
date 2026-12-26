/// Paying an order on Cashfree's own page inside the app. This is the only file that touches the SDK.
/// What the SDK answers proves nothing about the money, and sometimes it answers nothing at all: some
/// of its errors only go to its log. So the phone itself is watched too, and the caller asks the server
/// what happened.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpayment/cfwebcheckoutpayment.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfpaymentgateway/cfpaymentgatewayservice.dart';
import 'package:flutter_cashfree_pg_sdk/api/cfsession/cfsession.dart';
import 'package:flutter_cashfree_pg_sdk/utils/cfenums.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// Why Cashfree's page ended without a success: its own code and words. [text] is safe to show, send and log.
final class PayError {
  PayError(String code, String message)
    : code = code.trim(),
      text = _plain('$code: $message');
  final String code, text;

  /// Cashfree never came up, and said nothing.
  static final nothingOpened = PayError('nothing_opened', 'no page and no answer');

  /// The page closed without a word.
  static final noAnswer = PayError('no_answer', 'the page closed without an answer');

  /// Whether these are Cashfree's words about something that went wrong. Closing the page is a choice.
  bool get explains => !const {'action_cancelled', 'nothing_opened', 'no_answer'}.contains(code);

  static String _plain(String s) {
    final t = s.replaceAll(RegExp(r'\S*@\S*'), '').replaceAll(RegExp(r'[^A-Za-z0-9 .,:_-]+'), ' ').replaceAll(RegExp(' +'), ' ').trim();
    return t.length > 160 ? t.substring(0, 160) : t;
  }
}

class CashfreeSdk {
  const CashfreeSdk();

  /// Opens Cashfree's page, which offers the payment apps itself. Completes when the SDK answers: with
  /// null, or with its reason. It may never complete, and it never fails.
  Future<PayError?> open(PayOrder order) {
    final answered = Completer<PayError?>();
    var listening = false;
    void answer([PayError? e]) {
      if (listening && !answered.isCompleted) answered.complete(e);
    }

    // The SDK reads its answers without catching what goes wrong there.
    runZonedGuarded(() async {
      final service = CFPaymentGatewayService()
        ..setCallback((_) => answer(), (e, _) => answer(PayError(e.getCode() ?? '', e.getMessage() ?? '')));
      // First it hands over an answer left from an earlier payment. That one is not for this order.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      listening = true;
      final session = CFSessionBuilder()
          .setEnvironment(order.sandbox ? CFEnvironment.SANDBOX : CFEnvironment.PRODUCTION)
          .setOrderId(order.txnId)
          .setPaymentSessionId(order.session)
          .build();
      service.doPayment(CFWebCheckoutPaymentBuilder().setSession(session).build());
    }, (_, _) => answer(PayError('sdk_error', 'the answer could not be read')));
    return answered.future;
  }
}

final cashfreeSdkProvider = Provider<CashfreeSdk>((_) => const CashfreeSdk());

/// Opens Cashfree's page for [order] and completes when it has closed, or when nothing opened. The
/// reason it gives says nothing about the money: ask the server next.
Future<PayError?> payWithCashfree(CashfreeSdk sdk, PayOrder order) async {
  final done = Completer<PayError?>();
  void end(PayError? e) {
    if (!done.isCompleted) done.complete(e);
  }

  // Whether something was drawn over the app, and for how many seconds the app has been in front: since
  // then, and in all.
  var covered = false, front = 0, inAll = 0;
  final phone = AppLifecycleListener(onStateChange: (state) {
    if (state == AppLifecycleState.resumed) return;
    covered = true;
    front = 0;
  });
  final watch = Timer.periodic(const Duration(seconds: 1), (_) {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    front++;
    inAll++;
    if (covered && front >= 4) {
      end(PayError.noAnswer);
    } else if (inAll >= 30) {
      end(PayError.nothingOpened);
    }
  });
  unawaited(sdk.open(order).then(end));
  try {
    return await done.future;
  } finally {
    phone.dispose();
    watch.cancel();
  }
}
