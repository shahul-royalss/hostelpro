library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/tokens.dart';
import '../../../data/models/models.dart';
import '../../../shared/clay/clay.dart';
import '../../../shared/glass/glass.dart';
import '../../shell/staff_profile_sheet.dart';
import '../../student/widgets/format.dart' show rupees;
import '../../../data/device/apps_launcher.dart';
import '../../../data/repositories/signup_repository.dart' show SignupFailure;
import '../../../shared/person_avatar.dart' show MyHeaderAvatar;
import '../../../shared/sign_in_again.dart';
import '../data/sa_models.dart';
import '../data/sa_providers.dart';

/// The Super Admin's own small kit: formatters, the header and tabs of its places, the
/// not-showing-data states, and the handful of shapes that repeat across its screens.
///
/// WHY THIS IS NOT AN IMPORT FROM features/owner OR features/warden. Each role in this app owns
/// its vocabulary, and the three kits have genuinely diverged: a warden's `StatusPill` speaks
/// bed and fee states, an owner's `StatusChip` is built for one hostel's dashboard, and nothing
/// in either knows what an expired subscription does to a hostel — which is the single most
/// important sentence on these screens. Copying a widget across features would be the wrong
/// trade; what is shared lives in shared/glass and core/theme, and both are used here.
///
/// Nothing below hardcodes a colour, a radius, a duration or a spacing value. They all come
/// from core/theme/tokens.dart — including the tint behind the not-showing-data panels, which
/// goes through ApnivaasSemantics.chipFill/chipBorder rather than an alpha typed in by eye. A
/// literal alpha is a light-theme alpha painted twice: the dark theme needs a different one to
/// land on the same contrast ratio, and only the token knows that.
///
/// The claim is about tokens, not about every number in the file. An intrinsic dimension that
/// belongs to one widget and to nothing else — the 116dp label column in [SaDetailRow], the 8dp
/// track in [SaMeter] — is stated where it is used, because a token nobody else can spend is
/// not a token.

// ─────────────────────────────────────────────────────────────────────────────
// FORMATTERS
// ─────────────────────────────────────────────────────────────────────────────

final NumberFormat _rupees = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final NumberFormat _plain = NumberFormat.decimalPattern('en_IN');
final DateFormat _day = DateFormat('d MMM yyyy');
final DateFormat _dayShort = DateFormat('d MMM');
final DateFormat _stamp = DateFormat('d MMM, HH:mm');

/// Money, to the rupee, in Indian grouping.
///
/// `#,##,##0`, not `#,###`. Twelve lakh rendered as `1,200,000` is read by an Indian owner as
/// `12,00,000` — out by a factor of ten on their own platform revenue.
String money(num amount) => _rupees.format(amount);

/// Whole paise as rupees, with the paise only when there are some.
String paiseLabel(int paise) => rupees(paise / 100);

/// A count, grouped the Indian way. 12,00,000 hostels is not a realistic number; 1,20,000
/// residents is, eventually.
String count(num n) => _plain.format(n);

/// '24 Aug 2026'.
String dateLabel(DateTime d) => _day.format(d);

/// '24 Aug' — for a range where the year is already established.
String dayLabel(DateTime d) => _dayShort.format(d);

/// '24 Aug, 14:05' in the reader's own zone. Timestamps arrive from Postgres in UTC.
String stampLabel(DateTime d) => _stamp.format(d.toLocal());

/// 'YYYY-MM' → 'August 2026'.
String monthLabel(String periodMonth) {
  final parts = periodMonth.split('-');
  if (parts.length != 2) return periodMonth;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  if (year == null || month == null || month < 1 || month > 12) return periodMonth;
  return DateFormat('MMMM yyyy').format(DateTime(year, month));
}

/// How long ago, in the shortest exact form. [now] is injectable so this is testable.
String relativeTime(DateTime when, {DateTime? now}) {
  final at = when.toLocal();
  final gap = (now ?? DateTime.now()).difference(at);
  // A negative gap means the device clock is behind the server's. "in 3 minutes" would look
  // like a bug in the app rather than in the clock.
  if (gap.isNegative || gap.inMinutes < 1) return 'just now';
  if (gap.inMinutes < 60) return '${gap.inMinutes}m ago';
  if (gap.inHours < 24) return '${gap.inHours}h ago';
  if (gap.inDays < 7) return '${gap.inDays}d ago';
  return dayLabel(at);
}

/// '1 hostel' / '9 hostels'. Kept here so no screen invents its own pluralisation.
String plural(int n, String singular, {String? many}) =>
    '${count(n)} ${n == 1 ? singular : (many ?? '${singular}s')}';

/// The plan's end in a few words, from the server's own `days_left`. Null: no plan at all.
String daysLeftLabel(int? daysLeft) {
  if (daysLeft == null) return 'No plan';
  if (daysLeft < 0) return 'Ended ${plural(-daysLeft, 'day')} ago';
  if (daysLeft == 0) return 'Ends today';
  if (daysLeft == 1) return 'Ends tomorrow';
  return '${plural(daysLeft, 'day')} left';
}

