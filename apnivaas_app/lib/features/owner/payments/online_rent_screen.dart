/// Rent paid in the app, for one property: whether it is on, where the money goes, and where each
/// payment is now. Also the free way: tenants pay the owner's UPI ID themselves and the owner says
/// what arrived.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/i18n/i18n.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models/payments.dart';
import '../../../data/models/upi.dart';
import '../../../data/repositories/payments_repository.dart';
import '../../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../../shared/clay/clay.dart';
import '../../../shared/glass/glass.dart';
import '../../common/form_parts.dart';
import '../../common/refresh_all.dart';
import '../../student/widgets/format.dart' show dayLabel, monthLabel, rupees;

String _money(int paise) => rupees(paise / 100);
final _time = DateFormat('d MMM, h:mm a');
String _said(Object e) => SignupFailure.from(e).message;

/// "Check your bank · 2 rent payments to confirm", one row for each property where a tenant is
/// waiting. Draws nothing when nobody is.
class DirectRentsEntry extends ConsumerWidget {
  const DirectRentsEntry({super.key, this.padding = EdgeInsets.zero});
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = <String, List<DirectRent>>{};
    for (final r in ref.watch(directRentsProvider).value ?? const <DirectRent>[]) {
      if (r.waiting) (waiting[r.hostelId] ??= []).add(r);
    }
    return Column(
      children: [
        for (final MapEntry(key: hostelId, value: rows) in waiting.entries)
          Padding(
            padding: padding,
            child: ListRowCard(
              icon: ClayIcons.routePayment,
              title: 'Check your bank',
              subtitle: [
                rows.length == 1
                    ? context.tr('1 rent payment to confirm')
                    : context.tr('{n} rent payments to confirm', {'n': '${rows.length}'}),
                if (waiting.length > 1) rows.first.property,
              ].join(' · '),
              trailing: CountBadge(count: rows.length, semanticLabel: '${rows.length} waiting'),
              onTap: () => Navigator.of(context).push(OnlineRentScreen.route(hostelId)),
            ),
          ),
      ],
    );
  }
}

class OnlineRentScreen extends ConsumerWidget {
  const OnlineRentScreen({super.key, required this.hostelId});
  final String hostelId;

  static Route<void> route(String hostelId) =>
      MaterialPageRoute(builder: (_) => OnlineRentScreen(hostelId: hostelId));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setup = ref.watch(ownerRentSetupProvider(hostelId));
    final payments = ref.watch(ownerOnlineRentProvider(hostelId));
    final direct = ref.watch(directRentsProvider);
    void reload() {
      ref.invalidate(ownerRentSetupProvider(hostelId));
      ref.invalidate(ownerOnlineRentProvider(hostelId));
      ref.invalidate(directRentsProvider);
    }

