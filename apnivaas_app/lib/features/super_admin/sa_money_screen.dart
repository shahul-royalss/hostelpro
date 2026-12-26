/// Money, for the Super Admin: the payments that came in, the rent still to be sent to owners, what
/// was sent, and the plans. The server checks every action again, with a two-step login.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/payments.dart';
import '../../data/repositories/payments_repository.dart';
import '../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../shared/clay/clay.dart';
import '../common/form_parts.dart';
import '../student/widgets/format.dart' show dayLabel, monthLabel;
import 'data/sa_providers.dart';
import 'sa_more_screen.dart' show SaCashfreeScreen, cashfreeGlyph, cashfreeState;
import 'sa_plans_tab.dart';
import 'widgets/sa_ui.dart' hide dayLabel, monthLabel, money;

String _said(Object e) => SignupFailure.from(e).message;

/// Everything a payment or a transfer changes.
void saReloadMoney(WidgetRef ref) => ref
  ..invalidate(saHomeProvider)
  ..invalidate(payOverviewProvider)
  ..invalidate(adminPaymentsProvider)
  ..invalidate(payablesProvider)
  ..invalidate(payoutsProvider)
  ..invalidate(propertyRoutesProvider);

Future<void> _refresh(WidgetRef ref, Future<Object?> list) async {
  try {
    await list.timeout(const Duration(seconds: 20));
  } catch (_) {
    // The list itself says what went wrong.
  }
}

class SaMoneyScreen extends ConsumerWidget {
  const SaMoneyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(saHomeProvider).value;
    return Column(
      children: [
        const SaHeader(title: 'Money'),
        Expanded(
          child: SaTabbed(
            selected: saMoneyTabProvider,
            tabs: [('Payments', h?.attention ?? 0), ('To send', h?.toSendOwners ?? 0), ('Sent', 0), ('Plans', 0)],
            children: const [_PaymentsTab(), _ToSendTab(), _SentTab(), SaPlansTab()],
          ),
        ),
      ],
    );
  }
}

// ───────────────────────── Payments ─────────────────────────

class _PaymentsTab extends ConsumerStatefulWidget {
  const _PaymentsTab();
  @override
  ConsumerState<_PaymentsTab> createState() => _PaymentsTabState();
}

class _PaymentsTabState extends ConsumerState<_PaymentsTab> {
  static const _page = 50, _most = 500;
  int _limit = _page;

  /// Keeps the list on the screen while a longer one loads.
  List<AdminPayment>? _shown;

  @override
  Widget build(BuildContext context) {
    ref.listen(saPaymentsViewProvider, (_, _) => setState(() {
      _limit = _page;
      _shown = null;
    }));
    final view = ref.watch(saPaymentsViewProvider);
    final attention = ref.watch(payOverviewProvider).value?.attention ?? 0;
    final list = ref.watch(adminPaymentsProvider((view: view, limit: _limit)));
    _shown = list.value ?? _shown;
    return SaListOf<AdminPayment>(
      value: list.hasValue || _shown == null ? list : AsyncData(_shown!),
      onRefresh: () {
        saReloadMoney(ref);
        return _refresh(ref, ref.read(adminPaymentsProvider((view: view, limit: _limit)).future));
      },
      more: (_shown?.length ?? 0) < _limit && !list.isLoading || _limit >= _most
          ? null
          : TextButton(
              onPressed: list.isLoading ? null : () => setState(() => _limit += _page),
              child: Text(list.isLoading ? 'Loading…' : 'Show more'),
            ),
      empty: switch (view) {
        'attention' => const EmptyState(title: 'All done', body: 'No payment needs you.'),
        'waiting' => const EmptyState(title: 'Nothing is waiting', body: 'Every payment has its answer.'),
        _ => const EmptyState(
          icon: ClayIcons.collectPayment,
          title: 'No payments yet',
          body: 'Rent and plans paid in the app show here.',
        ),
      },
      row: (p) => _PaymentTile(payment: p),
      top: [
        const _Collecting(),
        const SizedBox(height: Space.md),
        SaChips(
          options: [
            ('all', 'All'),
            ('attention', attention == 0 ? 'Needs you' : 'Needs you $attention'),
            ('waiting', 'Waiting'),
          ],
          selected: view,
          onSelected: ref.read(saPaymentsViewProvider.notifier).set,
        ),
        const SizedBox(height: Space.sm),
      ],
    );
  }
}

