/// WHAT SOMEBODY SIGNS UP TO MANAGE, and every word that goes with it.
///
/// The four [WorkspaceCategory.wire] values are the server's (`hostels.workspace_category`, and
/// `category` in the sign-up calls) and never change. Everything else here is what the app says:
/// who the people are, what each of them is asked, and what one rented unit is called. A screen
/// that needs such a word takes it from here, so a landlord is never told about "your PG".
library;

import '../../core/auth/social_sign_in.dart' show SignupPersona;
import '../../shared/clay/clay_icons.dart';

/// One card on the "Who's using Apnivaas?" step.
class RoleWords {
  const RoleWords(this.title, this.description, this.icon);

  final String title;
  final String description;
  final String icon;
}

/// One answer to "what is it?" on the owner's form; [wire] is `hostels.property_type`.
class PropertyKind {
  const PropertyKind(this.wire, this.label, this.countLabel, {this.hasFloors = true});

  final String wire;
  final String label;

  /// The label of the "how many" field, which follows the answer: "How many flats?"
  final String countLabel;

  /// False where a floor is not a useful question: separate houses, stalls, a group of people.
  final bool hasFloors;
}

/// The one thing an owner of this kind wants to know before accepting somebody. The answer goes
/// at the front of the request's message as "[prefix]: answer".
class JoinQuestion {
  const JoinQuestion(this.question, this.prefix, [this.choices = const []]);

  final String question;
  final String prefix;

  /// Empty means a short text field.
  final List<String> choices;
}

enum WorkspaceCategory {
  pgHostel(
    wire: 'pg_hostel',
    label: 'PG & Hostel',
    description: 'Rooms, beds and monthly rent',
    icon: ClayIcons.typeHostel,
    owner: RoleWords('Owner', 'I run a PG or hostel', ClayIcons.roleOwner),
    payer: RoleWords('Tenant', 'I stay in, or am looking for, a PG', ClayIcons.roleTenant),
    staff: RoleWords('Staff', 'I work at a PG as a manager or warden', ClayIcons.roleWarden),
    place: 'Your PG',
    setupTitle: 'Tell us about your PG',
    nameLabel: 'PG name',
    kindQuestion: 'Type of property',
    kinds: [
      PropertyKind('pg', 'PG', 'Rooms'),
      PropertyKind('hostel', 'Hostel', 'Rooms'),
      PropertyKind('co_living', 'Co-living', 'Rooms'),
    ],
    createLabel: 'Create my PG',
    findTitle: 'Find your PG',
    browseLabel: 'Find a PG',
    nearLabel: 'PGs near you',
    listTitle: 'PGs on Apnivaas',
    joinQuestion: JoinQuestion('When do you want to move in?', 'Moving in',
        ['This week', 'This month', 'Next month', 'Not sure yet']),
    unitsTitle: 'Rooms & beds',
    unitsFilled: 'Beds filled',
    unitIcon: ClayIcons.beds,
    myUnit: 'Your room',
  ),
  apartments(
    wire: 'apartments',
    label: 'Homes & Flats',
    description: 'Flats, houses and rooms on rent',
    icon: ClayIcons.typeLandlord,
    owner: RoleWords('Landlord', 'I rent out flats, houses or rooms', ClayIcons.roleLandlord),
    payer: RoleWords('Tenant', 'I live in a rented home', ClayIcons.roleFlatTenant),
    staff: RoleWords('Caretaker', 'I look after the building', ClayIcons.roleCaretaker),
    place: 'Your property',
    setupTitle: 'Tell us about your property',
    nameLabel: 'Building or house name',
    kindQuestion: 'What do you rent out?',
    kinds: [
      PropertyKind('flats', 'Flats', 'How many flats?'),
      PropertyKind('houses', 'Houses', 'How many houses?', hasFloors: false),
      PropertyKind('rooms', 'Rooms', 'How many rooms?'),
    ],
    createLabel: 'Create my property',
    findTitle: 'Find your landlord',
    browseLabel: 'Find a home',
    nearLabel: 'Homes near you',
    listTitle: 'Homes on Apnivaas',
    joinQuestion: JoinQuestion(
        'How many people will live there?', 'People', ['1', '2', '3', '4', '5 or more']),
    unitsTitle: 'Homes',
    unitsFilled: 'Homes rented',
    unitIcon: ClayIcons.flat,
    myUnit: 'Your home',
  ),
  shops(
    wire: 'shops',
    label: 'Shops & Offices',
    description: 'Shops, offices and stalls on rent',
    icon: ClayIcons.typeShop,
    owner: RoleWords('Shop owner', 'I rent out shops or offices', ClayIcons.roleShopOwner),
    payer: RoleWords('Shopkeeper', 'I run a shop and pay rent for it', ClayIcons.roleShopkeeper),
    staff: RoleWords('Staff', 'I help the shop owner', ClayIcons.roleShopStaff),
    place: 'Your shops',
    setupTitle: 'Tell us about your shops',
    nameLabel: 'Market or building name',
    kindQuestion: 'What do you rent out?',
    kinds: [
      PropertyKind('shops', 'Shops', 'How many shops?'),
      PropertyKind('offices', 'Offices', 'How many offices?'),
      PropertyKind('stalls', 'Stalls', 'How many stalls?', hasFloors: false),
    ],
    createLabel: 'Create my shops',
    findTitle: 'Find your shop owner',
    browseLabel: 'Find a shop',
    nearLabel: 'Shops near you',
    listTitle: 'Shops on Apnivaas',
    joinQuestion: JoinQuestion('What will the shop sell?', 'Business'),
    unitsTitle: 'Shops',
    unitsFilled: 'Shops rented',
    unitIcon: ClayIcons.shopUnit,
    myUnit: 'Your shop',
  ),
  other(
    wire: 'other',
    label: 'Society & Groups',
    description: 'Society, classes, gym or any other monthly payment',
    icon: ClayIcons.typeOther,
    owner: RoleWords(
        'Organiser', 'I collect monthly payments from a group', ClayIcons.roleOrganiser),
    payer: RoleWords('Member', 'I pay a group every month', ClayIcons.roleMember),
    staff: RoleWords('Helper', 'I help the organiser', ClayIcons.roleHelper),
    place: 'Your group',
    setupTitle: 'Tell us about your group',
    nameLabel: 'Group name',
    kindQuestion: 'What do you collect for?',
    kinds: [
      PropertyKind('society', 'Society', 'How many members?', hasFloors: false),
      PropertyKind('classes', 'Classes', 'How many members?', hasFloors: false),
      PropertyKind('club', 'Gym or club', 'How many members?', hasFloors: false),
      PropertyKind('other', 'Something else', 'How many members?', hasFloors: false),
    ],
    createLabel: 'Create my group',
    findTitle: 'Find your group',
    browseLabel: 'Find a group',
    nearLabel: 'Groups near you',
    listTitle: 'Groups on Apnivaas',
    unitsTitle: 'Members',
    unitsFilled: 'Members joined',
    unitIcon: ClayIcons.memberCard,
    myUnit: 'Your membership',
  );

