/// Tell us about your PG, property, shops or group — an owner's last step.
///
/// THE QUESTIONS FOLLOW THE CHOICE MADE ON STEP 2 ([WorkspaceCategory]). Everybody is asked for a
/// name, what it is, how many there are, and where. Only a PG is asked who it is for and how many
/// beds a room has; floors are asked where a building has them.
///
/// One call, `ow_create_first_hostel`. The server checks every field again and refuses in its
/// own sentences; a sentence whose `hint` names a field is shown under that field.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/i18n.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/device/signup_device.dart';
import '../../../data/models/signup.dart';
import '../../../data/repositories/signup_repository.dart';
import '../../auth/auth_scaffold.dart';
import '../../auth/verify_email_screen.dart';
import '../../common/form_parts.dart';
import '../../common/map_pin.dart';
import '../signup_widgets.dart';
import '../../../data/models/workspace_category.dart';
import '../../../data/providers.dart' show workspaceProvider;

const genderPolicies = <String, String>{'boys': 'Boys', 'girls': 'Girls', 'coed': 'Co-ed'};

/// What the owner typed, handed on so Book a demo can prefill the PG name and city.
typedef CreatedPg = ({FirstHostel hostel, String name, String city, bool alreadySetUp});

class PgDetailsScreen extends ConsumerStatefulWidget {
  const PgDetailsScreen({super.key, required this.onCreated});

  final ValueChanged<CreatedPg> onCreated;

  @override
  ConsumerState<PgDetailsScreen> createState() => _PgDetailsScreenState();
}

