library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/models.dart';
import '../../data/models/workspace_category.dart';
import '../../shared/clay/clay.dart';
import 'data/sa_providers.dart';
import 'sa_hostel_detail_screen.dart';
import 'widgets/sa_property_list.dart';
import 'widgets/sa_ui.dart';

/// Money, Plans: the plan of every property. The card opens the property, where the plan is changed.
class SaPlansTab extends ConsumerWidget {
  const SaPlansTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(saPlanFilterProvider);
    final counts = ref.watch(saHostelCountsProvider).value ?? const {};
    final filter = ref.read(saPlanFilterProvider.notifier);
    return Column(
      children: [
        const SizedBox(height: Space.sm),
        SaChips(
          padding: const EdgeInsets.symmetric(horizontal: Space.md),
          options: [
            for (final (f, label) in const [
              (SaPropertyFilter.all, 'All'),
              (SaPropertyFilter.ended, 'Ended'),
              (SaPropertyFilter.ending, 'Ending soon'),
              (SaPropertyFilter.active, 'Active'),
            ])
              // The counts are for every type of property.
              (f, counts[f] == null || query.category != null ? label : '$label ${count(counts[f]!)}'),
          ],
          selected: query.filter,
          onSelected: filter.show,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.md),
          child: DropdownButton<String?>(
            value: query.category,
            isExpanded: true,
            underline: const SizedBox.shrink(),
            items: [
              const DropdownMenuItem(value: null, child: Text('All types of property')),
              for (final c in WorkspaceCategory.values) DropdownMenuItem(value: c.wire, child: Text(c.label)),
            ],
            onChanged: filter.category,
          ),
        ),
        Expanded(
          child: SaPropertyList(
            filter: saPlanFilterProvider,
            card: (h) => _PlanCard(hostel: h),
            empty: (_) => const EmptyState(
              icon: ClayIcons.memberCard,
              title: 'No plans yet',
              body: 'A plan starts when a property is added.',
            ),
          ),
        ),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.hostel});
  final SaHostelRow hostel;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final h = hostel;
    final (state, tone) = h.planChip;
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
                Text(
                  '${h.ownerName} · ${WorkspaceCategory.parse(h.workspaceCategory).label}',
                  style: t.textTheme.bodySmall,
                ),
                const SizedBox(height: Space.xs),
                Wrap(
                  spacing: Space.xs,
                  runSpacing: Space.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusChip(label: state, tone: tone),
                    Text(h.planLine, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ],
            ),
          ),
          if (h.subAmount != null) ...[
            const SizedBox(width: Space.xs),
            Text(h.subAmount == 0 ? 'Free' : money(h.subAmount!), style: t.textTheme.titleMedium),
          ],
          Icon(Icons.chevron_right_rounded, size: IconSize.lg, color: t.colorScheme.onSurfaceVariant),
        ],
      ),
    );
  }
}
