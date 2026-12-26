library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_controller.dart';

/// The link of a notification the Super Admin tapped, until the console has opened its place.
///
/// Only `/super-admin...` links are kept. The other roles' links are web paths this app has no
/// place for, so a tap on those just opens the app.
class OpenedLink extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(sessionProvider.select((s) => s?.userId));
    return null;
  }

  void open(String? link) {
    if (link != null && (link == '/super-admin' || link.startsWith('/super-admin/'))) state = link;
  }

  void done() => state = null;
}

final openedLinkProvider = NotifierProvider<OpenedLink, String?>(OpenedLink.new);
