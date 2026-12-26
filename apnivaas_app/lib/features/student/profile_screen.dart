library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../signup/tenant/find_pg_screen.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/router/router.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../data/models/models.dart';
import '../../data/providers.dart';
import '../../shared/clay/clay.dart';
import '../legal/account_deletion.dart';
import '../onboarding/language_screen.dart' show LanguageRow;
import '../settings/security_screen.dart';
import '../shell/change_photo.dart';
import '../../shared/person_avatar.dart';
import '../../data/models/stay.dart';
import '../../data/models/pg_profile.dart' show MyReview;
import '../../data/repositories/pg_profile_repository.dart' show myReviewProvider;
import '../../data/repositories/stay_repository.dart';
import 'pg/review_screen.dart';
import 'stay_screens.dart';
import 'student_providers.dart';
import 'widgets/common.dart';
import 'widgets/format.dart';

/// The person: who they are, their stay, and the app's settings. Rent, complaints and notices are
/// tabs; the room is on Home.
///
/// READS
///   public.students          — own row, via `myStudentProvider`.
class StudentProfileScreen extends StatelessWidget {
  const StudentProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ResidentBuilder(builder: (context, ref, me) => _Profile(me: me));
  }
}

class _Profile extends ConsumerWidget {
  const _Profile({required this.me});
  final Student me;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context);
    final category = ref.watch(workspaceProvider);
    final review = ref.watch(myReviewProvider).value;
    // Asked for once somebody has lived here a week: stars from the first evening help nobody.
    final settled = DateTime.now().difference(me.dateOfJoining).inDays >= 7;

    return RefreshIndicator(
      onRefresh: () {
        refreshStudentData(ref);
        return awaitStudentRefresh(context, ref);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.xxxl),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          _Identity(me: me),

          const SizedBox(height: Space.xl),
          const SectionHeader(title: 'My details'),
          const SizedBox(height: Space.sm),
          OutlineCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xxs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, fact) in <(String, String?)>[
                  ('Email', me.email),
                  ('Joined', dayLabel(me.dateOfJoining)),
                  ('Agreed rent', '${rupees(me.monthlyFee)} per month'),
                  if (category.isPg) ...[
                    ('Guardian', me.guardianName),
                    ('Guardian phone', me.guardianPhone),
                  ],
                  ('Address', me.permanentAddress),
                  ('ID proof', me.idProofType),
                ].indexed) ...[
                  if (i > 0) Divider(height: Strokes.hairline, color: t.dividerTheme.color),
                  DetailRow(label: fact.$1, value: fact.$2),
                ],
              ],
            ),
          ),

          const SizedBox(height: Space.xl),
          // Round 3: the stay from check-in (R2) and the check-out request (R6).
          const SectionHeader(title: 'Your stay'),
          const SizedBox(height: Space.sm),
          ListGroup(
            children: [
              _AccountRow(
                art: ClayIcons.calendar,
                label: 'Timeline',
                caption: 'Rent, payments and requests, from your first day.',
                onTap: () => Navigator.of(context).push(TimelineScreen.route()),
              ),
              _AccountRow(
                art: ClayIcons.moveOut,
                label: category.isPg ? 'Request check-out' : 'Request to leave',
                caption: _checkoutCaption(ref.watch(myCheckoutRequestProvider).value),
                onTap: () => Navigator.of(context).push(CheckoutScreen.route()),
              ),
              // The page of the place itself is one tap further, on the review screen.
              if (settled || review != null)
                _AccountRow(
                  art: ClayIcons.reviews,
                  label: category.isPg ? 'Rate your PG' : 'Leave a review',
                  caption: _reviewCaption(review),
                  onTap: () => Navigator.of(context).push(ReviewScreen.route(me.hostelId)),
                ),
              // Round 6: other places too — to look at; moving needs a check-out first.
              _AccountRow(
                art: ClayIcons.gate,
                label: category.browseLabel,
                caption: 'Photos, reviews and the map. Only to look, while you are here.',
                onTap: () => Navigator.of(context).push(FindPgScreen.browseRoute()),
              ),
            ],
          ),

          const SizedBox(height: Space.xl),
          const SectionHeader(title: 'Settings'),
          const SizedBox(height: Space.sm),
          ListGroup(
            children: [
              // Round 5: the app's language.
              const LanguageRow(),
              _AccountRow(
                art: ClayIcons.security,
                label: 'Change password',
                caption: 'Confirm it is you, then choose a new one.',
                // A go_router push, not Navigator.pushNamed: the app's routes live in GoRouter,
                // which gives the Navigator no onGenerateRoute, so a named push found nothing
                // and threw. Pushed, the form has this screen to go back to.
                onTap: () => context.push(changePasswordRoute),
              ),
              _AccountRow(
                art: ClayIcons.kyc,
                label: 'Security',
                caption: 'App lock and two-factor authentication.',
                onTap: () => openSecurity(context),
              ),
              // Google Play requires an in-app path to request account deletion; see
              // features/legal/account_deletion.dart for why it files a request.
              _AccountRow(
                art: ClayIcons.agreement,
                label: 'Delete my account and data',
                caption: 'Ask your hostel to erase your account and personal details.',
                danger: true,
                onTap: () => openAccountDeletion(context),
              ),
              _AccountRow(
                art: ClayIcons.moveOut,
                label: 'Sign out',
                caption: 'You will need your password to get back in.',
                onTap: () => ref.read(authControllerProvider.notifier).signOut(),
              ),
            ],
          ),

          const SizedBox(height: Space.lg),
          InfoNote(
            icon: Icons.lock_outline_rounded,
            message: category.isPg
                ? 'Only you, your warden and the hostel owner can see your details. '
                    'Other residents see your name, phone number and bed — nothing else.'
                : 'Only you and the people who run it can see your details.',
          ),
        ],
      ),
    );
  }
}

