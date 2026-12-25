/// Every online-payment call the app makes, for tenants, owners and the Super Admin.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/perf/session_keep_alive.dart';
import '../models/payments.dart';
import '../providers.dart' show supabaseClientProvider;
import 'signup_repository.dart' show SignupFailure;

class PaymentsRepository {
  const PaymentsRepository(this.db);
  final SupabaseClient db;

  Future<T> _run<T>(Future<T> Function() body, {int seconds = 25}) async {
    try {
      return await body().timeout(Duration(seconds: seconds));
    } on FunctionException catch (e, stack) {
      final details = e.details;
      final said = details is Map && details['error'] is String ? details['error'] as String : null;
      Error.throwWithStackTrace(said == null ? SignupFailure.from(e) : SignupFailure(said), stack);
    } catch (e, stack) {
      Error.throwWithStackTrace(SignupFailure.from(e), stack);
    }
  }

  Future<List<T>> _rows<T>(String fn, T Function(Map) read, [Map<String, dynamic>? params]) => _run(
    () async => [for (final r in await db.rpc<List<dynamic>>(fn, params: params)) read(r as Map)],
  );

  Future<Map> _call(String fn, Map<String, dynamic> body) =>
      _run(() async => (await db.functions.invoke(fn, body: body)).data['data'] as Map, seconds: 45);

  // ── Tenant ──

  /// Whether this tenant's rent can be paid online now.
  Future<bool> onlineRent() => _run(() async => await db.rpc<bool>('st_online_rent'));

  Future<List<OnlinePayment>> myPayments() => _rows('st_online_payments', OnlinePayment.fromJson);

  /// Asks about [month]'s rent. With [open] it also starts a payment of exactly [paise]; the server
  /// refuses when the amount owed has changed.
  Future<PayReply> rent(String month, {bool open = false, int? paise, String? email}) async =>
      PayReply.fromJson(await _call('pay-checkout', {
        'purpose': 'rent',
        'action': open ? 'open' : 'status',
        'month': month,
        if (open) 'expected_paise': paise,
        'email': ?email,
      }));

  // ── Owner ──

  /// The route the property's online rent takes, or null while it is off.
  Future<RentRoute?> ownerRoute(String hostelId) => _run(
    () async => RentRoute.of((await db.rpc<Map>('ow_online_status', params: {'p_hostel_id': hostelId}))['route']),
  );

  Future<List<OwnerOnlineRent>> ownerPayments(String hostelId) =>
      _rows('ow_online_payments', OwnerOnlineRent.fromJson, {'p_hostel_id': hostelId});

  // ── Super Admin ──

  Future<PaySetup> setup() async => PaySetup.fromJson(await _call('pay-admin', {'action': 'setup'}));
  Future<PayOverview> overview() => _run(() async => PayOverview.fromJson(await db.rpc<Map>('sa_online_overview')));
  Future<List<PropertyRoute>> routes() => _rows('sa_online_routes', PropertyRoute.fromJson);
  Future<List<AdminPayment>> payments(String view, {int limit = 50}) =>
      _rows('sa_online_payments', AdminPayment.fromJson, {'p_view': view, 'p_limit': limit});

  /// One payment as it is now, whatever its state.
  Future<AdminPayment?> payment(String txnId) async =>
      (await _rows('sa_online_payments', AdminPayment.fromJson, {'p_txn_id': txnId})).firstOrNull;

  Future<void> setRoute(String hostelId, RentRoute? route, {String? vendorId}) => _run(
    () => db.rpc<void>('sa_set_online_route', params: {
      'p_hostel_id': hostelId,
      'p_route': route?.wire,
      'p_vendor_id': vendorId,
    }),
  );

  /// Ends a review or a dispute. [lost]: the bank gave a disputed payment back to the payer.
  Future<void> closeReview(String txnId, String note, {bool lost = false}) =>
      _run(() => db.rpc<void>('sa_online_close', params: {'p_txn_id': txnId, 'p_note': note, 'p_lost': lost}));

  /// [action] is `check`, `refund` (with a [reason]) or `retry_split`.
  Future<void> act(String action, String txnId, {String? reason}) =>
      _call('pay-admin', {'action': action, 'txn_id': txnId, 'reason': ?reason});
}

final paymentsRepositoryProvider =
    Provider<PaymentsRepository>((ref) => PaymentsRepository(ref.watch(supabaseClientProvider)));

/// Whether rent can be paid online. When it cannot be read the button stays: the server decides anyway.
final onlineRentProvider = FutureProvider.autoDispose<bool>((ref) {
  holdForSession(ref);
  return ref.watch(paymentsRepositoryProvider).onlineRent();
});
final myOnlinePaymentsProvider = FutureProvider.autoDispose<List<OnlinePayment>>((ref) {
  holdForSession(ref);
  return ref.watch(paymentsRepositoryProvider).myPayments();
});
final ownerRentRouteProvider = FutureProvider.autoDispose
    .family<RentRoute?, String>((ref, id) => ref.watch(paymentsRepositoryProvider).ownerRoute(id));
final ownerOnlineRentProvider = FutureProvider.autoDispose
    .family<List<OwnerOnlineRent>, String>((ref, id) => ref.watch(paymentsRepositoryProvider).ownerPayments(id));

final paySetupProvider =
    FutureProvider.autoDispose<PaySetup>((ref) => ref.watch(paymentsRepositoryProvider).setup(), retry: (_, _) => null);
final payOverviewProvider =
    FutureProvider.autoDispose<PayOverview>((ref) => ref.watch(paymentsRepositoryProvider).overview());
final propertyRoutesProvider =
    FutureProvider.autoDispose<List<PropertyRoute>>((ref) => ref.watch(paymentsRepositoryProvider).routes());
final adminPaymentsProvider = FutureProvider.autoDispose.family<List<AdminPayment>, ({String view, int limit})>(
  (ref, ask) => ref.watch(paymentsRepositoryProvider).payments(ask.view, limit: ask.limit),
);
