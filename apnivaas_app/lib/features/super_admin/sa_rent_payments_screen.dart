/// Payments, for the Super Admin: every PayU payment, the rent still to be sent to owners, and the
/// route each property's rent takes. The server checks every action again, with a two-step login.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/payments.dart';
import '../../data/repositories/payments_repository.dart';
import '../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../shared/clay/clay.dart';
import '../common/form_parts.dart';
import '../student/widgets/format.dart' show dayLabel, monthLabel, rupees;
import 'widgets/sa_ui.dart' show SaCard, SaCopyButton, SaDetailRow;

String _money(int paise) => rupees(paise / 100);
String _said(Object e) => SignupFailure.from(e).message;

void _reload(WidgetRef ref) => ref
  ..invalidate(payOverviewProvider)
  ..invalidate(adminPaymentsProvider)
  ..invalidate(payablesProvider)
  ..invalidate(propertyRoutesProvider);

class SaRentPaymentsScreen extends StatelessWidget {
  const SaRentPaymentsScreen({super.key, this.tab = 0});
  final int tab;

  static Route<void> all() => MaterialPageRoute(builder: (_) => const SaRentPaymentsScreen());
  static Route<void> routes() => MaterialPageRoute(builder: (_) => const SaRentPaymentsScreen(tab: 2));

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    initialIndex: tab,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Payments'),
        bottom: const TabBar(tabs: [Tab(text: 'Payments'), Tab(text: 'To send'), Tab(text: 'Routes')]),
      ),
      body: const TabBarView(children: [_PaymentsTab(), _ToSendTab(), _RoutesTab()]),
    ),
  );
}

/// A pull-to-refresh list around one read, with its loading, empty and failed states.
class _ListOf<T> extends ConsumerWidget {
  const _ListOf({required this.value, required this.empty, required this.row, this.top = const [], this.more});
  final AsyncValue<List<T>> value;
  final String empty;
  final Widget Function(T) row;
  final List<Widget> top;
  final Widget? more;

  @override
  Widget build(BuildContext context, WidgetRef ref) => RefreshIndicator(
    onRefresh: () async => _reload(ref),
    child: ListView(
      padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.huge),
      children: [
        ...top,
        ...switch (value) {
          AsyncValue(:final error?, hasValue: false) => [
            EmptyState.error(message: _said(error), onRetry: () => _reload(ref)),
          ],
          AsyncValue(:final value?) when value.isEmpty => [
            Padding(padding: const EdgeInsets.symmetric(vertical: Space.xl), child: Text(empty, textAlign: TextAlign.center)),
          ],
          AsyncValue(:final value?) => [
            for (final item in value) ...[row(item), const SizedBox(height: Space.sm)],
            ?more,
          ],
          _ => const [
            Padding(padding: EdgeInsets.all(Space.xl), child: Center(child: CircularProgressIndicator())),
          ],
        },
      ],
    ),
  );
}

// ───────────────────────── Payments ─────────────────────────

class _PaymentsTab extends ConsumerStatefulWidget {
  const _PaymentsTab();
  @override
  ConsumerState<_PaymentsTab> createState() => _PaymentsTabState();
}

class _PaymentsTabState extends ConsumerState<_PaymentsTab> {
  static const _page = 50, _most = 500;
  String _view = 'all';
  int _limit = _page;

  /// Keeps the list on the screen while a longer one loads.
  List<AdminPayment>? _shown;