// ─────────────────────────────────────────────────────────────────────────────
// STATES
// ─────────────────────────────────────────────────────────────────────────────

/// Whether a property can be written to, and how its state reads.
///
/// writable = hostel.status === "active" && subscriptionState !== "expired", as in lib/permissions.ts
/// of the website. The database decides; this only says what to draw.
extension SaHostelState on SaHostelRow {
  bool get isWritable =>
      hostelStatus == HostelStatus.active && subState != SubscriptionState.expired;

  bool get suspended => hostelStatus == HostelStatus.suspended;
  bool get planOver => (daysLeft ?? -1) < 0;

  /// The one word for this property in a list.
  (String, StatusTone) get stateChip {
    if (suspended) return ('Suspended', StatusTone.error);
    if (!isWritable || planOver) return ('Read-only', StatusTone.error);
    return planChip;
  }

  /// The one word for its plan.
  (String, StatusTone) get planChip {
    if (daysLeft == null) return ('No plan', StatusTone.error);
    if (planOver) return ('Ended', StatusTone.error);
    if (daysLeft! <= SaPropertyFilter.soon) return (daysLeftLabel(daysLeft), StatusTone.warning);
    return ('Active', StatusTone.success);
  }

  String get planLine => subEnd == null
      ? 'No plan yet'
      : '${planOver ? 'Plan ended' : 'Plan until'} ${dateLabel(subEnd!)}';
}

Color severityTone(BuildContext context, AlertSeverity severity) => switch (severity) {
  AlertSeverity.low => context.tones.muted,
  AlertSeverity.medium => context.tones.info,
  AlertSeverity.high => context.tones.warning,
  AlertSeverity.critical => context.tones.error,
};

/// A canonical or theme-resolved tone as the clay [StatusTone] a [StatusChip] speaks.
StatusTone saStatusTone(BuildContext context, Color tone) {
  final t = context.tones;
  final c = t.resolve(tone);
  if (c == t.success) return StatusTone.success;
  if (c == t.warning) return StatusTone.warning;
  if (c == t.error) return StatusTone.error;
  if (c == t.info) return StatusTone.info;
  if (c == t.muted) return StatusTone.neutral;
  return StatusTone.brand;
}

// ─────────────────────────────────────────────────────────────────────────────
// STRUCTURE
// ─────────────────────────────────────────────────────────────────────────────

/// The forest header of one of the five places: the account photo, then the title.
class SaHeader extends StatelessWidget {
  const SaHeader({super.key, required this.title, this.greeting});

  final String title;
  final String? greeting;

  @override
  Widget build(BuildContext context) => AppHeader(
    title: title,
    greeting: greeting,
    leading: MyHeaderAvatar(onTap: () => showStaffProfile(context)),
  );
}

/// The tabs inside a place. Which one is open lives in [selected], so Home and a notification can
/// open one. A tab is built when it is first shown and keeps its place in the list afterwards.
class SaTabbed extends ConsumerStatefulWidget {
  const SaTabbed({super.key, required this.selected, required this.tabs, required this.children});

  final NotifierProvider<SaTab, int> selected;

  /// The name of each tab and how many things wait in it.
  final List<(String, int)> tabs;
  final List<Widget> children;

  @override
  ConsumerState<SaTabbed> createState() => _SaTabbedState();
}

class _SaTabbedState extends ConsumerState<SaTabbed> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(
    length: widget.tabs.length,
    vsync: this,
    initialIndex: ref.read(widget.selected),
    animationDuration: Motion.base,
  )..addListener(_moved);

  void _moved() {
    if (_tabs.indexIsChanging || ref.read(widget.selected) == _tabs.index) return;
    ref.read(widget.selected.notifier).go(_tabs.index);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(widget.selected, (_, index) {
      if (index != _tabs.index) _tabs.animateTo(index);
    });
    final t = Theme.of(context);
    return Column(
      children: [
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
          labelPadding: const EdgeInsets.symmetric(horizontal: Space.sm),
          labelStyle: t.textTheme.titleMedium,
          unselectedLabelStyle: t.textTheme.titleMedium,
          unselectedLabelColor: t.colorScheme.onSurfaceVariant,
          dividerColor: t.colorScheme.outlineVariant,
          tabs: [
            for (final (label, waiting) in widget.tabs)
              Tab(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label),
                    if (waiting > 0) ...[
                      const SizedBox(width: Space.tight),
                      UnconstrainedBox(child: CountBadge(count: waiting, semanticLabel: '$waiting waiting')),
                    ],
                  ],
                ),
              ),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [for (final child in widget.children) _Kept(child: child)],
          ),
        ),
      ],
    );
  }
}

