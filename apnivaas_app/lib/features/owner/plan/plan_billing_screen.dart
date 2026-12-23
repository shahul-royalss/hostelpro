/// The owner's plan: where it stands, what Apnivaas costs, and how to start or renew it.
///
/// NOTHING IS SOLD HERE. Apnivaas switches a plan on, so the one action is a call with Apnivaas.
/// The page used to end in a "Pay" button that could never be pressed.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/i18n/i18n.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models/failure.dart';
import '../../../data/models/people.dart';
import '../../../data/people_providers.dart';
import '../../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../../shared/clay/clay.dart';
import '../../../shared/glass/glass.dart';
import '../../signup/owner/book_demo_screen.dart';
import '../owner_format.dart' show money;
import '../widgets/owner_header.dart';

final _date = DateFormat('d MMM yyyy');

String _sentence(Object error) => switch (error) {
      SignupFailure(:final message) => message,
      AppFailure(:final message) => message,
      _ => 'Something went wrong. Please try again.',
    };

/// Status line for a plan, the same words everywhere.
({String title, String detail, StatusTone tone}) planStatusWords(PlanStatus s) {
  final end = s.endDate == null ? null : _date.format(s.endDate!);
  return switch (s.state) {
    PlanState.trial => (
        title: 'Free trial',
        detail: end == null ? 'Your first month is free.' : 'Trial ends $end',
        tone: StatusTone.info,
      ),
    PlanState.active => (
        title: 'Active',
        detail: end == null ? 'Your plan is active.' : 'Active until $end',
        tone: StatusTone.success,
      ),
    PlanState.expiring => (
        title: 'Ending soon',
        detail: [
          if (end != null) 'Active until $end',
          if (s.daysLeft != null) '${s.daysLeft} ${s.daysLeft == 1 ? 'day' : 'days'} left',
        ].join(' · '),
        tone: StatusTone.warning,
      ),
    PlanState.expired => (
        title: 'Ended',
        detail: end == null
            ? 'Everything here is read-only until it is renewed.'
            : 'Ended $end. Everything here is read-only until it is renewed.',
        tone: StatusTone.error,
      ),
    PlanState.unknown => (title: 'Plan', detail: end == null ? '' : 'Until $end', tone: StatusTone.neutral),
  };
}

class PlanBillingScreen extends ConsumerStatefulWidget {
  const PlanBillingScreen({super.key, required this.hostelId});

  final String hostelId;

  static Route<void> route(String hostelId) =>
      MaterialPageRoute<void>(builder: (_) => PlanBillingScreen(hostelId: hostelId));

  @override
  ConsumerState<PlanBillingScreen> createState() => _PlanBillingScreenState();
}

class _PlanBillingScreenState extends ConsumerState<PlanBillingScreen> {
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    // Refresh after the super admin grants or renews access.
    _life = AppLifecycleListener(onResume: () {
      if (mounted) ref.invalidate(planStatusProvider(widget.hostelId));
    });
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(planStatusProvider(widget.hostelId));
    final catalog = ref.watch(planCatalogProvider);
    final plans = catalog.value ?? const <PlanOption>[];
    final pg = watchActiveHostelName(ref) ?? status.value?.hostelName;

