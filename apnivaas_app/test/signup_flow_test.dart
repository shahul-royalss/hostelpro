// SELF SIGN-UP AND ONBOARDING (1.3.0) — docs/self-signup-api.md, docs/self-signup-onboarding-spec.md.
//
// Every widget here is pumped on a 360 x 640 dp phone at text scale 1.4, so an overflow anywhere
// in the round fails the test that drew it. No network: the server is a fake SignupApi and the
// auth controller is a stub that records what it was asked.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile/core/auth/auth_controller.dart';
import 'package:mobile/core/auth/auth_endpoint.dart';
import 'package:mobile/core/auth/google_id_token.dart';
import 'package:mobile/core/auth/session.dart';
import 'package:mobile/core/auth/social_sign_in.dart';
import 'package:mobile/core/i18n/i18n.dart';
import 'package:mobile/core/router/routes.dart';
import 'package:mobile/core/theme/theme.dart';
import 'package:mobile/data/device/signup_device.dart';
import 'package:mobile/data/media/avatar_image.dart';
import 'package:mobile/data/media/jpeg_encoder.dart';
import 'package:mobile/data/models/models.dart' show Hostel;
import 'package:mobile/data/models/signup.dart';
import 'package:mobile/data/models/workspace_category.dart';
import 'package:mobile/data/repositories/signup_repository.dart';
import 'package:mobile/features/auth/login_screen.dart';
import 'package:mobile/features/auth/social_buttons.dart';
import 'package:mobile/features/owner/owner_providers.dart';
import 'package:mobile/features/signup/create_account_screen.dart';
import 'package:mobile/features/signup/owner/book_demo_screen.dart';
import 'package:mobile/features/signup/persona_store.dart';
import 'package:mobile/features/signup/role_picker_screen.dart';
import 'package:mobile/features/signup/signup_gate.dart';
import 'package:mobile/features/signup/tenant/tenant_details_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ── fakes ─────────────────────────────────────────────────────────────────────────────────────

class _StubAuth extends AuthController {
  _StubAuth({this.phase = const AuthSignedOut(), this.googleAttempt = const SocialAttempt(null)});

  final AuthPhase phase;
  SocialAttempt googleAttempt;
  final personas = <SignupPersona?>[];
  int reloads = 0;

  @override
  Future<AuthPhase> build() async => phase;

  @override
  Future<SocialAttempt> continueWithGoogle({bool quietly = false, SignupPersona? persona, String? category}) async {
    if (quietly) return const SocialAttempt(null);
    personas.add(persona);
    return googleAttempt;
  }

  @override
  Future<void> reload() async => reloads++;

  @override
  Future<void> signOut() async {}
}

class _Google implements GoogleIdTokenSource {
  @override
  bool get isAvailable => true;
  @override
  Future<GoogleTokenOutcome> request() async => const GoogleTokenCancelled();
  @override
  Future<GoogleTokenOutcome> requestQuietly() async => const GoogleTokenCancelled();
  @override
  Future<void> forget() async {}
}

class _Visible implements SocialCredentialSource {
  @override
  bool get isAvailable => true;
  @override
  Future<SocialCredentialOutcome> request() async => const SocialCredentialCancelled();
}

class _FakeApi implements SignupApi {
  JoinRequest? join;
  List<HostelHit> hits = const [];
  final calls = <String>[];
  Map<String, Object?> lastHostel = const {};
  Object? refuseCreate;

  @override
  Future<MyProfile> myProfile() async => const MyProfile();

  @override
  Future<void> updateProfile({
    String? fullName,
    String? phone,
    String? gender,
    DateTime? dateOfBirth,
    String? emergencyName,
    String? emergencyPhone,
  }) async =>
      calls.add('updateProfile:$fullName:$phone');

  @override
  Future<String> uploadAvatar(Uint8List squareJpeg) async {
    calls.add('uploadAvatar:${squareJpeg.length}');
    return 'u/avatar/x.jpg';
  }

  @override
  Future<void> addDocument({required String kind, required Uint8List bytes}) async =>
      calls.add('addDocument:$kind');

  @override
  Future<FirstHostel> createFirstHostel({
    required String name,
    required String propertyType,
    required String genderPolicy,
    required String address,
    required String locality,
    required String city,
    required String pincode,
    required int floors,
    required int rooms,
    required int bedsPerRoom,
    double? latitude,
    double? longitude,
  }) async {
    calls.add('createFirstHostel');
    if (refuseCreate != null) throw refuseCreate!;
    lastHostel = {
      'name': name,
      'type': propertyType,
      'gender': genderPolicy,
      'pincode': pincode,
      'rooms': rooms,
      'lat': latitude,
    };
    return FirstHostel(hostelId: 'h-1', name: name, trialEnd: DateTime(2026, 11, 24));
  }

  @override
  Future<void> bookDemo({
    required String name,
    required String phone,
    required String pgName,
    required String city,
    required String bedBand,
    required DateTime slotKolkata,
  }) async =>
      calls.add('bookDemo');

  @override
  Future<List<HostelHit>> nearbyHostels(double lat, double lng) async {
    calls.add('nearby:$lat,$lng');
    return hits;
  }

