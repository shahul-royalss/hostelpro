/// Steps 2 and 3 of sign-up: what is it for, then who are you.
///
/// NOTHING IS CHOSEN FOR THE PERSON. Both steps used to open with the first card already picked,
/// so a tenant who tapped Continue without reading became an owner, and an account's role cannot
/// be changed afterwards. Continue waits for a tap; coming back shows what was picked.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/social_sign_in.dart';
import '../../core/i18n/i18n.dart';
import '../../core/router/routes.dart';
import '../../core/theme/tokens.dart';
import '../../data/models/workspace_category.dart';
import '../../shared/clay/clay.dart';
import '../auth/auth_scaffold.dart';
import '../common/form_parts.dart';
import 'persona_store.dart';
import 'signup_widgets.dart';

class CategoryPickerScreen extends StatefulWidget {
  const CategoryPickerScreen({super.key, this.initial});

  /// What was picked before, when this step is reached by going back.
  final WorkspaceCategory? initial;

  @override
  State<CategoryPickerScreen> createState() => _CategoryPickerState();
}

class _CategoryPickerState extends State<CategoryPickerScreen> {
  late WorkspaceCategory? _selected = widget.initial;

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return SignupPage(
      onBack: () => context.go('/login'),
      children: [
        const SizedBox(height: Space.md),
        const StepIndicator(step: 2),
        const SizedBox(height: Space.md),
        const AuthHeading(
          title: 'What will you use Apnivaas for?',
          message: 'Pick one to get started.',
        ),
        const SizedBox(height: Space.lg),
        for (final category in WorkspaceCategory.values) ...[
          _ChoiceCard(
            title: category.label,
            desc: category.description,
            art: category.icon,
            selected: selected == category,
            onTap: () => setState(() => _selected = category),
          ),
          const SizedBox(height: Space.sm),
        ],
        const SizedBox(height: Space.xs),
        BusyFilledButton(
          label: 'Continue',
          onPressed: selected == null
              ? null
              : () => context.go('$roleRoute?category=${selected.wire}'),
        ),
        const _HaveAccount(),
      ],
    );
  }
}

class RolePickerScreen extends ConsumerStatefulWidget {
  const RolePickerScreen({super.key, this.category = WorkspaceCategory.pgHostel});

  final WorkspaceCategory category;

  @override
  ConsumerState<RolePickerScreen> createState() => _RolePickerScreenState();
}

class _RolePickerScreenState extends ConsumerState<RolePickerScreen> {
  SignupPersona? _selected;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final picked = _selected ?? ref.watch(pendingPersonaProvider);
    return SignupPage(
      onBack: () => context.go('$startRoute?category=${category.wire}'),
      children: [
        const SizedBox(height: Space.md),
        const StepIndicator(step: 3),
        const SizedBox(height: Space.md),
        AuthHeading(title: "Who's using Apnivaas?", message: category.label),
        const SizedBox(height: Space.lg),
        for (final persona in const [
          SignupPersona.owner,
          SignupPersona.tenant,
          SignupPersona.staff,
        ]) ...[
          _ChoiceCard(
            title: category.role(persona).title,
            desc: category.role(persona).description,
            art: category.role(persona).icon,
            selected: picked == persona,
            onTap: () => setState(() => _selected = persona),
          ),
          const SizedBox(height: Space.sm),
        ],
        if (picked == SignupPersona.staff) ...[
          const InfoNote(message: 'Already have a login from your owner? Sign in instead.'),
          const SizedBox(height: Space.sm),
        ],
        const SizedBox(height: Space.xs),
        BusyFilledButton(
          label: 'Continue',
          onPressed: picked == null
              ? null
              : () {
                  ref.read(pendingPersonaProvider.notifier).pick(picked);
                  context.go('$createAccountRoute?category=${category.wire}');
                },
        ),
        const _HaveAccount(),
      ],
    );
  }
}

class _HaveAccount extends StatelessWidget {
  const _HaveAccount();

  @override
  Widget build(BuildContext context) => Center(
        child: TextButton(
          onPressed: () => context.go('/login'),
          child: Text(
            context.tr('I already have an account — Sign in'),
            textAlign: TextAlign.center,
          ),
        ),
      );
}

/// One choice: art on the left, words in the middle, a radio on the right. Announced as a
/// selectable button so a screen reader hears "Owner, I run a PG or hostel, selected".
///
/// FOUR CARDS AND CONTINUE FIT A 360×800 PHONE at normal text: the art is a list tile's size,
/// and the card grows with the words instead of holding a fixed height.
class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.title,
    required this.desc,
    required this.art,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String desc;
  final String art;
  final bool selected;
  final VoidCallback onTap;

  static const _art = 60.0;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final scheme = t.colorScheme;
    final dark = t.brightness == Brightness.dark;
    final ring = selected ? scheme.primary : scheme.outlineVariant;
    final fill = selected
        ? (dark ? ApnivaasColors.darkSelected : ApnivaasColors.selectedSurface)
        : scheme.surfaceContainerLowest;
    return Semantics(
      button: true,
      selected: selected,
      label: '${context.tr(title)}, ${context.tr(desc)}',
      onTap: onTap,
      excludeSemantics: true,
      child: PressScale(
        child: Material(
          color: fill,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Radii.surface),
            side: BorderSide(color: ring, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(Space.sm),
              child: Row(
                children: [
                  ClayIcon(art, size: _art),
                  const SizedBox(width: Space.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(context.tr(title), style: t.textTheme.titleMedium),
                        const SizedBox(height: Space.xxs),
                        Text(
                          context.tr(desc),
                          style: t.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: Space.xs),
                  Icon(
                    selected ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: selected ? scheme.primary : scheme.outline,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