class _Kept extends StatefulWidget {
  const _Kept({required this.child});
  final Widget child;
  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// One row of filters. It scrolls sideways when the words do not fit.
class SaChips<T> extends StatelessWidget {
  const SaChips({super.key, required this.options, required this.selected, required this.onSelected, this.padding = EdgeInsets.zero});

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: padding,
      child: Row(
        children: [
          for (final (i, (value, label)) in options.indexed) ...[
            if (i > 0) const SizedBox(width: Space.xs),
            ChoiceChip(
              label: Text(label),
              selected: value == selected,
              showCheckmark: false,
              onSelected: (_) => onSelected(value),
            ),
          ],
        ],
      ),
    ),
  );
}

/// The size of a button that sits beside others in a card. The app's own is as wide as the card.
ButtonStyle saSmallButton(BuildContext context, {Color? ink}) => OutlinedButton.styleFrom(
  minimumSize: const Size(0, Space.huge),
  padding: const EdgeInsets.symmetric(horizontal: Space.md),
  textStyle: Theme.of(context).textTheme.titleMedium,
  foregroundColor: ink,
  side: ink == null ? null : BorderSide(color: ink),
);

/// A pull-to-refresh list around one read, with its loading, empty and failed states.
class SaListOf<T> extends StatelessWidget {
  const SaListOf({
    super.key,
    required this.value,
    required this.empty,
    required this.row,
    required this.onRefresh,
    this.top = const [],
    this.more,
  });

  final AsyncValue<List<T>> value;
  final EmptyState empty;
  final Widget Function(T) row;
  final Future<void> Function() onRefresh;
  final List<Widget> top;
  final Widget? more;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onRefresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(Space.md, Space.md, Space.md, Space.huge),
      children: [
        ...top,
        ...switch (value) {
          AsyncValue(:final value?) when value.isEmpty => [empty],
          AsyncValue(:final value?) => [
            for (final item in value) ...[row(item), const SizedBox(height: Space.sm)],
            ?more,
          ],
          AsyncValue(:final error?) => [
            EmptyState.error(message: SignupFailure.from(error).message, onRetry: onRefresh),
          ],
          _ => const [ListSkeleton(rows: 4)],
        },
      ],
    ),
  );
}

/// "The switch is on" and what else a tap did, said at the bottom of the screen.
void saSay(BuildContext context, String message) => ScaffoldMessenger.maybeOf(context)
  ?..hideCurrentSnackBar()
  ..showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating, duration: Motion.readMessage),
  );

/// Opens the dialler with the number typed in; where that is not possible, copies the number.
class SaCallButton extends ConsumerWidget {
  const SaCallButton({super.key, required this.name, required this.phone});
  final String name, phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    tooltip: 'Call $name',
    icon: const Icon(Icons.call_outlined, size: IconSize.md),
    onPressed: () async {
      if (await ref.read(appsLauncherProvider).dial(phone)) return;
      await Clipboard.setData(ClipboardData(text: phone));
      if (context.mounted) saSay(context, 'This device cannot call. The number is copied.');
    },
  );
}

/// A pushed page inside the console — the hostel detail and the create wizard.
///
/// Uses the same glass header as a tab, with a back affordance, rather than a Material AppBar:
/// two different bars in one role's navigation is the fastest way to make an app feel assembled
/// rather than designed.
class SaPage extends StatelessWidget {
  const SaPage({
    super.key,
    required this.title,
    required this.child,
    this.eyebrow,
    this.actions = const [],
    this.onRefresh,
    this.bottomBar,
    this.scrollable = true,
  });

  final String title;
  final String? eyebrow;
  final List<Widget> actions;
  final Widget child;
  final Future<void> Function()? onRefresh;
  final Widget? bottomBar;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);

    Widget body = child;
    if (scrollable) {
      body = SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          Space.md,
          Space.md,
          Space.md,
          Space.xxl + (bottomBar == null ? MediaQuery.paddingOf(context).bottom : 0),
        ),
        child: child,
      );
    }
    if (onRefresh != null) {
      body = RefreshIndicator(onRefresh: onRefresh!, child: body);
    }

    // The forest header every pushed screen in the app now opens with (OwnerSubpageHeader).
    return Scaffold(
      backgroundColor: t.scaffoldBackgroundColor,
      body: Column(
        children: [
          AppHeader(
            leading: const HeaderBackButton(),
            greeting: eyebrow == null ? null : _sentenceCase(eyebrow!),
            title: title,
            actions: actions,
          ),
          Expanded(child: body),
        ],
      ),
      bottomNavigationBar: bottomBar,
    );
  }
}

