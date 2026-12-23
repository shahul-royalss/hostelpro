/// Create your account — step 3 (docs/round3-spec.md R1).
///
/// The manual form on top (`signup_password`), then "or continue with" and the round provider
/// buttons. Facebook and Truecaller are drawn only when configured. Every refusal is the
/// server's own sentence. After sign-up the router takes over: consent, then onboarding.
///
/// No city or pincode (the owner asked them gone on 2026-10-31; the server takes both as
/// optional), and no autofill: the phone does not offer saved accounts on this form.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/google_id_token.dart';
import '../../core/auth/social_sign_in.dart';
import '../../core/router/routes.dart';
import '../../core/theme/tokens.dart';
import '../../shared/clay/clay.dart';
import '../auth/auth_scaffold.dart';
import '../auth/password_policy.dart';
import '../auth/social_buttons.dart';
import '../common/form_parts.dart';
import '../legal/legal_screen.dart';
import 'persona_store.dart';
import '../../data/models/workspace_category.dart';
import 'signup_widgets.dart';
import '../../core/i18n/i18n.dart';

enum _Busy { form, google, facebook, truecaller }

/// Email shape only; the server decides the rest.
bool looksLikeEmail(String raw) =>
    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(raw.trim());

class CreateAccountScreen extends ConsumerStatefulWidget {
  const CreateAccountScreen({super.key, this.category = WorkspaceCategory.pgHostel});
  final WorkspaceCategory category;

  @override
  ConsumerState<CreateAccountScreen> createState() => _CreateAccountScreenState();
}

