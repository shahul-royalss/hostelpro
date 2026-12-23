library;

/// Identity as the Flutter client understands it.
///
/// THE RULE THIS FILE EXISTS TO STATE. Nothing here is a security boundary. The role below is
/// used to decide which screens to *draw*; it never decides what data the user may *have*. That
/// is settled by Postgres row-level security on the server, evaluated against the JWT, and it
/// would still hold if this entire file were replaced with `role = owner`.
///
/// The web app learned this the hard way: two confirmed cross-tenant CRITICALs came from
/// trusting a value that looked authoritative on the client. The 63 RLS policies backing this
/// schema are the actual control, and they are attack-tested (see the repo's
/// scripts/_qa-rls-attack.mjs, 80 cases).

/// Mirrors `public.user_role` in Postgres exactly. Parsed from a string rather than an index,
/// because enum ordering is not a contract.
enum UserRole {
  superAdmin('super_admin', 'Super Admin'),
  owner('owner', 'Owner'),
  manager('manager', 'Manager'),
  warden('warden', 'Warden'),
  student('student', 'Student');

  const UserRole(this.wire, this.label);

  /// The exact string Postgres stores. Never send anything else.
  final String wire;
  final String label;

  static UserRole? tryParse(String? value) {
    if (value == null) return null;
    for (final r in UserRole.values) {
      if (r.wire == value) return r;
    }
    // An unrecognised role means the server knows about something this build does not.
    // Returning null routes to a "please update" state rather than guessing a permission set.
    return null;
  }
}

/// The domain student logins are mapped onto. Must match the web app's STUDENT_LOGIN_DOMAIN,
/// `STUDENT_LOGIN_DOMAIN` in supabase/functions/_shared/validate.ts, and the literal inside
/// `app.email_is_reachable()` in Postgres.
///
/// It is not a real mail domain and no address in it is ever accepted as a resident's own
/// email — see the `isStudentLoginEmail` guard in the Edge Function. Only the phone mapping in
/// [resolveLoginEmail] writes here.
///
/// It lives in this file rather than beside [resolveLoginEmail] because [ApnivaasSession] is what
/// has to answer "does this account have an address worth verifying", and core/auth/session
/// must not import the controller that imports it. auth_controller.dart re-exports the name, so
/// every existing `import auth_controller.dart show studentLoginDomain` still resolves.
const studentLoginDomain = 'student.hostelpro.local';

/// Can mail actually be delivered to this address?
///
/// Mirrors `app.email_is_reachable()` in db/schema.sql and `isReachableAddress()` in
/// supabase/functions/_shared/verification.ts. False for the synthetic phone-mapping namespace,
/// which exists precisely because that resident gave no address at all: asking them to prove it
/// would be asking for something that cannot be produced.
bool isReachableLoginAddress(String? email) {
  final e = (email ?? '').trim().toLowerCase();
  return e.isNotEmpty &&
      !e.endsWith('@$studentLoginDomain') &&
      !e.endsWith('@$syntheticIdentityDomain');
}

/// The non-routable namespace `mobile-auth` gives a Facebook or Truecaller account that has no
/// email (`fb-<id>@…`, `tc-<sub>@…`). It can never receive mail, so it is never asked to prove
/// it and never shown as a contact (docs/self-signup-api.md §1.2).
const syntheticIdentityDomain = 'identity.apnivaas.invalid';

/// A signed-in user, as resolved from `public.users`.
///
/// Deliberately NOT read from the JWT's app_metadata: those claims lag until the token
/// refreshes, so a role change or a deactivation would not take effect for up to an hour. The
/// profile row is the source of truth, exactly as the web app does it.
class ApnivaasSession {
  const ApnivaasSession({
    required this.userId,
    required this.role,
    required this.fullName,
    required this.status,
    required this.mustChangePassword,
    this.hostelId,
    this.email,
    this.phone,
    this.emailVerifiedAt,
    this.staffApplicant = false,
    this.workspaceCategory = 'pg_hostel',
  });

  final String userId;
  final UserRole role;
  final String fullName;

  /// 'active' | 'inactive'. An inactive account is signed out on sight.
  final String status;

  /// Forces the change-password step before anything else is reachable.
  final bool mustChangePassword;

  /// The tenant this session is bound to. Null for a super admin, who is not inside a tenant.
  final String? hostelId;

  final String? email;
  final String? phone;

  /// `users.email_verified_at` — when the holder opened a confirmation link sent to [email], or
  /// null.
  ///
  /// NOT `auth.users.email_confirmed_at`. That one is stamped by every account-creation path so
  /// the temporary password works at all (the project has "Confirm email" ON, and GoTrue
  /// refuses a password grant to an unconfirmed user), which means it records that somebody
  /// TYPED an address and never that its owner answered. This column is the proof, it starts
  /// null for every account that has ever existed, and only the email-verification Edge
  /// Function can write it.
  final DateTime? emailVerifiedAt;