/// The connection to Cashfree, and whether rent is collected for every property.
class _Collecting extends ConsumerStatefulWidget {
  const _Collecting();
  @override
  ConsumerState<_Collecting> createState() => _CollectingState();
}

class _CollectingState extends ConsumerState<_Collecting> {
  bool _busy = false;
  String? _error;

  Future<void> _set(bool on) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(on ? 'Collect rent for all properties?' : 'Stop collecting for all properties?'),
        content: Text(
          on
              ? 'Tenants of every property can pay rent in the app. It comes to your Cashfree account, and you send '
                    'each owner the full rent. Owners need version 1.12 of the app to give their UPI ID.'
              : 'Tenants can no longer pay rent in the app, except in properties with their own setting. Rent that '
                    'is already here stays under To send.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(on ? 'Collect' : 'Stop')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(paymentsRepositoryProvider).setCollectForAll(on);
      if (!mounted) return;
      saReloadMoney(ref);
      await _refresh(ref, ref.read(payOverviewProvider.future));
    } catch (e) {
      if (mounted) setState(() => _error = _said(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final (title, tone, body) = cashfreeState(ref.watch(paySetupProvider));
    final o = ref.watch(payOverviewProvider);
    final on = o.value?.collectForAll;
    return SaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => Navigator.of(context).push(SaCashfreeScreen.route()),
            child: Padding(
              padding: const EdgeInsets.all(Space.md),
              child: Row(
                children: [
                  Icon(cashfreeGlyph(tone), size: IconSize.md, color: context.tones.resolve(tone.canonical)),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: t.textTheme.titleMedium),
                        if (tone != StatusTone.success) Text(body, style: t.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: IconSize.lg, color: t.colorScheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
          Divider(height: Strokes.hairline, color: t.dividerTheme.color),
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xxs),
            value: on ?? false,
            onChanged: on == null || _busy ? null : _set,
            title: Text('Collect rent for all properties', style: t.textTheme.titleMedium),
            subtitle: Text(
              switch (on) {
                true => 'Rent comes to you. You send each owner the full rent.',
                false => 'Off. Only properties with their own setting take rent in the app.',
                null when o.hasError => 'This could not be read. Pull down to try again.',
                null => 'Checking…',
              },
              style: t.textTheme.bodySmall,
            ),
          ),
          if (_error != null)
            Padding(padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.md), child: FormNote(_error!)),
        ],
      ),
    );
  }
}

(String, StatusTone) _status(AdminPayment p) => switch (p.state) {
  _ when p.captured && p.leftPaise <= 0 => ('Refunded', StatusTone.neutral),
  _ when p.refundState == 'requested' => ('Refund started', StatusTone.info),
  _ when p.refundState == 'failed' => ('Refund failed', StatusTone.error),
  _ when p.disputed => ('Disputed', StatusTone.error),
  'captured' when !p.posted => ('Refund this', StatusTone.error),
  'captured' when p.splitState == 'failed' => ('Not sent to owner', StatusTone.error),
  'captured' when p.refundedPaise > 0 => ('Partly refunded', StatusTone.neutral),
  'captured' when p.payoutId != null => ('Sent to owner', StatusTone.success),
  'captured' => ('Paid', StatusTone.success),
  'review' => ('Check in Cashfree', StatusTone.error),
  'closed' => ('Not paid', StatusTone.neutral),
  _ => ('Waiting', StatusTone.warning),
};

String _what(AdminPayment p) => p.plan ? '${p.planId ?? ''} plan'.trim() : 'Rent for ${monthLabel(p.month ?? '')}';