  @override
  Widget build(BuildContext context) {
    final o = ref.watch(payOverviewProvider).value;
    final list = ref.watch(adminPaymentsProvider((view: _view, limit: _limit)));
    _shown = list.value ?? _shown;
    return _ListOf<AdminPayment>(
      value: list.hasValue || _shown == null ? list : AsyncData(_shown!),
      more: (_shown?.length ?? 0) < _limit && !list.isLoading || _limit >= _most
          ? null
          : TextButton(
              onPressed: list.isLoading ? null : () => setState(() => _limit += _page),
              child: Text(list.isLoading ? 'Loading…' : 'Show more'),
            ),
      empty: switch (_view) {
        'attention' => 'Nothing needs you.',
        'waiting' => 'No payment is waiting.',
        _ => 'No payments yet.',
      },
      row: (p) => _PaymentTile(payment: p),
      top: [
        const _Connection(),
        if (o != null) ...[
          SaCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
            child: Column(children: [
              SaDetailRow(label: 'This month', value: _money(o.monthPaise)),
              SaDetailRow(label: 'To send', value: _money(o.toSendPaise)),
              SaDetailRow(label: 'Rent is on', value: '${o.ready} of ${o.properties} properties'),
            ]),
          ),
          const SizedBox(height: Space.sm),
        ],
        Wrap(
          spacing: Space.xs,
          children: [
            for (final (view, label) in [
              ('all', 'All'),
              ('attention', o == null || o.attention == 0 ? 'Needs you' : 'Needs you (${o.attention})'),
              ('waiting', 'Waiting'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _view == view,
                onSelected: (_) => setState(() {
                  _view = view;
                  _limit = _page;
                  _shown = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: Space.sm),
      ],
    );
  }
}

/// Whether PayU accepts the key and salt saved on the server.
class _Connection extends ConsumerWidget {
  const _Connection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setup = ref.watch(payuSetupProvider);
    final (String text, StatusTone tone) = switch (setup) {
      AsyncValue(:final value?) when !value.keysSet => (
        'PayU is not connected. Save the merchant key and salt from PayU in Supabase, under Edge Functions, Secrets.',
        StatusTone.error,
      ),
      AsyncValue(:final value?) when !value.works => ('PayU refused the saved key or salt. Check both in Supabase.', StatusTone.error),
      AsyncValue(:final value?) when !value.live => ('PayU test mode. No real money moves.', StatusTone.warning),
      AsyncValue(value: _?) => ('PayU is connected. Save this webhook address in PayU, under Settings, Webhooks.', StatusTone.success),
      AsyncValue(:final error?) => (_said(error), StatusTone.error),
      _ => ('Checking PayU…', StatusTone.neutral),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.sm),
      child: SaCard(
        padding: const EdgeInsets.all(Space.md),
        onTap: () => ref.invalidate(payuSetupProvider),
        child: Row(children: [
          Icon(
            switch (tone) {
              StatusTone.success => Icons.check_circle_outline_rounded,
              StatusTone.neutral => Icons.sync_rounded,
              _ => Icons.error_outline_rounded,
            },
            color: tone == StatusTone.error ? Theme.of(context).colorScheme.error : null,
          ),
          const SizedBox(width: Space.sm),
          Expanded(child: Text(text)),
          if (setup.value?.webhook case final address?) SaCopyButton(text: address, label: 'webhook address'),
        ]),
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
  'review' => ('Check in PayU', StatusTone.error),
  'closed' => ('Not paid', StatusTone.neutral),
  _ => ('Waiting', StatusTone.warning),
};

String _what(AdminPayment p) => p.plan ? '${p.planId ?? ''} plan'.trim() : 'Rent · ${monthLabel(p.month ?? '')}';

class _PaymentTile extends ConsumerWidget {
  const _PaymentTile({required this.payment});
  final AdminPayment payment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final p = payment;
    final (label, tone) = _status(p);
    final day = p.capturedAt ?? p.openedAt;
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _PaymentPage(payment: p)));
        _reload(ref);
      },
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.payer ?? 'Former user', style: t.textTheme.titleMedium),
                Text([?p.property, _what(p), if (day != null) dayLabel(day)].join(' · '), style: t.textTheme.bodySmall),
                const SizedBox(height: Space.xs),
                StatusChip(label: label, tone: tone),
              ],
            ),
          ),
          const SizedBox(width: Space.sm),
          Text(_money(p.paise), style: t.textTheme.titleMedium),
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
          : 'The month counts as unpaid again. If you already sent this rent to the owner, collect it from them.',
      label: 'What PayU decided',
      action: 'Save',
    );
    if (note != null) await _do((r) => r.closeReview(p.txnId, note, lost: lost));
  }

  @override
  Widget build(BuildContext context) {
    final (label, tone) = _status(p);
    final canCheck = p.state == 'open' || p.state == 'review' || p.refundState == 'requested' || p.splitState == 'pending';
    return Scaffold(
      appBar: AppBar(title: Text(_what(p))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.huge),
        children: [
          Text(_money(p.paise), style: Theme.of(context).textTheme.headlineMedium),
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
                ('PayU ID', p.payuId),
                ('Bank ref', p.bankRef),
                ('Order', p.txnId),
                ('PayU paid in', p.settledPaise == null || p.settledOn == null ? null : '${_money(p.settledPaise!)} on ${dayLabel(p.settledOn!)}'),
                ('PayU bank ref', p.settlementRef),
                ('Sent to owner', p.payoutOn == null ? null : dayLabel(p.payoutOn!)),
                ('Transfer ref', p.payoutRef),
                ('Refunded', p.refundedPaise == 0 ? null : _money(p.refundedPaise)),
              ])
                if (value != null) SaDetailRow(label: label, value: value),
            ]),
          ),
          const SizedBox(height: Space.md),
          if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
          if (_busy) const Center(child: CircularProgressIndicator()) else ...[
            if (canCheck)
              FilledButton(onPressed: () => _do((r) => r.act('check', p.txnId)), child: const Text('Check with PayU')),
            if (p.canSplitAgain)
              FilledButton(onPressed: () => _do((r) => r.act('retry_split', p.txnId)), child: const Text('Send to the owner again')),
            if (p.state == 'review')
              OutlinedButton(
                onPressed: () async {
                  final note = await _askText(context, title: 'Close as not paid?', label: 'What PayU shows', action: 'Close');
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
                onPressed: () => _do((r) => r.undoTransfer(p.payoutId!)),
                child: const Text('Undo the transfer entry'),
              ),
            if (p.canRefund)
              OutlinedButton(
                onPressed: () async {
                  final reason = await _askText(
                    context,
                    title: 'Refund ${_money(p.leftPaise)}?',
                    body: p.payoutId == null
                        ? 'It goes back to the account it was paid from.${p.plan ? ' This plan ends at once.' : ''}'
                        : 'This rent was already sent to the owner. The refund comes from your PayU balance, so collect it from the owner.',
                    label: 'Reason',
                    action: 'Refund',
                  );
                  if (reason != null) await _do((r) => r.act('refund', p.txnId, reason: reason));
                },
                child: const Text('Refund'),
              ),
          ],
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
  Widget build(BuildContext context, WidgetRef ref) => _ListOf<Payable>(
    value: ref.watch(payablesProvider),
    empty: 'Every owner has their rent.',
    row: (p) => _PayableCard(key: ValueKey(p.items.map((i) => i.txnId).join()), payable: p),
  );
}

