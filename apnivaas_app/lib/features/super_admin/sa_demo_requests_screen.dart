/// Requests, Demos: owners who booked a walkthrough, and the status the team keeps on each.
/// `sa_demo_requests` and `sa_update_demo_request` refuse anyone but the Super Admin.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/people.dart';
import '../../data/repositories/payments_repository.dart' show saHomeProvider;
import '../../data/repositories/people_repository.dart';
import '../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../shared/clay/clay.dart';
import 'data/sa_round3.dart';
import 'widgets/sa_ui.dart';

final saSlotLabel = DateFormat('EEE d MMM, h a');

StatusTone saDemoTone(String? status) => switch (status) {
  'confirmed' => StatusTone.info,
  'done' => StatusTone.success,
  'requested' => StatusTone.warning,
  _ => StatusTone.neutral,
};

class SaDemosTab extends ConsumerStatefulWidget {
  const SaDemosTab({super.key});
  @override
  ConsumerState<SaDemosTab> createState() => _SaDemosTabState();
}

class _SaDemosTabState extends ConsumerState<SaDemosTab> {
  /// Null: every status.
  String? _status = 'requested';

  @override
  Widget build(BuildContext context) => SaListOf<DemoRequestRow>(
    value: ref.watch(saDemoRequestsProvider(_status)).whenData(
      (rows) => [...rows]..sort((a, b) => (a.createdAt ?? DateTime(0)).compareTo(b.createdAt ?? DateTime(0))),
    ),
    onRefresh: () async {
      ref.invalidate(saHomeProvider);
      ref.invalidate(saDemoRequestsProvider);
      try {
        await ref.read(saDemoRequestsProvider(_status).future).timeout(const Duration(seconds: 20));
      } catch (_) {
        // The list says what went wrong.
      }
    },
    empty: EmptyState(
      icon: ClayIcons.calendar,
      title: _status == 'requested' ? 'Nobody is waiting' : 'No demo requests here',
      body: 'Owners who book a demo show here.',
    ),
    top: [
      SaChips<String?>(
        options: [
          ('requested', 'Waiting'),
          for (final e in demoStatuses.entries)
            if (e.key != 'requested') (e.key, e.value),
          (null, 'All'),
        ],
        selected: _status,
        onSelected: (s) => setState(() => _status = s),
      ),
      const SizedBox(height: Space.sm),
    ],
    row: (r) => _DemoCard(request: r),
  );
}

class _DemoCard extends ConsumerWidget {
  const _DemoCard({required this.request});
  final DemoRequestRow request;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final r = request;
    final who = r.name ?? r.ownerName ?? 'Owner';
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(who, style: t.textTheme.titleMedium),
                    const SizedBox(height: Space.hair),
                    Text(
                      [r.pgName ?? 'No property yet', ?r.city, if (r.bedBand != null) '${r.bedBand} beds'].join(' · '),
                      style: t.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              StatusChip(label: demoStatuses[r.status] ?? r.status, tone: saDemoTone(r.status)),
            ],
          ),
          if (r.slotStart != null) ...[
            const SizedBox(height: Space.xs),
            Text(saSlotLabel.format(r.slotStart!.toLocal()), style: t.textTheme.titleSmall),
          ],
          if (r.note != null) ...[const SizedBox(height: Space.xxs), Text(r.note!, style: t.textTheme.bodySmall)],
          SaPersonActions(
            name: who,
            phone: r.phone,
            action: 'Set status',
            onAction: () => editDemo(
              context,
              ref,
              id: r.id,
              title: r.pgName ?? 'Demo request',
              who: [?r.ownerName, ?r.ownerEmail].join(' · '),
              status: r.status,
              note: r.note,
            ),
          ),
        ],
      ),
    );
  }
}

/// The bottom line of a request card: the phone with call and copy, and what can be done.
class SaPersonActions extends StatelessWidget {
  const SaPersonActions({super.key, required this.name, this.phone, this.action, this.onAction});
  final String name;
  final String? phone, action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (phone == null && action == null) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (phone != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(phone!, style: t.textTheme.bodyMedium)),
              SaCallButton(name: name, phone: phone!),
              SaCopyButton(text: phone!, label: 'phone number'),
            ],
          ),
        if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
      ],
    );
  }
}

/// Asks for a demo's new status and saves it. Used on the demo list and on the sign-ups.
Future<void> editDemo(
  BuildContext context,
  WidgetRef ref, {
  required String id,
  required String title,
  required String who,
  required String status,
  String? note,
}) async {
  final result = await showApnivaasSheet<({String status, String note})>(
    context: context,
    title: title,
    subtitle: who.isEmpty ? null : who,
    builder: (_) => DemoStatusForm(status: status, note: note),
  );
  if (result == null || !context.mounted) return;
  try {
    await ref.read(peopleApiProvider).updateDemoRequest(id, status: result.status, note: result.note);
    if (!context.mounted) return;
    ref
      ..invalidate(saDemoRequestsProvider)
      ..invalidate(saSignupsProvider)
      ..invalidate(saHomeProvider);
    saSay(context, 'Saved');
  } catch (e) {
    if (context.mounted) saSay(context, SignupFailure.from(e).message);
  }
}

/// The demo's status chips and a note; pops `(status, note)`.
class DemoStatusForm extends StatefulWidget {
  const DemoStatusForm({super.key, required this.status, this.note});
  final String status;
  final String? note;

  @override
  State<DemoStatusForm> createState() => _DemoStatusFormState();
}

class _DemoStatusFormState extends State<DemoStatusForm> {
  late String _status = widget.status;
  late final _note = TextEditingController(text: widget.note ?? '');

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: Space.xs,
                runSpacing: Space.xs,
                children: [
                  for (final e in demoStatuses.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: _status == e.key,
                      onSelected: (_) => setState(() => _status = e.key),
                    ),
                ],
              ),
              const SizedBox(height: Space.sm),
              TextField(
                controller: _note,
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
              const SizedBox(height: Space.sm),
              FilledButton(
                onPressed: () => Navigator.of(context).pop((status: _status, note: _note.text)),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
}
