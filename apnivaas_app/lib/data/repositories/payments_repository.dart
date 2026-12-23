/// Every online-payment call the app makes, for tenants, owners and the Super Admin.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/perf/session_keep_alive.dart';
import '../models/payments.dart';
import '../models/upi.dart';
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

  Future<RentWay> rentWay() => _run(() async => RentWay.fromJson(await db.rpc<Map>('st_rent_way')));

  Future<List<OnlinePayment>> myPayments() => _rows('st_payu_payments', OnlinePayment.fromJson);

  /// Asks about [month]'s rent. With [open] it also starts a payment of exactly [paise]; the server
  /// refuses when the amount owed has changed.
  Future<PayReply> rent(String month, {bool open = false, int? paise, String? email, bool restart = false}) async =>
      PayReply.fromJson(await _call('payu-checkout', {
        'purpose': 'rent',
        'action': open ? 'open' : 'status',
        'month': month,
        if (open) 'expected_paise': paise,
        'email': ?email,
        if (restart) 'restart': true,
      }));

  /// Tells the owner that [paise] went to [upi], the UPI ID the tenant saw. It marks nothing as paid.
  Future<DirectReply> directRentSent(String month, {required int paise, required String upi, String? utr}) =>
      _run(() async {
        final r = await db.rpc<Map>('st_direct_rent_sent', params: {
          'p_month': month,
          'p_amount_paise': paise,
          'p_upi_id': upi,
          'p_utr': utr,
        });
        return (state: '${r['state']}', id: r['id'] as String?, paise: (r['amount_paise'] as num?)?.toInt());
      });

  Future<void> withdrawDirectRent(String id) =>
      _run(() => db.rpc<void>('st_direct_rent_withdraw', params: {'p_id': id}));

  // ── Owner ──

  Future<OwnerRentSetup> ownerSetup(String hostelId) =>
      _run(() async => OwnerRentSetup.fromJson(await db.rpc<Map>('ow_payu_status', params: {'p_hostel_id': hostelId})));

  Future<List<OwnerOnlineRent>> ownerPayments(String hostelId) =>
      _rows('ow_payu_payments', OwnerOnlineRent.fromJson, {'p_hostel_id': hostelId});

  /// Every property's payments that wait for the owner's answer, then the answered ones.
  Future<List<DirectRent>> directRents() => _rows('ow_direct_rents', DirectRent.fromJson);

  Future<void> decideDirectRent(String id, {required bool received, String? note}) => _run(
    () => db.rpc<void>('ow_direct_rent_decide', params: {'p_id': id, 'p_received': received, 'p_note': note}),
  );

  Future<void> setDirectRent(String hostelId, {required bool on, required bool business}) => _run(
    () => db.rpc<void>('ow_set_direct_rent', params: {'p_hostel_id': hostelId, 'p_on': on, 'p_business': business}),
  );

  Future<void> transferArrived(String payoutId) =>
      _run(() => db.rpc<void>('ow_payu_payout_received', params: {'p_payout_id': payoutId}));

  Future<void> saveSendTo(String hostelId, {required String upi, required String payee}) => _run(
    () => db.rpc<dynamic>('ow_set_upi_settings', params: {
      'p_hostel_id': hostelId,
      'p_upi_vpa': normalizeVpa(upi),
      'p_payee_name': payee.trim(),
    }),
  );

  // ── Super Admin ──

  Future<PayuSetup> setup() async => PayuSetup.fromJson(await _call('payu-admin', {'action': 'setup'}));
  Future<PayOverview> overview() => _run(() async => PayOverview.fromJson(await db.rpc<Map>('sa_payu_overview')));
  Future<List<PropertyRoute>> routes() => _rows('sa_payu_routes', PropertyRoute.fromJson);
  Future<List<Payable>> payables() => _rows('sa_payu_payables', Payable.fromJson);
  Future<List<AdminPayment>> payments(String view, {int limit = 50}) =>
      _rows('sa_payu_payments', AdminPayment.fromJson, {'p_view': view, 'p_limit': limit});

  /// One payment as it is now, whatever its state.
  Future<AdminPayment?> payment(String txnId) async =>
      (await _rows('sa_payu_payments', AdminPayment.fromJson, {'p_txn_id': txnId})).firstOrNull;

  Future<void> setRoute(String hostelId, RentRoute? route, {String? childKey, String? approvalRef}) => _run(
    () => db.rpc<void>('sa_set_payu_route', params: {
      'p_hostel_id': hostelId,
      'p_route': route?.wire,
      'p_child_key': childKey,
      'p_approval_ref': approvalRef,
    }),
  );

  Future<void> recordTransfer(List<String> txnIds, {required String bankRef, required int paise, required DateTime on}) =>
      _run(() => db.rpc<dynamic>('sa_record_payu_payout', params: {
        'p_txn_ids': txnIds,
        'p_bank_ref': bankRef,
        'p_amount_paise': paise,
        'p_paid_on': on.toIso8601String().substring(0, 10),
      }));

  Future<void> undoTransfer(String payoutId) =>
      _run(() => db.rpc<void>('sa_undo_payu_payout', params: {'p_payout_id': payoutId}));

  /// Ends a review or a dispute. [lost]: the bank gave a disputed payment back to the payer.
  Future<void> closeReview(String txnId, String note, {bool lost = false}) =>
      _run(() => db.rpc<void>('sa_payu_close', params: {'p_txn_id': txnId, 'p_note': note, 'p_lost': lost}));

  /// [action] is `check`, `refund` (with a [reason]) or `retry_split`.
  Future<void> act(String action, String txnId, {String? reason}) =>
      _call('payu-admin', {'action': action, 'txn_id': txnId, 'reason': ?reason});
}

