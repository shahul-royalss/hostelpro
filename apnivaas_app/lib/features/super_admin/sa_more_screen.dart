/// More, for the Super Admin: security, the connection to Cashfree and the app. The own account and
/// signing out are behind the photo in the header, as for all staff.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../core/version/release_check.dart';
import '../../data/device/apps_launcher.dart';
import '../../data/models/payments.dart' show PaySetup;
import '../../data/repositories/payments_repository.dart';
import '../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../shared/clay/clay.dart';
import 'sa_security_screen.dart';
import 'widgets/sa_ui.dart';

class SaMoreScreen extends ConsumerWidget {
  const SaMoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(saHomeProvider).value?.alerts;
    final update = ref.watch(updateOfferProvider);
    final (_, tone, _) = cashfreeState(ref.watch(paySetupProvider));
    return Column(
      children: [
        const SaHeader(title: 'More'),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Space.md, Space.lg, Space.md, Space.xxl),
            children: [
              ListGroup(
                children: [
                  ListRow(
                    icon: ClayIcons.security,
                    title: 'Security alerts',
                    subtitle: switch (alerts) {
                      null => 'Unusual activity in the app',
                      0 => 'Nothing to check',
                      final n => '$n to check',
                    },
                    trailing: (alerts ?? 0) > 0 ? StatusChip(label: '$alerts', tone: StatusTone.error) : null,
                    showChevron: true,
                    onTap: () => Navigator.of(context).push(SaSecurityScreen.route()),
                  ),
                  ListRow(
                    icon: ClayIcons.routePayment,
                    title: 'Cashfree',
                    subtitle: 'Connection and webhook address',
                    trailing: StatusChip(
                      label: switch (tone) {
                        StatusTone.success => 'Connected',
                        StatusTone.neutral => 'Checking',
                        StatusTone.warning => 'Test mode',
                        _ => 'Check this',
                      },
                      tone: tone,
                    ),
                    showChevron: true,
                    onTap: () => Navigator.of(context).push(SaCashfreeScreen.route()),
                  ),
                  ListRow(
                    icon: ClayIcons.apnivaasMark,
                    title: 'App version',
                    subtitle: ref.watch(installedBuildProvider).label,
                    trailing: update.showing
                        ? PillButton(
                            label: 'Update',
                            onPressed: () async {
                              if (await ref.read(appsLauncherProvider).openStore() || !context.mounted) return;
                              saSay(context, 'The Play Store did not open. Look for Apnivaas there.');
                            },
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What the connection to Cashfree is worth now: a short title, its tone, and what to do.
(String, StatusTone, String) cashfreeState(AsyncValue<PaySetup> setup) => switch (setup) {
  AsyncValue(isLoading: true, hasValue: false, hasError: false) => ('Checking Cashfree…', StatusTone.neutral, 'One moment.'),
  AsyncValue(:final value?) when !value.keysSet => (
    'Cashfree is not connected',
    StatusTone.error,
    'Save the App ID and Secret Key from Cashfree in Supabase, under Edge Functions, Secrets.',
  ),
  AsyncValue(:final value?) when !value.works => (
    'Cashfree refused the saved keys',
    StatusTone.error,
    'Check the App ID and Secret Key in Supabase.',
  ),
  AsyncValue(:final value?) when !value.live => ('Cashfree is in test mode', StatusTone.warning, 'No real money moves.'),
  AsyncValue(value: _?) => ('Cashfree is connected', StatusTone.success, 'Cashfree accepts the saved keys.'),
  AsyncValue(:final error?) => ('Cashfree could not be checked', StatusTone.error, SignupFailure.from(error).message),
  _ => ('Checking Cashfree…', StatusTone.neutral, 'One moment.'),
};

IconData cashfreeGlyph(StatusTone tone) => switch (tone) {
  StatusTone.success => Icons.check_circle_rounded,
  StatusTone.neutral => Icons.sync_rounded,
  _ => Icons.error_rounded,
};

class SaCashfreeScreen extends ConsumerWidget {
  const SaCashfreeScreen({super.key});

  static Route<void> route() => MaterialPageRoute<void>(builder: (_) => const SaCashfreeScreen());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final setup = ref.watch(paySetupProvider);
    final (title, tone, body) = cashfreeState(setup);
    final webhook = setup.value?.webhook;
    return SaPage(
      title: 'Cashfree',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SaCard(
            padding: const EdgeInsets.all(Space.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(cashfreeGlyph(tone), color: context.tones.resolve(tone.canonical)),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: t.textTheme.titleMedium),
                      const SizedBox(height: Space.xxs),
                      Text(body, style: t.textTheme.bodyMedium),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.sm),
          OutlinedButton.icon(
            onPressed: setup.isLoading ? null : () => ref.invalidate(paySetupProvider),
            icon: const Icon(Icons.refresh_rounded, size: IconSize.sm),
            label: const Text('Check again'),
          ),
          if (webhook != null) ...[
            const SizedBox(height: Space.xl),
            const SectionHeader(title: 'Webhook address'),
            const SizedBox(height: Space.xxs),
            Text(
              'Save it once in Cashfree, under Developers, Webhooks. Cashfree then tells Apnivaas about every payment.',
              style: t.textTheme.bodyMedium,
            ),
            const SizedBox(height: Space.sm),
            SaCard(padding: const EdgeInsets.all(Space.md), child: SelectableText(webhook, style: t.textTheme.bodyLarge)),
            const SizedBox(height: Space.sm),
            SaCopyButton(text: webhook, label: 'webhook address', expanded: true),
          ],
        ],
      ),
    );
  }
}