  /// Round 3: a staff sign-up waiting for an owner (role student, no PG, no access).
  final bool staffApplicant;
  final String workspaceCategory;

  bool get isActive => status == 'active';

  /// True when the account still owes an onboarding step, so routing must divert.
  bool get needsPasswordChange => mustChangePassword;

  /// Does this account have an address that can receive mail at all?
  bool get emailIsReachable => isReachableLoginAddress(email);

  /// The account owes a proof AND can produce one.
  ///
  /// A resident who signs in with a phone number is not held to this, and the exemption is
  /// carved by ADDRESS rather than by role: a student whose warden collected a real email is
  /// asked exactly like an owner is. This is the question the BANNER asks. Whether the router
  /// holds the account on the verification screen is the narrower [mustVerifyEmail].
  bool get needsEmailVerification => emailIsReachable && emailVerifiedAt == null;

  /// The roles the router HOLDS on /verify-email until the address is proved.
  ///
  /// The staff roles, and only them, because they are the accounts whose address is a
  /// credential channel for OTHER people: an owner's, manager's or warden's verified address is
  /// what the server's `requireVerifiedEmail()` checks before it lets them create an account
  /// whose temporary password ends up in somebody's inbox, and it is where their own password
  /// reset goes. An unproved staff address is a door into a whole PG.
  ///
  /// RESIDENTS ARE DELIBERATELY NOT HERE (product owner, 1.2.0). Proving a resident's address
  /// changes nothing on the server — no policy and no Edge Function reads it for them — so a
  /// gate would be all cost: a typo'd address, or a mailbox on a phone they did not bring to
  /// the desk, would lock somebody out of their own rent receipts for nothing. They keep the
  /// banner ([needsEmailVerification]) and nothing more.
  static const verificationGatedRoles = {
    UserRole.owner,
    UserRole.manager,
    UserRole.warden,
    UserRole.superAdmin,
  };

  /// THE HARD GATE (1.2.0): a staff account whose address can receive mail and has never been
  /// proved. [resolveRedirect] in core/router/router.dart sends every signed-in route to
  /// /verify-email while this is true — at every sign-in and every cold start, for accounts
  /// that existed before the gate as much as for new ones — and releases the account the moment
  /// a re-read profile row carries `email_verified_at`.
  ///
  /// It is a GATE and not the old one-time push for a reason that cost a release: the push
  /// after a forced password change was thrown away by anything that rebuilt the screen stack —
  /// signing out and in again, killing the app, or the emailed link itself on Android — and the
  /// account landed on its dashboard with only a banner. A rule the router re-evaluates on every
  /// navigation cannot be thrown away.
  ///
  /// Still keyed on ADDRESS as well as role: an address that cannot receive mail (none at all,
  /// or the synthetic phone-login namespace) can never be proved, and gating on it would be a
  /// permanent lockout. The Play-review demo accounts are stamped verified by a database
  /// trigger (db/migrations/2026-09-13-demo-review-skip-email-verification.sql), so they pass.
  /// A staff applicant is held like staff: once converted, their address is a staff address.
  bool get mustVerifyEmail =>
      (verificationGatedRoles.contains(role) || staffApplicant) && needsEmailVerification;

  static ApnivaasSession fromRow(Map<String, dynamic> row) {
    final role = UserRole.tryParse(row['role'] as String?);
    if (role == null) {
      throw StateError('Unknown role "${row['role']}" — this build cannot represent it.');
    }
    return ApnivaasSession(
      userId: row['id'] as String,
      role: role,
      workspaceCategory: row['workspace_category'] as String? ?? 'pg_hostel',
      fullName: (row['full_name'] as String?) ?? '',
      status: (row['status'] as String?) ?? 'inactive',
      mustChangePassword: (row['must_change_password'] as bool?) ?? false,
      hostelId: row['hostel_id'] as String?,
      email: row['email'] as String?,
      phone: row['phone'] as String?,
      // PostgREST sends timestamptz as an ISO-8601 string. Parsed leniently on purpose: a value
      // this build cannot read must not throw here, because [fromRow] failing signs the user
      // out. An unparseable stamp degrades to "not verified yet", which asks for a code the
      // person can actually supply, rather than to a locked account.
      emailVerifiedAt: DateTime.tryParse((row['email_verified_at'] as String?) ?? ''),
      staffApplicant: (row['staff_applicant'] as bool?) ?? false,
    );
  }
}
