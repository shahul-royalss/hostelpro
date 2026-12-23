/// Rent that goes straight from the tenant to the owner's UPI ID. The app only helps: it shows where
/// to pay, opens the payment app the tenant picks, and tells the owner to look in the bank. What a
/// payment app answers proves nothing, so a month is paid only when the owner says so.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/i18n/i18n.dart';
import '../../core/theme/tokens.dart';
import '../../data/models/fee.dart' show FeeLedgerRow;
import '../../data/models/payments.dart';
import '../../data/models/upi.dart';
import '../../data/providers.dart' show feeLedgerProvider;
import '../../data/repositories/payments_repository.dart';
import '../../shared/clay/clay.dart';
import '../../shared/glass/glass.dart';
import '../common/form_parts.dart';
import '../student/stay_screens.dart' show stayErrorText;
import '../student/student_providers.dart' show myRentThisMonthProvider, refreshStudentData;
import '../student/widgets/format.dart' show dayLabel, monthLabel, rupees;

typedef UpiApp = ({String package, String name, Uint8List? icon});

/// The payment apps on this phone. The list is only drawn; it is never sent anywhere.
abstract final class UpiApps {
  static const _phone = MethodChannel('apnivaas/upi');

  /// The four most tenants use, in this order, then the others by name.
  static const _first = [
    'com.phonepe.app',
    'com.google.android.apps.nbu.paisa.user',
    'net.one97.paytm',
    'in.org.npci.upiapp',
  ];

