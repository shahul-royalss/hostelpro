/// Paying a month's rent online. The server says what is owed and what happened to a payment; this
/// file only shows it. A month never shows as paid because a page closed or an app came back.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n/i18n.dart';
import '../../core/theme/tokens.dart';
import '../../data/models/payments.dart';
import '../../data/repositories/payments_repository.dart';
import '../../shared/clay/banners.dart' show InfoNote;
import '../common/form_parts.dart';
import '../payments/cashfree_checkout.dart';
import 'stay_screens.dart' show stayErrorText;
import 'student_providers.dart' show refreshStudentData;
import 'widgets/format.dart' show rupees;

class PayNowButton extends ConsumerStatefulWidget {
  const PayNowButton({super.key, required this.amount, required this.periodMonth});
  final double amount;
  final String periodMonth;

  @override
  ConsumerState<PayNowButton> createState() => _PayNowButtonState();
}

class _PayNowButtonState extends ConsumerState<PayNowButton> {
  bool _busy = false, _asked = false;

  /// What the last answer said, and whether paying must stay off because money may be moving.
  String? _note;
  bool _hold = false;

  /// Cashfree's own reason, when its page ended with an error.
  String? _reason;

  /// The bank has not answered. Paying stays on, because a payment app that was only closed looks the
  /// same, and the server hands out the same order, which Cashfree takes money for only once.
  bool _waiting = false;

  /// Cashfree's page was asked for from here. It may open late, or close without a word.
  bool _handed = false;

  /// Cashfree's page is about to open, or is open.
  bool _opening = false;
  late final AppLifecycleListener _back;

  int get _paise => (widget.amount * 100).round();

  @override
  void initState() {
    super.initState();
    _back = AppLifecycleListener(onResume: () {
      if (_handed) unawaited(_run(open: false));
    });
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(PayNowButton old) {
    super.didUpdateWidget(old);
    if (widget.periodMonth != old.periodMonth || widget.amount != old.amount) {
      _note = _reason = null;
      _hold = _waiting = _asked = _handed = false;
    }
  }

  Future<void> _run({required bool open, String? email}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _opening = open;
      if (open) _note = _reason = null;
    });
    final repo = ref.read(paymentsRepositoryProvider);
    final month = widget.periodMonth, paise = _paise;
    bool stale() => !mounted || widget.periodMonth != month || _paise != paise;
    PayError? error;
    try {
      var reply = await repo.rent(month, open: open, paise: paise, email: email);
      while (reply.step == PayStep.needEmail) {
        if (!mounted || stale()) return;
        final typed = await _askEmail(context);
        if (typed == null || stale()) return;
        reply = await repo.rent(month, open: true, paise: paise, email: typed);
      }
      if (!mounted || stale()) return;
      if (open && reply.step == PayStep.none) throw const FormatException('no payment and no reason');
      if (open && reply.step == PayStep.ready) {
        final order = PayOrder.parse(reply.data, month: month, paise: paise);
        _handed = true;
        error = await payWithCashfree(ref.read(cashfreeSdkProvider), order);
        if (!mounted) return;
        setState(() => _opening = false);
        reply = await repo.rent(month, seen: error?.text);
        // The bank often answers a few seconds after the page closes.
        for (var i = 0; i < 4 && mounted && (reply.step == PayStep.waiting || (i == 0 && _unpaid(reply))); i++) {
          await Future<void>.delayed(const Duration(seconds: 3));
          if (mounted) reply = await repo.rent(month);
        }
      }
      if (mounted) _show(reply, error, open: open);
    } on FormatException {
      if (mounted) {
        setState(() {
          _note = context.tr('This payment could not be started. Please try again.');
          _reason = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _reason = null;
        if (_handed) {
          _hold = true;
          _note = context.tr('We could not check this payment. If money left your account, do not pay again.');
        } else {
          _note = stayErrorText(e);
        }
      });
    } finally {
      if (mounted) {
        setState(() => _busy = _opening = false);
        ref.invalidate(myOnlinePaymentsProvider);
        refreshStudentData(ref);
      }
    }
  }

  /// The order is there and nobody has paid it.
  static bool _unpaid(PayReply r) => r.step == PayStep.none || r.step == PayStep.ready;

