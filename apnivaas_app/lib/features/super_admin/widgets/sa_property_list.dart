library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/tokens.dart';
import '../../../data/models/models.dart';
import '../../../data/providers.dart';
import '../../../shared/clay/clay.dart';
import '../../common/refresh.dart';
import '../data/sa_providers.dart';
import 'sa_ui.dart';

/// The properties [filter] asks for, page by page. Properties and Money, Plans are this one list
/// with different cards. Searching and filtering happen in Postgres, over every property.
class SaPropertyList extends ConsumerStatefulWidget {
  const SaPropertyList({super.key, required this.filter, required this.card, required this.empty, this.onClear});

  final NotifierProvider<SaHostelFilter, SaHostelQuery> filter;
  final Widget Function(SaHostelRow) card;
  final EmptyState Function(SaHostelQuery) empty;

  /// Runs with "Show all", to clear a search field as well.
  final VoidCallback? onClear;

  @override
  ConsumerState<SaPropertyList> createState() => _SaPropertyListState();
}

class _SaPropertyListState extends ConsumerState<SaPropertyList> {
  late final _scroll = ScrollController()..addListener(_onScroll);

  /// Why the next page did not load. After a failure it is asked for by a tap, not by scrolling.
  AppFailure? _moreError;
  bool _loadingMore = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 400) _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _moreError != null) return;
    _loadingMore = true;
    final failure = await ref.read(saHostelListProvider(ref.read(widget.filter)).notifier).loadMore();
    _loadingMore = false;
    if (mounted && failure != null) setState(() => _moreError = failure);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(widget.filter, (_, _) {
      _moreError = null;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
    final query = ref.watch(widget.filter);
    const padding = EdgeInsets.fromLTRB(Space.md, Space.sm, Space.md, 96);

    void recheck() {
      ref.invalidate(saStatsProvider);
      ref.invalidate(saHostelListProvider(query));
    }

    return RefreshIndicator(
      onRefresh: () {
        ref.invalidate(saHostelListProvider(query));
        ref.invalidate(saHostelCountsProvider);
        return settleRefresh(context, () => ref.read(saHostelListProvider(query).future));
      },
      child: saAsync<PagedResult<SaHostelRow>>(
        ref.watch(saHostelListProvider(query)),
        loading: () => ListView(padding: padding, children: const [ListSkeleton(rows: 5)]),
        error: (e) => ListView(
          padding: padding,
          children: [SaError(error: e, onRetry: () => ref.invalidate(saHostelListProvider(query)))],
        ),
        data: (page) => page.isEmpty
            ? ListView(padding: padding, children: [_empty(query, recheck)])
            : ListView.separated(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: padding,
                itemCount: page.items.length + 1,
                separatorBuilder: (_, _) => const SizedBox(height: Space.sm),
                itemBuilder: (_, i) => i < page.items.length
                    ? widget.card(page.items[i])
                    : SaLoadMoreFooter(
                        hasMore: page.hasMore,
                        shown: page.items.length,
                        noun: 'property',
                        many: 'properties',
                        error: _moreError,
                        onRetry: () {
                          setState(() => _moreError = null);
                          _loadMore();
                        },
                      ),
              ),
      ),
    );
  }

  /// The view answers an account that may not see it with no rows, so an empty page is believed only
  /// when the platform's figures did come back. See [SaEmptyVerdict].
  Widget _empty(SaHostelQuery query, VoidCallback recheck) => switch (saEmptyVerdict(ref.watch(saStatsProvider))) {
    SaEmptyVerdict.pending => const ListSkeleton(rows: 3),
    SaEmptyVerdict.unverified => SaUnverified(
      title: 'The list did not load',
      message: 'Apnivaas could not check whether there really are no properties. Try again.',
      onRetry: recheck,
    ),
    SaEmptyVerdict.refused => const SaNotPermitted(),
    SaEmptyVerdict.credentialDead => const SaSessionEnded(),
    SaEmptyVerdict.confirmed => query.isFiltered
        ? EmptyState(
            icon: ClayIcons.navProperty,
            title: (query.search ?? '').isEmpty ? 'No properties here' : 'No property found',
            body: (query.search ?? '').isEmpty ? 'Nothing is in this list now.' : 'Try another name, owner or address.',
            actionLabel: 'Show all',
            onAction: () {
              ref.read(widget.filter.notifier).clear();
              widget.onClear?.call();
            },
          )
        : widget.empty(query),
  };
}