class _CreateAccountScreenState extends ConsumerState<CreateAccountScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  _Busy? _busy;
  String? _error;
  Map<String, String> _serverErrors = const {};

  @override
  void initState() {
    super.initState();
    _password.addListener(_onPassword);
  }

  void _onPassword() => setState(() {});

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _server(String key) {
    final message = _serverErrors[key];
    return message == null ? null : context.tr(message);
  }

  Future<void> _submit(SignupPersona persona) async {
    if (_busy != null) return;
    setState(() => _serverErrors = const {});
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = _Busy.form;
      _error = null;
    });
    final personas = ref.read(pendingPersonaProvider.notifier);
    final attempt = await ref.read(authControllerProvider.notifier).signUpWithPassword(
          persona: persona,
          category: widget.category.wire,
          fullName: _name.text,
          phone: _phone.text,
          email: _email.text,
          password: _password.text,
        );
    if (attempt.signedIn) personas.clear();
    if (!mounted) return;
    setState(() {
      _busy = null;
      _serverErrors = attempt.fieldErrors;
      // A field error is shown under its field; the note carries every other refusal.
      _error = attempt.fieldErrors.isEmpty ? attempt.message : null;
    });
    if (attempt.fieldErrors.isNotEmpty) _form.currentState?.validate();
  }

  Future<void> _social(_Busy provider, SignupPersona persona) async {
    if (_busy != null) return;
    setState(() {
      _busy = provider;
      _error = null;
    });
    // Captured before the await: on success the router replaces this screen.
    final auth = ref.read(authControllerProvider.notifier);
    final personas = ref.read(pendingPersonaProvider.notifier);
    final attempt = switch (provider) {
      _Busy.facebook => await auth.continueWithFacebook(persona: persona, category: widget.category.wire),
      _Busy.truecaller => await auth.continueWithTruecaller(persona: persona, category: widget.category.wire),
      _ => await auth.continueWithGoogle(persona: persona, category: widget.category.wire),
    };
    if (attempt.signedIn) personas.clear();
    if (!mounted) return;
    setState(() {
      _busy = null;
      _error = attempt.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final persona = ref.watch(pendingPersonaProvider);
    final google = ref.watch(googleIdTokenSourceProvider);
    final facebook = ref.watch(facebookCredentialSourceProvider);
    final truecaller = ref.watch(truecallerCredentialSourceProvider);
    final busy = _busy != null;

    if (persona == null) {
      // Reached without a pick (a stale link, or the hint was cleared): the pick comes first.
      return SignupPage(
        onBack: () => context.go('$roleRoute?category=${widget.category.wire}'),
        children: [
          const SizedBox(height: Space.xl),
          const AuthHeading(
            title: 'Create your account',
            message: 'First, tell us who you are.',
          ),
          const SizedBox(height: Space.lg),
          BusyFilledButton(label: 'Choose who you are', onPressed: () => context.go('$roleRoute?category=${widget.category.wire}')),
        ],
      );
    }

    final role = widget.category.role(persona);
    final providers = <SocialCircleButton>[
      if (google.isAvailable)
        SocialCircleButton(
          provider: SocialProvider.google,
          busy: _busy == _Busy.google,
          onPressed: busy ? null : () => _social(_Busy.google, persona),
        ),
      if (facebook.isAvailable)
        SocialCircleButton(
          provider: SocialProvider.facebook,
          busy: _busy == _Busy.facebook,
          onPressed: busy ? null : () => _social(_Busy.facebook, persona),
        ),
      if (truecaller.isAvailable)
        SocialCircleButton(
          provider: SocialProvider.truecaller,
          busy: _busy == _Busy.truecaller,
          onPressed: busy ? null : () => _social(_Busy.truecaller, persona),
        ),
    ];
    Widget gap() => const SizedBox(height: Space.sm);

    return SignupPage(
      onBack: busy ? null : () => context.go('$roleRoute?category=${widget.category.wire}'),
      footer: const _Terms(),
      children: [
        const SizedBox(height: Space.md),
        const StepIndicator(step: 4),
        const SizedBox(height: Space.md),
        AuthHeading(
          title: 'Create your account',
          message: '${context.tr(widget.category.label)} · ${context.tr(role.title)}',
          icon: role.icon,
        ),
        if (persona == SignupPersona.staff) ...[
          const SizedBox(height: Space.sm),
          const InfoNote(message: 'Next, you find your workplace and ask the owner to add you.'),
        ],
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: busy ? null : () => context.go('$roleRoute?category=${widget.category.wire}'),
            child: Text(context.tr('Not you? Change')),
          ),
        ),
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const ValueKey('signup-name'),
                controller: _name,
                enabled: !busy,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                autofillHints: null,
                decoration: InputDecoration(labelText: context.tr('Full name')),
                validator: (v) {
                  final n = (v ?? '').trim().length;
                  return _server('fullName') ??
                      (n < 2 || n > 80
                          ? context.tr('Enter a name between 2 and 80 characters.')
                          : null);
                },
              ),
              gap(),
              TextFormField(
                key: const ValueKey('signup-phone'),
                controller: _phone,
                enabled: !busy,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                autofillHints: null,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))],
                decoration: InputDecoration(labelText: context.tr('Mobile number')),
                validator: (v) =>
                    _server('phone') ??
                    (looksLikeIndianMobile(v ?? '')
                        ? null
                        : context.tr('Enter a valid 10-digit mobile number.')),
              ),
              gap(),
              TextFormField(
                key: const ValueKey('signup-email'),
                controller: _email,
                enabled: !busy,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                autofillHints: null,
                decoration: InputDecoration(labelText: context.tr('Email')),
                validator: (v) =>
                    _server('email') ??
                    (looksLikeEmail(v ?? '') ? null : context.tr('Enter a valid email address')),
              ),
              gap(),
              TextFormField(
                key: const ValueKey('signup-password'),
                controller: _password,
                enabled: !busy,
                obscureText: _obscure,
                textInputAction: TextInputAction.next,
                autofillHints: null,
                decoration: InputDecoration(
                  labelText: context.tr('Password'),
                  suffixIcon: IconButton(
                    tooltip: context.tr(_obscure ? 'Show password' : 'Hide password'),
                    icon: Icon(
                        _obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                validator: (v) => _server('password') ?? validateNewPassword(v),
              ),
              if (_password.text.isNotEmpty) ...[
                const SizedBox(height: Space.xs),
                PasswordStrengthMeter(password: _password.text),
              ],
              gap(),
              TextFormField(
                key: const ValueKey('signup-confirm'),
                controller: _confirm,
                enabled: !busy,
                obscureText: _obscure,
                textInputAction: TextInputAction.done,
                autofillHints: null,
                decoration: InputDecoration(labelText: context.tr('Confirm password')),
                validator: (v) =>
                    v == _password.text ? null : context.tr("The two passwords don't match"),
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: Space.sm),
          FormNote(_error!),
        ],
        const SizedBox(height: Space.md),
        BusyFilledButton(
          label: 'Create account',
          busy: _busy == _Busy.form,
          onPressed: busy ? null : () => _submit(persona),
        ),
        if (providers.isNotEmpty) ...[
          const SizedBox(height: Space.lg),
          const OrDivider(),
          const SizedBox(height: Space.md),
          SocialButtonRow(buttons: providers),
        ],
        const SizedBox(height: Space.md),
        Center(
          child: TextButton(
            onPressed: busy ? null : () => context.go('/login'),
            child: Text(
              context.tr('I already have an account — Sign in'),
              textAlign: TextAlign.center,
              style: t.textTheme.labelLarge,
            ),
          ),
        ),
      ],
    );
  }
}

class _Terms extends StatelessWidget {
  const _Terms();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(context.tr('By continuing you agree to the'), style: muted, textAlign: TextAlign.center),
        TextButton(
          onPressed: () => openLegal(context, initial: 'terms'),
          child: Text(context.tr('Terms')),
        ),
        Text(context.tr('and'), style: muted),
        TextButton(
          onPressed: () => openLegal(context, initial: 'privacy'),
          child: Text(context.tr('Privacy Policy')),
        ),
      ],
    );
  }
}
