library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models/models.dart';
import '../../../data/providers.dart';
import '../../owner/owner_format.dart' show firstName, greetingFor;
import '../../../shared/clay/clay.dart';
import '../../auth/verify_email_screen.dart';
import '../../common/refresh.dart';
import '../../common/staff_hostel_switcher.dart';
import '../../common/staff_notices.dart' show NoticesRow;
import '../../shell/staff_profile_sheet.dart';
import '../../warden/notices/warden_notices_screen.dart';
import '../../../core/auth/session.dart' show UserRole;
import '../../../shared/person_avatar.dart';
import '../data/manager_models.dart';
import '../data/manager_providers.dart';
import '../tasks/task_sheet.dart';
import '../widgets/manager_ui.dart';
import '../widgets/paged_list.dart';
import '../../common/refresh_all.dart';

/// HOME: the jobs the owner gave this manager, late ones first, and the newest notice. Money and
/// the menu are tabs, so nothing of them is here.
///
/// EVERY COUNT IS COUNTED BY POSTGRES (TaskLoad), never `page.items.length`, which would read "20"
/// for a manager with sixty jobs waiting.
class ManagerHomeScreen extends ConsumerWidget {
  const ManagerHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = ref.watch(sessionProvider)?.fullName.trim() ?? '';
    final hostelId = ref.watch(currentHostelIdProvider);

    if (hostelId == null) {
      return Column(
        children: [
          _HomeHeader(name: name),
          const Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(Space.md),
              child: EmptyState(
                icon: ClayIcons.navProperty,
                title: 'No hostel on this account',
                body: 'Ask the owner to give you access to a PG. Until then there is nothing to '
                    'show.',
              ),
            ),
          ),
        ],
      );
    }

    final filter = ref.watch(taskFilterProvider);
    final query = TaskQuery(hostelId: hostelId, status: filter.status, openOnly: filter.openOnly);
    final load = _loadLine(ref.watch(taskLoadProvider(hostelId)));

    return Column(
      children: [
        _HomeHeader(name: name, hostelId: hostelId),
        Expanded(
          child: PagedList<Task>(
            value: ref.watch(tasksProvider(query)),
            onRefresh: () {
              refreshEverything(ref);
              ref.invalidate(hostelProvider(hostelId));
              ref.invalidate(taskLoadProvider(hostelId));
              ref.invalidate(tasksProvider);
              ref.invalidate(myStaffHostelsProvider);
              return settleRefresh(context, () => ref.read(tasksProvider(query).future));
            },
            onLoadMore: () => ref.read(tasksProvider(query).notifier).loadMore(),
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const VerifyEmailBanner(),
                StaffHostelBar(hostelId: hostelId),
                _HostelStatus(hostelId: hostelId, hostel: ref.watch(hostelProvider(hostelId))),
                ListGroup(
                  children: [
                    NoticesRow(
                      hostelId: hostelId,
                      onTap: () => Navigator.of(context)
                          .push(WardenNoticesScreen.route(hostelId, viewerRole: UserRole.manager)),
                    ),
                  ],
                ),
                const SizedBox(height: Space.xl),
                const SectionHeader(title: 'Your tasks', size: SectionHeaderSize.card),
                if (load != null)
                  Text(load, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: Space.sm),
                const _Filters(),
              ],
            ),
            centreEmpty: false,
            empty: EmptyState(
              compact: true,
              icon: filter == TaskFilter.needsAction ? ClayIcons.success : ClayIcons.tasks,
              title: switch (filter) {
                TaskFilter.needsAction => 'Nothing waiting on you',
                TaskFilter.done => 'Nothing finished yet',
                _ => 'No ${filter.label.toLowerCase()} jobs',
              },
              body: filter == TaskFilter.needsAction
                  ? 'New jobs arrive here when the owner assigns one.'
                  : 'Try another filter to see the rest of your jobs.',
            ),
            itemBuilder: (context, task) => TaskLine(
              task: task,
              onTap: () => showTaskSheet(context, task: task),
            ),
          ),
        ),
      ],
    );
  }
}

/// The forest header: the greeting over the PG's name, as on every role's home, and the account
/// at the leading edge.
class _HomeHeader extends ConsumerWidget {
  const _HomeHeader({required this.name, this.hostelId});

  final String name;
  final String? hostelId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = hostelId;
    final pg = id == null ? null : ref.watch(hostelProvider(id)).value?.name;
    return AppHeader(
      greeting: '${greetingFor(DateTime.now())}, ${firstName(name)}',
      title: pg ?? 'Apnivaas',
      // Profile, "Change photo", two-factor, Switch PG, change password and sign out.
      leading: MyHeaderAvatar(onTap: () => showStaffProfile(context)),
    );
  }
}