/// A section label — the design's 12px uppercase rule (4:161 "SUBSCRIPTION HEALTH", 4:179
/// "PG GROWTH (6 MONTHS)", 4:202 "RECENT SECURITY ALERTS").
///
/// IT USED TO BE A 20/700 TITLE, and that was the single biggest thing making this console look
/// like a different app from its own mockup. `screen-dashboard` has no 20pt type anywhere: the
/// heaviest thing on the page is a KPI figure at 16/700, and sections are separated by a hairline
/// rule plus a small caps label in the tertiary ink. A 20pt heading over a 16pt number inverts
/// that — the furniture outranks the data.
///
/// [accent] is the design's right-hand figure, set in the gold (4:180). It is the one place on
/// a section header where a number may appear, so it is typed as a String the caller has already
/// computed from real rows rather than as free-form widgets.
///
/// [domain] puts the domain's coloured icon before the caps label — the violet building before
/// "HOSTEL ONBOARDING", the gold shield before "SECURITY ALERTS" — so a section is found by its
/// colour before its label is read, the same way the other kits' `SectionHeading` does it.
/// Drawn at [DomainIconSize.sm]: a 12px caps label beside a 40dp box would be the furniture
/// outranking the data again. See [ApnivaasDomain] for the rule that keeps this from a rainbow.
/// 'SUPER ADMIN' → 'Super admin': the clay header's greeting line is sentence case.
String _sentenceCase(String s) {
  final lower = s.trim().toLowerCase();
  return lower.isEmpty ? lower : lower[0].toUpperCase() + lower.substring(1);
}

/// The console's card: the clay kit's surface (ListGroup / StatTile) — white, a hairline edge,
/// the surface radius — with a press scale when it is tappable. [weight] is accepted so the
/// FlatSurface call sites it replaced read the same; the clay look has one card fill.
class SaCard extends StatelessWidget {
  const SaCard({
    super.key,
    required this.child,
    this.weight = GlassWeight.thin,
    this.borderRadius = Radii.rSurface,
    this.padding,
    this.border = true,
    this.onTap,
    this.semanticLabel,
  });

  final Widget child;
  final GlassWeight weight;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool border;
  final VoidCallback? onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget card = Material(
      color: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius,
        side: border
            ? BorderSide(color: scheme.outlineVariant, width: Strokes.hairline)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: padding == null ? child : Padding(padding: padding!, child: child),
      ),
    );
    if (onTap != null) card = PressScale(child: card);
    if (semanticLabel != null) {
      card = Semantics(label: semanticLabel, container: true, child: card);
    }
    return card;
  }
}

/// A tinted state pill. Never filled: a row of saturated chips turns a list into a bag of
/// sweets and stops any one of them meaning anything. The alphas come from ApnivaasSemantics,
/// which measured them against the 11px text that sits on top.
class SaPill extends StatelessWidget {
  const SaPill({super.key, required this.label, required this.tone, this.icon});

  final String label;
  final Color tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return StatusChip(label: label, tone: saStatusTone(context, tone), icon: icon);
  }
}

/// A labelled value on a detail sheet. Wraps rather than truncating: an address and an owner's
/// email are the two things somebody copies off this screen by hand.
class SaDetailRow extends StatelessWidget {
  const SaDetailRow({
    super.key,
    required this.label,
    required this.value,
    this.tone,
    this.trailing,
  });

  final String label;
  final String value;
  final Color? tone;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final name = Text(label, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant));
    final text = Text(
      value,
      style: tone == null
          ? t.textTheme.titleSmall
          : t.textTheme.titleSmall?.copyWith(color: context.tones.resolve(tone!)),
    );
    final stacked = MediaQuery.textScalerOf(context).scale(1) >= 1.6;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: trailing == null ? 0 : Space.huge),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: trailing == null ? Space.xs : 0),
        child: Row(
          children: [
            Expanded(
              child: stacked
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [name, text])
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 104, child: name),
                        const SizedBox(width: Space.xs),
                        Expanded(child: text),
                      ],
                    ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// THE NOT-SHOWING-DATA STATES — loading, empty, failed, unverified, refused
//
// FIVE, AND EACH ONE LOOKS DIFFERENT, because they lead to opposite actions. "No overdue
// tasks" and "we could not reach the server" are not the same sentence; a dash where a number
// should be is read as a zero; and a panel that quietly fails to draw tells the reader nothing
// is wrong when something is. A skeleton pulses, an empty state is plain, a failure is drawn in
// error tone with a retry, an unverified answer is drawn in info tone with a way to resolve it,
// and a refusal is drawn in warning tone with no retry at all — because retrying a refusal
// cannot work, and an affordance that cannot work is a lie with a button on it.
// ─────────────────────────────────────────────────────────────────────────────

