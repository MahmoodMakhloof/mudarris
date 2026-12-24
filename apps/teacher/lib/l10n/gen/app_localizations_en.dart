// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Mudarris';

  @override
  String get comingSoon => 'Coming soon';

  @override
  String get authLoginTitle => 'Sign in';

  @override
  String get authLoginSubtitle => 'Welcome to Mudarris';

  @override
  String get authEmail => 'Email';

  @override
  String get authPassword => 'Password';

  @override
  String get authPhone => 'Your WhatsApp number (optional)';

  @override
  String get authPhoneWhy =>
      'If you forget your password or get stuck, we write to you there. Parents never see it.';

  @override
  String get authInvalidPhone => 'That is not an Egyptian mobile number.';

  @override
  String get authShowPassword => 'Show password';

  @override
  String get authHidePassword => 'Hide password';

  @override
  String get authLoginButton => 'Sign in';

  @override
  String get authForgotPassword => 'Forgot password?';

  @override
  String get authCreateAccount => 'Create an account';

  @override
  String get authHaveAccount => 'Have an account? Sign in';

  @override
  String get authSignupTitle => 'New account';

  @override
  String get authSignupSubtitle =>
      'This account is the teacher\'s. You add your assistants inside.';

  @override
  String get authDisplayName => 'Your name, as families see it';

  @override
  String get authTeacherNameHint => 'Name only, no title';

  @override
  String get authAcceptTerms => 'I agree to the terms and the privacy policy';

  @override
  String get authTermsLink => 'Terms';

  @override
  String get authPrivacyLink => 'Privacy policy';

  @override
  String get authSignupButton => 'Create account';

  @override
  String get authChangePasswordTitle => 'Change password';

  @override
  String get authMustChangeBody =>
      'You must change your temporary password before continuing.';

  @override
  String get authCurrentPassword => 'Current password';

  @override
  String get authNewPassword => 'New password';

  @override
  String get authConfirmPassword => 'Confirm new password';

  @override
  String get authChangePasswordButton => 'Save password';

  @override
  String get authPasswordChanged => 'Password changed.';

  @override
  String get authPasswordsDoNotMatch => 'The passwords do not match.';

  @override
  String authPasswordLength(String min, String max) {
    return 'Passwords are $min to $max characters.';
  }

  @override
  String get authFieldRequired => 'This field is required.';

  @override
  String get authInvalidEmail => 'Enter a valid email.';

  @override
  String get authForgotTitle => 'Reset password';

  @override
  String get authForgotBody =>
      'Enter your email and we will send you a reset link.';

  @override
  String get authForgotSend => 'Send';

  @override
  String get authResetSent =>
      'If the email is registered, you will receive a password reset message.';

  @override
  String get authResetByHand =>
      'ابعتلنا الإيميل اللي بتدخل بيه، وهنبعتلك رابط تختار بيه كلمة سر جديدة. لو إنت مساعد، المدرس يقدر يعملك واحدة من التطبيق عنده.';

  @override
  String get authBackToLogin => 'Back to sign in';

  @override
  String get authNetworkError =>
      'Could not reach the server. Check your connection and try again.';

  @override
  String authOtherUserPending(String name) {
    return '$name still has unsent operations on this phone. Sign in with that account first.';
  }

  @override
  String get authSessionExpired => 'Your session ended. Sign in again.';

  @override
  String get authPinLockedOut =>
      'Too many wrong PINs. Sign in with your password.';

  @override
  String get pinLockTitle => 'App locked';

  @override
  String get pinLockBody => 'Enter your PIN to continue.';

  @override
  String get pinLabel => 'PIN';

  @override
  String get pinUnlock => 'Unlock';

  @override
  String pinWrong(String remaining) {
    return 'Wrong PIN. Tries left: $remaining';
  }

  @override
  String get pinUsePassword => 'Sign in with password';

  @override
  String get authOtherUserPendingUnknown =>
      'Another user still has unsent operations on this phone. Sign in with that account first.';

  @override
  String get authStartFailed => 'Could not open the saved session.';

  @override
  String get authRetry => 'Retry';
}
