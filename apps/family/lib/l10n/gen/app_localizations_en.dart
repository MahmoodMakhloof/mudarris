// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Mudarris for Families';

  @override
  String get comingSoon => 'Coming soon';

  @override
  String get welcomeTitle => 'Welcome to Mudarris';

  @override
  String get welcomeBody =>
      'Add the parent or student code your teacher gave you.';

  @override
  String get welcomeAddCode => 'Add a code';

  @override
  String get codeEntryTitle => 'Add a code';

  @override
  String get codeFieldLabel => 'Code';

  @override
  String get codeFieldHint => 'XXXX-XXXX-XXXX';

  @override
  String get codeSubmit => 'Confirm';

  @override
  String get codeScan => 'Scan with camera';

  @override
  String get codeErrInvalid => 'Invalid code: 12 letters/digits';

  @override
  String get codeErrCard =>
      'This is the attendance code. Scan the parent or student code.';

  @override
  String get codeErrWrong => 'The code is wrong or was changed';

  @override
  String get codeErrRate => 'Too many attempts, try again in a minute';

  @override
  String get codeErrNetwork => 'Check your internet connection';

  @override
  String get codeErrUnknown => 'Something went wrong, try again';

  @override
  String codeAdded(String student, String tenant) {
    return 'Added $student with $tenant';
  }

  @override
  String get scanTitle => 'Scan code';

  @override
  String get scanHint => 'Point the camera at the QR code';

  @override
  String get scanUnavailable => 'The camera is not available. Type the code.';
}