  @override
  Future<List<HostelHit>> searchHostels(String query) async {
    calls.add('search:$query');
    return hits;
  }

  List<HostelHit> browse = const [];

  @override
  Future<List<HostelHit>> browseHostels() async {
    calls.add('browse');
    return browse;
  }

  @override
  Future<void> requestJoin(String hostelId, {String? message}) async {
    lastMessage = message;
    calls.add('requestJoin:$hostelId');
  }

  String? lastMessage;

  @override
  Future<void> cancelJoinRequest() async => calls.add('cancel');

  @override
  Future<JoinRequest?> myJoinRequest() async {
    calls.add('myJoinRequest');
    return join;
  }
}

class _Locator implements CoarseLocator {
  @override
  Future<LocationOutcome> locate({required ExplainFirst explain}) async =>
      const LocationFix(12.97, 77.59);
}

// ── harness ───────────────────────────────────────────────────────────────────────────────────

const _tenant = ApnivaasSession(
  userId: 'u-1',
  role: UserRole.student,
  fullName: 'Test Tenant',
  status: 'active',
  mustChangePassword: false,
  phone: '9876543210',
);

const _owner = ApnivaasSession(
  userId: 'u-2',
  role: UserRole.owner,
  fullName: 'Test Owner',
  status: 'active',
  mustChangePassword: false,
  phone: '9876543210',
);

