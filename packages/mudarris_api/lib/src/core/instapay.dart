import 'phone.dart';

final _link = RegExp(r'^https://ipn\.eg/[A-Za-z0-9/._~-]{3,80}$');
final _address = RegExp(r'^(?=.*[a-z])[a-z0-9][a-z0-9._-]{1,38}[a-z0-9]$');

/// Where InstaPay sends money, as it is stored and copied, or null: an address (`ahmed@instapay`; a bare name is completed), an
/// Egyptian mobile, or the link the app gives out. The server reads it the same way; one file of cases holds the two together
/// (test/fixtures/instapay.vectors.json).
String? canonicalInstapay(String? input) {
  final s = (input ?? '').trim();
  if (_link.hasMatch(s)) return s;
  final phone = canonicalPhone(s);
  if (phone != null) return phone;
  final name = s.toLowerCase().replaceFirst(RegExp(r'@instapay$'), '');
  return _address.hasMatch(name) ? '$name@instapay' : null;
}
