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

/// The part after the @ in the UPI IDs of Indian payment apps and banks. The common ones come first:
/// the first of two equally close ones is suggested. New ones appear, so an unknown one only warns.
const knownUpiHandles = [
  // Google Pay, PhonePe, Paytm, BHIM, Amazon Pay, WhatsApp
  'okaxis', 'okhdfcbank', 'okicici', 'oksbi', 'ybl', 'ibl', 'axl', 'ptyes', 'ptaxis', 'pthdfc', 'ptsbi', 'paytm', 'upi',
  'apl', 'yapl', 'rapl', 'waaxis', 'wahdfcbank', 'waicici', 'wasbi',
  // Shop QR codes
  'pty', 'ptys', 'okbizaxis', 'okbizicici',
  // Other payment apps
  'yescred', 'axisb', 'superyes', 'naviaxis', 'yesg', 'fam', 'yesfam', 'jupiteraxis', 'fifederal', 'sliceaxis', 'slc',
  'ikwik', 'freecharge', 'inhdfc', 'oneyes', 'goaxb', 'tapicici', 'abfspay', 'airtel', 'jio', 'pingpay', 'niyoicici',
  'timecosmos', 'yespop', 'yestp', 'seyes', 'hfaxis', 'mvhdfc', 'yesgo', 'payzapp', 'pz',
  // Banks
  'sbi', 'hdfcbank', 'hdfcbankjd', 'icici', 'myicici', 'imobile', 'pockets', 'eazypay', 'axisbank', 'kotak', 'kkbk',
  'kmbl', 'yesbank', 'yesbankltd', 'indus', 'indie', 'idfcbank', 'idfcfirst', 'idfcnetc', 'pnb', 'barodampay', 'boi',
  'cnrb', 'unionbank', 'unionbankofindia', 'uboi', 'indianbank', 'indbank', 'allbank', 'cbin', 'centralbank', 'cboi',
  'uco', 'iob', 'mahb', 'psb', 'idbi', 'idbibank', 'federal', 'fbl', 'rbl', 'aubank', 'bandhan', 'kvb', 'kvbank', 'kbl',
  'sib', 'csbpay', 'csbcash', 'cub', 'dcb', 'dlb', 'dbs', 'hsbc', 'citi', 'citigold', 'sc', 'scb', 'equitas',
  'utkarshbank', 'jkb', 'jsb', 'tjsb', 'srcb', 'finobank', 'postbank', 'nsdl', 'kaypay', 'obc', 'andb', 'synd',
  'united', 'utbi', 'vijb', 'lvb', 'lvbank',
];

/// When the part after the @ is not a known one: that part, and the known one it is most like, if any.
({String handle, String? guess})? unknownHandle(String raw) {
  if (!isValidVpa(raw)) return null;
  final handle = normalizeVpa(raw).split('@').last;
  if (knownUpiHandles.contains(handle)) return null;
  String? guess;
  // Two letters of difference say nothing about a handle of three or four.
  var best = handle.length < 5 ? 2 : 3;
  for (final known in knownUpiHandles) {
    final d = _letters(handle, known);
    if (d < best) (best, guess) = (d, known);
  }
  return (handle: handle, guess: guess);
}

/// How many letters must be added, removed or changed to turn [a] into [b].
int _letters(String a, String b) {
  var row = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final next = [i];
    for (var j = 1; j <= b.length; j++) {
      final change = row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
      next.add([change, row[j] + 1, next[j - 1] + 1].reduce((x, y) => x < y ? x : y));
    }
    row = next;
  }
  return row.last;
}

final _business = RegExp(
  r'^(paytmqr.*|paytm\.s.*|q[0-9]+@ybl|bharatpe.*|gpay-.*|eazypay\..*|vyapar\..*|.*@(pty|ptys)|.*@okbiz.*)$',
);

/// Whether [raw] has the shape payment companies give to shops. The owner still decides.
bool looksLikeBusinessUpi(String raw) => _business.hasMatch(normalizeVpa(raw));

/// The filled-in payment, for a payment app or as a QR code. The @ stays as it is: some apps do not
/// decode it.
String upiPayLink({required String upi, required String payee, required int paise, required String note}) => 'upi://pay?${{
  'pa': upi,
  'pn': payee,
  'am': (paise / 100).toStringAsFixed(2),
  'cu': 'INR',
  'tn': note,
}.entries.map((e) => '${e.key}=${Uri.encodeComponent(e.value).replaceAll('%40', '@')}').join('&')}';

String? payeeNameError(String raw) {
  final n = raw.trim().length;
  return n >= 2 && n <= 80 ? null : 'Enter the payee name as your UPI app shows it.';
}