/// A 360 x 640 dp phone at text scale 1.4, unless the test asks for a smaller one.
Future<void> _pump(
  WidgetTester tester, {
  required List<Override> overrides,
  required Map<String, Widget> routes,
  String initial = '/',
  double width = 360,
  double scale = 1.4,
  AppLanguage language = AppLanguage.english,
}) async {
  tester.view.physicalSize = Size(width * 3, 1920);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: initial,
    routes: [
      for (final e in routes.entries) GoRoute(path: e.key, builder: (_, _) => e.value),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp.router(
        theme: ApnivaasTheme.light(),
        routerConfig: router,
        locale: language.locale,
        supportedLocales: supportedAppLocales,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// The page's main button, by its label.
FilledButton _button(WidgetTester tester, String label) => tester.widget<FilledButton>(
      find.ancestor(of: find.text(label), matching: find.byType(FilledButton)).last,
    );

/// Somebody who signed up for [category].
ApnivaasSession _person(WorkspaceCategory category, UserRole role) => ApnivaasSession(
      userId: 'u-9',
      role: role,
      fullName: 'Test Person',
      status: 'active',
      mustChangePassword: false,
      phone: '9876543210',
      workspaceCategory: category.wire,
    );

/// A round provider button, by its screen-reader label.
Finder _social(String label) =>
    find.byWidgetPredicate((w) => w is SocialCircleButton && w.label == label);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  // Typing scrolls its own field into view, over the next few frames. Let that finish first, or
  // it pulls the page away from under the tap.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  // Centred, not just "visible": a control scrolled flush to the top edge can sit under the
  // page's own padding and miss the tap.
  final context = tester.element(finder);
  if (Scrollable.maybeOf(context) != null) {
    await Scrollable.ensureVisible(context, alignment: 0.5);
  }
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  for (final category in WorkspaceCategory.values) {
    testWidgets('signup shows the roles for ${category.label}', (tester) async {
      await _pump(tester, initial: startRoute, overrides: [
        personaStorageProvider.overrideWithValue(MemoryPersonaStorage()),
      ], routes: {
        startRoute: const CategoryPickerScreen(),
        roleRoute: Builder(builder: (context) => RolePickerScreen(category:
          WorkspaceCategory.parse(GoRouterState.of(context).uri.queryParameters['category']))),
      });
      expect(find.text('Step 2 of 5'), findsOneWidget);
      // Nothing is picked for anybody: what an account is cannot be changed later.
      expect(_button(tester, 'Continue').onPressed, isNull);
      await _tap(tester, find.text(category.label));
      await _tap(tester, find.text('Continue'));
      expect(find.text('Step 3 of 5'), findsOneWidget);
      expect(_button(tester, 'Continue').onPressed, isNull);
      for (final role in SignupPersona.values) {
        expect(find.text(category.role(role).title), findsWidgets);
        expect(find.text(category.role(role).description), findsOneWidget);
      }
      await _tap(tester, find.text(category.payer.description));
      expect(_button(tester, 'Continue').onPressed, isNotNull);
    });
  }

  // ═══ wire formats ══════════════════════════════════════════════════════════════════════════
  group('mobile-auth bodies and refusals (docs/self-signup-api.md §1)', () {
    late List<Map<String, Object?>> sent;
    MobileAuthEndpoint endpoint(Object answer) => MobileAuthEndpoint((name, {body}) async {
          sent.add(Map<String, Object?>.from(body! as Map));
          if (answer is FunctionException) throw answer;
          return answer as FunctionResponse;
        });
    setUp(() => sent = []);

    test('Google carries the persona only when one is given', () async {
      await endpoint(const FunctionsHttpException(status: 400))
          .signInWithGoogle(idToken: 't' * 30, nonce: 'n' * 20, persona: 'owner');
      expect(sent.single['persona'], 'owner');
    });

    test('Facebook and Truecaller send exactly the contract fields', () async {
      await endpoint(const FunctionsHttpException(status: 400))
          .signInWithFacebook(accessToken: 'fb-token');
      await endpoint(const FunctionsHttpException(status: 400))
          .signInWithTruecaller(code: 'abc', codeVerifier: 'v' * 43, persona: 'tenant');
      expect(sent[0], {'action': 'facebook', 'accessToken': 'fb-token'});
      expect(sent[1], {
        'action': 'truecaller',
        'code': 'abc',
        'codeVerifier': 'v' * 43,
        'persona': 'tenant',
      });
    });

    test('a refusal keeps its sentence AND its machine code', () async {
      final verdict = await endpoint(const FunctionsHttpException(status: 409, details: {
        'ok': false,
        'error': 'An account already uses this number — sign in with your password',
        'code': 'phone_in_use',
      })).signInWithTruecaller(code: 'abc', codeVerifier: 'v' * 43);
      expect((verdict as AuthRejected).code, 'phone_in_use');
      expect(verdict.message, 'An account already uses this number — sign in with your password');
    });

    test('not configured is an outage with a code, in the contract words', () async {
      final verdict = await endpoint(const FunctionsHttpException(status: 503, details: {
        'ok': false,
        'error': 'Facebook sign-in is not set up yet',
        'code': 'not_configured',
      })).signInWithFacebook(accessToken: 'x');
      expect((verdict as AuthUnavailable).code, MobileAuthEndpoint.codeNotConfigured);
    });
  });

  group('small rules', () {
    test('a synthetic provider address can never receive mail', () {
      expect(isReachableLoginAddress('fb-123@identity.apnivaas.invalid'), isFalse);
      expect(isReachableLoginAddress('tc-9@IDENTITY.apnivaas.invalid'), isFalse);
      expect(isReachableLoginAddress('owner@gmail.com'), isTrue);
    });

    test('storage keys are lowercase UUID v4', () {
      final id = randomUuidV4();
      expect(id, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(randomUuidV4(), isNot(id));
    });

    test('a document is typed by its bytes, never by its name', () {
      expect(documentTypeOf(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]))?.ext, 'jpg');
      expect(documentTypeOf(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 0]))?.ext, 'png');
      expect(documentTypeOf(Uint8List.fromList('%PDF-1.7'.codeUnits))?.contentType, 'application/pdf');
      expect(documentTypeOf(Uint8List.fromList('RIFF0000WEBPVP8 '.codeUnits))?.ext, 'webp');
      expect(documentTypeOf(Uint8List.fromList('<html>'.codeUnits)), isNull);
    });

    test('a validation refusal keeps its sentence and names its field', () {
      final f = SignupFailure.from(const PostgrestException(
        message: 'Enter a valid 6-digit pincode.',
        code: 'P0001',
        hint: 'pincode',
      ));
      expect(f.message, 'Enter a valid 6-digit pincode.');
      expect(f.field, 'pincode');
      final limited = SignupFailure.from(const PostgrestException(
        message: 'Too many attempts. Try again tomorrow.',
        code: 'P0001',
        hint: 'Try again in about 30 seconds.',
      ));
      expect(limited.field, isNull, reason: 'a rate-limit hint is not a field');
      expect(
        SignupFailure.from(const PostgrestException(message: 'Not signed in.', code: '42501'))
            .signedOut,
        isTrue,
      );
    });

    test('demo slots are whole Kolkata hours 10–18, at least two hours away', () {
      // 08:00 IST on 1 Nov 2026 is 02:30 UTC.
      final now = kolkataNow(DateTime.utc(2026, 11, 1, 2, 30));
      expect(now.hour, 8);
      final today = demoSlotsFor(DateTime.utc(2026, 11, 1), now);
      expect(today.first.hour, 10);
      expect(today.last.hour, 18);
      // 17:30 IST: nothing left today, so the first bookable day is tomorrow.
      final late = kolkataNow(DateTime.utc(2026, 11, 1, 12, 0));
      expect(demoSlotsFor(DateTime.utc(2026, 11, 1), late), isEmpty);
      final days = demoDaysFrom(late);
      expect(days.first.day, 2);
      expect(days.length, lessThanOrEqualTo(14));
      expect(kolkataIso(DateTime.utc(2026, 11, 2, 15)), '2026-11-02T15:00:00+05:30');
    });

    test('the avatar crop is the centre square, never upscaled, at most 512', () {
      final c = centreSquare(1000, 600);
      expect((c.left, c.top, c.side), (200.0, 0.0, 600.0));
      expect(avatarEdgeFor(600), 512);
      expect(avatarEdgeFor(300), 300);
    });

    test('the JPEG encoder writes a well-formed baseline file at the right size', () {
      const w = 17, h = 9; // not multiples of 8: edge blocks are padded
      final rgba = Uint8List(w * h * 4);
      for (var i = 0; i < w * h; i++) {
        rgba[i * 4] = (i * 7) & 0xff;
        rgba[i * 4 + 1] = (i * 13) & 0xff;
        rgba[i * 4 + 2] = 200;
        rgba[i * 4 + 3] = 255;
      }
      final jpeg = JpegEncoder.encode(rgba, w, h, quality: 80);
      expect(jpeg.sublist(0, 2), [0xFF, 0xD8], reason: 'SOI');
      expect(jpeg.sublist(jpeg.length - 2), [0xFF, 0xD9], reason: 'EOI');
      final sof = _indexOf(jpeg, [0xFF, 0xC0]);
      expect(sof, greaterThan(0));
      expect((jpeg[sof + 5] << 8) | jpeg[sof + 6], h);
      expect((jpeg[sof + 7] << 8) | jpeg[sof + 8], w);
      // Scan data never contains an unstuffed marker before EOI.
      final sos = _indexOf(jpeg, [0xFF, 0xDA]);
      for (var i = sos + 14; i < jpeg.length - 2; i++) {
        if (jpeg[i] == 0xFF) expect(jpeg[i + 1], 0x00, reason: 'byte stuffing at $i');
      }
    });
  });

  // ═══ Flow 1: Who are you? → Create your account ═══════════════════════════════════════════
  group('Who are you? and Create your account', () {
    testWidgets('three cards; Tenant + continue remembers the hint and opens Create your account',
        (tester) async {
      final storage = MemoryPersonaStorage();
      await _pump(tester, initial: startRoute, overrides: [
        personaStorageProvider.overrideWithValue(storage),
        authControllerProvider.overrideWith(() => _StubAuth()),
        googleIdTokenSourceProvider.overrideWithValue(_Google()),
      ], routes: {
        startRoute: const RolePickerScreen(),
        createAccountRoute: const CreateAccountScreen(),
        '/login': const Text('login'),
      });

      expect(find.text('Step 3 of 5'), findsOneWidget);
      expect(find.text('Owner'), findsOneWidget);
      expect(find.text('Tenant'), findsOneWidget);
      expect(find.text('Staff'), findsOneWidget);

      await _tap(tester, find.text('Tenant'));
      await _tap(tester, find.text('Continue'));

      expect(storage.value, SignupPersona.tenant);
      expect(find.text('Create your account'), findsOneWidget);
      expect(find.text('PG & Hostel · Tenant'), findsOneWidget);
      expect(_social('Continue with Google'), findsOneWidget);
      // Hidden until their IDs exist.
      expect(_social('Continue with Facebook'), findsNothing);
      expect(_social('Continue with Truecaller'), findsNothing);
    });

    testWidgets('Staff picks the staff persona and goes to Create your account (round 3)',
        (tester) async {
      final storage = MemoryPersonaStorage();
      await _pump(tester, initial: startRoute, overrides: [
        personaStorageProvider.overrideWithValue(storage),
        authControllerProvider.overrideWith(() => _StubAuth()),
      ], routes: {
        startRoute: const RolePickerScreen(),
        createAccountRoute: const CreateAccountScreen(),
        '/login': const Text('login'),
      });
      await _tap(tester, find.text('Staff'));
      await _tap(tester, find.text('Continue'));
      expect(storage.value, SignupPersona.staff);
      expect(find.text('PG & Hostel · Staff'), findsOneWidget);
      // Staff give no address.
      expect(find.widgetWithText(TextFormField, 'City'), findsNothing);
    });

    testWidgets('Continue with Google sends the persona; success forgets the hint',
        (tester) async {
      final storage = MemoryPersonaStorage()..value = SignupPersona.owner;
      final auth = _StubAuth(googleAttempt: const SocialAttempt(null, signedIn: true));
      await _pump(tester, initial: createAccountRoute, overrides: [
        personaStorageProvider.overrideWithValue(storage),
        authControllerProvider.overrideWith(() => auth),
        googleIdTokenSourceProvider.overrideWithValue(_Google()),
        facebookCredentialSourceProvider.overrideWithValue(_Visible()),
        truecallerCredentialSourceProvider.overrideWithValue(_Visible()),
      ], routes: {
        createAccountRoute: const CreateAccountScreen(),
        startRoute: const Text('start'),
      });

      expect(_social('Continue with Facebook'), findsOneWidget);
      expect(_social('Continue with Truecaller'), findsOneWidget);
      await _tap(tester, _social('Continue with Google'));
      expect(auth.personas, [SignupPersona.owner]);
      expect(storage.value, isNull);
    });

    testWidgets("the server's refusal is shown verbatim", (tester) async {
      final auth = _StubAuth(
        googleAttempt: const SocialAttempt(
          'Staff and administrator accounts sign in with the login they were given, not with Google.',
          code: 'staff_refused',
        ),
      );
      await _pump(tester, initial: createAccountRoute, overrides: [
        personaStorageProvider.overrideWithValue(MemoryPersonaStorage()..value = SignupPersona.tenant),
        authControllerProvider.overrideWith(() => auth),
        googleIdTokenSourceProvider.overrideWithValue(_Google()),
      ], routes: {createAccountRoute: const CreateAccountScreen()});
      await _tap(tester, _social('Continue with Google'));
      expect(find.textContaining('Staff and administrator accounts sign in'), findsOneWidget);
    });

    testWidgets('sign-in: "New here?" opens Who are you?, and so does a no_account refusal',
        (tester) async {
      final auth = _StubAuth(
        googleAttempt: const SocialAttempt('No account yet — create one', code: 'no_account'),
      );
      await _pump(tester, initial: '/login', overrides: [
        authControllerProvider.overrideWith(() => auth),
        googleIdTokenSourceProvider.overrideWithValue(_Google()),
      ], routes: {
        '/login': const LoginScreen(),
        startRoute: const Text('who are you'),
      });
      expect(find.text('New here? Create an account'), findsOneWidget);
      await _tap(tester, _social('Continue with Google'));
      expect(find.text('who are you'), findsOneWidget);
      expect(auth.personas, [null], reason: 'sign-in never sends a persona');
    });
  });

  // ═══ Flow 3: owner onboarding ═════════════════════════════════════════════════════════════
  group('owner with no PG', () {
    testWidgets('PG details → free month → Book a demo → Skip hands back to the home',
        (tester) async {
      final api = _FakeApi();
      final auth = _StubAuth(phase: const AuthSignedIn(_owner));
      await _pump(tester, overrides: [
        sessionProvider.overrideWithValue(_owner),
        authControllerProvider.overrideWith(() => auth),
        myHostelsProvider.overrideWith((ref) async => const <Hostel>[]),
        signupApiProvider.overrideWithValue(api),
        coarseLocatorProvider.overrideWithValue(_Locator()),
      ], routes: {
        '/': const SignupGate(child: Text('owner home')),
      });

      expect(find.text('Tell us about your PG'), findsOneWidget);
      expect(find.text('owner home'), findsNothing);

      await tester.enterText(find.widgetWithText(TextFormField, 'PG name'), 'Green Nest PG');
      await _tap(tester, find.text('Boys'));
      await tester.enterText(find.widgetWithText(TextFormField, 'Full address'), '12, 3rd Cross, HSR');
      await tester.enterText(find.widgetWithText(TextFormField, 'Locality'), 'HSR Layout');
      await tester.enterText(find.widgetWithText(TextFormField, 'City'), 'Bengaluru');
      await tester.enterText(find.widgetWithText(TextFormField, 'Pincode'), '560102');
      await tester.enterText(find.widgetWithText(TextFormField, 'Rooms'), '10');
      await _tap(tester, find.text('Use my current location'));
      expect(find.text('Map pin set'), findsOneWidget);
      await _tap(tester, find.text('Create my PG'));

      expect(api.lastHostel['name'], 'Green Nest PG');
      expect(api.lastHostel['gender'], 'boys');
      expect(api.lastHostel['lat'], 12.97);
      expect(find.text('Your first month is free'), findsOneWidget);
      expect(find.textContaining('24 November 2026'), findsOneWidget);

      await _tap(tester, find.text('Start my free month'));
      expect(find.text('Book a free demo'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Green Nest PG'), findsOneWidget,
          reason: 'the PG name is prefilled');

      await _tap(tester, find.text('Skip for now'));
      expect(auth.reloads, 1, reason: 'the profile is re-read so the gate can let go');
    });

    testWidgets('a field refusal lands under its field; "already set up" counts as done',
        (tester) async {
      final api = _FakeApi()
        ..refuseCreate = const SignupFailure('Enter a valid 6-digit pincode.', field: 'pincode');
      final auth = _StubAuth(phase: const AuthSignedIn(_owner));
      await _pump(tester, overrides: [
        sessionProvider.overrideWithValue(_owner),
        authControllerProvider.overrideWith(() => auth),
        myHostelsProvider.overrideWith((ref) async => const <Hostel>[]),
        signupApiProvider.overrideWithValue(api),
      ], routes: {
        '/': const SignupGate(child: Text('owner home')),
      });
      await tester.enterText(find.widgetWithText(TextFormField, 'PG name'), 'Green Nest PG');
      await _tap(tester, find.text('Co-ed'));
      await tester.enterText(find.widgetWithText(TextFormField, 'Full address'), '12, 3rd Cross');
      await tester.enterText(find.widgetWithText(TextFormField, 'Locality'), 'HSR');
      await tester.enterText(find.widgetWithText(TextFormField, 'City'), 'Bengaluru');
      await tester.enterText(find.widgetWithText(TextFormField, 'Pincode'), '560102');
      await tester.enterText(find.widgetWithText(TextFormField, 'Rooms'), '4');
      await _tap(tester, find.text('Create my PG'));
      expect(find.text('Enter a valid 6-digit pincode.'), findsOneWidget);

      api.refuseCreate = const SignupFailure('Your PG is already set up.');
      await _tap(tester, find.text('Create my PG'));
      expect(auth.reloads, 1);
    });

    testWidgets('an owner who has a PG goes straight home', (tester) async {
      await _pump(tester, overrides: [
        sessionProvider.overrideWithValue(_owner),
        authControllerProvider.overrideWith(() => _StubAuth()),
        myHostelsProvider.overrideWith((ref) async => [Hostel.fromJson(_hostelRow)]),
      ], routes: {
        '/': const SignupGate(child: Text('owner home')),
      });
      expect(find.text('owner home'), findsOneWidget);
    });
  });

  // ═══ Flow 4: tenant joins a PG ════════════════════════════════════════════════════════════
  group('tenant with no PG', () {
    List<Override> tenantWorld(_FakeApi api, _StubAuth auth) => [
          sessionProvider.overrideWithValue(_tenant),
          authControllerProvider.overrideWith(() => auth),
          signupApiProvider.overrideWithValue(api),
          coarseLocatorProvider.overrideWithValue(_Locator()),
          avatarEncoderProvider.overrideWithValue((b) async => b),
        ];

    testWidgets('details → find → request → waiting → cancel', (tester) async {
      final api = _FakeApi()
        ..hits = const [
          HostelHit(
            hostelId: 'h-9',
            name: 'Kota Stay',
            propertyType: 'hostel',
            genderPolicy: 'girls',
            locality: 'Indiranagar',
            city: 'Bengaluru',
            distanceKm: 2.4,
          ),
        ];
      final auth = _StubAuth(phase: const AuthSignedIn(_tenant));
      await _pump(tester, overrides: tenantWorld(api, auth), routes: {
        '/': const SignupGate(child: Text('tenant home')),
      });
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Your details'), findsOneWidget);
      expect(find.textContaining('masked'), findsWidgets);
      await _tap(tester, find.text('Continue'));
      expect(api.calls, contains('updateProfile:Test Tenant:9876543210'));

      expect(find.text('Find your PG'), findsOneWidget);
      await _tap(tester, find.text('PGs near you'));
      expect(api.calls, contains('nearby:12.97,77.59'));
      expect(find.text('Kota Stay'), findsOneWidget);
      expect(find.text('Hostel · Girls'), findsOneWidget);
      expect(find.text('2.4 km'), findsOneWidget);

      await _tap(tester, find.text('Request to join'));
      await _tap(tester, find.text('This month'));
      await _tap(tester, find.text('Send request'));
      expect(api.calls, contains('requestJoin:h-9'));
      expect(api.lastMessage, 'Moving in: This month');
      expect(find.text('Waiting for Kota Stay to accept'), findsOneWidget);

      await _tap(tester, find.text('Cancel request'));
      await _tap(tester, find.widgetWithText(FilledButton, 'Cancel request'));
      expect(api.calls, contains('cancel'));
      expect(find.text('Find your PG'), findsOneWidget);
    });

    testWidgets('a pending request opens on the waiting screen', (tester) async {
      final api = _FakeApi()
        ..join = const JoinRequest(
          requestId: 'r-1',
          hostelName: 'Green Nest PG',
          status: JoinStatus.pending,
        );
      await _pump(tester, overrides: tenantWorld(api, _StubAuth()), routes: {
        '/': const SignupGate(child: Text('tenant home')),
      });
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Waiting for Green Nest PG to accept'), findsOneWidget);
    });

    testWidgets('an accepted request re-reads the profile so the home can open', (tester) async {
      final api = _FakeApi()
        ..join = const JoinRequest(
          requestId: 'r-1',
          hostelName: 'Green Nest PG',
          status: JoinStatus.accepted,
        );
      final auth = _StubAuth();
      await _pump(tester, overrides: tenantWorld(api, auth), routes: {
        '/': const SignupGate(child: Text('tenant home')),
      });
      await tester.pump(const Duration(milliseconds: 300));
      expect(auth.reloads, 1);
    });

    testWidgets('a resident who belongs to a PG never sees onboarding', (tester) async {
      const housed = ApnivaasSession(
        userId: 'u-3',
        role: UserRole.student,
        fullName: 'Housed',
        status: 'active',
        mustChangePassword: false,
        hostelId: 'h-1',
      );
      await _pump(tester, overrides: [
        sessionProvider.overrideWithValue(housed),
        authControllerProvider.overrideWith(() => _StubAuth()),
      ], routes: {
        '/': const SignupGate(child: Text('tenant home')),
      });
      expect(find.text('tenant home'), findsOneWidget);
    });
  });

  // ═══ Every type asks its own questions ════════════════════════════════════════════════════
  for (final category in WorkspaceCategory.values) {
    group(category.label, () {
      List<Override> world(_FakeApi api, UserRole role) => [
            sessionProvider.overrideWithValue(_person(category, role)),
            authControllerProvider.overrideWith(
                () => _StubAuth(phase: AuthSignedIn(_person(category, role)))),
            myHostelsProvider.overrideWith((ref) async => const <Hostel>[]),
            signupApiProvider.overrideWithValue(api),
            coarseLocatorProvider.overrideWithValue(_Locator()),
            avatarEncoderProvider.overrideWithValue((b) async => b),
          ];

      testWidgets('the owner is asked about ${category.place.toLowerCase()}, kind by kind',
          (tester) async {
        final api = _FakeApi();
        await _pump(tester, overrides: world(api, UserRole.owner), routes: {
          '/': const SignupGate(child: Text('owner home')),
        });
        expect(find.text(category.setupTitle), findsOneWidget);
        expect(find.text(category.kindQuestion), findsOneWidget);
        for (final kind in category.kinds) {
          await _tap(tester, find.text(kind.label));
          expect(find.widgetWithText(TextFormField, kind.countLabel), findsOneWidget);
          expect(find.widgetWithText(TextFormField, 'Floors'),
              kind.hasFloors ? findsOneWidget : findsNothing);
          expect(find.widgetWithText(TextFormField, 'Beds per room'),
              category.isPg ? findsOneWidget : findsNothing);
          expect(find.text('Girls'), category.isPg ? findsOneWidget : findsNothing);
        }

        final last = category.kinds.last;
        await tester.enterText(find.widgetWithText(TextFormField, category.nameLabel), 'Lakeview');
        if (category.isPg) await _tap(tester, find.text('Co-ed'));
        await tester.enterText(find.widgetWithText(TextFormField, 'Full address'), '12, 3rd Cross');
        await tester.enterText(find.widgetWithText(TextFormField, 'Locality'), 'HSR Layout');
        await tester.enterText(find.widgetWithText(TextFormField, 'City'), 'Bengaluru');
        await tester.enterText(find.widgetWithText(TextFormField, 'Pincode'), '560102');
        await tester.enterText(find.widgetWithText(TextFormField, last.countLabel), '12');
        await _tap(tester, find.text(category.createLabel));
        expect(api.lastHostel['type'], last.wire);
        expect(api.lastHostel['rooms'], 12);
        expect(find.textContaining('24 November 2026'), findsOneWidget);
      });

      testWidgets('${category.payer.title.toLowerCase()}: details, find, one question, waiting',
          (tester) async {
        final api = _FakeApi()
          ..browse = [
            HostelHit(
              hostelId: 'h-9',
              name: 'Lakeview',
              propertyType: category.kinds.first.wire,
              genderPolicy: 'coed',
              locality: 'HSR Layout',
              city: 'Bengaluru',
            ),
          ];
        await _pump(tester, overrides: world(api, UserRole.student), routes: {
          '/': const SignupGate(child: Text('tenant home')),
        });
        await tester.pump(const Duration(milliseconds: 300));
        // Only a PG asks who to call in an emergency; only somebody moving in shows a face.
        expect(find.text('Emergency contact'), category.isPg ? findsOneWidget : findsNothing);
        await _tap(tester, find.text('Continue'));

        expect(find.text(category.findTitle), findsOneWidget);
        expect(find.text(category.nearLabel), findsOneWidget);
        expect(find.text(category.listTitle), findsOneWidget);
        await _tap(tester, find.text('Request to join'));
        final question = category.joinQuestion;
        if (question == null) {
          expect(find.text('Message (optional)'), findsOneWidget);
        } else if (question.choices.isNotEmpty) {
          expect(find.text(question.question), findsOneWidget);
          await _tap(tester, find.text(question.choices.first));
        } else {
          await tester.enterText(find.widgetWithText(TextField, question.question), ' Tailoring ');
        }
        await tester.enterText(find.widgetWithText(TextField, 'Message (optional)'), 'Hello');
        await _tap(tester, find.text('Send request'));
        expect(api.lastMessage, switch (question) {
          null => 'Hello',
          JoinQuestion(:final prefix, choices: []) => '$prefix: Tailoring. Hello',
          JoinQuestion(:final prefix, :final choices) => '$prefix: ${choices.first}. Hello',
        });
        expect(find.text('Waiting for Lakeview to accept'), findsOneWidget);
      });

      for (final (width, scale) in const [(320.0, 1.0), (320.0, 2.0), (360.0, 2.0)]) {
        testWidgets('every page fits ${width.toInt()}dp at ${scale}x', (tester) async {
          for (final page in <Widget>[
            CategoryPickerScreen(initial: category),
            RolePickerScreen(category: category),
            const CreateAccountScreen(),
          ]) {
            await _pump(tester, width: width, scale: scale, overrides: [
              ...world(_FakeApi(), UserRole.owner),
              personaStorageProvider.overrideWithValue(MemoryPersonaStorage()),
              googleIdTokenSourceProvider.overrideWithValue(_Google()),
            ], routes: {
              '/': page,
            });
            await tester.pumpWidget(const SizedBox());
          }
          for (final role in const [UserRole.owner, UserRole.student]) {
            await _pump(tester,
                width: width,
                scale: scale,
                overrides: world(_FakeApi(), role),
                routes: {'/': const SignupGate(child: Text('home'))});
            await tester.pump(const Duration(milliseconds: 300));
            expect(find.byType(FilledButton), findsWidgets);
            await tester.pumpWidget(const SizedBox());
          }
        });
      }
    });
  }

  // ═══ The whole path speaks the chosen language ════════════════════════════════════════════
  for (final language in AppLanguage.values.skip(1)) {
    for (final category in WorkspaceCategory.values) {
      testWidgets('${language.englishName}: ${category.label}, first question to last',
          (tester) async {
        final left = <String>{};
        String tr(String english) => translate(english, language.code);
        Future<void> page(Widget child, UserRole role, [Future<void> Function()? then]) async {
          final api = _FakeApi()
            ..browse = [
              HostelHit(
                hostelId: 'h-9',
                name: '9',
                propertyType: category.kinds.first.wire,
                genderPolicy: 'coed',
                locality: '8',
                city: '7',
              ),
            ];
          final person = ApnivaasSession(
            userId: 'u-9',
            role: role,
            fullName: '666',
            status: 'active',
            mustChangePassword: false,
            phone: '9876543210',
            workspaceCategory: category.wire,
          );
          await _pump(tester, scale: 1.3, language: language, overrides: [
            sessionProvider.overrideWithValue(person),
            authControllerProvider.overrideWith(() => _StubAuth(phase: AuthSignedIn(person))),
            myHostelsProvider.overrideWith((ref) async => const <Hostel>[]),
            signupApiProvider.overrideWithValue(api),
            coarseLocatorProvider.overrideWithValue(_Locator()),
            avatarEncoderProvider.overrideWithValue((b) async => b),
            personaStorageProvider.overrideWithValue(MemoryPersonaStorage()),
            googleIdTokenSourceProvider.overrideWithValue(_Google()),
          ], routes: {
            '/': child,
          });
          await tester.pump(const Duration(milliseconds: 300));
          left.addAll(_english(tester));
          await then?.call();
          await tester.pumpWidget(const SizedBox());
        }

        Future<void> press(String english) async {
          final label = find.text(tr(english));
          if (label.evaluate().isEmpty) {
            left.add('not on the page: $english');
            return;
          }
          await _tap(tester, label.last);
          left.addAll(_english(tester));
        }

        await page(CategoryPickerScreen(initial: category), UserRole.owner);
        await page(RolePickerScreen(category: category), UserRole.owner);
        await page(const CreateAccountScreen(), UserRole.owner);
        await page(const SignupGate(child: Text('1')), UserRole.owner, () async {
          for (final kind in category.kinds) {
            await press(kind.label);
          }
          await press(category.createLabel);
        });
        await page(const SignupGate(child: Text('1')), UserRole.student, () async {
          await press('Continue');
          await press('Request to join');
          await press('Send request');
        });
        await page(BookDemoScreen(clock: () => DateTime.utc(2026, 11, 1, 2, 30)), UserRole.owner);
        expect(left, isEmpty);
      });
    }
  }

  testWidgets('Book a demo stands alone too (the plan page) and fits at 1.4x', (tester) async {
    final api = _FakeApi();
    await _pump(tester, overrides: [
      sessionProvider.overrideWithValue(_owner),
      authControllerProvider.overrideWith(() => _StubAuth()),
      signupApiProvider.overrideWithValue(api),
    ], routes: {
      '/': BookDemoScreen(clock: () => DateTime.utc(2026, 11, 1, 2, 30)),
    });
    expect(find.text('Book a free demo'), findsOneWidget);
    await _tap(tester, find.text('10:00 AM'));
    await _tap(tester, find.text('21–50'));
    await tester.enterText(find.widgetWithText(TextFormField, 'PG name'), 'Green Nest PG');
    await tester.enterText(find.widgetWithText(TextFormField, 'City'), 'Bengaluru');
    await _tap(tester, find.textContaining('Book for'));
    expect(api.calls, contains('bookDemo'));
    expect(find.text('Demo booked'), findsOneWidget);
  });
}