final paymentsRepositoryProvider =
    Provider<PaymentsRepository>((ref) => PaymentsRepository(ref.watch(supabaseClientProvider)));

/// How rent is paid now. When it cannot be read the online button stays: the server decides anyway.
final rentWayProvider = FutureProvider.autoDispose<RentWay>((ref) {
  holdForSession(ref);
  return ref.watch(paymentsRepositoryProvider).rentWay();
});
final myOnlinePaymentsProvider = FutureProvider.autoDispose<List<OnlinePayment>>((ref) {
  holdForSession(ref);
  return ref.watch(paymentsRepositoryProvider).myPayments();
});
final ownerRentSetupProvider = FutureProvider.autoDispose
    .family<OwnerRentSetup, String>((ref, id) => ref.watch(paymentsRepositoryProvider).ownerSetup(id));
final ownerOnlineRentProvider = FutureProvider.autoDispose
    .family<List<OwnerOnlineRent>, String>((ref, id) => ref.watch(paymentsRepositoryProvider).ownerPayments(id));
final directRentsProvider = FutureProvider.autoDispose<List<DirectRent>>(
  (ref) => ref.watch(paymentsRepositoryProvider).directRents(),
  retry: (_, _) => null,
);

final payuSetupProvider =
    FutureProvider.autoDispose<PayuSetup>((ref) => ref.watch(paymentsRepositoryProvider).setup(), retry: (_, _) => null);
final payOverviewProvider =
    FutureProvider.autoDispose<PayOverview>((ref) => ref.watch(paymentsRepositoryProvider).overview());
final propertyRoutesProvider =
    FutureProvider.autoDispose<List<PropertyRoute>>((ref) => ref.watch(paymentsRepositoryProvider).routes());
final payablesProvider =
    FutureProvider.autoDispose<List<Payable>>((ref) => ref.watch(paymentsRepositoryProvider).payables());
final adminPaymentsProvider = FutureProvider.autoDispose.family<List<AdminPayment>, ({String view, int limit})>(
  (ref, ask) => ref.watch(paymentsRepositoryProvider).payments(ask.view, limit: ask.limit),
);
