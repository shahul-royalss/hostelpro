/// Checks for the UPI ID an owner's rent is sent to. They only help the person type; the server
/// checks again.
library;

final _vpa = RegExp(r'^[a-z0-9][a-z0-9._-]{1,254}@[a-z][a-z0-9.-]{1,63}$');
// R4.3: the handle is letters only, as every UPI app's handle is. Both must match.
final _vpaR4 = RegExp(r'^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z]{2,64}$');

/// Lower-cased with every space removed, as the server stores it.
String normalizeVpa(String raw) => raw.replaceAll(RegExp(r'\s'), '').toLowerCase();

/// Null when [raw] is a valid UPI ID, else the server's sentence.
String? vpaError(String raw) => isValidVpa(raw) ? null : 'Enter a valid UPI ID, like name@okhdfcbank.';

bool isValidVpa(String raw) {
  final v = normalizeVpa(raw);
  return _vpa.hasMatch(v) && _vpaR4.hasMatch(v);
}

String? payeeNameError(String raw) {
  final n = raw.trim().length;
  return n >= 2 && n <= 80 ? null : 'Enter the payee name as your UPI app shows it.';
}
