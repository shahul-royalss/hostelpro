/// The owner home's "Check-outs" notice (round 3, R6): requests waiting, check-outs scheduled
/// and residents who left in the last 30 days, across every PG the owner has. Hidden when there
/// is nothing to say, and quietly absent if the read fails (the list screen has its own errors).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/stay.dart';
import '../../../data/repositories/stay_repository.dart';
import '../../../shared/clay/clay.dart';
import '../../warden/checkout/warden_checkouts_screen.dart';

class CheckoutsNotice extends ConsumerWidget {
  const CheckoutsNotice({super.key, required this.hostelId, this.padding = EdgeInsets.zero});

  /// The PG the list opens on.
  final String? hostelId;
  final EdgeInsetsGeometry padding;

  static String summaryLine(CheckoutSummary s) => [
        if (s.pending > 0) '${s.pending} waiting',
        if (s.scheduled > 0) '${s.scheduled} scheduled',
        if (s.recent > 0) '${s.recent} checked out in 30 days',
      ].join(' · ');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(ownerCheckoutSummaryProvider).value;
    if (s == null || s.isEmpty) return const SizedBox.shrink();
    final open = hostelId == null
        ? null
        : () => Navigator.of(context).push(CheckoutRequestsScreen.route(hostelId!));
    return Padding(
      padding: padding,
      child: ListRowCard(
        icon: ClayIcons.moveOut,
        title: 'Check-outs',
        subtitle: summaryLine(s),
        trailing: s.pending > 0
            ? CountBadge(count: s.pending, semanticLabel: '${s.pending} waiting')
            : null,
        semanticLabel: 'Check-outs, ${summaryLine(s)}',
        onTap: open,
      ),
    );
  }
}
