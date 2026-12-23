/// Find your PG, landlord, shop owner or group — the step after Your details.
///
/// "Near you" uses the approximate position, asked for in words first; "Search by name or city"
/// needs nothing. The server lists only places of the kind this account signed up for, and rows
/// never carry an address or an owner's contact.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/i18n.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/device/signup_device.dart';
import '../../../data/models/signup.dart';
import '../../../data/models/workspace_category.dart';
import '../../../data/providers.dart' show workspaceProvider;
import '../../../data/repositories/signup_repository.dart';
import '../../../shared/clay/clay.dart';
import '../../../shared/glass/glass.dart';
import '../../auth/auth_scaffold.dart';
import '../../common/form_parts.dart';
import '../../student/pg/pg_profile_page.dart';
import '../../student/pg/pg_widgets.dart';
import '../signup_widgets.dart';

class FindPgScreen extends ConsumerStatefulWidget {
  const FindPgScreen({
    super.key,
    required this.onRequested,
    required this.onEditDetails,
    this.declined,
    this.sendRequest,
    this.forStaff = false,
    this.browseOnly = false,
  });

  /// Round 6: a tenant who already lives in a PG browses other PGs from their profile. Pages and
  /// photos only: moving needs their owner to check them out first (the owner's choice), so
  /// there is no request button.
  static Route<void> browseRoute() => MaterialPageRoute(
        builder: (_) => FindPgScreen(
          browseOnly: true,
          onRequested: (_) {},
          onEditDetails: () {},
        ),
      );

  /// The request was sent; [String] is the PG's name for the waiting screen.
  final ValueChanged<String> onRequested;
  final VoidCallback onEditDetails;

  /// The last request, when a PG said no — its note is shown at the top.
  final JoinRequest? declined;

  /// Sends the request; defaults to the tenant's `st_request_join`.
  final Future<void> Function(String hostelId, String? message)? sendRequest;

  /// A staff applicant (R8): staff copy, and no "Your details" step.
  final bool forStaff;

  final bool browseOnly;

  @override
  ConsumerState<FindPgScreen> createState() => _FindPgScreenState();
}

class _FindPgScreenState extends ConsumerState<FindPgScreen> {
  final _query = TextEditingController();
  List<HostelHit>? _hits;

  /// True while [_hits] is the opening list rather than an answer to a search.
  bool _browsing = false;
  bool _searching = false;
  String? _note;
  String? _error;
  String? _requesting;

  /// The two refusals the fix for is on the previous step.
  static const _needsDetails = {
    'Add your phone number in Your details first.',
    'Add a profile photo before sending a request.',
  };

  @override
  void initState() {
    super.initState();
    _browse();
  }