  const WorkspaceCategory({
    required this.wire,
    required this.label,
    required this.description,
    required this.icon,
    required this.owner,
    required this.payer,
    required this.staff,
    required this.place,
    required this.setupTitle,
    required this.nameLabel,
    required this.kindQuestion,
    required this.kinds,
    required this.createLabel,
    required this.findTitle,
    required this.browseLabel,
    required this.nearLabel,
    required this.listTitle,
    required this.unitsTitle,
    required this.unitsFilled,
    required this.unitIcon,
    required this.myUnit,
    this.joinQuestion,
  });

  final String wire;
  final String label;
  final String description;
  final String icon;

  final RoleWords owner;
  final RoleWords payer;
  final RoleWords staff;

  /// What the owner calls it: a heading over everything about the building or the group.
  final String place;

  // The owner's form.
  final String setupTitle;
  final String nameLabel;
  final String kindQuestion;
  final List<PropertyKind> kinds;
  final String createLabel;

  // Finding and asking.
  final String findTitle;

  /// For somebody who already has a place and is only looking.
  final String browseLabel;
  final String nearLabel;
  final String listTitle;
  final JoinQuestion? joinQuestion;

  // Inside the app.
  final String unitsTitle;
  final String unitsFilled;
  final String unitIcon;
  final String myUnit;

  /// Beds, roommates, a mess menu, leave and a visitor book belong to a PG or hostel only.
  bool get isPg => this == pgHostel;

  /// A flat or a bed is somebody's home: the owner asks for a photo and an ID.
  bool get isHome => this == pgHostel || this == apartments;

  /// A group has members, not rooms: it gets no room grid.
  bool get hasUnits => this != other;

  static WorkspaceCategory parse(Object? value) => values.firstWhere(
        (category) => category.wire == value,
        orElse: () => pgHostel,
      );

  RoleWords role(SignupPersona persona) => switch (persona) {
        SignupPersona.tenant => payer,
        SignupPersona.owner => owner,
        SignupPersona.staff => staff,
      };
}
