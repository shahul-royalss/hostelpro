/// Properties, for the Super Admin: every property of every owner, with one search and one row of
/// filters. The card opens the property's own page.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/models.dart';
import '../../data/models/payments.dart' show RentRoute;
import '../../data/repositories/payments_repository.dart' show propertyRoutesProvider;
import '../../shared/clay/clay.dart';
import 'create/create_wizard_screen.dart';
import 'data/sa_providers.dart';
import 'sa_hostel_detail_screen.dart';
import 'widgets/sa_property_list.dart';
import 'widgets/sa_ui.dart';

class SaHostelsScreen extends ConsumerStatefulWidget {
  const SaHostelsScreen({super.key});

  @override
  ConsumerState<SaHostelsScreen> createState() => _SaHostelsScreenState();
}

class _SaHostelsScreenState extends ConsumerState<SaHostelsScreen> {
  /// One request for a word, not one for each letter.
  static const _debounce = Duration(milliseconds: 320);

  static const _filters = [
    SaPropertyFilter.all,
    SaPropertyFilter.active,
    SaPropertyFilter.ending,
    SaPropertyFilter.readOnly,
    SaPropertyFilter.suspended,
  ];

  late final _text = TextEditingController(text: ref.read(saHostelFilterProvider).search);
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _search(String value) {
    _timer?.cancel();
    _timer = Timer(_debounce, () {
      if (mounted) ref.read(saHostelFilterProvider.notifier).search(value);
    });
    setState(() {});
  }

  void _clear() {
    _timer?.cancel();
    _text.clear();
    setState(() {});
  }

  Future<void> _add() => Navigator.of(context).push(CreateWizardScreen.route());

  @override
  Widget build(BuildContext context) {
    ref.listen(saHostelFilterProvider, (_, q) {
      if (q == const SaHostelQuery() && _text.text.isNotEmpty) _clear();
    });
    final query = ref.watch(saHostelFilterProvider);
    final counts = ref.watch(saHostelCountsProvider).value ?? const {};

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add owner or property'),
      ),
      body: Column(
        children: [
          const SaHeader(title: 'Properties'),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.xs),
            child: TextField(
              controller: _text,
              onChanged: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Property, owner, email or address',
                prefixIcon: const Icon(Icons.search_rounded, size: IconSize.md),
                suffixIcon: _text.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close_rounded, size: IconSize.md),
                        onPressed: () {
                          _clear();
                          ref.read(saHostelFilterProvider.notifier).search(null);
                        },
                      ),
              ),
            ),
          ),
          SaChips(
            padding: const EdgeInsets.symmetric(horizontal: Space.md),
            options: [
              for (final f in _filters) (f, counts[f] == null ? f.label : '${f.label} ${count(counts[f]!)}'),
            ],
            selected: query.filter,
            onSelected: ref.read(saHostelFilterProvider.notifier).show,
          ),
          Expanded(
            child: SaPropertyList(
              filter: saHostelFilterProvider,
              card: (h) => SaHostelCard(hostel: h),
              onClear: _clear,
              empty: (_) => EmptyState(
                icon: ClayIcons.navProperty,
                title: 'No properties yet',
                body: 'Add the first owner and their property.',
                actionLabel: 'Add owner or property',
                onAction: _add,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One property: its name, who owns it, how many live there, its state and where its rent goes.
class SaHostelCard extends ConsumerWidget {
  const SaHostelCard({super.key, required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final h = hostel;
    final (state, tone) = h.stateChip;
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final routes = ref.watch(propertyRoutesProvider).value;
    final route = routes?.where((r) => r.hostelId == h.hostelId).firstOrNull?.route;
    return SaCard(
      padding: const EdgeInsets.all(Space.md),
      onTap: () => Navigator.of(context).push(SaHostelDetailScreen.route(h.hostelId)),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(h.hostelName, style: t.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: Space.hair),
                Text('${h.ownerName} · ${plural(h.activeStudents, 'tenant')}', style: t.textTheme.bodySmall),
                const SizedBox(height: Space.xs),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusChip(label: state, tone: tone),
                    Text(h.planLine, style: muted),
                  ],
                ),
                if (routes != null && !h.suspended) ...[
                  const SizedBox(height: Space.xxs),
                  Text(rentLine(route), style: muted),
                ],
              ],
            ),
          ),
          const SizedBox(width: Space.xs),
          Icon(Icons.chevron_right_rounded, size: IconSize.lg, color: t.colorScheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

String rentLine(RentRoute? route) => switch (route) {
  RentRoute.platform => 'Online rent: through Apnivaas',
  RentRoute.owner => 'Online rent: to the owner\'s Cashfree',
  RentRoute.own => 'Online rent: my own property',
  RentRoute.off || null => 'Online rent: off',
};
