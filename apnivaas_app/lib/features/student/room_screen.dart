/// The resident's room: its number, their bed and who shares it. Opened from Home.
///
/// WHAT A RESIDENT MAY SEE ABOUT ANOTHER RESIDENT IS THREE FIELDS. `st_my_roommates()` returns
/// name, phone and bed number, and that is the entire permitted set (Hard rule §4.8). Never add a
/// "see profile" tap here: the RLS policy would refuse what it promised.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/tokens.dart';
import '../../data/models/models.dart';
import '../../data/providers.dart';
import '../../shared/clay/clay.dart';
import 'student_providers.dart';
import 'widgets/common.dart';
import 'widgets/rent.dart';

class StudentRoomScreen extends ConsumerWidget {
  const StudentRoomScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RefreshIndicator(
      onRefresh: () {
        refreshStudentData(ref);
        return awaitStudentRefresh(context, ref);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.xxxl),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          AsyncSection<FeeLedgerRow?>(
            value: ref.watch(myRentThisMonthProvider),
            onRetry: () => ref.invalidate(myRentThisMonthProvider),
            builder: (row) => RoomBedCard(
              roomNumber: row?.roomNumber,
              bedNumber: row?.bedNumber,
              hero: true,
              category: ref.watch(workspaceProvider),
            ),
          ),
          const SizedBox(height: Space.xl),
          AsyncSection<List<Roommate>>(
            value: ref.watch(roommatesProvider),
            onRetry: () => ref.invalidate(roommatesProvider),
            loading: const SkeletonCard(lines: 2),
            builder: (mates) => _Roommates(mates: mates),
          ),
        ],
      ),
    );
  }
}

class _Roommates extends StatelessWidget {
  const _Roommates({required this.mates});
  final List<Roommate> mates;

  @override
  Widget build(BuildContext context) {
    if (mates.isEmpty) {
      // Neither good nor bad news — a room to yourself is fine — so it is said plainly, at the
      // compact size: the room card above already heads this section.
      return const EmptyNote(
        clay: ClayIcons.navPeople,
        icon: Icons.person_outline_rounded,
        title: 'No roommates listed',
        message: 'Either you have the room to yourself, or you have not been placed in one yet.',
        compact: true,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Sharing with you', size: SectionHeaderSize.form),
        const SizedBox(height: Space.xs),
        ListGroup(children: [for (final mate in mates) _RoommateRow(mate: mate)]),
      ],
    );
  }
}

class _RoommateRow extends StatelessWidget {
  const _RoommateRow({required this.mate});
  final Roommate mate;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.colorScheme.onSurfaceVariant;
    // A list row's anatomy, built by hand for one reason: the phone number stays SELECTABLE, so
    // a resident can copy a roommate's number instead of retyping it. Three fields is the
    // entire permitted set for one resident looking at another (§4.8) — no tap and no chevron,
    // because there is nothing further to open.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: ListRow.minHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.sm),
        child: Row(
          children: [
            InitialsDisc(name: mate.fullName),
            const SizedBox(width: Space.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    mate.fullName,
                    style: t.textTheme.titleMedium,
                    // Two lines once text is large, as a list row's title does.
                    maxLines: MediaQuery.textScalerOf(context).scale(1) >= 1.3 ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: Space.hair),
                  SelectionArea(
                    child: Text(mate.phone, style: t.textTheme.bodySmall?.copyWith(color: muted)),
                  ),
                ],
              ),
            ),
            if (mate.bedNumber != null) ...[
              const SizedBox(width: Space.xs),
              Text('Bed ${mate.bedNumber}', style: t.textTheme.titleSmall?.copyWith(color: muted)),
            ],
          ],
        ),
      ),
    );
  }
}