class _PayableCard extends ConsumerStatefulWidget {
  const _PayableCard({super.key, required this.payable});
  final Payable payable;
  @override
  ConsumerState<_PayableCard> createState() => _PayableCardState();
}

class _PayableCardState extends ConsumerState<_PayableCard> {
  /// Starts with what PayU has already put in the bank: that money can be sent today.
  late final Set<String> _picked = {for (final i in widget.payable.items) if (i.inBank) i.txnId};

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final p = widget.payable;
    final paise = p.items.where((i) => _picked.contains(i.txnId)).fold(0, (sum, i) => sum + i.paise);
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(p.property, style: t.textTheme.titleMedium),
          Text([p.owner, ?p.phone].join(' · '), style: t.textTheme.bodySmall),
          const SizedBox(height: Space.xs),
          if (p.upi == null)
            const FormNote('The owner has not added a UPI ID. Ask them to open Online rent in their app.')
          else
            Row(children: [
              Expanded(child: Text([p.upi!, ?p.payee].join('\n'))),
              SaCopyButton(text: p.upi!, label: 'UPI ID'),
            ]),
          for (final i in p.items)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _picked.contains(i.txnId),
              onChanged: (on) => setState(() => on == true ? _picked.add(i.txnId) : _picked.remove(i.txnId)),
              title: Text('${i.tenant} · ${_money(i.paise)}'),
              subtitle: Text('${monthLabel(i.month)} · ${i.inBank ? 'in your bank' : 'still with PayU'}'),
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
                      builder: (_) => _TransferSheet(txnIds: _picked.toList(), paise: paise, to: p.upi ?? p.owner),
                    );
                    if (saved == true) _reload(ref);
                  },
            child: Text(paise == 0 ? 'Choose payments' : 'I sent ${_money(paise)}'),
          ),
        ],
      ),
    );
  }
}