String _reviewCaption(MyReview? r) => r == null
    ? 'Stars and a few words, to help the next person choose.'
    : 'You gave ${r.rating == 1 ? '1 star' : '${r.rating} stars'} · tap to update';

String _checkoutCaption(CheckoutRequest? r) => switch (r?.status) {
      CheckoutStatus.pending => 'Requested for ${dayLabel(r!.preferredDate)} · waiting for the warden',
      CheckoutStatus.accepted => 'Accepted · ${dayLabel(r!.checkoutDate ?? r.preferredDate)}',
      _ => 'Say when you plan to leave, and get the answer here.',
    };

/// The name at the top, with the one status that changes how a resident is treated.
class _Identity extends StatelessWidget {
  const _Identity({required this.me});
  final Student me;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return OutlineCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // The account's own photo (users.avatar_path, signed for 60 seconds), initials until it
          // loads or when there is none — the same disc the roommates below are drawn with.
          MyAvatar(name: me.fullName, size: ClaySize.tile),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  me.fullName,
                  style: context.textRoles.tileTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: Space.hair),
                Text(
                  'Tenant · ${me.phone}',
                  style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
                ),
                if (me.status != StudentStatus.active) ...[
                  const SizedBox(height: Space.xs),
                  StatusPill(label: me.status.label, tone: ApnivaasColors.warning),
                ],
                const ChangePhotoButton(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One row of the settings and stay lists: clay art, a label and what it does.
class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.art,
    required this.label,
    required this.caption,
    required this.onTap,
    this.danger = false,
  });

  final String art;
  final String label;
  final String caption;
  final VoidCallback onTap;

  /// Deleting the account is the one action here that cannot be taken back; its label takes
  /// the error ink the rest of the app uses for an action with that kind of consequence.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final row = ListRow(icon: art, title: label, subtitle: caption, onTap: onTap);
    if (!danger) return row;
    final t = Theme.of(context);
    return Theme(
      data: t.copyWith(
        textTheme: t.textTheme.copyWith(
          titleMedium: t.textTheme.titleMedium?.copyWith(color: context.tones.error),
        ),
      ),
      child: row,
    );
  }
}
