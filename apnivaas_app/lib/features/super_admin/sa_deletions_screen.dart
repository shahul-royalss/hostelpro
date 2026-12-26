/// Requests, Deletions: accounts removed by their owner, by a self-deletion request,
/// or by the Super Admin, and the PERMANENT delete. A permanent delete erases the login, profile
/// details, photos and documents; payments, receipts, dues and audit records stay, anonymised to
/// "Deleted user" (docs/round3-api.md §8).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/tokens.dart';
import '../../data/repositories/payments_repository.dart' show saHomeProvider;
import '../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../shared/clay/clay.dart';
import '../common/form_parts.dart';
import 'data/sa_round3.dart';
import 'sa_signups_screen.dart' show SaDateRangeButton, SaMoreThanShown, saMaxRows;
import 'widgets/sa_ui.dart';

final _when = DateFormat('d MMM yyyy, h:mm a');

/// What the Super Admin types to confirm.
const purgeConfirmWord = 'DELETE';

/// The kind that waits for the Super Admin: the person asked, and is not erased yet.
const _asked = 'self_request';

class SaDeletionsTab extends ConsumerStatefulWidget {
  const SaDeletionsTab({super.key});
  @override
  ConsumerState<SaDeletionsTab> createState() => _SaDeletionsTabState();
}

class _SaDeletionsTabState extends ConsumerState<SaDeletionsTab> {
  /// `waiting`, one of [saDeletionKinds], or null for all.
  String? _show = 'waiting';
  DateTime? _from, _to;

  @override
  Widget build(BuildContext context) {
    final waiting = _show == 'waiting';
    final q = SaDeletionQuery(kind: waiting ? _asked : _show, from: _from, to: _to, limit: saMaxRows);
    final page = ref.watch(saDeletedAccountsProvider(q));
    return SaListOf<SaDeletedAccount>(
      value: page.whenData((p) => [for (final a in p.items.reversed) if (!waiting || a.canPurge) a]),
      onRefresh: () async {
        ref.invalidate(saHomeProvider);
        ref.invalidate(saDeletedAccountsProvider(q));
        try {
          await ref.read(saDeletedAccountsProvider(q).future);
        } catch (_) {
          // The list says what went wrong.
        }
      },
      empty: EmptyState(
        icon: ClayIcons.agreement,
        title: waiting ? 'Nobody is waiting' : 'No deleted accounts here',
        body: waiting ? 'People who ask to be deleted show here.' : 'Accounts that were removed show here.',
      ),
      top: [
        SaChips<String?>(
          options: [('waiting', 'Waiting'), for (final e in saDeletionKinds.entries) (e.key, e.value), (null, 'All')],
          selected: _show,
          onSelected: (v) => setState(() => _show = v),
        ),
        const SizedBox(height: Space.xs),
        SaDateRangeButton(
          from: _from,
          to: _to,
          onChanged: (f, t) => setState(() {
            _from = f;
            _to = t;
          }),
        ),
        const SizedBox(height: Space.sm),
      ],
      row: (a) => _DeletedCard(account: a, onPurge: () => _purge(a)),
      more: (page.value?.total ?? 0) > (page.value?.items.length ?? 0) ? const SaMoreThanShown() : null,
    );
  }

  Future<void> _purge(SaDeletedAccount a) async {
    final done = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PurgeAccountDialog(account: a),
    );
    if (done != true || !mounted) return;
    ref
      ..invalidate(saDeletedAccountsProvider)
      ..invalidate(saHomeProvider);
    saSay(context, '${a.fullName} was permanently deleted. Payment records are kept.');
  }
}