class _PaymentTile extends ConsumerWidget {
  const _PaymentTile({required this.payment});
  final AdminPayment payment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final p = payment;
    final (label, tone) = _status(p);
    final day = p.capturedAt ?? p.openedAt;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _PaymentPage(payment: p)));
        if (context.mounted) saReloadMoney(ref);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(p.payer ?? 'Former user', style: t.textTheme.titleMedium)),
              const SizedBox(width: Space.sm),
              Text(paiseLabel(p.paise), style: t.textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: Space.hair),
          Text([?p.property, _what(p)].join(' · '), style: t.textTheme.bodySmall),
          const SizedBox(height: Space.xs),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(label: label, tone: tone),
              if (day != null) Text(dayLabel(day), style: muted),
            ],
          ),
        ],
      ),
    );
  }
}

class _PaymentPage extends ConsumerStatefulWidget {
  const _PaymentPage({required this.payment});
  final AdminPayment payment;
  @override
  ConsumerState<_PaymentPage> createState() => _PaymentPageState();
}

class _PaymentPageState extends ConsumerState<_PaymentPage> {
  late AdminPayment p = widget.payment;
  bool _busy = false;
  String? _error;

  Future<void> _do(Future<void> Function(PaymentsRepository) action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = ref.read(paymentsRepositoryProvider);
      await action(repo);
      final now = await repo.payment(p.txnId);
      if (mounted && now != null) setState(() => p = now);
    } catch (e) {
      if (mounted) setState(() => _error = _said(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _endDispute({required bool lost}) async {
    final note = await _askText(
      context,
      title: lost ? 'Did the bank return the money?' : 'Did you keep the money?',
      body: !lost
          ? 'The payment stays as it is.'
          : p.plan
          ? 'This plan ends at once.'
          : 'The month counts as unpaid again. If this rent already reached the owner, collect it from them.',
      label: 'What Cashfree decided',
      action: 'Save',
    );
    if (note != null) await _do((r) => r.closeReview(p.txnId, note, lost: lost));
  }

  @override
  Widget build(BuildContext context) {
    final (label, tone) = _status(p);
    // Also a paid one: a refund made in Cashfree's dashboard shows here even if its message was lost.
    final canCheck = p.state == 'open' || p.state == 'review' || (p.captured && p.leftPaise > 0);
    return SaPage(
      title: 'Payment',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(paiseLabel(p.paise), style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: Space.hair),
          Text(_what(p), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: Space.xs),
          Align(alignment: AlignmentDirectional.centerStart, child: StatusChip(label: label, tone: tone)),
          if (p.note != null) ...[const SizedBox(height: Space.sm), Text(p.note!)],
          const SizedBox(height: Space.md),
          SaCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
            child: Column(children: [
              for (final (label, value) in <(String, String?)>[
                ('Paid by', p.payer),
                ('Property', p.property),
                ('Owner', p.owner),
                ('Route', p.plan ? null : p.route?.label),
                ('Paid on', p.capturedAt == null ? null : dayLabel(p.capturedAt!)),
                ('Cashfree ID', p.cfPaymentId),
                ('Bank ref', p.bankRef),
                ('In your bank', p.settledOn == null ? null : [if (p.settledPaise != null) paiseLabel(p.settledPaise!), dayLabel(p.settledOn!)].join(' on ')),
                ('Settlement ref', p.settlementRef),
                ('Cashfree\'s fee', p.feePaise == null ? null : paiseLabel(p.feePaise!)),
                ('Sent to owner', p.payoutOn == null ? null : dayLabel(p.payoutOn!)),
                ('Transfer ref', p.payoutRef),
                ('Order', p.txnId),
                ('Refunded', p.refundedPaise == 0 ? null : paiseLabel(p.refundedPaise)),
              ])
                if (value != null) SaDetailRow(label: label, value: value),
            ]),
          ),
          const SizedBox(height: Space.md),
          if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
          if (_busy) const Center(child: CircularProgressIndicator()) else Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.xs,
            children: [
            if (canCheck)
              FilledButton(onPressed: () => _do((r) => r.act('check', p.txnId)), child: const Text('Check with Cashfree')),
            if (p.canSplitAgain)
              FilledButton(onPressed: () => _do((r) => r.act('retry_split', p.txnId)), child: const Text('Send to the owner again')),
            if (p.state == 'review')
              OutlinedButton(
                onPressed: () async {
                  final note = await _askText(context, title: 'Close as not paid?', label: 'What Cashfree shows', action: 'Close');
                  if (note != null) await _do((r) => r.closeReview(p.txnId, note));
                },
                child: const Text('Close as not paid'),
              ),
            if (p.disputed) ...[
              OutlinedButton(onPressed: () => _endDispute(lost: false), child: const Text('Dispute won')),
              OutlinedButton(onPressed: () => _endDispute(lost: true), child: const Text('Dispute lost')),
            ],
            if (p.payoutId != null)
              OutlinedButton(
                onPressed: () async {
                  if (await _confirmUndo(context, 'Every payment of this transfer goes back to To send.') != true) return;
                  await _do((r) => r.undoTransfer(p.payoutId!));
                },
                child: const Text('Undo the transfer to the owner'),
              ),
            if (p.canRefund)
              OutlinedButton(
                onPressed: () async {
                  final reason = await _askText(
                    context,
                    title: 'Refund ${paiseLabel(p.leftPaise)}?',
                    body: [
                      'It goes back to the account it was paid from.',
                      if (p.plan) 'This plan ends at once.',
                      if (p.payoutId != null || p.splitState == 'done') 'This rent already went to the owner, so collect it from them.',
                    ].join(' '),
                    label: 'Reason',
                    action: 'Refund',
                  );
                  if (reason != null) await _do((r) => r.act('refund', p.txnId, reason: reason));
                },
                child: const Text('Refund'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<String?> _askText(BuildContext context, {required String title, String? body, required String label, required String action}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(title: title, body: body, label: label, action: action),
    );

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, this.body, required this.label, required this.action});
  final String title, label, action;
  final String? body;
  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (widget.body != null) ...[Text(widget.body!), const SizedBox(height: Space.md)],
      TextField(
        controller: _text,
        autofocus: true,
        maxLength: 200,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: widget.label),
      ),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(
        onPressed: _text.text.trim().length < 3 ? null : () => Navigator.pop(context, _text.text.trim()),
        child: Text(widget.action),
      ),
    ],
  );
}

// ───────────────────────── To send ─────────────────────────

class _ToSendTab extends ConsumerWidget {
  const _ToSendTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final list = ref.watch(payablesProvider);
    final items = [for (final p in list.value ?? const <Payable>[]) ...p.items];
    final all = items.fold(0, (sum, i) => sum + i.paise);
    final here = items.where((i) => i.inBank).fold(0, (sum, i) => sum + i.paise);
    return SaListOf<Payable>(
      value: list,
      onRefresh: () {
        saReloadMoney(ref);
        return _refresh(ref, ref.read(payablesProvider.future));
      },
      empty: const EmptyState(title: 'Nothing to send', body: 'Rent you have to send to an owner shows here.'),
      row: (p) => _PayableCard(key: ValueKey(p.items.map((i) => '${i.txnId}${i.inBank}').join()), payable: p),
      top: [
        if (items.isNotEmpty) ...[
          Text('${paiseLabel(all)} to send', style: t.textTheme.titleLarge),
          const SizedBox(height: Space.xxs),
          Text(
            here == 0
                ? 'Cashfree has not paid it into your bank yet. That takes 1 or 2 working days.'
                : here == all
                ? 'All of it is in your bank.'
                : '${paiseLabel(here)} is in your bank. The rest is still with Cashfree.',
            style: t.textTheme.bodyMedium,
          ),
          const SizedBox(height: Space.xxs),
          Text(
            'The owner gets the full rent. Cashfree\'s fee is paid by you.',
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: Space.md),
        ],
      ],
    );
  }
}

class _PayableCard extends ConsumerStatefulWidget {
  const _PayableCard({super.key, required this.payable});
  final Payable payable;
  @override
  ConsumerState<_PayableCard> createState() => _PayableCardState();
}

class _PayableCardState extends ConsumerState<_PayableCard> {
  /// Starts with what Cashfree has already paid into the bank: that money can be sent today.
  late final Set<String> _picked = {for (final i in widget.payable.items) if (i.inBank) i.txnId};

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final p = widget.payable;
    int sum(bool Function(PayableItem) which) => p.items.where(which).fold(0, (all, i) => all + i.paise);
    final paise = sum((i) => _picked.contains(i.txnId));
    final waiting = sum((i) => !i.inBank);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.owner, style: t.textTheme.titleMedium),
                    Text(p.property, style: t.textTheme.bodySmall),
                  ],
                ),
              ),
              if (p.phone != null) SaCallButton(name: p.owner, phone: p.phone!),
            ],
          ),
          const SizedBox(height: Space.sm),
          Wrap(
            spacing: Space.xl,
            runSpacing: Space.xs,
            children: [
              for (final (label, amount) in [('In your bank', sum((i) => i.inBank)), ('Still with Cashfree', waiting)])
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: muted),
                    Text(
                      paiseLabel(amount),
                      style: t.textTheme.headlineSmall?.copyWith(
                        color: amount == 0 ? t.colorScheme.onSurfaceVariant : null,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: Space.sm),
          if (p.upi == null)
            const FormNote(
              'The owner has not added a UPI ID. Ask them to open Online rent in their app.',
              tone: FormNoteTone.warning,
            )
          else
            Container(
              padding: const EdgeInsetsDirectional.only(start: Space.sm, top: Space.xxs, bottom: Space.xxs),
              decoration: BoxDecoration(color: t.colorScheme.surfaceContainer, borderRadius: Radii.rControl),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Send to', style: muted),
                        Text(p.upi!, style: t.textTheme.titleMedium),
                        if (p.payee != null) Text(p.payee!, style: t.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  SaCopyButton(text: p.upi!, label: 'UPI ID'),
                ],
              ),
            ),
          const SizedBox(height: Space.xs),
          for (final i in p.items)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.trailing,
              visualDensity: VisualDensity.compact,
              value: _picked.contains(i.txnId),
              onChanged: (on) => setState(() => on == true ? _picked.add(i.txnId) : _picked.remove(i.txnId)),
              title: Text('${i.tenant} · ${paiseLabel(i.paise)}', style: t.textTheme.titleSmall),
              subtitle: Text(
                '${monthLabel(i.month)} · ${i.inBank ? 'in your bank' : 'still with Cashfree'}',
                style: muted,
              ),
            ),
          const SizedBox(height: Space.xs),
          FilledButton(
            onPressed: paise == 0
                ? null
                : () async {
                    final saved = await showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      useSafeArea: true,
                      showDragHandle: true,
                      builder: (_) => _TransferSheet(txnIds: _picked.toList(), paise: paise, owner: p.owner, upi: p.upi),
                    );
                    if (saved != true || !context.mounted) return;
                    saSay(context, 'Saved. ${p.owner} is told that the rent is on its way.');
                    saReloadMoney(ref);
                  },
            child: Text(paise == 0 ? 'Tick what you sent' : 'I sent ${paiseLabel(paise)}'),
          ),
        ],
      ),
    );
  }
}

