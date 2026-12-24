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
  String get codeWhere =>
      'Your teacher gives you the code: on WhatsApp, or printed with the student\'s card. Ask for it if you do not have it.';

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

  @override
  String get lanTitle => 'Exam on the teacher\'s network';

  @override
  String get lanSearching => 'Looking for the teacher\'s exam…';

  @override
  String get lanTimeoutHint =>
      'Make sure you are connected to the teacher\'s hotspot';

  @override
  String get lanPickTitle => 'Choose the child and teacher';

  @override
  String get lanVerifying => 'Checking this is the teacher\'s real server…';

  @override
  String get lanLoggingIn => 'Opening your exam…';

  @override
  String get lanAwaiting => 'Waiting for the teacher\'s approval…';

  @override
  String get lanUnverifiedTitle => 'Could not verify the server';

  @override
  String get lanUnverifiedBody =>
      'This phone has no data to check that this is the teacher\'s server. Your login secret is never sent to the server either way, because the reply is bound to the exam, the device and a one-time number. Continue?';

  @override
  String get lanUnverifiedContinue => 'Continue';

  @override
  String get lanUnverifiedCancel => 'Cancel';

  @override
  String get lanFakeServer =>
      'This is not the teacher\'s server. Check you are on the right hotspot and do not continue.';

  @override
  String get lanUnknownVersion =>
      'The exam data on your phone is out of date. Go online, open the app, then try again.';

  @override
  String get lanBadTicket =>
      'Your details do not match the server. Open the app online to refresh and try again.';

  @override
  String get lanExamNotRunning => 'The exam has not started or has ended.';

  @override
  String get lanRateLimited =>
      'Too many attempts. Wait a moment and try again.';

  @override
  String get lanNetwork =>
      'Could not reach the server. Check the network and try again.';

  @override
  String get lanRetry => 'Try again';

  @override
  String get lanReady => 'Done, opening your exam.';

  @override
  String get lanUnreachable =>
      'Cannot reach the teacher\'s device. Make sure you are on the teacher\'s hotspot and try again.';

  @override
  String get kioskOpening => 'Opening the exam…';

  @override
  String get kioskLost => 'Connection lost, your answers are saved';

  @override
  String get kioskCannotExit =>
      'You cannot leave while the exam is running. Submit first.';

  @override
  String get kioskError =>
      'Could not open the exam. Check you are on the teacher\'s network and try again.';

  @override
  String get kioskExit => 'Exit';

  @override
  String get kioskDoneSubmitted => 'Exam submitted';

  @override
  String get kioskDoneTimedOut => 'Time is up';

  @override
  String get kioskDoneBlocked => 'The teacher stopped you from the exam';

  @override
  String get kioskDoneEnded => 'The teacher ended the exam';

  @override
  String get kioskDoneGeneric => 'The exam is over';
}
