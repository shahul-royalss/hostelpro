/// One property, for the Super Admin: who owns it, its plan, where its online rent goes, its people,
/// and at the very end what stops it.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/models.dart';
import '../../data/models/payments.dart' show PropertyRoute, RentRoute;
import '../../data/models/workspace_category.dart';
import '../../data/providers.dart';
import '../../data/repositories/payments_repository.dart';
import '../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../shared/clay/clay.dart';
import '../common/form_parts.dart';
import '../common/refresh.dart';
import 'data/sa_models.dart';
import 'data/sa_providers.dart';
import 'sa_hostel_controls.dart';
import 'widgets/sa_ui.dart';

const _gap = SizedBox(height: Space.sm);
const _next = SizedBox(height: Space.xl);

class SaHostelDetailScreen extends ConsumerWidget {
  const SaHostelDetailScreen({super.key, required this.hostelId});

  final String hostelId;

  static Route<void> route(String hostelId) =>
      MaterialPageRoute<void>(builder: (_) => SaHostelDetailScreen(hostelId: hostelId));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Read again rather than handed over by the list: the plan may have changed since.
    final summary = ref.watch(saHostelProvider(hostelId));

    return SaPage(
      title: summary.value?.hostelName ?? 'Property',
      onRefresh: () {
        ref
          ..invalidate(saHostelProvider(hostelId))
          ..invalidate(saSubscriptionHistoryProvider(hostelId))
          ..invalidate(hostelProvider(hostelId))
          ..invalidate(hostelStatsProvider)
          ..invalidate(saHostelStaffProvider(hostelId))
          ..invalidate(propertyRoutesProvider);
        return settleRefresh(context, () => ref.read(saHostelProvider(hostelId).future));
      },
      child: saAsync<SaHostelRow?>(
        summary,
        loading: () => const ListSkeleton(rows: 5),
        error: (e) => SaError(error: e, onRetry: () => ref.invalidate(saHostelProvider(hostelId))),
        data: (hostel) => hostel == null ? _missing(ref) : _Detail(hostel: hostel),
      ),
    );
  }

  /// No row means "gone" or "not permitted". The platform's figures decide which.
  Widget _missing(WidgetRef ref) => switch (saEmptyVerdict(ref.watch(saStatsProvider))) {
    SaEmptyVerdict.pending => const ListSkeleton(rows: 3),
    SaEmptyVerdict.unverified => SaUnverified(
      title: 'This property did not load',
      message: 'Apnivaas could not check whether it still exists. Try again.',
      onRetry: () {
        ref.invalidate(saStatsProvider);
        ref.invalidate(saHostelProvider(hostelId));
      },
    ),
    SaEmptyVerdict.refused => const SaNotPermitted(),
    SaEmptyVerdict.credentialDead => const SaSessionEnded(),
    SaEmptyVerdict.confirmed => const EmptyState(
      icon: ClayIcons.navProperty,
      title: 'Property not found',
      body: 'It was removed. Go back and choose another one.',
    ),
  };
}

class _Detail extends StatelessWidget {
  const _Detail({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (hostel.suspended || !hostel.isWritable) ...[_ReadOnlyBand(hostel: hostel), const SizedBox(height: Space.md)],
      _Summary(hostel: hostel),
      _next,
      const SectionHeader(title: 'Plan'),
      _gap,
      _Plan(hostel: hostel),
      _next,
      const SectionHeader(title: 'Online rent'),
      _gap,
      _OnlineRent(hostel: hostel),
      _next,
      const SectionHeader(title: 'People'),
      _gap,
      _People(hostel: hostel),
      _next,
      const SectionHeader(title: 'This month'),
      _gap,
      _ThisMonth(hostel: hostel),
      const SizedBox(height: Space.huge),
      const SectionHeader(title: 'Danger'),
      _gap,
      _Danger(hostel: hostel),
    ],
  );
}

