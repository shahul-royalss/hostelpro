/// Home, for the Super Admin: what needs them now, then this month, then the platform. One read,
/// `sa_home`, whose counts follow the same rules as the lists the rows open.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/theme/tokens.dart';
import '../../data/models/payments.dart' show SaHome;
import '../../data/repositories/payments_repository.dart';
import '../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../shared/clay/clay.dart';
import '../auth/verify_email_screen.dart';
import '../common/refresh.dart';
import '../common/refresh_all.dart';
import '../owner/owner_format.dart' show firstName, greetingFor;
import 'data/sa_providers.dart';
import 'sa_security_screen.dart';
import 'widgets/sa_ui.dart' hide money;
import 'widgets/sa_ui.dart' as ui show money;

class SaHomeScreen extends ConsumerWidget {
  const SaHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(saHomeProvider);
    return Column(
      children: [
        SaHeader(
          greeting: '${greetingFor(DateTime.now())}, ${firstName(ref.watch(sessionProvider)?.fullName)}',
          title: 'Apnivaas',
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () {
              refreshEverything(ref);
              return settleRefresh(context, () => ref.read(saHomeProvider.future));
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Space.md, Space.lg, Space.md, Space.xxl),
              children: [
                const VerifyEmailBanner(),
                ...switch (home) {
                  AsyncValue(:final value?) => _content(context, ref, value),
                  AsyncValue(:final error?) => [
                    EmptyState.error(
                      message: SignupFailure.from(error).message,
                      onRetry: () => ref.invalidate(saHomeProvider),
                    ),
                  ],
                  _ => const [
                    ListSkeleton(rows: 3),
                    SizedBox(height: Space.xl),
                    ListSkeleton(rows: 3),
                  ],
                },
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _content(BuildContext context, WidgetRef ref, SaHome h) {
    void money(int tab) {
      ref.read(saMoneyTabProvider.notifier).go(tab);
      ref.read(saTabProvider.notifier).go(SaTabs.money);
    }

    void plans(SaPropertyFilter filter) {
      ref.read(saPlanFilterProvider.notifier)
        ..clear()
        ..show(filter);
      money(SaMoneyTabs.plans);
    }

    void requests(int tab) {
      ref.read(saRequestTabProvider.notifier).go(tab);
      ref.read(saTabProvider.notifier).go(SaTabs.requests);
    }

    // Most urgent first.
    final needs = [
      if (h.attention > 0)
        _Need(
          icon: ClayIcons.refund,
          title: 'Payments to decide',
          subtitle: 'Refund them, or check with Cashfree',
          count: h.attention,
          tone: StatusTone.error,
          onTap: () {
            ref.read(saPaymentsViewProvider.notifier).set('attention');
            money(SaMoneyTabs.payments);
          },
        ),
      if (h.toSendPaise > 0)
        _Need(
          icon: ClayIcons.bankTransfer,
          title: 'Rent to send to owners',
          subtitle: '${paiseLabel(h.toSendPaise)} for ${plural(h.toSendOwners, 'owner')}',
          count: h.toSendOwners,
          tone: StatusTone.warning,
          onTap: () => money(SaMoneyTabs.toSend),
        ),
      if (h.plansEnded > 0)
        _Need(
          icon: ClayIcons.lateFee,
          title: 'Plans that ended',
          subtitle: 'These properties are read-only',
          count: h.plansEnded,
          tone: StatusTone.error,
          onTap: () => plans(SaPropertyFilter.ended),
        ),
      if (h.plansEnding > 0)
        _Need(
          icon: ClayIcons.rentReminder,
          title: 'Plans ending soon',
          subtitle: 'In the next ${SaPropertyFilter.soon} days',
          count: h.plansEnding,
          tone: StatusTone.warning,
          onTap: () => plans(SaPropertyFilter.ending),
        ),
      if (h.signups > 0)
        _Need(
          icon: ClayIcons.addTenant,
          title: 'New sign-ups',
          subtitle: 'They have no property yet',
          count: h.signups,
          onTap: () => requests(SaRequestTabs.signups),
        ),
      if (h.deletions > 0)
        _Need(
          icon: ClayIcons.agreement,
          title: 'Account deletions',
          subtitle: 'People who asked to be deleted',
          count: h.deletions,
          onTap: () => requests(SaRequestTabs.deletions),
        ),
      if (h.demos > 0)
        _Need(
          icon: ClayIcons.calendar,
          title: 'Demo requests',
          subtitle: 'Owners waiting for a date',
          count: h.demos,
          onTap: () => requests(SaRequestTabs.demos),
        ),
      if (h.alerts > 0)
        _Need(
          icon: ClayIcons.security,
          title: 'Security alerts',
          subtitle: 'Not checked yet',
          count: h.alerts,
          tone: StatusTone.error,
          onTap: () {
            ref.read(saAlertFilterProvider.notifier).set(AlertFilter.open);
            Navigator.of(context).push(SaSecurityScreen.route());
          },
        ),
    ];

    const gap = SizedBox(height: Space.sm);
    const next = SizedBox(height: Space.xl);
    return [
      const SectionHeader(title: 'Needs you'),
      gap,
      if (needs.isEmpty)
        const ListRowCard(icon: ClayIcons.success, title: 'All done', subtitle: 'Nothing needs you now.')
      else
        ListGroup(children: needs),
      next,
      const SectionHeader(title: 'This month'),
      gap,
      ListGroup(
        children: [
          ListRow(
            icon: ClayIcons.collectPayment,
            title: 'Rent collected',
            subtitle: 'Paid online by tenants',
            trailing: _Figure(paiseLabel(h.rentMonthPaise)),
            onTap: () {
              ref.read(saPaymentsViewProvider.notifier).set('all');
              money(SaMoneyTabs.payments);
            },
          ),
          ListRow(
            icon: ClayIcons.memberCard,
            title: 'Plan income',
            subtitle: 'Plans started or renewed',
            trailing: _Figure(ui.money(h.planIncome)),
            onTap: () => plans(SaPropertyFilter.all),
          ),
        ],
      ),
      next,
      const SectionHeader(title: 'Apnivaas'),
      gap,
      ListGroup(
        children: [
          ListRow(
            icon: ClayIcons.navProperty,
            title: 'Properties',
            subtitle: '${count(h.active)} active',
            trailing: _Figure(count(h.properties)),
            onTap: () {
              ref.read(saHostelFilterProvider.notifier).clear();
              ref.read(saTabProvider.notifier).go(SaTabs.properties);
            },
          ),
          ListRow(icon: ClayIcons.roleOwner, title: 'Owners', trailing: _Figure(count(h.owners))),
          ListRow(icon: ClayIcons.navPeople, title: 'Tenants', trailing: _Figure(count(h.tenants))),
        ],
      ),
    ];
  }
}

class _Need extends StatelessWidget {
  const _Need({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.count,
    required this.onTap,
    this.tone = StatusTone.brand,
  });
  final String icon, title, subtitle;
  final int count;
  final StatusTone tone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListRow(
    icon: icon,
    title: title,
    subtitle: subtitle,
    trailing: StatusChip(label: '$count', tone: tone),
    showChevron: true,
    onTap: onTap,
  );
}

class _Figure extends StatelessWidget {
  const _Figure(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: Theme.of(context).textTheme.headlineSmall);
}