class _TransferSheet extends ConsumerStatefulWidget {
  const _TransferSheet({required this.txnIds, required this.paise, required this.owner, this.upi});
  final List<String> txnIds;
  final int paise;
  final String owner;
  final String? upi;
  @override
  ConsumerState<_TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends ConsumerState<_TransferSheet> {
  final _bankRef = TextEditingController();
  DateTime _on = DateTime.now();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _bankRef.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    if (_bankRef.text.trim().isEmpty) {
      setState(() => _error = 'Enter the reference your bank shows for this transfer.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(paymentsRepositoryProvider)
          .recordTransfer(widget.txnIds, bankRef: _bankRef.text.trim(), paise: widget.paise, on: _on);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = _said(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _on,
      firstDate: now.subtract(const Duration(days: 60)),
      lastDate: now,
    );
    if (day != null && mounted) setState(() => _on = day);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('You sent ${paiseLabel(widget.paise)}', style: t.textTheme.titleLarge),
          const SizedBox(height: Space.xxs),
          Text(
            'To ${[widget.owner, ?widget.upi].join(', ')}. Send the money in your bank app first. This only writes it down. '
            'Make one transfer for each property.',
            style: t.textTheme.bodyMedium,
          ),
          const SizedBox(height: Space.md),
          TextField(
            controller: _bankRef,
            enabled: !_busy,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Bank reference (UTR)'),
          ),
          const SizedBox(height: Space.sm),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickDay,
            icon: const Icon(Icons.event_rounded, size: IconSize.sm),
            label: Text('Sent on ${dayLabel(_on)}'),
          ),
          const SizedBox(height: Space.md),
          if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
          BusyFilledButton(label: 'Save', busy: _busy, onPressed: _save),
        ],
      ),
    );
  }
}