/// Draws one async section: skeleton, error, or content.
///
/// GO THROUGH THIS RATHER THAN CALLING `.when` DIRECTLY. Riverpod 3 retries a failed provider
/// on its own, and while a retry is pending the state is `AsyncLoading` that still carries the
/// previous error — `hasError` true AND `isLoading` true. `.when()` with its default flags takes
/// the loading branch, so a query that fails shows a skeleton that pulses forever and the error
/// state written for it is never once rendered. `skipLoadingOnReload` is what fixes it; a first
/// load, which has no previous state, still shows the skeleton, which is the one time a skeleton
/// is the right answer.
Widget saAsync<T>(
  AsyncValue<T> value, {
  required Widget Function(T value) data,
  required Widget Function(Object error) error,
  required Widget Function() loading,
}) {
  return value.when(
    skipLoadingOnRefresh: true,
    skipLoadingOnReload: true,
    data: data,
    error: (e, _) => error(e),
    loading: loading,
  );
}

/// A placeholder block, sized like the thing it stands in for.
class SaSkeleton extends StatefulWidget {
  const SaSkeleton({super.key, this.width, this.height = 14, this.radius = Radii.control});

  final double? width;
  final double height;
  final double radius;

  @override
  State<SaSkeleton> createState() => _SaSkeletonState();
}

class _SaSkeletonState extends State<SaSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: Motion.slow);

  @override
  void initState() {
    super.initState();
    _pulse.repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final box = Container(
      width: widget.width,
      height: widget.height,
      decoration: BoxDecoration(
        color: Skeleton.colorOf(context),
        borderRadius: BorderRadius.circular(widget.radius),
      ),
    );
    // Someone who asked the OS to reduce motion usually had a reason. The placeholder still
    // appears; it just stops breathing.
    if (MediaQuery.disableAnimationsOf(context)) return box;
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.45,
        end: 1,
      ).animate(CurvedAnimation(parent: _pulse, curve: Motion.move)),
      child: box,
    );
  }
}

/// A skeleton in the shape of a card.
class SaSkeletonCard extends StatelessWidget {
  const SaSkeletonCard({super.key, this.lines = 2, this.height});

  final int lines;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: Radii.rSurface,
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
          width: Strokes.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const SaSkeleton(width: 96, height: 10),
          const SizedBox(height: Space.sm),
          for (var i = 0; i < lines; i++) ...[
            SaSkeleton(width: i.isEven ? double.infinity : 180, height: 14),
            if (i != lines - 1) const SizedBox(height: Space.xs),
          ],
        ],
      ),
    );
  }
}

/// Nothing to show, and that is fine — said out loud, because an empty list and a failed one
/// look identical when neither says anything.
class SaEmpty extends StatelessWidget {
  const SaEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.compact = false,
    this.tone,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final bool compact;