    final failed = setup.error ?? payments.error ?? direct.error;
    final s = setup.value;
    final rows = payments.value;
    final told = [...?direct.value?.where((r) => r.hostelId == hostelId)];
    final waiting = told.where((r) => r.waiting);
    // Newest first, whichever way each one was paid.
    final history = <(DateTime?, Widget)>[
      for (final p in rows ?? const <OwnerOnlineRent>[]) (p.paidAt, _PaymentRow.online(p)),
      for (final r in told.where((r) => !r.waiting)) (r.sentAt, _PaymentRow.direct(r)),
    ]..sort((a, b) => (b.$1 ?? DateTime(0)).compareTo(a.$1 ?? DateTime(0)));
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Online rent'))),
      body: RefreshIndicator(
        onRefresh: () async {
          reload();
          await ref.read(ownerOnlineRentProvider(hostelId).future).catchError((_) => const <OwnerOnlineRent>[]);
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.huge),
          children: [
            if (waiting.isNotEmpty) ...[
              SectionHeader(title: context.tr('Check your bank')),
              Text(context.tr('Look in your bank or payment app first.')),
              const SizedBox(height: Space.sm),
              for (final r in waiting) ...[
                _DirectRentCard(key: ValueKey(r.id), rent: r),
                const SizedBox(height: Space.sm),
              ],
              const SizedBox(height: Space.sm),
            ],
            if (s != null) ...[
              _Status(setup: s),
              if (s.route == null || s.route == RentRoute.platform) ...[
                const SizedBox(height: Space.md),
                _SendTo(hostelId: hostelId, setup: s),
              ],
              if (s.route == null) ...[
                const SizedBox(height: Space.md),
                _PayMyUpi(hostelId: hostelId, setup: s),
              ],
            ],
            if (rows != null) ...[
              for (final t in _openTransfers(rows)) ...[
                const SizedBox(height: Space.md),
                _TransferCard(transfer: t, onDone: reload),
              ],
              const SizedBox(height: Space.xl),
              SectionHeader(title: context.tr('Payments')),
              const SizedBox(height: Space.sm),
              if (history.isEmpty)
                Text(context.tr('Rent your tenants pay in the app will show here.'))
              else
                for (final (_, row) in history) ...[row, const SizedBox(height: Space.xs)],
            ],
            if (failed != null)
              EmptyState.error(message: _said(failed), onRetry: reload)
            else if (s == null || rows == null || !direct.hasValue)
              const Padding(
                padding: EdgeInsets.all(Space.xl),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => FlatSurface(
    borderRadius: Radii.rSurface,
    padding: const EdgeInsets.all(Space.md),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
  );
}

class _Status extends StatelessWidget {
  const _Status({required this.setup});
  final OwnerRentSetup setup;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final text = switch (setup.route) {
      RentRoute.platform => 'Tenants pay in the app. Apnivaas sends the full rent to your UPI ID.',
      RentRoute.owner => 'Tenants pay in the app. PayU sends the full rent to your own PayU account.',
      RentRoute.own => 'Tenants pay in the app. The money goes to your PayU account.',
      null when setup.upi == null => 'Add your UPI ID. Then tenants can pay you directly, with no fee.',
      null when setup.directOn => 'Tenants pay to your UPI ID. You confirm each payment. No fee.',
      null => 'Your UPI ID is saved. Switch it on below and tenants can pay you directly, with no fee.',
    };
    final on = setup.route != null || setup.directOn;
    return _Card(children: [
      StatusChip(label: context.tr(on ? 'On' : 'Off'), tone: on ? StatusTone.success : StatusTone.neutral),
      const SizedBox(height: Space.xs),
      Text(context.tr(text), style: t.bodyLarge),
    ]);
  }
}

class _SendTo extends ConsumerWidget {
  const _SendTo({required this.hostelId, required this.setup});
  final String hostelId;
  final OwnerRentSetup setup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final has = setup.upi != null;
    return _Card(children: [
      Text(context.tr('Send my rent to'), style: t.textTheme.titleMedium),
      if (has) ...[
        const SizedBox(height: Space.xxs),
        Text(setup.upi!, style: t.textTheme.bodyLarge),
        if (setup.payee != null)
          Text(setup.payee!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      ],
      const SizedBox(height: Space.sm),
      OutlinedButton(
        onPressed: () async {
          final saved = await showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            showDragHandle: true,
            builder: (_) => _SendToSheet(hostelId: hostelId, setup: setup),
          );
          if (saved == true) ref.invalidate(ownerRentSetupProvider(hostelId));
        },
        child: Text(context.tr(has ? 'Change UPI ID' : 'Add UPI ID')),
      ),
    ]);
  }
}

/// The free way: whether tenants may pay the UPI ID above themselves, and what kind of UPI ID it is.
class _PayMyUpi extends ConsumerStatefulWidget {
  const _PayMyUpi({required this.hostelId, required this.setup});
  final String hostelId;
  final OwnerRentSetup setup;
  @override
  ConsumerState<_PayMyUpi> createState() => _PayMyUpiState();
}

class _PayMyUpiState extends ConsumerState<_PayMyUpi> {
  bool _busy = false;
  String? _error;

  Future<void> _set({required bool on, required bool business}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(paymentsRepositoryProvider).setDirectRent(widget.hostelId, on: on, business: business);
      ref.invalidate(ownerRentSetupProvider(widget.hostelId));
      await ref.read(ownerRentSetupProvider(widget.hostelId).future).timeout(const Duration(seconds: 20));
    } catch (e) {
      if (mounted) setState(() => _error = _said(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.setup;
    final shop = s.upi != null && looksLikeBusinessUpi(s.upi!);
    return FlatSurface(
      borderRadius: Radii.rSurface,
      padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.directOn,
              onChanged: _busy || s.upi == null ? null : (on) => _set(on: on, business: s.business || shop),
              title: Text(context.tr('Tenants can pay my UPI ID')),
              subtitle: Text(context.tr('Free. You confirm each payment.')),
            ),
            if (s.directOn)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: s.business,
                onChanged: _busy ? null : (business) => _set(on: true, business: business),
                title: Text(context.tr('This is a business UPI ID')),
                subtitle: Text(context.tr(shop && !s.business
                    ? 'Your UPI ID looks like a business one.'
                    : 'It comes with a shop QR from Paytm, PhonePe, BharatPe, Google Pay for Business or a bank.')),
              ),
            if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.xs)],
          ],
        ),
      ),
    );
  }
}