// ───────────────────────── Sent ─────────────────────────

class _SentTab extends ConsumerStatefulWidget {
  const _SentTab();
  @override
  ConsumerState<_SentTab> createState() => _SentTabState();
}

class _SentTabState extends ConsumerState<_SentTab> {
  static const _page = 50, _most = 500;
  int _limit = _page;
  List<SentTransfer>? _shown;

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(payoutsProvider(_limit));
    _shown = list.value ?? _shown;
    return SaListOf<SentTransfer>(
      value: list.hasValue || _shown == null ? list : AsyncData(_shown!),
      onRefresh: () {
        saReloadMoney(ref);
        return _refresh(ref, ref.read(payoutsProvider(_limit).future));
      },
      more: (_shown?.length ?? 0) < _limit && !list.isLoading || _limit >= _most
          ? null
          : TextButton(
              onPressed: list.isLoading ? null : () => setState(() => _limit += _page),
              child: Text(list.isLoading ? 'Loading…' : 'Show more'),
            ),
      empty: const EmptyState(
        icon: ClayIcons.bankTransfer,
        title: 'Nothing sent yet',
        body: 'Transfers you write down under To send show here.',
      ),
      row: (s) => _SentCard(key: ValueKey(s.id), transfer: s),
    );
  }
}

class _SentCard extends ConsumerStatefulWidget {
  const _SentCard({super.key, required this.transfer});
  final SentTransfer transfer;
  @override
  ConsumerState<_SentCard> createState() => _SentCardState();
}

