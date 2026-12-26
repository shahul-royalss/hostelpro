/// Requests, Sign-ups: owners who created their own account, with their property, trial, plan and
/// demo. "Waiting" are those who have no property yet.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/people.dart' show demoStatuses;
import '../../data/repositories/payments_repository.dart' show saHomeProvider;
import '../../shared/clay/clay.dart';
import 'data/sa_round3.dart';
import 'sa_demo_requests_screen.dart' show SaPersonActions, editDemo, saDemoTone, saSlotLabel;
import 'sa_hostel_detail_screen.dart';
import 'widgets/sa_ui.dart';

final _day = DateFormat('d MMM yyyy');

/// The server returns at most this many rows, newest first. Lists here are read whole and turned
/// round, so that the one who has waited longest comes first.
const saMaxRows = 200;

StatusTone saPlanTone(String? s) => switch (s) {
  'paid' || 'manual' => StatusTone.success,
  'trial' => StatusTone.info,
  'expired' => StatusTone.error,
  _ => StatusTone.warning,
};

/// The dates a list covers. Shared with the deletions.
class SaDateRangeButton extends StatelessWidget {
  const SaDateRangeButton({super.key, required this.from, required this.to, required this.onChanged});

  final DateTime? from;
  final DateTime? to;
  final void Function(DateTime? from, DateTime? to) onChanged;

  @override
  Widget build(BuildContext context) {
    final label = from == null && to == null
        ? 'Any date'
        : '${from == null ? '…' : _day.format(from!)} – ${to == null ? '…' : _day.format(to!)}';
    return Wrap(
      spacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          style: saSmallButton(context),
          icon: const Icon(Icons.date_range_rounded, size: IconSize.sm),
          label: Text(label),
          onPressed: () async {
            final now = DateTime.now();
            final picked = await showDateRangePicker(
              context: context,
              firstDate: DateTime(2026),
              lastDate: DateTime(now.year, now.month, now.day),
              initialDateRange:
                  from != null && to != null ? DateTimeRange(start: from!, end: to!) : null,
            );
            if (picked != null) onChanged(picked.start, picked.end);
          },
        ),
        if (from != null || to != null)
          TextButton(onPressed: () => onChanged(null, null), child: const Text('Clear')),
      ],
    );
  }
}

/// Shown under a list that is longer than the server sends.
class SaMoreThanShown extends StatelessWidget {
  const SaMoreThanShown({super.key});

  @override
  Widget build(BuildContext context) =>
      const InfoNote(message: 'These are the newest $saMaxRows. Choose dates to see older ones.');
}

class SaSignupsTab extends ConsumerStatefulWidget {
  const SaSignupsTab({super.key});
  @override
  ConsumerState<SaSignupsTab> createState() => _SaSignupsTabState();
}

class _SaSignupsTabState extends ConsumerState<SaSignupsTab> {
  SaSignupQuery _q = const SaSignupQuery(planStatus: 'no_pg', limit: saMaxRows);

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(saSignupsProvider(_q));
    final waiting = _q.planStatus == 'no_pg';
    return SaListOf<SaSignup>(
      value: page.whenData((p) => p.items.reversed.toList()),
      onRefresh: () async {
        ref.invalidate(saHomeProvider);
        ref.invalidate(saSignupsProvider(_q));
        try {
          await ref.read(saSignupsProvider(_q).future);
        } catch (_) {
          // The list says what went wrong.
        }
      },
      empty: EmptyState(
        icon: ClayIcons.addTenant,
        title: waiting ? 'Nobody is waiting' : 'No sign-ups here',
        body: waiting ? 'Every new owner has added their property.' : 'Owners who create their own account show here.',
      ),
      top: [
        SaChips<String?>(
          options: [
            ('no_pg', 'Waiting'),
            for (final e in saPlanStatuses.entries)
              if (e.key != 'no_pg') (e.key, e.value),
            (null, 'All'),
          ],
          selected: _q.planStatus,
          onSelected: (v) => setState(() => _q = _q.copyWith(planStatus: () => v)),
        ),
        const SizedBox(height: Space.xs),
        SaDateRangeButton(
          from: _q.from,
          to: _q.to,
          onChanged: (f, t) => setState(() => _q = _q.copyWith(from: () => f, to: () => t)),
        ),
        const SizedBox(height: Space.sm),
      ],
      row: (s) => _SignupCard(signup: s),
      more: (page.value?.total ?? 0) > (page.value?.items.length ?? 0) ? const SaMoreThanShown() : null,
    );
  }
}

class _SignupCard extends ConsumerWidget {
  const _SignupCard({required this.signup});
  final SaSignup signup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final s = signup;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final source = switch (s.signupSource) {
      'self_google' => ' with Google',
      'self_facebook' => ' with Facebook',
      'self_truecaller' => ' with Truecaller',
      'self_email' => ' with email',
      _ => '',
    };
    final plan = switch (s.planStatus) {
      'trial' when s.trialEnd != null => 'Trial until ${_day.format(s.trialEnd!)}',
      _ when s.planEnd != null =>
        '${s.planStatus == 'expired' ? 'Plan ended' : 'Plan until'} ${_day.format(s.planEnd!)}',
      _ => null,
    };
    final trialFrom = s.trialStart == null ? null : 'Trial started ${_day.format(s.trialStart!)}';
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text(s.fullName, style: t.textTheme.titleMedium)),
              const SizedBox(width: Space.xs),
              StatusChip(label: saPlanStatuses[s.planStatus] ?? 'Unknown', tone: saPlanTone(s.planStatus)),
            ],
          ),
          if (s.hostelName != null) Text([s.hostelName!, ?s.hostelCity].join(', '), style: t.textTheme.titleSmall),
          if (s.signedUpAt != null) Text('Signed up ${_day.format(s.signedUpAt!.toLocal())}$source', style: muted),
          if (plan != null || trialFrom != null) Text([?trialFrom, ?plan].join(' · '), style: muted),
          if (s.email != null)
            Row(
              children: [
                Expanded(child: Text(s.email!, style: t.textTheme.bodyMedium)),
                SaCopyButton(text: s.email!, label: 'email address'),
              ],
            ),
          SaPersonActions(
            name: s.fullName,
            phone: s.phone,
            action: s.hostelId == null ? null : 'Open property',
            onAction: s.hostelId == null
                ? null
                : () => Navigator.of(context).push(SaHostelDetailScreen.route(s.hostelId!)),
          ),
          if (s.demoId != null) ...[
            Divider(height: Space.md, color: t.dividerTheme.color),
            Wrap(
              spacing: Space.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  ['Demo', if (s.demoSlot != null) saSlotLabel.format(s.demoSlot!.toLocal())].join(' · '),
                  style: t.textTheme.titleSmall,
                ),
                StatusChip(label: demoStatuses[s.demoStatus] ?? (s.demoStatus ?? ''), tone: saDemoTone(s.demoStatus)),
                TextButton(
                  onPressed: () => editDemo(
                    context,
                    ref,
                    id: s.demoId!,
                    title: s.hostelName ?? 'Demo request',
                    who: [s.fullName, ?s.phone].join(' · '),
                    status: s.demoStatus ?? 'requested',
                  ),
                  child: const Text('Set status'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