  static Future<List<UpiApp>> installed() async {
    try {
      final apps = [
        for (final a in await _phone.invokeListMethod<Map>('apps') ?? const <Map>[])
          (package: '${a['package']}', name: '${a['name']}', icon: a['icon'] as Uint8List?),
      ];
      int rank(UpiApp a) => _first.contains(a.package) ? _first.indexOf(a.package) : _first.length;
      return apps
        ..sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Opens [package], on the filled-in payment when there is a [link]. False when it did not open.
  static Future<bool> open(String package, [String? link]) async {
    try {
      return await _phone.invokeMethod<bool>('open', {'package': package, 'link': ?link}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

/// "Pay ₹6,200" for a month that is paid straight to the owner, and what the owner said last time.
class DirectPay extends ConsumerStatefulWidget {
  const DirectPay({super.key, required this.way, required this.paise, required this.month, this.instead});
  final RentWay way;
  final int paise;
  final String month;

  /// Shown in place of the pay button when this month cannot be paid this way now. The tenant can
  /// still answer the owner: the money may have left before that.
  final Widget? instead;

  @override
  ConsumerState<DirectPay> createState() => _DirectPayState();
}

class _DirectPayState extends ConsumerState<DirectPay> {
  bool _busy = false;
  String? _note, _utr;

  /// The UPI ID the tenant last saw in the sheet: the owner may change it while they pay.
  String? _shown;

  /// What was just sent, until the server's own list has it.
  DirectRent? _sent;

  /// Money sent this way cannot be called back by anyone, so the UPI ID and the amount are read
  /// again before they are shown.
  Future<void> _pay() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    final month = widget.month, paise = widget.paise;
    final RentWay way;
    try {
      final repo = ref.read(paymentsRepositoryProvider);
      ref.invalidate(feeLedgerProvider);
      final now = await Future.wait<Object?>([
        repo.rentWay(),
        repo.myPayments(),
        ref.refresh(myRentThisMonthProvider.future),
      ]).timeout(const Duration(seconds: 25));
      if (!mounted) return;
      way = now[0]! as RentWay;
      final online = now[1]! as List<OnlinePayment>;
      final owed = ((now[2] as FeeLedgerRow?)?.balance ?? 0) * 100;
      if (way.kind != RentWayKind.direct ||
          way.waitingFor(month) != null ||
          online.any((p) => p.month == month && p.unsettled)) {
        // Something else holds this month now. The card shows what.
        ref.invalidate(rentWayProvider);
        ref.invalidate(myOnlinePaymentsProvider);
        return;
      }
      if (widget.month != month || owed.round() != paise) {
        setState(() => _note = owed <= 0
            ? context.tr('This month is already paid.')
            : context.tr('Your rent changed to {amount}. Check it, then pay.', {'amount': rupees(owed.round() / 100)}));
        return;
      }
    } catch (e) {
      if (mounted) setState(() => _note = context.tr(stayErrorText(e)));
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _openSheet(way, paise, month);
  }

  Future<void> _openSheet(RentWay way, int paise, String month, {bool telling = false}) async {
    if (_busy) return;
    if (!telling) _shown = way.upi;
    final upi = _shown ?? way.missingFor(month)?.upi ?? way.upi;
    final utr = await showApnivaasSheet<String>(
      context: context,
      builder: (_) => _PaySheet(way: way, paise: paise, month: month, telling: telling, utr: _utr),
    );
    if (utr != null && mounted) await _tell(upi, paise, month, utr);
  }

  Future<void> _tell(String upi, int paise, String month, String utr) async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final r = await ref
          .read(paymentsRepositoryProvider)
          .directRentSent(month, paise: paise, upi: upi, utr: utr.isEmpty ? null : utr);
      if (!mounted) return;
      _utr = null;
      if (r.state == 'sent' && r.id != null) {
        _sent = DirectRent(id: r.id!, month: month, paise: paise, sentAt: DateTime.now(), utr: utr.isEmpty ? null : utr);
      } else {
        // A dialog, because the rent card may disappear when it reloads and this must be read.
        setState(() => _busy = false);
        await _notTold(r, paise);
      }
    } catch (e) {
      if (!mounted) return;
      _utr = utr;
      _note = '${context.tr(stayErrorText(e))} ${context.tr('The owner was not told yet. Tap "I have paid" again.')}';
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(rentWayProvider);
        refreshStudentData(ref);
      }
    }
  }

  Future<void> _notTold(DirectReply r, int paise) {
    final (title, text) = switch (r.state) {
      'paid' => (
        'This month is already paid.',
        'If you just sent money, show your payment to the owner and ask for it back.',
      ),
      'checking' => (
        'Another payment is being checked',
        'Do not pay again. If you just sent money, show your payment to the owner.',
      ),
      'changed' => (
        'Your rent has changed',
        'It is now {amount}, so the owner was not told. If you already sent {sent}, show your payment to the owner.',
      ),
      _ => ('The owner was not told', 'Update the app, then tap "I have paid" again.'),
    };
    return showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(dialog.tr(title)),
        content: Text(dialog.tr(text, {'amount': rupees((r.paise ?? 0) / 100), 'sent': rupees(paise / 100)})),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(MaterialLocalizations.of(dialog).okButtonLabel),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_sent case final sent? when sent.month == widget.month && !widget.way.claims.any((c) => c.id == sent.id)) {
      return DirectWaiting(rent: sent, onWithdrawn: () => setState(() => _sent = null));
    }
    final t = Theme.of(context);
    final missing = widget.way.missingFor(widget.month);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (missing != null) ...[
          InfoNote(
            icon: Icons.search_off_rounded,
            message: [
              context.tr('The owner did not find {amount}, sent on {date}.', {
                'amount': rupees(missing.paise / 100),
                'date': missing.sentAt == null ? '' : dayLabel(missing.sentAt!),
              }),
              if (missing.note != null) context.tr('The owner says: {note}', {'note': missing.note!}),
              context.tr('If the money left your account, do not pay again. Tap "I have paid" and add the UPI reference.'),
            ].join('\n'),
          ),
          const SizedBox(height: Space.xs),
        ],
        if (_note case final note?) ...[
          Semantics(liveRegion: true, child: InfoNote(icon: Icons.info_outline_rounded, message: note)),
          const SizedBox(height: Space.xs),
        ],
        if (widget.instead == null) ...[
          BusyFilledButton(
            label: context.tr('Pay {amount}', {'amount': rupees(widget.paise / 100)}),
            busy: _busy,
            busyLabel: context.tr('Please wait…'),
            onPressed: _pay,
          ),
          const SizedBox(height: Space.xs),
          Text(
            context.tr('Straight to the owner. No fee.'),
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ],
        // Here too, not only in the sheet: the phone may close this app while the tenant pays.
        TextButton(
          onPressed: _busy ? null : () => _openSheet(widget.way, widget.paise, widget.month, telling: true),
          child: Text(context.tr('I have paid')),
        ),
        ?widget.instead,
      ],
    );
  }
}

/// A payment the owner still has to look for. There is no pay button beside it.
class DirectWaiting extends ConsumerStatefulWidget {
  const DirectWaiting({super.key, required this.rent, this.onWithdrawn});
  final DirectRent rent;
  final VoidCallback? onWithdrawn;