class _SentCardState extends ConsumerState<_SentCard> {
  bool _busy = false;
  String? _error;

  Future<void> _undo() async {
    final s = widget.transfer;
    if (await _confirmUndo(context, '${paiseLabel(s.paise)} for ${s.owner} goes back to To send.') != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(paymentsRepositoryProvider).undoTransfer(s.id);
      if (mounted) saReloadMoney(ref);
    } catch (e) {
      if (mounted) setState(() => _error = _said(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final s = widget.transfer;
    final arrived = s.receivedAt != null;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(s.owner, style: t.textTheme.titleMedium)),
              const SizedBox(width: Space.sm),
              Text(paiseLabel(s.paise), style: t.textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: Space.hair),
          Text('${s.property} · ${plural(s.payments, 'payment')}', style: t.textTheme.bodySmall),
          const SizedBox(height: Space.xs),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(
                label: arrived ? 'Owner has it' : 'Owner has not confirmed',
                tone: arrived ? StatusTone.success : StatusTone.warning,
              ),
              if (s.paidOn != null) Text('Sent ${dayLabel(s.paidOn!)}', style: muted),
            ],
          ),
          Row(
            children: [
              Expanded(child: Text('Bank ref ${s.bankRef}', style: muted)),
              SaCopyButton(text: s.bankRef, label: 'bank reference'),
              if (!arrived) TextButton(onPressed: _busy ? null : _undo, child: Text(_busy ? 'Undoing…' : 'Undo')),
            ],
          ),
          if (_error != null) FormNote(_error!),
        ],
      ),
    );
  }
}

Future<bool?> _confirmUndo(BuildContext context, String body) => showDialog<bool>(
  context: context,
  builder: (dialog) => AlertDialog(
    scrollable: true,
    title: const Text('Undo this transfer?'),
    content: Text('$body Do this only when the money was not sent, or the entry is wrong.'),
    actions: [
      TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Keep it')),
      FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Undo')),
    ],
  ),
);