    return Scaffold(
      body: Column(
        children: [
          OwnerSubpageHeader(title: 'Plan & billing', subtitle: pg),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                ref.invalidate(planStatusProvider(widget.hostelId));
                ref.invalidate(planCatalogProvider);
                try {
                  await ref
                      .read(planStatusProvider(widget.hostelId).future)
                      .timeout(const Duration(seconds: 20));
                } catch (_) {}
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: OwnerRhythm.pagePadding,
                children: [
                  switch (status) {
                    AsyncData(:final value) => _StatusCard(status: value),
                    AsyncError(:final error) => EmptyState.error(
                        compact: true,
                        message: _sentence(error),
                        onRetry: () => ref.invalidate(planStatusProvider(widget.hostelId)),
                      ),
                    _ => const ListSkeleton(rows: 1, semanticLabel: 'Loading your plan'),
                  },
                  const SizedBox(height: OwnerRhythm.sectionGap),
                  const SectionHeader(title: 'What Apnivaas costs', size: SectionHeaderSize.card),
                  const SizedBox(height: OwnerRhythm.headingGap),
                  switch (catalog) {
                    AsyncData() when plans.isEmpty => const EmptyState(
                        compact: true,
                        icon: ClayIcons.invoice,
                        title: 'No plans to show',
                        body: 'Plans could not be listed right now. Pull down to try again.',
                      ),
                    AsyncData() => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final p in plans) ...[
                            PlanCard(plan: p),
                            const SizedBox(height: Space.sm),
                          ],
                        ],
                      ),
                    AsyncError(:final error) => EmptyState.error(
                        compact: true,
                        message: _sentence(error),
                        onRetry: () => ref.invalidate(planCatalogProvider),
                      ),
                    _ => const ListSkeleton(rows: 3, semanticLabel: 'Loading plans'),
                  },
                  const SizedBox(height: Space.md),
                  const InfoNote(
                    icon: Icons.call_outlined,
                    message: 'Apnivaas switches your plan on. Book a free call to start or renew it, '
                        'or to ask anything.',
                  ),
                  const SizedBox(height: Space.sm),
                  FilledButton(
                    onPressed: () => Navigator.of(context).push(BookDemoScreen.route(name: pg)),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: Text(context.tr('Book a call')),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.status});
  final PlanStatus status;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final words = planStatusWords(status);
    return FlatSurface(
      borderRadius: Radii.rSurface,
      padding: const EdgeInsets.all(Space.md),
      child: Row(
        children: [
          const ClayIcon(ClayIcons.invoice, size: ClaySize.list),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(context.tr('Your plan'), style: t.textTheme.titleMedium),
                    StatusChip(label: words.title, tone: words.tone),
                  ],
                ),
                if (words.detail.isNotEmpty) ...[
                  const SizedBox(height: Space.xxs),
                  Text(context.tr(words.detail), style: t.textTheme.bodyMedium),
                ],
                if (status.lastPaidAt != null)
                  Text(
                    'Last payment ${_date.format(status.lastPaidAt!)}',
                    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One plan: the per-month price large, what is paid and for how long, and the saving.
class PlanCard extends StatelessWidget {
  const PlanCard({super.key, required this.plan});

  final PlanOption plan;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final slots = {'amount': money(plan.amount), 'n': '${plan.months}'};
    final paid = context.tr(
        plan.months == 1 ? '{amount} every month' : '{amount} for {n} months', slots);
    final free = switch (plan.bonusMonths) {
      0 => '',
      1 => ' ${context.tr('+ 1 month free')}',
      final n => ' ${context.tr('+ {n} months free', {'n': '$n'})}',
    };

    return Semantics(
      label: '${plan.name}, ${money(plan.pricePerMonth)} a month, $paid$free'
          '${plan.savingVsMonthly > 0 ? ', save ${money(plan.savingVsMonthly)}' : ''}',
      excludeSemantics: true,
      child: FlatSurface(
        borderRadius: Radii.rSurface,
        padding: const EdgeInsets.all(Space.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: Space.xs,
                    runSpacing: Space.xxs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(context.tr(plan.name), style: t.textTheme.titleMedium),
                      if (plan.savingVsMonthly > 0)
                        StatusChip(
                          label: 'Save ${money(plan.savingVsMonthly)}',
                          tone: StatusTone.success,
                        ),
                    ],
                  ),
                  const SizedBox(height: Space.xxs),
                  Text('$paid$free', style: muted),
                ],
              ),
            ),
            const SizedBox(width: Space.xs),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(money(plan.pricePerMonth), style: t.textTheme.titleLarge),
                Text(context.tr('a month'), style: muted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