  /// The glyph's colour. A DOMAIN tone (`ApnivaasDomain.money.tone`) for an emptiness that is
  /// neutral-to-good news about one area — "Nothing has lapsed" on the money tab, "Nothing
  /// outstanding" on the security console. Canonical or resolved; it is resolved for the
  /// theme here. Null is the outline ink, which is what a read that did not land keeps: a
  /// withheld series or a missing figures row is not something to paint in an area's colour.
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final ink = tone == null ? t.colorScheme.onSurfaceVariant : context.tones.resolve(tone!);
    final disc = compact ? Space.xxl : Space.huge;
    // The clay EmptyState's shape — a tinted disc, a Manrope title, one plain line — kept to
    // an IconData because the console's empties name states the clay art set has no picture
    // for (a withheld series, a refusal).
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? Space.sm : Space.lg),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: disc,
            height: disc,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: context.tones.chipFill(ink), shape: BoxShape.circle),
            child: Icon(icon, size: compact ? IconSize.sm : IconSize.md, color: ink),
          ),
          const SizedBox(width: Space.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.textTheme.titleMedium),
                if (message != null) ...[
                  const SizedBox(height: Space.xxs),
                  Text(
                    message!,
                    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
                  ),
                ],
                if (action != null) ...[
                  const SizedBox(height: Space.sm),
                  Align(alignment: Alignment.centerLeft, child: action!),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SaError extends StatelessWidget {
  const SaError({super.key, required this.error, this.onRetry, this.compact = false});

  final Object error;
  final VoidCallback? onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tones = context.tones;
    final tone = tones.error;
    final guidance = saErrorGuidance(error);
    // A dead credential is the one terminal state with a recovery that is neither a retry nor
    // an errand: it is one tap, and the console owes the reader that tap rather than a sentence
    // ending in "sign in again" and no way to.
    final needsSignIn = AppFailure.from(error).needsSignIn;
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: Radii.rSurface,
        border: Border.all(color: tones.chipBorder(tone)),
        color: tones.chipFill(tone),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline_rounded, size: IconSize.md, color: tone),
              const SizedBox(width: Space.xs),
              Expanded(child: Text(guidance.title, style: t.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: Space.xxs),
          Text(guidance.next, style: t.textTheme.bodySmall),
          if (!compact && needsSignIn) ...[
            const SizedBox(height: Space.sm),
            const Align(alignment: Alignment.centerLeft, child: SignInAgainButton(outlined: true)),
          ] else if (guidance.canRetry && onRetry != null && !compact) ...[
            const SizedBox(height: Space.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: IconSize.sm),
                label: const Text('Try again'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// What went wrong, said in the Super Admin's terms, and whether a retry is honest.
///
/// EXHAUSTIVE OVER A SEALED TYPE on purpose: a tenth failure kind added to the data layer
/// becomes a compile error here rather than a silently generic message. The wording differs from
/// the owner's and the warden's versions because the reader differs — a platform admin is the
/// person who FIXES an expired subscription rather than the person blocked by one.
({String title, String next, bool canRetry}) saErrorGuidance(Object error) {
  final failure = AppFailure.from(error);
  return switch (failure) {
    OfflineFailure() => (
      title: 'No connection',
      next: 'This phone cannot reach Apnivaas. Reconnect, then pull down to refresh.',
      canRetry: true,
    ),
    // ═══ READ THE NOTE BEFORE REWORDING THIS ═══
    // This sentence is the one that cost a live debugging session. It was shown to the platform
    // owner — signed in as the super admin, on an aal2 session the server was perfectly willing
    // to serve — because his access token had expired an hour earlier and the client had
    // quietly fallen back to the anon key, which `rpc_sa_dashboard()` refuses with zero rows in
    // exactly the same shape as a real impostor. He spent the session auditing an account that
    // was never broken.
    //
    // The wording is unchanged and still correct, because the DATA LAYER no longer produces
    // this failure for a dead session: rpcRowOrRefusal only names a refusal when the token that
    // asked was alive (data/repositories/repository.dart), and a dead one becomes
    // SessionExpiredFailure below. This branch now means what it says.
    AccessDeniedFailure() => (
      title: 'Not permitted',
      next:
          'This console is for the Super Admin account. Sign in with that account to '
          'see platform data.',
      canRetry: false,
    ),
    SessionExpiredFailure() => (
      title: 'Sign-in expired',
      next:
          'Your sign-in ran out and could not be renewed, so the server answered nobody. '
          'This is not about your account or your role — sign in again.',
      canRetry: false,
    ),
    ReadOnlyFailure() => (
      title: 'Hostel is read-only',
      next: 'That hostel refuses writes until its subscription is renewed.',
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

/// What an empty answer from a Super Admin read actually means.
///
/// WHY THIS IS A FOUR-VALUED TYPE AND NOT A BOOLEAN. rpc_sa_dashboard and rpc_sa_hostels both
/// end in `where app.is_super_admin()`, so a refusal arrives as ZERO ROWS rather than as a 403.
/// A single empty result therefore cannot tell "not permitted" from "nothing on the platform" —
/// the console decides by corroborating with a second read, the dashboard, and that second read
/// is itself a read: it can be in flight, and it can fail.
///
/// THE BUG THIS TYPE EXISTS TO MAKE UNWRITEABLE was
///
///     emptyIsRefusal: stats.value == null && !stats.isLoading
///
/// which is equally true of a dashboard that FAILED and one that was refused. A platform admin
/// whose connection dropped for one request was told they are not allowed to see their own
/// platform — wrong, and alarming in a way "we could not reach the server" is not.
enum SaEmptyVerdict {
  /// The corroborating read has not answered yet, so nothing can be concluded and nothing is
  /// claimed. Drawn as the loading state it is.
  pending,

  /// The corroborating read failed for a reason that says nothing either way — no signal, a
  /// timeout, a 5xx. Refused and genuinely-empty cannot be told apart from here, and picking
  /// either would be a claim about the platform, or about this account, that nothing on the
  /// device supports. Drawn as [SaUnverified], which offers the only thing that can settle it.
  unverified,

  /// The corroborating read came back with nothing, or refused outright: this account is not
  /// the Super Admin. Drawn as [SaNotPermitted].
  refused,

  /// THE CORROBORATING READ DIED WITH THE TOKEN. Added 2026-09-01, and it is the fifth value
  /// because the four above have no honest home for it:
  ///
  ///   · [refused] would repeat the original bug one layer up — the account is not the problem;
  ///   · [unverified] says "we could not check, check again", and Check again cannot work,
  ///     which makes it a dead end wearing a recovery — precisely what SaUnverified's own
  ///     documentation forbids;
  ///   · [confirmed] would draw an empty platform for the person paid to notice one.
  ///
  /// Drawn as [SaSessionEnded], which carries the one control that does work.
  credentialDead,

  /// The corroborating read returned real figures, so this account can see platform data and
  /// the emptiness in front of it is the truth. Only here may an empty state be drawn.
  confirmed,
}

/// Reads the verdict off the corroborating provider — `saStatsProvider` at every call site.
///
/// A VALUE BEATS A FAILED REFRESH. If the dashboard answered once, that answer is still the best
/// evidence about who this account is; a refresh that timed out afterwards has not changed it,
/// and demoting a known answer to "we cannot tell" on every dropped packet would make the
/// console flicker between two explanations of the same screen.
///
/// ═══ A FAILED CORROBORATION IS NOT ONE THING ═══
/// It used to be: every error became [SaEmptyVerdict.unverified], "we could not check — check
/// again". Two of the errors that reach here cannot be answered by checking again.
///
/// A read that came back 42501 HAS told us who this account is; the console can say so, and
/// saying "we cannot tell" instead is a different lie from the one this file was written to
/// kill but a lie all the same. And a read that failed because the sign-in expired has told us
/// about the TOKEN and nothing about the account — Check again will fail identically for as
/// long as the token stays dead, so offering it is the unreachable button the empty-state rules
/// exist to forbid.
SaEmptyVerdict saEmptyVerdict(AsyncValue<Object?> corroborating) {
  if (corroborating.hasValue) {
    return corroborating.value == null ? SaEmptyVerdict.refused : SaEmptyVerdict.confirmed;
  }
  if (corroborating.hasError) {
    final failure = AppFailure.from(corroborating.error!);
    if (failure.needsSignIn) return SaEmptyVerdict.credentialDead;
    // Deliberately AccessDeniedFailure and not `isRefusal`: a ReadOnlyFailure is about a
    // hostel's subscription, which says nothing about whether this account may read the
    // platform, and rounding it up to "not permitted" would invent a verdict again.
    if (failure is AccessDeniedFailure) return SaEmptyVerdict.refused;
    return SaEmptyVerdict.unverified;
  }
  return SaEmptyVerdict.pending;
}

/// Nothing came back, and the read that would have said why did not come back either.
///
/// Says only what is known. The two explanations it is caught between — an empty platform and a
/// refused account — lead to opposite actions, so naming one of them at random is worse than
/// naming neither, and drawing this as an empty list is naming one of them at random.
///
/// The retry is not decoration: [onRetry] re-runs the corroborating read together with the list,
/// which is the only thing that can turn this state into an answer.
class SaUnverified extends StatelessWidget {
  const SaUnverified({
    super.key,
    required this.title,
    required this.message,
    required this.onRetry,
    this.action,
  });

  final String title;
  final String message;

  /// Required, deliberately. This state exists because a read can be repeated; a panel that says
  /// "we could not check" and offers no way to check is a dead end wearing an explanation.
  final VoidCallback onRetry;

  /// A second way out where one exists — clearing the filters, when filters are on.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tones = context.tones;
    final tone = tones.info;
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: Radii.rSurface,
        border: Border.all(color: tones.chipBorder(tone)),
        color: tones.chipFill(tone),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.help_outline_rounded, size: IconSize.md, color: tone),
              const SizedBox(width: Space.xs),
              Expanded(child: Text(title, style: t.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: Space.xxs),
          Text(message, style: t.textTheme.bodySmall),
          const SizedBox(height: Space.sm),
          // Wrap rather than Row: two buttons and a 360dp phone is the case where a Row overflows
          // and the recovery the panel is built around goes off the edge of the screen.
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            children: [
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded, size: IconSize.sm),
                label: const Text('Check again'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
              ),
              ?action,
            ],
          ),
        ],
      ),
    );
  }
}

/// The one state that is neither loading, empty nor broken: the RPC answered, with nothing,
/// because the caller is not the Super Admin.
///
/// rpc_sa_dashboard and rpc_sa_hostels both end in `where app.is_super_admin()`, so they return
/// ZERO ROWS rather than a 403. Drawing that as "no hostels on the platform" would be a lie to
/// the one person who could tell it was one.
class SaNotPermitted extends StatelessWidget {
  const SaNotPermitted({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: Radii.rSurface,
        border: Border.all(color: context.tones.chipBorder(context.tones.warning)),
        color: context.tones.chipFill(context.tones.warning),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, size: IconSize.md, color: context.tones.warning),
              const SizedBox(width: Space.xs),
              Expanded(child: Text('Platform data withheld', style: t.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: Space.xxs),
          Text(
            'The server returned no platform figures for this account. That is what it does '
            'for anyone who is not the Super Admin — it is not a sign that the platform is '
            'empty. Sign in with the Super Admin account.',
            style: t.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// THE PANEL [SaNotPermitted] WAS BEING SHOWN INSTEAD OF.
///
/// Same shape, opposite subject. [SaNotPermitted] is about the reader: the server looked at who
/// you are and declined. This one is about the credential: the server was never asked on your
/// behalf at all, because the token this app was holding had run out and could not be renewed.
/// The platform is fine, the account is fine, and one tap fixes it.
///
/// Drawn in the INFO tone, not the warning tone [SaNotPermitted] wears. A dead sign-in is
/// ordinary — this instance produces one most days — and painting it as a security event is how
/// a routine expiry gets escalated into an account audit, which is exactly what happened.
class SaSessionEnded extends StatelessWidget {
  const SaSessionEnded({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final tones = context.tones;
    final tone = tones.info;
    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: Radii.rSurface,
        border: Border.all(color: tones.chipBorder(tone)),
        color: tones.chipFill(tone),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.schedule_rounded, size: IconSize.md, color: tone),
              const SizedBox(width: Space.xs),
              Expanded(child: Text('Your sign-in expired', style: t.textTheme.titleMedium)),
            ],
          ),
          const SizedBox(height: Space.xxs),
          Text(
            'This console could not ask the server on your behalf, so nothing here is a '
            'statement about the platform or about your account. Sign in again to carry on.',
            style: t.textTheme.bodySmall,
          ),
          const SizedBox(height: Space.sm),
          const Align(alignment: Alignment.centerLeft, child: SignInAgainButton(outlined: true)),
        ],
      ),
    );
  }
}