  /// Round 6: PGs to look at before anything is typed. A failure here is quiet — search and
  /// "Near you" are right there — and an answer that comes after a search is dropped.
  Future<void> _browse() async {
    try {
      final hits = await ref.read(signupApiProvider).browseHostels();
      if (!mounted || _hits != null || _searching) return;
      setState(() {
        _hits = hits;
        _browsing = true;
      });
    } on SignupFailure {
      // Nothing to say.
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _nearby() async {
    setState(() {
      _searching = true;
      _note = null;
      _error = null;
    });
    final outcome = await ref.read(deviceLocatorProvider).locate(
          explain: () => askInWords(
            context,
            title: 'Search near you?',
            message: 'Apnivaas will ask your phone for your location to list the places near '
                'you. It is used for this search only and is not saved. You can search by '
                'name or city instead.',
          ),
        );
    if (!mounted) return;
    switch (outcome) {
      case LocationFix(:final latitude, :final longitude):
        await _run(() => ref.read(signupApiProvider).nearbyHostels(latitude, longitude));
      case LocationSkipped():
        setState(() => _searching = false);
      case LocationUnavailable(:final message):
        setState(() {
          _searching = false;
          _note = message;
        });
    }
  }

  Future<void> _search() async {
    FocusScope.of(context).unfocus();
    final q = _query.text.trim();
    if (q.length < 2) {
      setState(() => _error = 'Type at least 2 letters of the name or city.');
      return;
    }
    setState(() {
      _searching = true;
      _note = null;
      _error = null;
    });
    await _run(() => ref.read(signupApiProvider).searchHostels(q));
  }

  Future<void> _run(Future<List<HostelHit>> Function() call) async {
    try {
      final hits = await call();
      if (!mounted) return;
      setState(() {
        _searching = false;
        _hits = hits;
        _browsing = false;
      });
    } on SignupFailure catch (f) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = f.message;
      });
    }
  }

  Future<void> _request(HostelHit hit) async {
    final category = ref.read(workspaceProvider);
    final message = await showApnivaasSheet<String>(
      context: context,
      title: widget.forStaff
          ? 'Ask ${hit.name} to add you as staff?'
          : 'Ask ${hit.name} to add you?',
      subtitle: widget.forStaff || category == WorkspaceCategory.other
          ? 'The owner sees your name, phone number and email.'
          : category.isPg
              ? 'The owner and warden see your details, photo and documents.'
              : 'The owner sees your details, photo and documents.',
      builder: (ctx) => _RequestSheet(question: widget.forStaff ? null : category.joinQuestion),
    );
    if (message == null || !mounted) return;
    setState(() {
      _requesting = hit.hostelId;
      _error = null;
    });
    try {
      final send = widget.sendRequest;
      if (send != null) {
        await send(hit.hostelId, message);
      } else {
        await ref.read(signupApiProvider).requestJoin(hit.hostelId, message: message);
      }
      if (!mounted) return;
      widget.onRequested(hit.name);
    } on SignupFailure catch (f) {
      if (!mounted) return;
      setState(() {
        _requesting = null;
        _error = f.message;
      });
    }
  }

  Future<void> _view(HostelHit hit) async {
    if (widget.browseOnly) {
      await Navigator.of(context).push(PgProfilePage.route(hit.hostelId, title: hit.name));
      return;
    }
    final go = await Navigator.of(context).push(
      PgProfilePage.route(hit.hostelId, title: hit.name, requestLabel: 'Request to join'),
    );
    if (go == true && mounted && _requesting == null) await _request(hit);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final hits = _hits;
    final category = ref.watch(workspaceProvider);
    final declined = widget.declined;
    final children = <Widget>[
        if (widget.browseOnly) ...[
          const SizedBox(height: Space.xs),
          const InfoNote(
            message: 'You are only looking here. To move, ask your owner to check you out first; '
                'then you can send a request.',
          ),
        ] else ...[
          const SizedBox(height: Space.md),
          AuthHeading(
            title: widget.forStaff
                ? context.tr('Join as {role}', {'role': context.tr(category.staff.title)})
                : category.findTitle,
            message: widget.forStaff
                ? 'Find your workplace and ask the owner to add you. They choose your role.'
                : 'Pick yours and send the owner a request.',
            icon: widget.forStaff ? category.staff.icon : category.icon,
          ),
        ],
        if (declined != null) ...[
          const SizedBox(height: Space.md),
          InfoBanner(
            title: '${declined.hostelName} could not accept your request',
            message: declined.decisionNote ?? 'You can ask another owner.',
          ),
        ],
        const SizedBox(height: Space.md),
        OutlinedButton.icon(
          onPressed: _searching ? null : _nearby,
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.near_me_rounded),
          label: Text(context.tr(category.nearLabel)),
        ),
        const SizedBox(height: Space.sm),
        TextField(
          controller: _query,
          enabled: !_searching,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            labelText: context.tr('Search by name or city'),
            suffixIcon: IconButton(
              tooltip: context.tr('Search'),
              icon: const Icon(Icons.search_rounded),
              onPressed: _searching ? null : _search,
            ),
          ),
        ),
        if (_note != null) ...[
          const SizedBox(height: Space.xs),
          FormNote(_note!, tone: FormNoteTone.warning),
        ],
        if (_error != null) ...[
          const SizedBox(height: Space.xs),
          FormNote(_error!),
          if (!widget.forStaff && _needsDetails.contains(_error))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: widget.onEditDetails,
                child: Text(context.tr('Go to Your details')),
              ),
            ),
        ],
        const SizedBox(height: Space.md),
        if (_searching)
          const Padding(
            padding: EdgeInsets.all(Space.lg),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (hits != null && hits.isEmpty)
          const EmptyState(
            title: 'Nothing found',
            body: 'Try another name or city, or ask the owner which name they use on Apnivaas.',
            icon: ClayIcons.rooms,
            compact: true,
          )
        else if (hits != null) ...[
          if (_browsing) ...[
            Text(context.tr(category.listTitle), style: t.textTheme.titleMedium),
            const SizedBox(height: Space.sm),
          ],
          for (final hit in hits) ...[
            _HitCard(
              hit: hit,
              busy: _requesting == hit.hostelId,
              onRequest: widget.browseOnly || _requesting != null ? null : () => _request(hit),
              showRequest: !widget.browseOnly,
              onView: () => _view(hit),
            ),
            const SizedBox(height: Space.sm),
          ],
        ],
    ];
    if (widget.browseOnly) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr(category.browseLabel))),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.huge),
          children: children,
        ),
      );
    }
    return SignupPage(
      showSignOut: true,
      // Round 6: staff have no details step behind this one, so back leaves sign-up.
      onBack: widget.forStaff ? () => leaveSignup(context, ref) : widget.onEditDetails,
      children: children,
    );
  }
}