  @override
  ConsumerState<DirectWaiting> createState() => _DirectWaitingState();
}

class _DirectWaitingState extends ConsumerState<DirectWaiting> {
  bool _busy = false;
  String? _error;

  // The owner often answers while this app is in the background.
  late final AppLifecycleListener _back;

  @override
  void initState() {
    super.initState();
    _back = AppLifecycleListener(onResume: _reload);
  }

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _reload() {
    ref.invalidate(rentWayProvider);
    ref.invalidate(feeLedgerProvider);
  }

  Future<void> _withdraw() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(dialog.tr('Take this back?')),
        content: Text(
          dialog.tr('Do this only if no money left your account. The owner will not look for this payment any more.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(dialog.tr('Keep it'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(dialog.tr('I did not pay'))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(paymentsRepositoryProvider).withdrawDirectRent(widget.rent.id);
      if (mounted) widget.onWithdrawn?.call();
      // Stays busy: the list that loads next no longer has this payment.
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = stayErrorText(e);
        });
      }
    } finally {
      if (mounted) _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final rent = widget.rent;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return Container(
      padding: const EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, Space.xxs),
      decoration: BoxDecoration(color: t.colorScheme.surfaceContainer, borderRadius: Radii.rButton),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.hourglass_top_rounded, size: IconSize.lg, color: t.colorScheme.primary),
                const SizedBox(width: Space.xs),
                Expanded(child: Text(context.tr('Waiting for the owner to confirm'), style: t.textTheme.titleMedium)),
              ],
            ),
          ),
          const SizedBox(height: Space.xxs),
          Text(
            context.tr('{amount} for {month}, sent on {date}', {
              'amount': rupees(rent.paise / 100),
              'month': monthLabel(rent.month),
              'date': rent.sentAt == null ? '' : dayLabel(rent.sentAt!),
            }),
            style: muted,
          ),
          if (rent.utr != null) Text(context.tr('UPI reference {ref}', {'ref': rent.utr!}), style: muted),
          if (_error != null) ...[const SizedBox(height: Space.xs), FormNote(_error!)],
          TextButton(
            onPressed: _busy ? null : _withdraw,
            child: Text(context.tr(_busy ? 'Please wait…' : 'I did not pay')),
          ),
        ],
      ),
    );
  }
}

enum _Step { pay, ask, tell }

/// Closes with the UPI reference ('' without one) when the tenant says they paid.
class _PaySheet extends StatefulWidget {
  const _PaySheet({required this.way, required this.paise, required this.month, required this.telling, this.utr});
  final RentWay way;
  final int paise;
  final String month;

  /// Opened from "I have paid": only asks for the UPI reference.
  final bool telling;
  final String? utr;