/// Copies one value and says so. Used for the owner's email and phone here, and for the
/// temporary password in the credentials dialog.
///
/// SAYS "COPIED" RATHER THAN ANIMATING SILENTLY. On the password dialog this is the difference
/// between an admin who knows the value is on their clipboard and one who taps Done on a
/// credential that is gone forever.
class SaCopyButton extends StatefulWidget {
  const SaCopyButton({super.key, required this.text, required this.label, this.expanded = false});

  final String text;

  /// What was copied, for the confirmation and for screen readers: "phone number", "password".
  final String label;

  /// A full-width labelled button rather than a bare icon.
  final bool expanded;

  @override
  State<SaCopyButton> createState() => _SaCopyButtonState();
}

class _SaCopyButtonState extends State<SaCopyButton> {
  bool _copied = false;

  /// THE FAILURE IS SAID OUT LOUD. `Clipboard.setData` goes over a MethodChannel and can
  /// throw — a platform that refuses the clipboard, a channel that is not up yet. Unhandled,
  /// the tick never appeared and nothing else did either: the one-time password this button
  /// exists for was "copied" as far as the person could tell, and was gone by the time they
  /// found out otherwise.
  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.text));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'This device would not take the ${widget.label} — it is still on '
              'screen above, so it can be written down.',
            ),
            behavior: SnackBarBehavior.floating,
            duration: Motion.readMessage,
          ),
        );
      return;
    }
    if (!mounted) return;
    setState(() => _copied = true);
    // Long enough to be read, short enough that a second copy is obviously a second copy.
    await Future<void>.delayed(Motion.confirmed);
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final icon = _copied ? Icons.check_rounded : Icons.copy_rounded;
    if (widget.expanded) {
      return OutlinedButton.icon(
        onPressed: _copy,
        icon: Icon(icon, size: IconSize.sm),
        label: Text(_copied ? 'Copied' : 'Copy ${widget.label}'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
      );
    }
    return IconButton(
      onPressed: _copy,
      tooltip: _copied ? 'Copied' : 'Copy ${widget.label}',
      icon: Icon(icon, size: IconSize.md),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// THE DASHBOARD'S OWN SHAPES — screen-dashboard, node 4:125
// ─────────────────────────────────────────────────────────────────────────────

/// The last row of a paginated console list: still loading, failed, or the honest total.
///
/// IT EXISTS BECAUSE THE SPINNER USED TO BE UNCONDITIONAL. Both paginated tabs asked for the
/// next page from a scroll listener with `unawaited(...loadMore())` and drew a turning circle
/// whenever `hasMore` was true. `PagedNotifier.loadMore` RETURNS its failure rather than
/// throwing — that is its whole contract — so a page that did not load threw the reason away
/// and left a spinner turning under the rows for ever. A platform admin on a hotel Wi-Fi saw a
/// list that was still loading and never would be, with nothing to tap and nothing to read.
///
/// The count is a claim about the LIST, never about the platform: "20 hostels shown" is true
/// whether or not page three exists, where "20 hostels" would not be.
class SaLoadMoreFooter extends StatelessWidget {
  const SaLoadMoreFooter({
    super.key,
    required this.hasMore,
    required this.shown,
    required this.noun,
    this.many,
    this.error,
    this.onRetry,
  });

  final bool hasMore;
  final int shown;
  final String noun;
  final String? many;

  /// Non-null when the last attempt at the next page failed.
  final AppFailure? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final failure = error;

    if (failure != null) {
      return Padding(
        padding: const EdgeInsets.only(top: Space.md),
        child: Column(
          children: [
            Text(failure.message, style: t.textTheme.bodySmall, textAlign: TextAlign.center),
            const SizedBox(height: Space.xs),
            TextButton(onPressed: onRetry, child: const Text('Load more')),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: Space.md),
      child: Center(
        child: hasMore
            ? const SizedBox(
                height: 22,
                width: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text('${plural(shown, noun, many: many)} shown', style: t.textTheme.bodySmall),
      ),
    );
  }
}

