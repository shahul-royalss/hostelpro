library;

import '../../data/models/models.dart';
import 'owner_format.dart';

/// Turning counted numbers into sentences.
///
/// THE RULE THIS FILE EXISTS TO ENFORCE. A bare number is not information. "₹33,800" tells an
/// owner nothing they can act on; "₹33,800 still to collect from 6 residents" tells them who to
/// ring this afternoon. Every string below is built from fields that Postgres counted — there
/// is no estimate, no extrapolation and no average invented to make a sentence read better.
///
/// It is all pure functions over [HostelStats] and model rows, deliberately, so the wording
/// that a user actually reads is covered by unit tests rather than by opening the app and
/// squinting at it.

// ─────────────────────────────────────────────────────────────────────────────
// COLLECTIONS
// ─────────────────────────────────────────────────────────────────────────────

/// The share of this month's money that is already in, 0.0–1.0.
///
/// Denominator is collected + outstanding, NOT `sum(amount_due)` — which the RPC does not
/// return. The two differ only when somebody overpays, and inventing a "billed" total the
/// database never computed is exactly the kind of number this app must not display.
///
/// Null when there is nothing to collect at all (no residents, or no fees set), because a
/// meter at 0% and a meter with no scale mean different things.
double? collectedShare(HostelStats s) {
  final total = s.feesCollected + s.feesPending;
  if (total <= 0) return null;
  return (s.feesCollected / total).clamp(0.0, 1.0);
}

/// What the hero figure means, in one line.
String collectionsCaption(HostelStats s) {
  if (s.feesPending <= 0 && s.studentsUnpaid == 0) {
    return s.studentsPaid == 0
        ? 'Nothing has been billed this month yet.'
        : 'Every resident has paid this month.';
  }
  if (s.feesPending <= 0) {
    // Nothing outstanding in rupees, but the ledger still has residents without a payment row.
    return '${countLabel(s.studentsUnpaid, 'resident')} still to record a payment.';
  }
  return '${money(s.feesPending)} still to collect '
      'from ${countLabel(s.studentsUnpaid, 'resident')}.';
}

// ─────────────────────────────────────────────────────────────────────────────
// OCCUPANCY
// ─────────────────────────────────────────────────────────────────────────────

/// "24 of 36 beds filled" — the figure itself.
String occupancyHeadline(HostelStats s) =>
    '${s.occupiedBeds} of ${s.totalBeds} beds filled';

/// What that occupancy means. Null occupancy rate (no beds configured) is its own sentence:
/// "0% full" would read as a business failure when the truth is an unfinished setup.
String occupancyCaption(HostelStats s) {
  final rate = s.occupancyRate;
  if (rate == null) return 'No beds have been set up for this PG yet.';
  if (s.freeBeds == 0) return '${percentLabel(rate)} occupancy — every bed is taken.';
  return '${percentLabel(rate)} occupancy — '
      '${countLabel(s.freeBeds, 'bed')} vacant.';
}

// ─────────────────────────────────────────────────────────────────────────────
// SUBSCRIPTION
// ─────────────────────────────────────────────────────────────────────────────

/// What to say about the subscription, or null when it is simply fine.
///
/// Only Super Admin can write `public.subscriptions` (rls-policies.sql), so the next step is
/// never a button in this app — it is a phone call. Saying "Renew now" here would be a dead
/// end, and a dead end is worse than a plain statement of fact.
({String title, String detail, bool severe})? subscriptionNotice(HostelStats s) {
  switch (s.subscriptionState) {
    case SubscriptionState.active:
      return null;
    case SubscriptionState.expiring:
      final days = s.subscriptionDaysLeft;
      return (
        title: days == null
            ? 'Subscription ending soon'
            : days <= 0
                ? 'Subscription ends today'
                : 'Subscription ends in ${countLabel(days, 'day')}',
        detail: 'Apnivaas renews subscriptions — contact your account manager to extend it.',
        severe: false,
      );
    case SubscriptionState.expired:
      final days = s.subscriptionDaysLeft;
      return (
        title: days == null
            ? 'No subscription on this PG'
            : 'Subscription expired ${countLabel(-days, 'day')} ago',
        detail: 'The PG is read-only until it is renewed: staff can look, but nothing can be '
            'recorded. Contact Apnivaas to restore it.',
        severe: true,
      );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// FAILURE → WHAT TO DO NEXT
// ─────────────────────────────────────────────────────────────────────────────

/// An error state that says what to do next, per failure kind.
///
/// "Something went wrong. Retry." is the wrong screen for five of the nine failures this app
/// can produce: there is nothing to retry when RLS refused the row, when the subscription has
/// lapsed, or when the session has ended. [AppFailure] already carries that distinction from
/// the SQLSTATE — this turns it into a sentence and a decision about whether to offer the
/// button at all.
///
/// The switch is exhaustive over a sealed type on purpose: a tenth failure kind added to the
/// data layer becomes a compile error here rather than a silently generic message.
({String title, String next, bool canRetry}) errorGuidance(Object error) {
  final failure = AppFailure.from(error);
  return switch (failure) {
    OfflineFailure() => (
        title: 'No connection',
        next: 'Your phone cannot reach Apnivaas right now. Reconnect, then pull down to refresh.',
        canRetry: true,
      ),
    AccessDeniedFailure() => (
        title: 'Not your PG',
        next: 'This PG is not registered to your account. Ask Apnivaas to check who owns it.',
        canRetry: false,
      ),
    ReadOnlyFailure() => (
        title: 'Subscription lapsed',
        next: 'Reading still works; recording does not. Contact Apnivaas to renew.',
        canRetry: false,
      ),
    NotFoundFailure() => (
        title: 'No longer there',
        next: 'That record has been removed. Go back and pick it again from the list.',
        canRetry: false,
      ),
    SignedOutFailure() => (
        title: 'Session ended',
        next: 'Sign out and sign in again to continue.',
        canRetry: false,
      ),
    // NOT "Not your PG". An owner whose token expired sees the same empty answers a stranger
    // would, and being told their own hostel is not registered to them is alarming in a way
    // "your sign-in ran out" is not.
    SessionExpiredFailure() => (
        title: 'Sign-in expired',
        next: 'Your sign-in ran out and could not be renewed. Nothing has changed about your '
            'PGs or your account — sign in again.',
        canRetry: false,
      ),
    ServerFailure() => (
        title: 'Apnivaas is struggling',
        next: 'The server did not answer in time. Try again in a moment.',
        canRetry: true,
      ),
    ConflictFailure() => (title: 'Already recorded', next: failure.message, canRetry: false),
    InvalidInputFailure() => (title: 'Not accepted', next: failure.message, canRetry: false),
    UnexpectedFailure() => (
        title: 'That did not load',
        next: 'Something unexpected happened on the way. Try again.',
        canRetry: true,
      ),
  };
}