class _HitCard extends StatelessWidget {
  const _HitCard({
    required this.hit,
    required this.busy,
    required this.onRequest,
    required this.onView,
    this.showRequest = true,
  });

  final HostelHit hit;
  final bool busy;
  final VoidCallback? onRequest;
  final VoidCallback onView;
  final bool showRequest;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final muted = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final kind = [hit.typeLabel, ?hit.genderLabel].map(context.tr).join(' · ');
    return GlassCard(
      onTap: onView,
      semanticLabel: 'View ${hit.name}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PgLogo(path: hit.logoPath),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(hit.name, style: t.textTheme.titleMedium),
                    Text(kind, style: muted),
                    if (hit.place.isNotEmpty) Text(hit.place, style: muted),
                  ],
                ),
              ),
              if (hit.distanceLabel != null) ...[
                const SizedBox(width: Space.xs),
                StatusChip(label: hit.distanceLabel!, tone: StatusTone.neutral),
              ],
            ],
          ),
          const SizedBox(height: Space.xs),
          RatingLine(average: hit.ratingAvg, count: hit.ratingCount, dense: true),
          if (hit.amenities.isNotEmpty) ...[
            const SizedBox(height: Space.xs),
            AmenityChips(amenities: hit.amenities, limit: 3),
          ],
          const SizedBox(height: Space.sm),
          if (showRequest)
            BusyFilledButton(label: 'Request to join', busy: busy, onPressed: onRequest),
          Center(
            child: TextButton(
              onPressed: onView,
              child: Text(context.tr('See photos and reviews')),
            ),
          ),
        ],
      ),
    );
  }
}

/// The one question this kind of owner asks, and a message. The answer goes first in the
/// message, which is where the owner reads it; both are optional, so nobody is stopped here.
class _RequestSheet extends StatefulWidget {
  const _RequestSheet({this.question});
  final JoinQuestion? question;

  @override
  State<_RequestSheet> createState() => _RequestSheetState();
}

class _RequestSheetState extends State<_RequestSheet> {
  /// `st_request_join` refuses a message over 300 characters. The answer has its own share.
  static const _limit = 300;
  static const _answerLimit = 60;

  final _message = TextEditingController();
  final _typed = TextEditingController();
  String? _picked;

  @override
  void dispose() {
    _message.dispose();
    _typed.dispose();
    super.dispose();
  }

  void _send() {
    final question = widget.question;
    final answer = _picked ?? _typed.text.trim();
    final note = _message.text.trim();
    Navigator.of(context).pop([
      if (question != null && answer.isNotEmpty) '${question.prefix}: $answer',
      if (note.isNotEmpty) note,
    ].join('. '));
  }

  @override
  Widget build(BuildContext context) {
    final question = widget.question;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        Space.lg,
        0,
        Space.lg,
        Space.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (question != null && question.choices.isNotEmpty) ...[
              GroupLabel(question.question),
              ChoicePills<String>(
                options: {for (final c in question.choices) c: c},
                selected: _picked,
                onSelected: (c) => setState(() => _picked = c),
              ),
              const SizedBox(height: Space.sm),
            ] else if (question != null) ...[
              TextField(
                controller: _typed,
                maxLength: _answerLimit,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: context.tr(question.question)),
              ),
              const SizedBox(height: Space.xs),
            ],
            TextField(
              controller: _message,
              // Room for "Moving in: Not sure yet. " and its like in front.
              maxLength: question == null ? _limit : _limit - _answerLimit - 20,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: context.tr('Message (optional)')),
            ),
            const SizedBox(height: Space.sm),
            BusyFilledButton(label: 'Send request', onPressed: _send),
          ],
        ),
      ),
    );
  }
}
