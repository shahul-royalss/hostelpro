/// Rent paid in the app, for one property: whether it is on, where the money goes, and where each
/// payment is now. Replaces the separate UPI claims and PayU screens.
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
              _Status(setup: s),
              if (s.route == null || s.route == RentRoute.platform) ...[
                const SizedBox(height: Space.md),
                _SendTo(hostelId: hostelId, setup: s),
              ],
            ],
            if (rows != null) ...[
              for (final t in _Transfer.waiting(rows)) ...[
                const SizedBox(height: Space.md),
                _TransferCard(transfer: t, onDone: reload),
              ],
              const SizedBox(height: Space.xl),
              SectionHeader(title: context.tr('Payments')),
              const SizedBox(height: Space.sm),
              if (rows.isEmpty)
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
  const _Status({required this.setup});
  final OwnerRentSetup setup;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final text = switch (setup.route) {
      RentRoute.platform => 'Tenants pay in the app. Apnivaas sends the full rent to your UPI ID.',
      RentRoute.owner => 'Tenants pay in the app. PayU sends the full rent to your own PayU account.',
      RentRoute.own => 'Tenants pay in the app. The money goes to your PayU account.',
      null when setup.upi == null => 'Add the UPI ID where you want your rent. We then check it with you and switch online rent on.',
      null => 'We have your UPI ID. We will check it with you and switch online rent on.',
    };
    return _Card(children: [
      StatusChip(
        label: context.tr(setup.route == null ? 'Off' : 'On'),
        tone: setup.route == null ? StatusTone.neutral : StatusTone.success,
      ),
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
  String? _upiError, _payeeError, _error;
  bool _busy = false;

  @override
  void dispose() {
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
      await ref.read(paymentsRepositoryProvider).saveSendTo(widget.hostelId, upi: _upi.text, payee: _payee.text);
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
        Text(context.tr('Send my rent to'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: Space.md),
        TextField(
          controller: _upi,
          enabled: !_busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'\s'))],
          decoration: InputDecoration(
            labelText: context.tr('UPI ID'),
            hintText: 'name@okhdfcbank',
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

/// One bank transfer the owner has not confirmed yet, with every payment it covers.
class _Transfer {
  _Transfer(this.id, this.rows);
  final String id;
  final List<OwnerOnlineRent> rows;
  int get paise => rows.fold(0, (sum, r) => sum + r.paise);

  static Iterable<_Transfer> waiting(List<OwnerOnlineRent> all) {
    final by = <String, List<OwnerOnlineRent>>{};
    for (final r in all) {
      if (r.money == RentMoney.sent && r.payoutId != null) (by[r.payoutId!] ??= []).add(r);
    }
    return [for (final e in by.entries) _Transfer(e.key, e.value)];
  }
}

class _TransferCard extends ConsumerStatefulWidget {
  const _TransferCard({required this.transfer, required this.onDone});
  final _Transfer transfer;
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
      await ref.read(paymentsRepositoryProvider).transferArrived(widget.transfer.id);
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
    final first = widget.transfer.rows.first;
    return _Card(children: [
      Text(context.tr('{amount} was sent to you', {'amount': _money(widget.transfer.paise)}), style: t.textTheme.titleMedium),
      const SizedBox(height: Space.xxs),
      Text(
        [
          if (first.sentOn != null) dayLabel(first.sentOn!),
          if (first.bankRef != null) context.tr('Bank reference {ref}', {'ref': first.bankRef!}),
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
  const _PaymentRow({required this.payment});
  final OwnerOnlineRent payment;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tone = switch (payment.money) {
      RentMoney.received || RentMoney.direct || RentMoney.own => StatusTone.success,
      RentMoney.refunded => StatusTone.neutral,
      _ => StatusTone.info,
    };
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
                Text(payment.tenant, style: t.textTheme.titleMedium),
                Text(
                  [monthLabel(payment.month), if (payment.paidAt != null) dayLabel(payment.paidAt!)].join(' · '),
                  style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: Space.xs),
                StatusChip(label: context.tr(payment.money.label), tone: tone),
              ],
            ),
          ),
          const SizedBox(width: Space.sm),
          Text(_money(payment.paise), style: t.textTheme.titleMedium),
        ],
      ),
    );
  }
}