/// One tenant who says they paid. Only the owner's own bank can answer.
class _DirectRentCard extends ConsumerStatefulWidget {
  const _DirectRentCard({super.key, required this.rent});
  final DirectRent rent;
  @override
  ConsumerState<_DirectRentCard> createState() => _DirectRentCardState();
}

class _DirectRentCardState extends ConsumerState<_DirectRentCard> {
  bool _busy = false;
  String? _error;

  Future<void> _received() async {
    final r = widget.rent;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(dialog.tr('Is {amount} from {name} in your account?', {'amount': _money(r.paise), 'name': r.tenant})),
        content: Text(dialog.tr('This records the rent for {month} as received.', {'month': monthLabel(r.month)})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(dialog.tr('Not now'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(dialog.tr('Yes, received'))),
        ],
      ),
    );
    if (yes == true) await _decide(true);
  }

  Future<void> _missing() async {
    final note = await showDialog<String>(context: context, builder: (_) => _NotReceivedDialog(rent: widget.rent));
    if (note != null) await _decide(false, note: note.isEmpty ? null : note);
  }

  Future<void> _decide(bool received, {String? note}) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(paymentsRepositoryProvider).decideDirectRent(widget.rent.id, received: received, note: note);
      // Stays busy: the list that loads next no longer has it here. The rent book changed too.
      if (mounted) refreshEverything(ref);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _said(e);
      });
      ref.invalidate(directRentsProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = widget.rent;
    return _Card(children: [
      Text(_money(r.paise), style: t.textTheme.titleLarge),
      Text(r.tenant, style: t.textTheme.titleMedium),
      const SizedBox(height: Space.xxs),
      Text(
        [
          monthLabel(r.month),
          if (r.sentAt != null) context.tr('Sent on {date}', {'date': _time.format(r.sentAt!)}),
        ].join(' · '),
        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
      ),
      if (r.upi != null) Text('UPI ID: ${r.upi}', style: t.textTheme.bodyMedium),
      if (r.utr != null) SelectableText(context.tr('UPI reference {ref}', {'ref': r.utr!}), style: t.textTheme.bodyMedium),
      const SizedBox(height: Space.sm),
      if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
      Wrap(
        spacing: Space.sm,
        runSpacing: Space.xs,
        children: [
          FilledButton(
            onPressed: _busy ? null : _received,
            child: Text(context.tr(_busy ? 'Please wait…' : 'Received')),
          ),
          OutlinedButton(onPressed: _busy ? null : _missing, child: Text(context.tr('Not received'))),
        ],
      ),
    ]);
  }
}

/// Closes with the note for the tenant, or '' without one.
class _NotReceivedDialog extends StatefulWidget {
  const _NotReceivedDialog({required this.rent});
  final DirectRent rent;
  @override
  State<_NotReceivedDialog> createState() => _NotReceivedDialogState();
}

class _NotReceivedDialogState extends State<_NotReceivedDialog> {
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(context.tr('Tell {name} that {amount} did not come?', {
      'name': widget.rent.tenant,
      'amount': _money(widget.rent.paise),
    })),
    content: TextField(
      controller: _note,
      maxLength: 200,
      minLines: 1,
      maxLines: 4,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(labelText: context.tr('Note to the tenant (optional)')),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('Not now'))),
      FilledButton(
        onPressed: () => Navigator.pop(context, _note.text.trim()),
        child: Text(context.tr('Not received')),
      ),
    ],
  );
}

class _SendToSheet extends ConsumerStatefulWidget {
  const _SendToSheet({required this.hostelId, required this.setup});
  final String hostelId;
  final OwnerRentSetup setup;
  @override
  ConsumerState<_SendToSheet> createState() => _SendToSheetState();
}