/// Every sentence on the page that is still English: names that stay in Latin letters are fine,
/// any other run of Latin letters is not. Dates are written "Sun 1 Nov, 10:00 AM" in every
/// language, as in the rest of the app.
Set<String> _english(WidgetTester tester) {
  final names = RegExp(
      r'Apnivaas|Google Maps|Google|Facebook|Truecaller|Cashfree|UPI|UIDAI|PAN|PG|ID|you@example\.com|'
      r'\b(?:Sun|Mon|Tue|Wed|Thu|Fri|Sat|Nov|November|AM|PM)\b');
  final latin = RegExp('[A-Za-z]{2,}');
  return {
    for (final e in find.byType(RichText).evaluate())
      if ((e.widget as RichText).text case final span)
        if (span.toPlainText(includePlaceholders: false) case final text)
          if (latin.hasMatch(text.replaceAll(names, ''))) text,
  };
}

int _indexOf(List<int> bytes, List<int> sig) {
  for (var i = 0; i + sig.length <= bytes.length; i++) {
    var ok = true;
    for (var j = 0; j < sig.length; j++) {
      if (bytes[i + j] != sig[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

const _hostelRow = <String, dynamic>{
  'id': 'h-1',
  'name': 'Green Nest PG',
  'owner_user_id': 'u-2',
  'total_floors': 1,
  'total_rooms': 4,
  'beds_per_room_default': 2,
  'created_at': '2026-10-01T00:00:00Z',
  'updated_at': '2026-10-01T00:00:00Z',
};