class _TransferSheet extends ConsumerStatefulWidget {
  const _TransferSheet({required this.txnIds, required this.paise, required this.to});
  final List<String> txnIds;
  final int paise;
  final String to;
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

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg + MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${_money(widget.paise)} sent', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: Space.xxs),
        Text('Record a transfer you already made to ${widget.to}. This does not move money.'),
        const SizedBox(height: Space.md),
        TextField(
          controller: _bankRef,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Bank reference (UTR)'),
        ),
        const SizedBox(height: Space.sm),
        OutlinedButton.icon(
          onPressed: _busy
              ? null
              : () async {
                  final now = DateTime.now();
                  final day = await showDatePicker(
                    context: context,
                    initialDate: _on,
                    firstDate: now.subtract(const Duration(days: 60)),
                    lastDate: now,
                  );
                  if (day != null && mounted) setState(() => _on = day);
                },
          icon: const Icon(Icons.event_rounded),
          label: Text(dayLabel(_on)),
        ),
        const SizedBox(height: Space.md),
        if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
        BusyFilledButton(label: 'Save', busy: _busy, onPressed: _save),
      ],
    ),
  );
}

// ───────────────────────── Routes ─────────────────────────

class _RoutesTab extends ConsumerWidget {
  const _RoutesTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) => _ListOf<PropertyRoute>(
    value: ref.watch(propertyRoutesProvider),
    empty: 'No active properties.',
    row: (r) => ListRowCard(
      icon: ClayIcons.routePayment,
      title: r.property,
      subtitle: [
        r.owner,
        if (r.needsReview) 'Owner changed, set the route again' else r.route?.label ?? 'Online rent is off',
      ].join(' · '),
      onTap: () async {
        final saved = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => _RouteSheet(property: r),
        );
        if (saved == true) _reload(ref);
      },
    ),
  );
}

class _RouteSheet extends ConsumerStatefulWidget {
  const _RouteSheet({required this.property});
  final PropertyRoute property;
  @override
  ConsumerState<_RouteSheet> createState() => _RouteSheetState();
}

class _RouteSheetState extends ConsumerState<_RouteSheet> {
  late RentRoute? _route = widget.property.needsReview ? null : widget.property.route;
  late final _child = TextEditingController(text: widget.property.childKey);
  late final _approval = TextEditingController(text: widget.property.approvalRef);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _child.dispose();
    _approval.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(paymentsRepositoryProvider)
          .setRoute(widget.property.hostelId, _route, childKey: _child.text.trim(), approvalRef: _approval.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = _said(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _about = {
    RentRoute.owner: 'PayU pays the owner directly. PayU must switch on Split Payments for you, and the owner needs a PayU account under yours.',
    RentRoute.platform: 'PayU pays your bank account, and you send the full rent on. Only after PayU approves this in writing.',
    RentRoute.own: 'You run this property yourself, so the rent is yours.',
  };

  @override
  Widget build(BuildContext context) {
    final p = widget.property;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(p.property, style: Theme.of(context).textTheme.titleLarge),
          Text('Where should online rent go?', style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: Space.sm),
          RadioGroup<RentRoute?>(
            groupValue: _route,
            onChanged: (r) => setState(() => _route = r),
            child: Column(children: [
              const RadioListTile<RentRoute?>(
                value: null,
                contentPadding: EdgeInsets.zero,
                title: Text('Off'),
                subtitle: Text('Tenants pay at the desk.'),
              ),
              for (final r in RentRoute.values)
                RadioListTile<RentRoute?>(
                  value: r,
                  contentPadding: EdgeInsets.zero,
                  title: Text(r.label),
                  subtitle: Text(_about[r]!),
                ),
            ]),
          ),
          if (_route != null && ref.watch(payuSetupProvider).value?.works == false) ...[
            const SizedBox(height: Space.sm),
            const FormNote('PayU is not connected yet, so tenants cannot pay this way. Choose Off, or save the PayU key and salt first.'),
          ],
          if (_route == RentRoute.owner) ...[
            const SizedBox(height: Space.sm),
            TextField(
              controller: _child,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Owner\'s PayU merchant key'),
            ),
          ],
          if (_route == RentRoute.platform) ...[
            const SizedBox(height: Space.sm),
            TextField(
              controller: _approval,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'PayU approval (mail date or ticket number)'),
            ),
            Text(p.upi == null ? 'The owner has not added a UPI ID yet.' : 'The owner wants the rent on ${p.upi}.'),
          ],
          const SizedBox(height: Space.md),
          if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
          BusyFilledButton(label: 'Save', busy: _busy, onPressed: _save),
        ],
      ),
    );
  }
}
