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
import '../payments/direct_pay.dart';
import '../payments/payu_checkout.dart';
import 'stay_screens.dart' show stayErrorText;
import 'student_providers.dart' show refreshStudentData;
import 'widgets/format.dart' show monthLabel, rupees;

class PayNowButton extends ConsumerStatefulWidget {
  const PayNowButton({super.key, required this.amount, required this.periodMonth});
  final double amount;
  final String periodMonth;

  @override
  ConsumerState<PayNowButton> createState() => _PayNowButtonState();
}

class _PayNowButtonState extends ConsumerState<PayNowButton> {
  bool _busy = false, _asked = false, _canRestart = false;

  /// What the last answer said, and whether paying must stay off because money may be moving.
  String? _note;
  bool _hold = false;

  /// PayU cannot take a payment for this property now. Free UPI still can, once the owner has it on.
  bool _off = false;

  int get _paise => (widget.amount * 100).round();

  @override
  void didUpdateWidget(PayNowButton old) {
    super.didUpdateWidget(old);
    if (widget.periodMonth != old.periodMonth || widget.amount != old.amount) {
      _note = null;
      _hold = _off = _asked = _canRestart = false;
    }
  }

  Future<void> _run({required bool open, String? email, bool restart = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final repo = ref.read(paymentsRepositoryProvider);
    final month = widget.periodMonth, paise = _paise;
    bool stale() => !mounted || widget.periodMonth != month || _paise != paise;
    try {
      var reply = await repo.rent(month, open: open, paise: paise, email: email, restart: restart);
      while (reply.step == PayStep.needEmail) {
        if (!mounted || stale()) return;
        final typed = await _askEmail(context);
        if (typed == null || stale()) return;
        reply = await repo.rent(month, open: true, paise: paise, email: typed, restart: restart);
      }
      if (!mounted || stale()) return;
      if (open && reply.step == PayStep.none) throw const FormatException('no payment and no reason');
      if (reply.step == PayStep.ready) {
        final order = PayuOrder.parse(reply.data, month: month, paise: paise);
        await Navigator.of(context)
            .push(PayuCheckoutPage.route(order, title: context.tr('Rent for {month}', {'month': monthLabel(month)})));
        if (!mounted) return;
        reply = await repo.rent(month);
        if (reply.step == PayStep.waiting && !stale()) {
          // The bank often answers a few seconds after the page closes.
          await Future<void>.delayed(const Duration(seconds: 6));
          if (!stale()) reply = await repo.rent(month);
        }
        if (stale()) return;
      }
      _show(reply);
    } on FormatException {
      if (mounted) setState(() => _note = context.tr('This payment could not be started. Please try again.'));
    } catch (e) {
      if (mounted) setState(() => _note = stayErrorText(e));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(myOnlinePaymentsProvider);
        refreshStudentData(ref);
      }
    }
  }

  void _show(PayReply r) {
    final (String? note, bool hold) = switch (r.step) {
      PayStep.received => ('We received {amount}. Your rent is marked as paid.', true),
      PayStep.waiting => ('Your bank has not answered yet. If money left your account, do not pay again.', true),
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
      PayStep.none || PayStep.needEmail || PayStep.ready => (null, false),
      PayStep.unknown => ('Update the app to pay online.', true),
    };
    setState(() {
      _note = note == null
          ? null
          : context.tr(note, {
              'amount': rupees((r.paise ?? _paise) / 100),
              'reason': r.note == null ? '' : context.tr(r.note!),
            }).replaceAll('  ', ' ');
      _hold = hold;
      _off = r.step == PayStep.notReady;
      _canRestart = r.step == PayStep.waiting && r.canRestart;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final asked = ref.watch(rentWayProvider);
    final way = asked.value;
    if (way?.waitingFor(widget.periodMonth) case final sent?) {
      return DirectWaiting(key: ValueKey(sent.id), rent: sent);
    }
    // The owner's "not received" waits for an answer, however rent is paid now.
    final missing = way?.missingFor(widget.periodMonth) != null;
    if (way?.kind == RentWayKind.desk && (_note == null || _off)) {
      final desk = InfoNote(
        icon: Icons.storefront_outlined,
        message: context.tr('Online rent is not switched on for your property yet. Pay at the desk.'),
      );
      return missing ? DirectPay(way: way!, paise: _paise, month: widget.periodMonth, instead: desk) : desk;
    }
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
    // A PayU payment that is still open is settled first, whatever the owner chose since.
    final online = way?.kind == RentWayKind.direct && open == null && (!_hold || _off) ? null : _online(t, ready: way != null || asked.hasError);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_note case final note? when online != null || !_off) ...[
          Semantics(
            liveRegion: true,
            child: InfoNote(icon: _hold ? Icons.hourglass_top_rounded : Icons.info_outline_rounded, message: note),
          ),
          const SizedBox(height: Space.xs),
        ],
        if (online == null || missing)
          DirectPay(way: way!, paise: _paise, month: widget.periodMonth, instead: online)
        else
          online,
      ],
    );
  }

  /// Paying with PayU, or asking what became of a payment. [ready]: it is known how rent is paid.
  Widget _online(ThemeData t, {required bool ready}) => _hold
      ? Wrap(
          alignment: WrapAlignment.center,
          spacing: Space.xs,
          children: [
            TextButton(
              onPressed: _busy ? null : () => _run(open: false),
              child: Text(context.tr(_busy ? 'Checking…' : 'Check again')),
            ),
            if (_canRestart)
              TextButton(
                onPressed: _busy ? null : _startAgain,
                child: Text(context.tr('Money was not taken')),
              ),
          ],
        )
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            BusyFilledButton(
              label: context.tr('Pay {amount} now', {'amount': rupees(widget.amount)}),
              icon: Icons.lock_rounded,
              busy: _busy || !ready,
              busyLabel: context.tr('Please wait…'),
              onPressed: () => _run(open: true),
            ),
            const SizedBox(height: Space.xs),
            Text(
              context.tr('Pay with any UPI app. Secure payment by PayU.'),
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        );

  Future<void> _startAgain() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(context.tr('Start a new payment?')),
        content: Text(context.tr('First check your bank messages. Go on only if no money left your account.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.tr('Wait'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(context.tr('Pay again'))),
        ],
      ),
    );
    if (yes == true && mounted) await _run(open: true, restart: true);
  }
}

/// PayU needs an e-mail for its receipt. Asked once; the server keeps it on the tenant's record.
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