/// Whether this hostel can be written to — INCLUDING WHEN WE DO NOT KNOW.
///
/// THE MOST IMPORTANT WIDGET ON THIS SCREEN, and it used to be the quietest. It was written as
/// `if (hostel != null && hostel.status != active)` over `hostelProvider(id).value`. That null
/// is three different facts: the read is still in flight, the read FAILED, or the row came
/// back empty because RLS hid it. All three drew nothing at all — an ordinary screen, on a
/// suspended or lapsed hostel, with the manager finding out only when a save was refused an
/// hour later. A safety message that fails silently is worse than no safety message, because
/// its absence is read as an all-clear.
///
/// So the read's own outcome is now on the screen. Five faces, and only one of them is blank:
///   · loaded, active            — nothing. The all-clear, and the only honest way to earn it.
///   · loaded, suspended/lapsed  — the warning, in the same words as before.
///   · loaded, no row            — plain, unalarming: the row is not visible to this account.
///   · failed                    — says the check itself did not happen, and offers the retry.
///   · still loading             — says it is checking, so the blank is not mistaken for a pass.
///
/// hostels.status is kept in step with the subscription by app.subscription_state and the
/// nightly sweep, so the loaded case repeats the same flag every write is checked against.
/// This widget decides nothing; the refusal is the server's (app.hostel_writable, 42501).
class _HostelStatus extends ConsumerWidget {
  const _HostelStatus({required this.hostelId, required this.hostel});

  final String hostelId;
  final AsyncValue<Hostel?> hostel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strip = _strip(ref);
    if (strip == null) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(bottom: Space.md), child: strip);
  }

  /// hasValue before hasError, as AsyncSection does it: a refresh that fails must not replace a
  /// status we already know with "could not check".
  Widget? _strip(WidgetRef ref) {
    if (hostel.hasValue) {
      final row = hostel.requireValue;
      if (row == null) {
        // The select returned nothing. Not "no hostels exist" — this manager's own row was not
        // handed back, which is either an assignment that has been removed or a policy that no
        // longer matches. Plain wording, no alarm colour: there is nothing here for the manager
        // to fix, and it must still never be silent.
        return const NoticeStrip(
          icon: Icons.help_outline_rounded,
          tone: ApnivaasColors.info,
          title: 'This hostel is not visible to your account',
          detail: 'Its details did not come back, so this screen cannot tell you whether new '
              'entries will be accepted. Ask the owner to check your assignment.',
        );
      }
      if (row.status == HostelStatus.active) return null;
      return NoticeStrip(
        icon: Icons.lock_clock_rounded,
        tone: ApnivaasColors.warning,
        title: 'This hostel is read-only',
        detail: row.status == HostelStatus.suspended
            ? 'The hostel is suspended. Expenses, menu changes and task updates will be '
                'refused until the owner sorts it out.'
            : 'The subscription has lapsed. You can still read everything; new entries will '
                'be refused until the owner renews.',
      );
    }

    if (hostel.hasError) {
      final failure = AppFailure.from(hostel.error!);
      return NoticeStrip(
        icon: Icons.error_outline_rounded,
        tone: ApnivaasColors.error,
        title: 'Could not check whether this hostel is read-only',
        detail: '${failure.message} Until it loads, treat a refused save as possible — the '
            'hostel may be suspended or its subscription may have lapsed.',
        action: failure.isRetryable ? () => ref.invalidate(hostelProvider(hostelId)) : null,
      );
    }

    return const NoticeStrip(
      busy: true,
      icon: Icons.lock_clock_rounded,
      tone: ApnivaasColors.info,
      title: 'Checking this hostel',
      detail: 'Confirming that new entries will be accepted.',
    );
  }
}

/// The counts under the title — and what they say when there are none to give.
///
/// This is the third place taskLoadProvider is read, and it threw its error away like the
/// other two: `.value` is null while counting AND when the count failed, so a header that
/// could not be produced looked exactly like a header that was still coming. The list below
/// draws its own failure, but the list and the count are different reads: the page can arrive
/// while the two HEAD requests behind the count do not.
///
/// Null is still "counting" — an absent subtitle for a moment is honest, and there is nowhere
/// quieter to put it. "Job count unavailable" is a fourth string that no successful read can
/// produce, so it cannot be confused with "Nothing open". The retry is pull-to-refresh on the
/// list below, which invalidates taskLoadProvider along with the page.
String? _loadLine(AsyncValue<TaskLoad> load) {
  // hasValue first: a failed refresh must not blank a count already on screen.
  if (load.hasValue) {
    final l = load.requireValue;
    if (l.isClear) return 'Nothing open';
    return '${plural(l.open, 'job', 'jobs')} open'
        '${l.overdue > 0 ? ' · ${l.overdue} late' : ''}';
  }
  if (load.hasError) return 'Job count unavailable — pull down to try again';
  return null;
}

class _Filters extends ConsumerWidget {
  const _Filters();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(taskFilterProvider);
    final notifier = ref.read(taskFilterProvider.notifier);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xs),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final f in TaskFilter.values) ...[
              if (f != TaskFilter.values.first) const SizedBox(width: Space.xs),
              ToggleChip(
                label: f.label,
                selected: selected == f,
                onSelected: (_) => notifier.set(f),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