class _SendToSheetState extends ConsumerState<_SendToSheet> {
  late final _upi = TextEditingController(text: widget.setup.upi);
  late final _payee = TextEditingController(text: widget.setup.payee);
  final _upiFocus = FocusNode();
  String? _upiError, _payeeError, _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _upiFocus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _upiFocus.dispose();
    _upi.dispose();
    _payee.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _upiError = vpaError(_upi.text);
      _payeeError = payeeNameError(_payee.text);
      _error = null;
    });
    if (_upiError != null || _payeeError != null) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(paymentsRepositoryProvider);
      await repo.saveSendTo(widget.hostelId, upi: _upi.text, payee: _payee.text);
      final s = widget.setup;
      if (s.directOn && normalizeVpa(_upi.text) != s.upi && looksLikeBusinessUpi(_upi.text)) {
        // The server takes every new ID for a personal one.
        await repo.setDirectRent(widget.hostelId, on: true, business: true);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = _said(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Warns about a likely typing mistake. Quiet while the ID may still be half typed.
  String? _handleWarning(BuildContext context) {
    final u = unknownHandle(_upi.text);
    if (u == null || (_upiFocus.hasFocus && knownUpiHandles.any((h) => h.startsWith(u.handle)))) return null;
    return u.guess == null
        ? context.tr('We do not know @{handle}. Check it in your UPI app.', {'handle': u.handle})
        : context.tr('We do not know @{handle}. Did you mean @{guess}?', {'handle': u.handle, 'guess': u.guess!});
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg + MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.tr('Send my rent to'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: Space.md),
        TextField(
          controller: _upi,
          focusNode: _upiFocus,
          onChanged: (_) => setState(() => _upiError = null),
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'\s'))],
          decoration: InputDecoration(
            labelText: context.tr('UPI ID'),
            hintText: 'name@okhdfcbank',
            helperText: _handleWarning(context),
            helperStyle: TextStyle(color: context.tones.warning),
            helperMaxLines: 4,
            errorText: _upiError == null ? null : context.tr(_upiError!),
          ),
        ),
        const SizedBox(height: Space.md),
        TextField(
          controller: _payee,
          enabled: !_busy,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: context.tr('Name shown in your UPI app'),
            errorText: _payeeError == null ? null : context.tr(_payeeError!),
          ),
        ),
        const SizedBox(height: Space.md),
        if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
        BusyFilledButton(label: context.tr('Save'), busy: _busy, onPressed: _save),
      ],
    ),
  );
}

/// One payment for each bank transfer the owner has not confirmed yet.
List<OwnerOnlineRent> _openTransfers(List<OwnerOnlineRent> all) {
  final seen = <String>{};
  return [for (final r in all) if (r.transferOpen && r.payoutId != null && seen.add(r.payoutId!)) r];
}

class _TransferCard extends ConsumerStatefulWidget {
  const _TransferCard({required this.transfer, required this.onDone});
  final OwnerOnlineRent transfer;
  final VoidCallback onDone;
  @override
  ConsumerState<_TransferCard> createState() => _TransferCardState();
}

class _TransferCardState extends ConsumerState<_TransferCard> {
  bool _busy = false;
  String? _error;

  Future<void> _arrived() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(paymentsRepositoryProvider).transferArrived(widget.transfer.payoutId!);
      widget.onDone();
    } catch (e) {
      if (mounted) setState(() => _error = _said(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final transfer = widget.transfer;
    return _Card(children: [
      Text(context.tr('{amount} was sent to you', {'amount': _money(transfer.sentPaise)}), style: t.textTheme.titleMedium),
      const SizedBox(height: Space.xxs),
      Text(
        [
          if (transfer.sentOn != null) dayLabel(transfer.sentOn!),
          if (transfer.bankRef != null) context.tr('Bank reference {ref}', {'ref': transfer.bankRef!}),
        ].join(' · '),
        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: Space.sm),
      if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
      BusyFilledButton(label: context.tr('It is in my bank'), busy: _busy, onPressed: _arrived),
    ]);
  }
}

class _PaymentRow extends StatelessWidget {
  _PaymentRow.online(OwnerOnlineRent p)
    : tenant = p.tenant,
      month = p.month,
      day = p.paidAt,
      paise = p.paise,
      label = p.money.label,
      note = null,
      tone = switch (p.money) {
        RentMoney.received || RentMoney.direct || RentMoney.own => StatusTone.success,
        RentMoney.refunded => StatusTone.neutral,
        _ => StatusTone.info,
      };

  _PaymentRow.direct(DirectRent r)
    : tenant = r.tenant,
      month = r.month,
      day = r.sentAt,
      paise = r.paise,
      label = r.state == 'received' ? 'Received' : 'Not received',
      note = r.note,
      tone = r.state == 'received' ? StatusTone.success : StatusTone.neutral;

  final String tenant, month, label;
  final DateTime? day;
  final int paise;
  final String? note;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return FlatSurface(
      borderRadius: Radii.rSurface,
      padding: const EdgeInsets.all(Space.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tenant, style: t.textTheme.titleMedium),
                Text([monthLabel(month), if (day != null) dayLabel(day!)].join(' · '), style: muted),
                if (note != null) Text(note!, style: muted),
                const SizedBox(height: Space.xs),
                StatusChip(label: context.tr(label), tone: tone),
              ],
            ),
          ),
          const SizedBox(width: Space.sm),
          Text(_money(paise), style: t.textTheme.titleMedium),
        ],
      ),
    );
  }
}