  @override
  State<_PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends State<_PaySheet> {
  late final _utr = TextEditingController(text: widget.utr);
  late final Future<List<UpiApp>> _apps = widget.telling ? Future.value(const []) : UpiApps.installed();
  late _Step _step = widget.telling ? _Step.tell : _Step.pay;

  /// Pay by typing the UPI ID: the only way for a personal one, and the way out when an app refuses
  /// a business one.
  late bool _byId = !widget.way.business;
  bool _opening = false, _qr = false;
  String? _note, _utrError;
  final _qrPlace = GlobalKey();

  String get _amount => rupees(widget.paise / 100);
  String get _payee => widget.way.payee;
  late final _link = upiPayLink(
    upi: widget.way.upi,
    payee: _payee,
    paise: widget.paise,
    note: 'Rent ${DateFormat('MMM yyyy', 'en_US').format(DateTime.parse('${widget.month}-01'))}',
  );

  @override
  void dispose() {
    _utr.dispose();
    super.dispose();
  }

  Future<void> _open(UpiApp app) async {
    if (_opening) return;
    _opening = true;
    String? note;
    var byId = _byId;
    try {
      var open = !byId && await UpiApps.open(app.package, _link);
      if (!open) {
        // No filled-in link for this ID, or the app does not take it: copy the ID and just open the app.
        byId = true;
        await Clipboard.setData(ClipboardData(text: widget.way.upi));
        open = await UpiApps.open(app.package, null);
      }
      if (!open) note = 'That app did not open. Choose another one.';
    } on PlatformException {
      note = 'Could not copy. Type the UPI ID in your payment app.';
    } finally {
      _opening = false;
    }
    if (!mounted) return;
    setState(() {
      _note = note;
      if (note != null) return;
      _byId = byId;
      // Already there when they come back from the payment app.
      _step = _Step.ask;
    });
  }

  void _send() {
    final utr = _utr.text;
    if (utr.isNotEmpty && utr.length != 12) {
      setState(() => _utrError = 'The UPI reference has 12 digits. You can also leave it empty.');
      return;
    }
    Navigator.pop(context, utr);
  }

  void _toggleQr() {
    setState(() => _qr = !_qr);
    if (!_qr) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_qrPlace.currentContext case final place?) unawaited(Scrollable.ensureVisible(place, alignment: 1));
    });
  }

  void _go(_Step step) => setState(() {
    _step = step;
    _note = null;
  });

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: switch (_step) {
                _Step.pay => _pay(context),
                _Step.ask => _ask(context),
                _Step.tell => _tell(context),
              },
            ),
          ),
        ),
        if (_step == _Step.pay) ...[
          const SizedBox(height: Space.sm),
          OutlinedButton(
            onPressed: () => _go(_Step.tell),
            child: Text(context.tr('I have paid'), textAlign: TextAlign.center),
          ),
        ],
      ],
    ),
  );

  List<Widget> _pay(BuildContext context) {
    final t = Theme.of(context);
    return [
      SheetTitle(
        title: context.tr('Pay {amount} to {name}', {'amount': _amount, 'name': _payee}),
        subtitle: context.tr('{month}. Straight to the owner. No fee.', {'month': monthLabel(widget.month)}),
      ),
      const SizedBox(height: Space.md),
      FlatSurface(
        weight: GlassWeight.regular,
        borderRadius: Radii.rButton,
        padding: const EdgeInsets.only(left: Space.md, right: Space.xxs, top: Space.xxs, bottom: Space.xxs),
        child: Column(
          children: [
            _CopyRow(label: 'UPI ID', value: widget.way.upi, copyLabel: 'Copy UPI ID'),
            _CopyRow(
              label: 'Amount',
              value: _amount,
              copyLabel: 'Copy amount',
              copy: widget.paise % 100 == 0 ? '${widget.paise ~/ 100}' : (widget.paise / 100).toStringAsFixed(2),
            ),
          ],
        ),
      ),
      const SizedBox(height: Space.md),
      FutureBuilder<List<UpiApp>>(
        future: _apps,
        builder: (context, found) {
          final apps = found.data;
          if (apps == null) return const Center(child: CircularProgressIndicator());
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (apps.isEmpty)
                Text(
                  context.tr('No payment app found on this phone. Copy the UPI ID, or scan this code from another phone.'),
                )
              else ...[
                Text(context.tr('Choose your payment app'), style: t.textTheme.titleMedium),
                const SizedBox(height: Space.xxs),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xs,
                  children: [for (final app in apps) _AppTile(app: app, onTap: () => _open(app))],
                ),
                if (_note case final note?) ...[const SizedBox(height: Space.xs), FormNote(note)],
                if (_byId) ..._steps(context) else _byIdButton(context),
                TextButton.icon(
                  onPressed: _toggleQr,
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: Text(context.tr('Pay from another phone')),
                ),
              ],
              if (_qr || apps.isEmpty) ...[
                if (apps.isNotEmpty)
                  Text(
                    context.tr('Scan this code with a payment app on the other phone.'),
                    style: t.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                const SizedBox(height: Space.sm),
                Center(
                  key: _qrPlace,
                  child: QrImageView(
                    data: _link,
                    size: 208,
                    // Scanners need dark on white, in the dark theme too.
                    backgroundColor: Colors.white,
                    semanticsLabel: context.tr('Pay {amount} to {name}', {'amount': _amount, 'name': _payee}),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    ];
  }

  /// What to do in the payment app. Also shown to someone who comes back to look again.
  List<Widget> _steps(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return [
      const SizedBox(height: Space.sm),
      Text(context.tr('The UPI ID is copied for you. In the payment app:'), style: t.bodyMedium),
      for (final (i, step) in [
        context.tr('Paste the UPI ID'),
        context.tr('Check that the name is {name}', {'name': _payee}),
        context.tr('Enter {amount} and pay', {'amount': _amount}),
      ].indexed)
        Padding(
          padding: const EdgeInsets.only(top: Space.xxs),
          child: Text('${i + 1}. $step', style: t.titleSmall),
        ),
    ];
  }

  Widget _byIdButton(BuildContext context) => TextButton(
    onPressed: () => setState(() {
      _byId = true;
      _step = _Step.pay;
      _note = null;
    }),
    child: Text(context.tr('Did the app refuse? Pay with the UPI ID'), textAlign: TextAlign.center),
  );

  List<Widget> _ask(BuildContext context) => [
    SheetTitle(title: 'Did you pay?', subtitle: '$_amount · $_payee'),
    const SizedBox(height: Space.lg),
    FilledButton(onPressed: () => _go(_Step.tell), child: Text(context.tr('I have paid'))),
    const SizedBox(height: Space.xs),
    OutlinedButton(onPressed: () => _go(_Step.pay), child: Text(context.tr('Not yet'))),
    if (_byId) ..._steps(context) else _byIdButton(context),
  ];

  List<Widget> _tell(BuildContext context) => [
    const SheetTitle(
      title: 'Tell the owner',
      subtitle: 'The owner looks in the bank and confirms. Then this month shows as paid.',
    ),
    const SizedBox(height: Space.md),
    TextField(
      controller: _utr,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)],
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _send(),
      onChanged: (_) {
        if (_utrError != null) setState(() => _utrError = null);
      },
      decoration: InputDecoration(
        labelText: context.tr('UPI reference (UTR), optional'),
        helperText: context.tr('12 digits, in the payment details of your payment app. It helps the owner find your money.'),
        helperMaxLines: 6,
        errorText: _utrError == null ? null : context.tr(_utrError!),
        errorMaxLines: 4,
      ),
    ),
    const SizedBox(height: Space.md),
    FilledButton(onPressed: _send, child: Text(context.tr('Tell the owner'))),
    TextButton(
      onPressed: () => widget.telling ? Navigator.pop(context) : _go(_Step.pay),
      child: Text(context.tr('Not yet')),
    ),
  ];
}

class _CopyRow extends StatefulWidget {
  const _CopyRow({required this.label, required this.value, required this.copyLabel, this.copy});
  final String label, value, copyLabel;

  /// What is copied, when it is not [value]: an amount without its sign and commas.
  final String? copy;

  @override
  State<_CopyRow> createState() => _CopyRowState();
}

class _CopyRowState extends State<_CopyRow> {
  bool _copied = false;
  Timer? _back;

  @override
  void dispose() {
    _back?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.copy ?? widget.value));
    } on PlatformException {
      return; // No tick: it was not copied. The value is there to read.
    }
    if (!mounted) return;
    setState(() => _copied = true);
    _back?.cancel();
    _back = Timer(Motion.confirmed, () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr(widget.label),
                style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
              Text(widget.value, style: t.textTheme.titleMedium),
            ],
          ),
        ),
        IconButton(
          onPressed: _copy,
          tooltip: context.tr(_copied ? 'Copied' : widget.copyLabel),
          icon: Icon(_copied ? Icons.check_rounded : Icons.copy_rounded, size: IconSize.lg),
        ),
      ],
    );
  }
}

class _AppTile extends StatelessWidget {
  const _AppTile({required this.app, required this.onTap});
  final UpiApp app;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    const glyph = SizedBox.square(dimension: 48, child: Icon(Icons.account_balance_wallet_outlined));
    final icon = app.icon;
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
                  if (icon == null || icon.isEmpty)
                    glyph
                  else
                    Image.memory(icon, width: 48, height: 48, gaplessPlayback: true, errorBuilder: (_, _, _) => glyph),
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