  void _show(PayReply r, PayError? error, {required bool open}) {
    final (String? note, bool hold) = switch (r.step) {
      PayStep.received => ('We received {amount}. Your rent is marked as paid.', true),
      PayStep.waiting => ('Your bank has not answered yet. If money left your account, do not pay again.', false),
      PayStep.checking => ('We are checking this payment. Do not pay again. We will tell you when it is done.', true),
      PayStep.paid => ('This month is already paid.', true),
      PayStep.failed => (
        'This payment did not go through. {reason} If money left your account, it will come back in a few days.',
        false,
      ),
      PayStep.changed => ('Your rent changed to {amount}. Check it, then pay.', false),
      PayStep.notReady => ('Online rent is not switched on for your property yet. Pay at the desk.', true),
      PayStep.planEnded => ('Online rent is off because your property\'s plan has ended. Pay at the desk.', true),
      PayStep.needPhone => ('Your record has no phone number. Ask the office to add it, then pay.', false),
      PayStep.noStay || PayStep.noRent => ('There is no rent to pay online for this month.', true),
      PayStep.none || PayStep.ready => (
        switch (error?.code) {
          _ when !open => null,
          // Cashfree takes live payments only in an app that came from the Play Store.
          'installer_package_not_approved' =>
            'Cashfree takes payments only in the app from Google Play. Delete this app, install Apnivaas from Google Play, then pay.',
          'nothing_opened' || 'no_internet_connection' => 'Cashfree did not open. Check your internet, then pay again.',
          _ => 'The payment was not finished. You can pay again.',
        },
        false,
      ),
      PayStep.needEmail => (null, false),
      PayStep.unknown => ('Update the app to pay online.', true),
    };
    setState(() {
      // Asked again on coming back: "not finished" still stands when nothing changed.
      if (note != null || _hold || _waiting) {
        _note = note == null
            ? null
            : context.tr(note, {
                'amount': rupees((r.paise ?? _paise) / 100),
                'reason': r.note == null ? '' : context.tr(r.note!),
              }).replaceAll('  ', ' ');
        _reason = error != null && error.explains && (_unpaid(r) || r.step == PayStep.failed) ? error.text : null;
      }
      _hold = hold;
      _waiting = r.step == PayStep.waiting;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final on = ref.watch(onlineRentProvider);
    final open = (ref.watch(myOnlinePaymentsProvider).value ?? const <OnlinePayment>[])
        .where((p) => p.month == widget.periodMonth && p.unsettled)
        .firstOrNull;
    if (open != null && !_asked && !_busy) {
      // A payment was left unfinished, maybe on another phone: ask once what became of it.
      _asked = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_run(open: false));
      });
    }
    if (on.value == false && _note == null && !_busy) {
      return InfoNote(
        icon: Icons.storefront_outlined,
        message: context.tr('Online rent is not switched on for your property yet. Pay at the desk.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_note case final note?) ...[
          Semantics(
            liveRegion: true,
            child: InfoNote(icon: _hold || _waiting ? Icons.hourglass_top_rounded : Icons.info_outline_rounded, message: note),
          ),
          if (_reason case final reason?) ...[
            const SizedBox(height: Space.xxs),
            Text(
              'Cashfree: $reason',
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: Space.xs),
        ],
        if (_hold || _waiting)
          Center(
            child: TextButton(
              onPressed: _busy ? null : () => _run(open: false),
              child: Text(context.tr(_busy ? 'Checking…' : 'Check again')),
            ),
          ),
        if (!_hold) ...[
          BusyFilledButton(
            label: context.tr('Pay {amount}', {'amount': rupees(widget.amount)}),
            icon: Icons.lock_rounded,
            busy: _busy || (on.isLoading && !on.hasValue && !on.hasError),
            busyLabel: context.tr(_opening ? 'Opening Cashfree…' : _busy ? 'Checking…' : 'Please wait…'),
            onPressed: () => _run(open: true),
          ),
          const SizedBox(height: Space.xs),
          Text(
            context.tr('Pay with any UPI app. Secure payment by Cashfree.'),
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

/// Cashfree sends its receipt to an e-mail address. Asked once; the server keeps it on the tenant's record.
Future<String?> _askEmail(BuildContext context) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => const _EmailSheet(),
);

class _EmailSheet extends StatefulWidget {
  const _EmailSheet();
  @override
  State<_EmailSheet> createState() => _EmailSheetState();
}

class _EmailSheetState extends State<_EmailSheet> {
  final _email = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  void _save() {
    final text = _email.text.trim();
    if (!RegExp(r'^[^|@\s]+@[^|@\s]+\.[^|@\s]+$').hasMatch(text)) {
      setState(() => _error = context.tr('Enter a valid email address'));
      return;
    }
    Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg + MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.tr('Where should the receipt go?'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: Space.md),
        TextField(
          controller: _email,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(labelText: context.tr('Email'), errorText: _error),
        ),
        const SizedBox(height: Space.md),
        FilledButton(onPressed: _save, child: Text(context.tr('Continue'))),
      ],
    ),
  );
}