/// The plan the Super Admin cancelled, when that is why this property has no plan now.
///
/// rpc_sa_hostels leaves cancelled periods out, so its row cannot say "cancelled". The history can:
/// a cancelled period ending after the row's plan is the one. Null while the history is loading,
/// because straight after a cancel it still holds the list from before.
SubscriptionRecord? _cancelledPlan(SaHostelRow hostel, AsyncValue<List<SubscriptionRecord>> history) {
  if (hostel.subState != SubscriptionState.expired || history.isLoading) return null;
  final subEnd = hostel.subEnd;
  for (final record in history.value ?? const <SubscriptionRecord>[]) {
    if (record.isCancelled && (subEnd == null || record.endDate.isAfter(subEnd))) return record;
  }
  return null;
}

/// Why nothing can be recorded here, first on the page because it is what to act on.
class _ReadOnlyBand extends ConsumerWidget {
  const _ReadOnlyBand({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cancelled = _cancelledPlan(hostel, ref.watch(saSubscriptionHistoryProvider(hostel.hostelId)));
    final (title, why) = switch (hostel) {
      _ when hostel.suspended => ('Suspended', 'Nothing can be recorded here. Reactivate it at the end of this page.'),
      _ when cancelled != null => (
        'Read-only',
        'The plan was cancelled on ${dateLabel(cancelled.cancelledAt!.toLocal())}. Extend it, so that staff can work again.',
      ),
      _ when hostel.subEnd == null => ('Read-only', 'There is no plan. Extend it, so that staff can work.'),
      _ when hostel.planOver => (
        'Read-only',
        'The plan ended on ${dateLabel(hostel.subEnd!)}. Extend it, so that staff can work again.',
      ),
      _ => ('Read-only', 'Staff can read, but not record anything.'),
    };
    final t = Theme.of(context);
    final tone = context.tones.error;
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: context.tones.chipFill(tone),
        borderRadius: Radii.rSurface,
        border: Border.all(color: context.tones.chipBorder(tone)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_rounded, size: IconSize.md, color: tone),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.textTheme.titleMedium?.copyWith(color: tone)),
                const SizedBox(height: Space.hair),
                Text(why, style: t.textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Summary extends ConsumerWidget {
  const _Summary({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final h = hostel;
    final (state, tone) = h.stateChip;
    final place = ref.watch(hostelProvider(h.hostelId)).value;
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              InitialsDisc(name: h.ownerName),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(h.ownerName, style: t.textTheme.titleMedium),
                    Text('Owner', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
              const SizedBox(width: Space.xs),
              StatusChip(label: state, tone: tone),
            ],
          ),
          const SizedBox(height: Space.xs),
          SaDetailRow(
            label: 'Phone',
            value: h.ownerPhone ?? 'None',
            trailing: h.ownerPhone == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SaCallButton(name: h.ownerName, phone: h.ownerPhone!),
                      SaCopyButton(text: h.ownerPhone!, label: 'phone number'),
                    ],
                  ),
          ),
          SaDetailRow(
            label: 'Email',
            value: h.ownerEmail ?? 'None',
            trailing: h.ownerEmail == null ? null : SaCopyButton(text: h.ownerEmail!, label: 'email address'),
          ),
          SaDetailRow(label: 'Address', value: h.address ?? 'None'),
          SaDetailRow(label: 'Type', value: WorkspaceCategory.parse(h.workspaceCategory).label),
          SaDetailRow(label: 'Tenants', value: count(h.activeStudents)),
          SaDetailRow(label: 'Beds', value: '${count(h.occupiedBeds)} of ${count(h.totalBeds)} taken'),
          if (place != null)
            SaDetailRow(
              label: 'Rooms',
              value: '${count(place.totalRooms)} on ${plural(place.totalFloors, 'floor')}',
            ),
          SaDetailRow(label: 'Joined', value: dateLabel(h.createdAt.toLocal())),
          const SizedBox(height: Space.xs),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [SaOwnerControls(hostel: h), SaRenameControl(hostel: h)],
          ),
        ],
      ),
    );
  }
}

