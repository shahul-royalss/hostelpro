/// Rent paid in the app, for one property: whether it is on, where the owner wants it sent, and where
/// each payment is now.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/i18n.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models/payments.dart';
import '../../../data/models/upi.dart';
import '../../../data/repositories/payments_repository.dart';
import '../../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../../shared/clay/clay.dart';
import '../../../shared/glass/glass.dart';
import '../../common/form_parts.dart';
import '../../student/widgets/format.dart' show dayLabel, monthLabel, rupees;

String _money(int paise) => rupees(paise / 100);
String _said(Object e) => SignupFailure.from(e).message;

/// Rent Apnivaas still has to send to the owner.
int _unsent(List<OwnerOnlineRent> rows) => rows
    .where((p) => p.money == RentMoney.withCashfree || p.money == RentMoney.inTransit)
    .fold(0, (sum, p) => sum + p.paise);

/// The part of it that waits because this property has no UPI ID yet.
int rentWithoutUpi(WidgetRef ref, String hostelId) {
  final setup = ref.watch(ownerRentSetupProvider(hostelId)).value;
  if (setup == null || setup.upi != null) return 0;
  return _unsent(ref.watch(ownerOnlineRentProvider(hostelId)).value ?? const []);
}

/// "Add your UPI ID", on the owner's home while rent waits and nobody knows where to send it. Draws
/// nothing otherwise.
class SendToNeededEntry extends ConsumerWidget {
  const SendToNeededEntry({super.key, required this.hostelId, this.property, this.padding = EdgeInsets.zero});
  final String hostelId;

  /// Named when the owner has more than one.
  final String? property;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = rentWithoutUpi(ref, hostelId);
    if (waiting == 0) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: ListRowCard(
        icon: ClayIcons.routePayment,
        title: context.tr('Add your UPI ID'),
        subtitle: [
          context.tr('{amount} of rent is waiting to be sent to you', {'amount': _money(waiting)}),
          ?property,
        ].join(' · '),
        onTap: () => Navigator.of(context).push(OnlineRentScreen.route(hostelId)),
      ),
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
    void reload() {
      ref.invalidate(ownerRentSetupProvider(hostelId));
      ref.invalidate(ownerOnlineRentProvider(hostelId));
    }

    final failed = setup.error ?? payments.error;
    final s = setup.value;
    final rows = payments.value;
    final waiting = _unsent(rows ?? const []);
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
            if (s != null) ...[
              _Status(route: s.route),
              // Also after the route changed, while rent collected earlier is still to be sent.
              if (s.route == RentRoute.platform || waiting > 0) ...[
                const SizedBox(height: Space.md),
                _SendTo(hostelId: hostelId, setup: s, waiting: waiting),
              ],
            ],
            if (rows != null) ...[
              for (final t in _openTransfers(rows)) ...[
                const SizedBox(height: Space.md),
                _TransferCard(key: ValueKey(t.payoutId), transfer: t, onDone: reload),
              ],
              // While it is off and nothing was paid, there is nothing to wait for.
              if (rows.isNotEmpty || (s?.route ?? RentRoute.off) != RentRoute.off) ...[
                const SizedBox(height: Space.xl),
                SectionHeader(title: context.tr('Payments')),
                const SizedBox(height: Space.sm),
              ],
              if (rows.isEmpty && (s?.route ?? RentRoute.off) != RentRoute.off)
                Text(context.tr('Rent your tenants pay in the app will show here.'))
              else
                for (final p in rows) ...[_PaymentRow(payment: p), const SizedBox(height: Space.xs)],
            ],
            if (failed != null)
              EmptyState.error(message: _said(failed), onRetry: reload)
            else if (s == null || rows == null)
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
  const _Status({required this.route});
  final RentRoute? route;

  @override
  Widget build(BuildContext context) {
    final on = route != null && route != RentRoute.off;
    return _Card(children: [
      StatusChip(label: context.tr(on ? 'On' : 'Off'), tone: on ? StatusTone.success : StatusTone.neutral),
      const SizedBox(height: Space.xs),
      Text(
        context.tr(switch (route) {
          RentRoute.platform => 'Tenants pay in the app. Apnivaas sends you the full rent.',
          RentRoute.owner => 'Tenants pay in the app. Cashfree sends the full rent to your own account.',
          RentRoute.own => 'Tenants pay in the app. The money goes to your Cashfree account.',
          RentRoute.off || null => 'Tenants pay at the desk. Ask Apnivaas to switch on online rent.',
        }),
        style: Theme.of(context).textTheme.bodyLarge,
      ),
    ]);
  }
}

class _SendTo extends ConsumerWidget {
  const _SendTo({required this.hostelId, required this.setup, required this.waiting});
  final String hostelId;
  final OwnerRentSetup setup;

  /// Paise still to be sent.
  final int waiting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final has = setup.upi != null;
    Future<void> edit() async {
      final saved = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => _SendToSheet(hostelId: hostelId, setup: setup),
      );
      if (saved == true) ref.invalidate(ownerRentSetupProvider(hostelId));
    }

    return _Card(children: [
      Text(context.tr('Send my rent to'), style: t.textTheme.titleMedium),
      const SizedBox(height: Space.xxs),
      if (has) ...[
        Text(setup.upi!, style: t.textTheme.bodyLarge),
        if (setup.payee != null)
          Text(setup.payee!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      ] else
        Text(
          waiting > 0
              ? context.tr('{amount} of rent is waiting to be sent to you. Add your UPI ID so that we can send it.', {
                  'amount': _money(waiting),
                })
              : context.tr('Add your UPI ID so that we can send your rent.'),
          style: t.textTheme.bodyMedium,
        ),
      const SizedBox(height: Space.sm),
      if (has)
        OutlinedButton(onPressed: edit, child: Text(context.tr('Change UPI ID')))
      else
        FilledButton(onPressed: edit, child: Text(context.tr('Add UPI ID'))),
    ]);
  }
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
      await ref
          .read(paymentsRepositoryProvider)
          .saveSendTo(widget.hostelId, upi: normalizeVpa(_upi.text), payee: _payee.text.trim());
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
  const _TransferCard({super.key, required this.transfer, required this.onDone});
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
      const SizedBox(height: Space.xs),
      Text(context.tr('Press only after you see the money in your bank.'), style: t.textTheme.bodyMedium),
      const SizedBox(height: Space.sm),
      if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
      BusyFilledButton(label: context.tr('It is in my bank'), busy: _busy, onPressed: _arrived),
    ]);
  }
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({required this.payment});
  final OwnerOnlineRent payment;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final p = payment;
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
                Text(p.tenant, style: t.textTheme.titleMedium),
                Text(
                  [monthLabel(p.month), if (p.paidAt != null) dayLabel(p.paidAt!)].join(' · '),
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: Space.xs),
                StatusChip(
                  label: context.tr(p.money.label),
                  tone: switch (p.money) {
                    RentMoney.received || RentMoney.own || RentMoney.direct => StatusTone.success,
                    RentMoney.refunded => StatusTone.neutral,
                    RentMoney.held => StatusTone.warning,
                    _ => StatusTone.info,
                  },
                ),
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