class _DeletedCard extends StatelessWidget {
  const _DeletedCard({required this.account, required this.onPurge});
  final SaDeletedAccount account;
  final VoidCallback onPurge;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final a = account;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xxs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(a.fullName, style: t.textTheme.titleMedium),
              StatusChip(
                label: a.purgedAt != null ? 'Permanently deleted' : (saDeletionKinds[a.kind] ?? a.kind),
                tone: a.purgedAt != null
                    ? StatusTone.neutral
                    : (a.kind == 'self_request' ? StatusTone.warning : StatusTone.info),
                dot: true,
              ),
            ],
          ),
          const SizedBox(height: Space.xxs),
          Text([?_role(a.role), ?a.hostelName].join(' · '), style: t.textTheme.bodyMedium),
          Text(
            [
              if (a.at != null) _when.format(a.at!.toLocal()),
              if (a.byName != null) 'by ${a.byName}',
            ].join(' '),
            style: muted,
          ),
          if (a.reason != null) ...[
            const SizedBox(height: Space.xxs),
            Text('Reason: ${a.reason!}', style: t.textTheme.bodyMedium),
          ],
          if (a.purgedAt != null)
            Text('Erased ${_when.format(a.purgedAt!.toLocal())}', style: muted),
          if (a.canPurge) ...[
            const SizedBox(height: Space.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                style: saSmallButton(context, ink: context.tones.error),
                icon: const Icon(Icons.delete_forever_rounded, size: IconSize.sm),
                label: const Text('Permanently delete'),
                onPressed: onPurge,
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String? _role(String? r) => switch (r) {
        'owner' => 'Owner',
        'manager' => 'Manager',
        'warden' => 'Warden',
        'student' => 'Tenant',
        null => null,
        _ => r,
      };
}

/// The strong confirmation: what goes, what stays, a reason, and the word typed out.
/// Pops true once the server has erased the account.
class PurgeAccountDialog extends ConsumerStatefulWidget {
  const PurgeAccountDialog({super.key, required this.account});
  final SaDeletedAccount account;

  @override
  ConsumerState<PurgeAccountDialog> createState() => _PurgeAccountDialogState();
}

class _PurgeAccountDialogState extends ConsumerState<PurgeAccountDialog> {
  final _reason = TextEditingController();
  final _confirm = TextEditingController();
  final _refusal = GlobalKey();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reason.addListener(_changed);
    _confirm.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _reason.dispose();
    _confirm.dispose();
    super.dispose();
  }

  bool get _ready {
    final n = _reason.text.trim().length;
    return n >= 5 && n <= 300 && _confirm.text.trim() == purgeConfirmWord && !_busy;
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(saRound3ApiProvider).purgeAccount(widget.account.userId, reason: _reason.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = SignupFailure.from(e).message;
      });
      // On a small phone, or with the keyboard open, the refusal is below what can be seen.
      FocusScope.of(context).unfocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final note = _refusal.currentContext;
        if (note != null) Scrollable.ensureVisible(note, alignment: 1);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: context.tones.error),
      title: Text('Permanently delete ${widget.account.fullName}?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'This cannot be undone. Their login, profile details, photos and documents are '
              'erased.',
              style: t.textTheme.bodyMedium,
            ),
            const SizedBox(height: Space.sm),
            const InfoNote(
              icon: Icons.receipt_long_outlined,
              message: 'Payments, receipts, dues and audit records are kept for legal and '
                  'accounting reasons. They will show "Deleted user" instead of the name.',
            ),
            const SizedBox(height: Space.md),
            TextField(
              controller: _reason,
              enabled: !_busy,
              maxLength: 300,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Reason',
                helperText: 'Between 5 and 300 characters. Kept in the audit trail.',
              ),
            ),
            const SizedBox(height: Space.sm),
            TextField(
              controller: _confirm,
              enabled: !_busy,
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Type $purgeConfirmWord to confirm'),
            ),
            if (_error != null) ...[
              const SizedBox(height: Space.sm),
              FormNote(_error!, key: _refusal),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        BusyFilledButton(
          label: 'Delete permanently',
          danger: true,
          busy: _busy,
          onPressed: _ready ? _go : null,
        ),
      ],
    );
  }
}