class _PgDetailsScreenState extends ConsumerState<PgDetailsScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _locality = TextEditingController();
  final _city = TextEditingController();
  final _pincode = TextEditingController();
  final _floors = TextEditingController(text: '1');
  final _rooms = TextEditingController();
  final _beds = TextEditingController(text: '2');

  /// What the owner tapped; until then the first kind, which is the usual one.
  PropertyKind? _picked;
  String? _gender;
  LocationFix? _pin;
  bool _locating = false;
  String? _locationNote;
  bool _busy = false;
  String? _error;
  Map<String, String> _fieldErrors = const {};

  WorkspaceCategory get _category => ref.read(workspaceProvider);
  PropertyKind get _kind => _picked ?? _category.kinds.first;

  @override
  void dispose() {
    for (final c in [_name, _address, _locality, _city, _pincode, _floors, _rooms, _beds]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _useLocation() async {
    setState(() {
      _locating = true;
      _locationNote = null;
    });
    final outcome = await ref.read(deviceLocatorProvider).locate(
          explain: () => askInWords(
            context,
            title: 'Use your location?',
            message: 'Apnivaas will ask your phone for your exact location to set the pin on '
                'the map. People looking for a place see the pin and can open it in Google '
                'Maps. You can skip this and type the address only.',
          ),
        );
    if (!mounted) return;
    setState(() {
      _locating = false;
      switch (outcome) {
        case LocationFix():
          _pin = outcome;
        case LocationSkipped():
          break;
        case LocationUnavailable(:final message):
          _locationNote = message;
      }
    });
  }

  /// Round 6: drop the pin exactly, on a map.
  Future<void> _pickOnMap() async {
    final fix = await pickPinOnMap(context, latitude: _pin?.latitude, longitude: _pin?.longitude);
    if (fix == null || !mounted) return;
    setState(() {
      _pin = fix;
      _locationNote = null;
    });
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _fieldErrors = const {};
    });
    final isPg = _category.isPg, kind = _kind;
    final genderOk = !isPg || _gender != null;
    if (!(_form.currentState?.validate() ?? false) || !genderOk) {
      setState(() => _fieldErrors = {
            if (!genderOk) 'gender_policy': 'Choose Boys, Girls or Co-ed.',
          });
      return;
    }
    setState(() => _busy = true);
    final name = _name.text.trim(), city = _city.text.trim();
    try {
      final hostel = await ref.read(signupApiProvider).createFirstHostel(
            name: name,
            propertyType: kind.wire,
            genderPolicy: isPg ? _gender! : '',
            address: _address.text.trim(),
            locality: _locality.text.trim(),
            city: city,
            pincode: _pincode.text.trim(),
            floors: kind.hasFloors ? int.parse(_floors.text.trim()) : 1,
            rooms: int.parse(_rooms.text.trim()),
            bedsPerRoom: isPg ? int.parse(_beds.text.trim()) : 1,
            latitude: _pin?.latitude,
            longitude: _pin?.longitude,
          );
      if (!mounted) return;
      widget.onCreated((hostel: hostel, name: name, city: city, alreadySetUp: false));
    } on SignupFailure catch (f) {
      if (!mounted) return;
      // A double tap (or a retry after a lost answer) lands here; it is success.
      if (f.message == 'Your PG is already set up.') {
        widget.onCreated((
          hostel: const FirstHostel(hostelId: '', name: ''),
          name: name,
          city: city,
          alreadySetUp: true,
        ));
        return;
      }
      setState(() {
        _busy = false;
        final field = f.field;
        if (field != null && _knownFields.contains(field)) {
          _fieldErrors = {field: f.message};
          _form.currentState?.validate();
        } else {
          _error = f.message;
        }
      });
    }
  }

  static const _knownFields = {
    'name', 'property_type', 'gender_policy', 'address', 'locality', 'city', 'pincode', //
    'floors', 'rooms', 'beds_per_room', 'latitude', 'longitude',
  };

  String? _server(String field) {
    final message = _fieldErrors[field];
    return message == null ? null : context.tr(message);
  }

  String? _range(String? v, int min, int max, String sentence) {
    final n = int.tryParse((v ?? '').trim());
    return (n == null || n < min || n > max) ? context.tr(sentence) : null;
  }

  String? _length(String? v, int min, int max, String sentence) {
    final n = (v ?? '').trim().length;
    return (n < min || n > max) ? context.tr(sentence) : null;
  }

  @override
  Widget build(BuildContext context) {
    final category = ref.watch(workspaceProvider);
    final isPg = category.isPg;
    final kind = _kind;
    final digits = [FilteringTextInputFormatter.digitsOnly];
    Widget gap() => const SizedBox(height: Space.sm);

    TextFormField number(TextEditingController c, String label, String? Function(String?) check) =>
        TextFormField(
          controller: c,
          enabled: !_busy,
          keyboardType: TextInputType.number,
          inputFormatters: digits,
          decoration: InputDecoration(labelText: context.tr(label)),
          validator: check,
        );
    final numbers = [
      if (kind.hasFloors)
        number(_floors, 'Floors',
            (v) => _server('floors') ?? _range(v, 1, 50, 'Floors must be between 1 and 50.')),
      number(_rooms, kind.countLabel,
          (v) => _server('rooms') ?? _range(v, 1, 500, 'Enter a number between 1 and 500.')),
      if (isPg)
        number(
            _beds,
            'Beds per room',
            (v) =>
                _server('beds_per_room') ??
                _range(v, 1, 20, 'Beds per room must be between 1 and 20.')),
    ];

    return SignupPage(
      showSignOut: true,
      onBack: _busy ? null : () => leaveSignup(context, ref),
      children: [
        const SizedBox(height: Space.md),
        const StepIndicator(step: 5),
        const SizedBox(height: Space.md),
        AuthHeading(
          title: category.setupTitle,
          message: 'Your first month is free. You can change these later.',
          icon: category.icon,
        ),
        const SizedBox(height: Space.md),
        Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _name,
                enabled: !_busy,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: context.tr(category.nameLabel)),
                validator: (v) =>
                    _server('name') ?? _length(v, 2, 120, 'Enter a name (2 to 120 characters).'),
              ),
              GroupLabel(category.kindQuestion, error: _fieldErrors['property_type']),
              ChoicePills<PropertyKind>(
                options: {for (final k in category.kinds) k: k.label},
                selected: kind,
                enabled: !_busy,
                onSelected: (k) => setState(() => _picked = k),
              ),
              if (isPg) ...[
                GroupLabel('For', error: _fieldErrors['gender_policy']),
                ChoicePills<String>(
                  options: genderPolicies,
                  selected: _gender,
                  enabled: !_busy,
                  onSelected: (v) => setState(() => _gender = v),
                ),
              ],
              gap(),
              // Short numbers share a row where they fit; large text or a long label gives each
              // its own line rather than squeezing three labels into a 360dp row.
              LayoutBuilder(builder: (context, box) {
                final wide =
                    isPg && box.maxWidth / MediaQuery.textScalerOf(context).scale(1) > 330;
                if (!wide) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, field) in numbers.indexed) ...[if (i > 0) gap(), field],
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, field) in numbers.indexed) ...[
                      if (i > 0) const SizedBox(width: Space.xs),
                      Expanded(child: field),
                    ],
                  ],
                );
              }),
              const GroupLabel('Where is it?'),
              TextFormField(
                controller: _address,
                enabled: !_busy,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: context.tr('Full address')),
                validator: (v) =>
                    _server('address') ??
                    _length(v, 5, 500, 'Enter the full address (5 to 500 characters).'),
              ),
              gap(),
              TextFormField(
                controller: _locality,
                enabled: !_busy,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: context.tr('Locality')),
                validator: (v) =>
                    _server('locality') ??
                    _length(v, 2, 120, 'Enter the locality (2 to 120 characters).'),
              ),
              gap(),
              TextFormField(
                controller: _city,
                enabled: !_busy,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: context.tr('City')),
                validator: (v) =>
                    _server('city') ?? _length(v, 2, 80, 'Enter the city (2 to 80 characters).'),
              ),
              gap(),
              TextFormField(
                controller: _pincode,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [...digits, LengthLimitingTextInputFormatter(6)],
                decoration: InputDecoration(labelText: context.tr('Pincode')),
                validator: (v) =>
                    _server('pincode') ??
                    (RegExp(r'^[1-9]\d{5}$').hasMatch((v ?? '').trim())
                        ? null
                        : context.tr('Enter a valid 6-digit pincode.')),
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.md),
        _LocationRow(
          pinned: _pin != null,
          busy: _locating,
          onUse: _busy || _locating ? null : _useLocation,
          onMap: _busy || _locating ? null : _pickOnMap,
          onClear: _busy ? null : () => setState(() => _pin = null),
        ),
        if (_locationNote != null) ...[
          const SizedBox(height: Space.xs),
          FormNote(_locationNote!, tone: FormNoteTone.warning),
        ],
        if (_server('latitude') ?? _server('longitude') case final pinError?) ...[
          const SizedBox(height: Space.xs),
          FormNote(pinError),
        ],
        if (_error != null) ...[
          const SizedBox(height: Space.sm),
          FormNote(_error!),
          // The server's exact sentence: it decides whether the way to fix it is offered.
          if (_error == 'Verify your email address before adding a PG.')
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const VerifyEmailScreen()),
                ),
                child: Text(context.tr('Verify my email')),
              ),
            ),
        ],
        const SizedBox(height: Space.md),
        BusyFilledButton(
          label: category.createLabel,
          busy: _busy,
          onPressed: _busy ? null : _submit,
        ),
      ],
    );
  }
}

class _LocationRow extends StatelessWidget {
  const _LocationRow({
    required this.pinned,
    required this.busy,
    required this.onUse,
    required this.onMap,
    required this.onClear,
  });

  final bool pinned;
  final bool busy;
  final VoidCallback? onUse;
  final VoidCallback? onMap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (pinned) {
      return Row(
        children: [
          Icon(Icons.place_rounded, color: t.colorScheme.primary),
          const SizedBox(width: Space.xs),
          Expanded(child: Text(context.tr('Map pin set'), style: t.textTheme.bodyMedium)),
          TextButton(onPressed: onMap, child: Text(context.tr('Adjust'))),
          TextButton(onPressed: onClear, child: Text(context.tr('Remove'))),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.tonalIcon(
          key: const Key('signup-pin-map'),
          onPressed: onMap,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.map_rounded),
          label: Text(context.tr('Set the pin on the map (optional)')),
        ),
        const SizedBox(height: Space.xs),
        OutlinedButton.icon(
          onPressed: onUse,
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: busy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.my_location_rounded),
          label: Text(context.tr('Use my current location')),
        ),
      ],
    );
  }
}