class _Plan extends ConsumerWidget {
  const _Plan({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final h = hostel;
    final history = ref.watch(saSubscriptionHistoryProvider(h.hostelId));
    final cancelled = _cancelledPlan(h, history);
    final (state, tone) = cancelled != null ? ('Cancelled', StatusTone.error) : h.planChip;
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  cancelled != null ? 'Cancelled ${dateLabel(cancelled.cancelledAt!.toLocal())}' : h.planLine,
                  style: t.textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: Space.xs),
              StatusChip(label: state, tone: tone),
            ],
          ),
          if (cancelled == null && h.subEnd != null) ...[
            const SizedBox(height: Space.xxs),
            Text(
              [
                if (h.subStart != null) 'Since ${dateLabel(h.subStart!)}',
                if (h.subAmount != null) h.subAmount == 0 ? 'free' : money(h.subAmount!),
              ].join(' · '),
              style: t.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: Space.sm),
          Align(alignment: AlignmentDirectional.centerStart, child: SaPlanControls(hostel: h)),
          Divider(height: Space.xl, color: t.dividerTheme.color),
          Text('History', style: t.textTheme.titleSmall),
          saAsync<List<SubscriptionRecord>>(
            history,
            loading: () => const Padding(
              padding: EdgeInsets.only(top: Space.xs),
              child: SkeletonPulse(child: Skeleton(height: 16)),
            ),
            error: (e) => Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: SaError(error: e, onRetry: () => ref.invalidate(saSubscriptionHistoryProvider(h.hostelId))),
            ),
            data: (records) => records.isEmpty
                ? Padding(
                    padding: const EdgeInsets.only(top: Space.xxs),
                    child: Text('No plan was ever recorded.', style: t.textTheme.bodySmall),
                  )
                : Column(children: [for (final r in records) _HistoryRow(record: r)]),
          ),
        ],
      ),
    );
  }
}

/// One period. An extension adds a period, so this is the history of what was sold. A cancelled one
/// stays, and says so: its dates alone would read as a plan that still runs.
class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.record});
  final SubscriptionRecord record;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cancelledAt = record.cancelledAt;
    final reason = record.cancelReason?.trim();
    return Padding(
      padding: const EdgeInsets.only(top: Space.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${dateLabel(record.startDate)} to ${dateLabel(record.endDate)}', style: t.textTheme.bodyMedium),
                if (record.notes != null) Text(record.notes!, style: t.textTheme.bodySmall, maxLines: 2),
                if (cancelledAt != null)
                  Text(
                    'Cancelled ${dateLabel(cancelledAt.toLocal())}'
                    '${reason == null || reason.isEmpty ? '' : ': $reason'}',
                    style: t.textTheme.bodySmall?.copyWith(color: context.tones.error),
                    maxLines: 4,
                  ),
              ],
            ),
          ),
          const SizedBox(width: Space.xs),
          Text(record.amount == 0 ? 'Free' : money(record.amount), style: t.textTheme.titleSmall),
        ],
      ),
    );
  }
}

