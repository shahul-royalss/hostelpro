/// Requests, for the Super Admin: new owners, demo requests and account deletions, oldest first.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/payments_repository.dart' show saHomeProvider;
import 'data/sa_providers.dart';
import 'sa_deletions_screen.dart';
import 'sa_demo_requests_screen.dart';
import 'sa_signups_screen.dart';
import 'widgets/sa_ui.dart';

class SaRequestsScreen extends ConsumerWidget {
  const SaRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ref.watch(saHomeProvider).value;
    return Column(
      children: [
        const SaHeader(title: 'Requests'),
        Expanded(
          child: SaTabbed(
            selected: saRequestTabProvider,
            tabs: [('Sign-ups', h?.signups ?? 0), ('Demos', h?.demos ?? 0), ('Deletions', h?.deletions ?? 0)],
            children: const [SaSignupsTab(), SaDemosTab(), SaDeletionsTab()],
          ),
        ),
      ],
    );
  }
}
