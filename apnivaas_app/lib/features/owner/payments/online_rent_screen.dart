/// Rent paid in the app, for one property: whether it is on, and where each payment is now.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/i18n.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models/payments.dart';
import '../../../data/repositories/payments_repository.dart';
import '../../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../../shared/clay/clay.dart';
import '../../../shared/glass/glass.dart';
import '../../student/widgets/format.dart' show dayLabel, monthLabel, rupees;

class OnlineRentScreen extends ConsumerWidget {
  const OnlineRentScreen({super.key, required this.hostelId});
  final String hostelId;

  static Route<void> route(String hostelId) =>
      MaterialPageRoute(builder: (_) => OnlineRentScreen(hostelId: hostelId));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final route = ref.watch(ownerRentRouteProvider(hostelId));
    final payments = ref.watch(ownerOnlineRentProvider(hostelId));
    void reload() {
      ref.invalidate(ownerRentRouteProvider(hostelId));
      ref.invalidate(ownerOnlineRentProvider(hostelId));
    }

    final failed = route.error ?? payments.error;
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
            if (route.hasValue) _Status(route: route.value),
            if (rows != null) ...[
              const SizedBox(height: Space.xl),
              SectionHeader(title: context.tr('Payments')),
              const SizedBox(height: Space.sm),
              if (rows.isEmpty)
                Text(context.tr('Rent your tenants pay in the app will show here.'))
              else
                for (final p in rows) ...[_PaymentRow(payment: p), const SizedBox(height: Space.xs)],
            ],
            if (failed != null)
              EmptyState.error(message: SignupFailure.from(failed).message, onRetry: reload)
            else if (!route.hasValue || rows == null)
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

class _Status extends StatelessWidget {
  const _Status({required this.route});
  final RentRoute? route;

  @override
  Widget build(BuildContext context) => FlatSurface(
    borderRadius: Radii.rSurface,
    padding: const EdgeInsets.all(Space.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StatusChip(
          label: context.tr(route == null ? 'Off' : 'On'),
          tone: route == null ? StatusTone.neutral : StatusTone.success,
        ),
        const SizedBox(height: Space.xs),
        Text(
          context.tr(switch (route) {
            RentRoute.owner => 'Tenants pay in the app. Cashfree sends the full rent to your own account.',
            RentRoute.own => 'Tenants pay in the app. The money goes to your Cashfree account.',
            null => 'Tenants pay at the desk. Ask Apnivaas to switch on online rent.',
          }),
          style: Theme.of(context).textTheme.bodyLarge,
        ),
      ],
    ),
  );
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
                    RentMoney.own || RentMoney.direct => StatusTone.success,
                    RentMoney.directWaiting => StatusTone.info,
                    RentMoney.refunded => StatusTone.neutral,
                  },
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.sm),
          Text(rupees(p.paise / 100), style: t.textTheme.titleMedium),
        ],
      ),
    );
  }
}