class _OnlineRent extends ConsumerWidget {
  const _OnlineRent({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    if (hostel.suspended) {
      return SaCard(
        padding: const EdgeInsets.all(Space.md),
        child: Text('Off, because the property is suspended.', style: t.textTheme.bodyMedium),
      );
    }
    return saAsync<List<PropertyRoute>>(
      ref.watch(propertyRoutesProvider),
      loading: () => const ListSkeleton(rows: 1),
      error: (e) => EmptyState.error(
        message: SignupFailure.from(e).message,
        onRetry: () => ref.invalidate(propertyRoutesProvider),
        compact: true,
      ),
      data: (routes) {
        final r = routes.where((r) => r.hostelId == hostel.hostelId).firstOrNull;
        final on = r?.route != null && r!.route != RentRoute.off;
        return SaCard(
          padding: const EdgeInsets.all(Space.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: Text((r?.route ?? RentRoute.off).label, style: t.textTheme.titleMedium)),
                  StatusChip(label: on ? 'On' : 'Off', tone: on ? StatusTone.success : StatusTone.neutral),
                ],
              ),
              const SizedBox(height: Space.xxs),
              Text(_routeAbout(r?.route), style: t.textTheme.bodyMedium),
              const SizedBox(height: Space.xxs),
              Text(
                r?.ownSetting ?? false ? 'This property has its own setting.' : 'It follows the general setting in Money.',
                style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
              if (r?.needsReview ?? false) ...[
                const SizedBox(height: Space.xs),
                const FormNote(
                  'The owner changed. The setting of the owner before no longer counts.',
                  tone: FormNoteTone.warning,
                ),
              ],
              if (r != null) ...[
                const SizedBox(height: Space.sm),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    style: saSmallButton(context),
                    onPressed: () async {
                      final saved = await showModalBottomSheet<bool>(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        showDragHandle: true,
                        builder: (_) => _RouteSheet(property: r),
                      );
                      if (saved != true || !context.mounted) return;
                      ref
                        ..invalidate(propertyRoutesProvider)
                        ..invalidate(payOverviewProvider);
                      saSay(context, 'Saved');
                    },
                    icon: const Icon(Icons.swap_horiz_rounded, size: IconSize.sm),
                    label: const Text('Change'),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

String _routeAbout(RentRoute? route) => switch (route) {
  RentRoute.platform => 'Rent comes to your Cashfree account. You send the owner the full rent.',
  RentRoute.owner => 'Cashfree sends the full rent straight to the owner.',
  RentRoute.own => 'You run this property yourself. The rent is yours.',
  RentRoute.off || null => 'Tenants cannot pay rent in the app.',
};

/// Where one property's online rent goes. "General setting" is no setting of its own.
class _RouteSheet extends ConsumerStatefulWidget {
  const _RouteSheet({required this.property});
  final PropertyRoute property;
  @override
  ConsumerState<_RouteSheet> createState() => _RouteSheetState();
}

class _RouteSheetState extends ConsumerState<_RouteSheet> {
  late RentRoute? _route = widget.property.ownSetting ? widget.property.route : null;
  late final _vendor = TextEditingController(text: widget.property.vendorId);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _vendor.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final vendor = _route == RentRoute.owner ? _vendor.text.trim() : null;
    if (vendor != null && !RegExp(r'^[A-Za-z0-9_-]{1,50}$').hasMatch(vendor)) {
      setState(() => _error = 'Enter the vendor ID exactly as Cashfree shows it.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(paymentsRepositoryProvider).setRoute(widget.property.hostelId, _route, vendorId: vendor);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = SignupFailure.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final general = ref.watch(payOverviewProvider).value?.collectForAll;
    final options = <(RentRoute?, String, String)>[
      (null, 'General setting', switch (general) {
        true => 'Now: through Apnivaas.',
        false => 'Now: off.',
        null => 'The switch in Money, Payments.',
      }),
      for (final r in RentRoute.values)
        (
          r,
          r.label,
          r == RentRoute.owner
              ? 'Cashfree sends the full rent to the owner. Easy Split must be on in Cashfree, with the owner added there as a vendor.'
              : _routeAbout(r),
        ),
    ];
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Where does the rent go?', style: t.textTheme.titleLarge),
          Text(widget.property.property, style: t.textTheme.bodyMedium),
          const SizedBox(height: Space.xs),
          RadioGroup<RentRoute?>(
            groupValue: _route,
            onChanged: (r) => setState(() => _route = r),
            child: Column(
              children: [
                for (final (route, title, about) in options)
                  RadioListTile<RentRoute?>(
                    value: route,
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    title: Text(title, style: t.textTheme.titleMedium),
                    subtitle: Text(about, style: t.textTheme.bodySmall),
                  ),
              ],
            ),
          ),
          if (_route == RentRoute.owner) ...[
            const SizedBox(height: Space.sm),
            TextField(
              controller: _vendor,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Vendor ID in Cashfree Easy Split'),
            ),
          ],
          if (ref.watch(paySetupProvider).value?.works == false) ...[
            const SizedBox(height: Space.sm),
            const FormNote('Cashfree is not connected yet, so nobody can pay in the app.', tone: FormNoteTone.warning),
          ],
          const SizedBox(height: Space.md),
          if (_error != null) ...[FormNote(_error!), const SizedBox(height: Space.sm)],
          BusyFilledButton(label: 'Save', busy: _busy, onPressed: _save),
        ],
      ),
    );
  }
}

class _People extends ConsumerWidget {
  const _People({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context, WidgetRef ref) => saAsync<List<SaStaff>>(
    ref.watch(saHostelStaffProvider(hostel.hostelId)),
    loading: () => const ListSkeleton(rows: 2),
    error: (e) => SaError(error: e, onRetry: () => ref.invalidate(saHostelStaffProvider(hostel.hostelId))),
    data: (staff) => ListGroup(
      children: [
        ListRow(
          icon: ClayIcons.navPeople,
          title: plural(hostel.activeStudents, 'tenant'),
          subtitle: '${count(hostel.occupiedBeds)} of ${plural(hostel.totalBeds, 'bed')} taken',
        ),
        if (staff.isEmpty)
          const ListRow(icon: ClayIcons.roleWarden, title: 'No staff', subtitle: 'The owner has not added anyone.'),
        for (final s in staff)
          ListRow(
            avatarName: s.name,
            title: s.name,
            subtitle: [s.role, if ((s.phone ?? '').isNotEmpty) s.phone!].join(' · '),
            trailing: (s.phone ?? '').isEmpty ? null : SaCallButton(name: s.name, phone: s.phone!),
          ),
      ],
    ),
  );
}

/// This month's figures, counted by rpc_hostel_stats: rent paid in any way, not only online.
class _ThisMonth extends ConsumerWidget {
  const _ThisMonth({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = hostelStatsProvider(
      StatsQuery(hostelId: hostel.hostelId, periodMonth: ref.watch(currentPeriodMonthProvider)),
    );
    return saAsync<HostelStats?>(
      ref.watch(stats),
      loading: () => const ListSkeleton(rows: 3),
      error: (e) => SaError(error: e, onRetry: () => ref.invalidate(stats)),
      // A quiet month still comes back as a row of zeroes, so no row means it did not load.
      data: (s) => s == null
          ? EmptyState.error(message: 'The figures did not load.', onRetry: () => ref.invalidate(stats), compact: true)
          : SaCard(
              padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
              child: Column(
                children: [
                  SaDetailRow(label: 'Rent paid', value: '${money(s.feesCollected)} by ${plural(s.studentsPaid, 'tenant')}'),
                  SaDetailRow(label: 'Rent due', value: '${money(s.feesPending)} from ${plural(s.studentsUnpaid, 'tenant')}'),
                  SaDetailRow(label: 'Complaints', value: '${count(hostel.openComplaints)} open'),
                  SaDetailRow(label: 'Leave', value: plural(s.pendingLeaves, 'request')),
                ],
              ),
            ),
    );
  }
}

class _Danger extends StatelessWidget {
  const _Danger({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(Space.md),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: Radii.rSurface,
      border: Border.all(color: context.tones.chipBorder(context.tones.error)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          hostel.suspended
              ? 'The property is suspended. Everyone can still read, but nothing can be recorded.'
              : hostel.planOver
              ? 'Suspending stops all work in this property. The owner is told.'
              : 'Both stop all work in this property at once. The owner is told.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: Space.sm),
        SaDangerControls(hostel: hostel),
      ],
    ),
  );
}
