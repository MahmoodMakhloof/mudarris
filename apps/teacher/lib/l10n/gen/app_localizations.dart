import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('ar'),
    Locale('en'),
  ];

  /// App name shown in the task switcher and the title bar.
  ///
  /// In ar, this message translates to:
  /// **'مدرِس'**
  String get appTitle;

  /// Placeholder text on the stub home route until Task 15 replaces it.
  ///
  /// In ar, this message translates to:
  /// **'قريبًا'**
  String get comingSoon;

  /// Login screen title.
  ///
  /// In ar, this message translates to:
  /// **'تسجيل الدخول'**
  String get authLoginTitle;

  /// Login screen subtitle.
  ///
  /// In ar, this message translates to:
  /// **'أهلاً بيك في مدرِس'**
  String get authLoginSubtitle;

  /// Email field label.
  ///
  /// In ar, this message translates to:
  /// **'الإيميل'**
  String get authEmail;

  /// Password field label.
  ///
  /// In ar, this message translates to:
  /// **'كلمة السر'**
  String get authPassword;

  /// Signup: the teacher's own number, never on his page.
  ///
  /// In ar, this message translates to:
  /// **'رقم الواتساب بتاعك (اختياري)'**
  String get authPhone;

  /// Under the signup phone field: what the number is for.
  ///
  /// In ar, this message translates to:
  /// **'لو نسيت كلمة السر أو وقفت في حاجة، نكلّمك عليه. مش بيظهر لأولياء الأمور.'**
  String get authPhoneWhy;

  /// The signup phone is not an Egyptian mobile.
  ///
  /// In ar, this message translates to:
  /// **'ده مش رقم موبايل مصري.'**
  String get authInvalidPhone;

  /// Tooltip of the show-password toggle.
  ///
  /// In ar, this message translates to:
  /// **'إظهار كلمة السر'**
  String get authShowPassword;

  /// Tooltip of the hide-password toggle.
  ///
  /// In ar, this message translates to:
  /// **'إخفاء كلمة السر'**
  String get authHidePassword;

  /// Login button.
  ///
  /// In ar, this message translates to:
  /// **'دخول'**
  String get authLoginButton;

  /// Link to the forgot-password screen.
  ///
  /// In ar, this message translates to:
  /// **'نسيت كلمة السر؟'**
  String get authForgotPassword;

  /// Link to the signup screen.
  ///
  /// In ar, this message translates to:
  /// **'إنشاء حساب جديد'**
  String get authCreateAccount;

  /// Link from signup back to login.
  ///
  /// In ar, this message translates to:
  /// **'عندك حساب؟ سجّل الدخول'**
  String get authHaveAccount;

  /// Signup screen title.
  ///
  /// In ar, this message translates to:
  /// **'حساب جديد'**
  String get authSignupTitle;

  /// Signup screen subtitle.
  ///
  /// In ar, this message translates to:
  /// **'حساب المدرس، وتضيف مساعدينك من جواه.'**
  String get authSignupSubtitle;

  /// Signup: the teacher's own name, which families see too.
  ///
  /// In ar, this message translates to:
  /// **'اسمك زي ما هيظهر لأولياء الأمور'**
  String get authDisplayName;

  /// Signup: placeholder of the teacher name field (the title is chosen separately).
  ///
  /// In ar, this message translates to:
  /// **'الاسم بس، من غير لقب'**
  String get authTeacherNameHint;

  /// Signup: the required terms checkbox.
  ///
  /// In ar, this message translates to:
  /// **'موافق على الشروط وسياسة الخصوصية'**
  String get authAcceptTerms;

  /// Signup: link to the terms page.
  ///
  /// In ar, this message translates to:
  /// **'الشروط'**
  String get authTermsLink;

  /// Signup: link to the privacy policy page.
  ///
  /// In ar, this message translates to:
  /// **'سياسة الخصوصية'**
  String get authPrivacyLink;

  /// Signup button.
  ///
  /// In ar, this message translates to:
  /// **'إنشاء الحساب'**
  String get authSignupButton;

  /// Change-password screen title.
  ///
  /// In ar, this message translates to:
  /// **'تغيير كلمة السر'**
  String get authChangePasswordTitle;

  /// Shown when the account has a temporary password.
  ///
  /// In ar, this message translates to:
  /// **'لازم تغيّر كلمة السر المؤقتة الأول.'**
  String get authMustChangeBody;

  /// Current password label.
  ///
  /// In ar, this message translates to:
  /// **'كلمة السر الحالية'**
  String get authCurrentPassword;

  /// New password label.
  ///
  /// In ar, this message translates to:
  /// **'كلمة السر الجديدة'**
  String get authNewPassword;

  /// Confirm new password label.
  ///
  /// In ar, this message translates to:
  /// **'كلمة السر الجديدة تاني'**
  String get authConfirmPassword;

  /// Save new password button.
  ///
  /// In ar, this message translates to:
  /// **'حفظ كلمة السر'**
  String get authChangePasswordButton;

  /// Shown after a successful password change.
  ///
  /// In ar, this message translates to:
  /// **'كلمة السر اتغيّرت.'**
  String get authPasswordChanged;

  /// Validation: new and confirm differ.
  ///
  /// In ar, this message translates to:
  /// **'الكلمتين مش زي بعض.'**
  String get authPasswordsDoNotMatch;

  /// Validation: password length bounds.
  ///
  /// In ar, this message translates to:
  /// **'كلمة السر من {min} لـ {max} حرف.'**
  String authPasswordLength(String min, String max);

  /// Validation: empty field.
  ///
  /// In ar, this message translates to:
  /// **'الخانة دي مطلوبة.'**
  String get authFieldRequired;

  /// Validation: malformed email.
  ///
  /// In ar, this message translates to:
  /// **'الإيميل ده مش مظبوط.'**
  String get authInvalidEmail;

  /// Forgot-password screen title.
  ///
  /// In ar, this message translates to:
  /// **'نسيت كلمة السر'**
  String get authForgotTitle;

  /// Forgot-password explanation.
  ///
  /// In ar, this message translates to:
  /// **'اكتب إيميلك وهنبعتلك رابط تختار بيه كلمة سر جديدة.'**
  String get authForgotBody;

  /// Send reset request button.
  ///
  /// In ar, this message translates to:
  /// **'ابعت'**
  String get authForgotSend;

  /// Shown after any reset request (no account enumeration).
  ///
  /// In ar, this message translates to:
  /// **'لو الإيميل متسجّل عندنا، هيوصلك رابط تغيير كلمة السر.'**
  String get authResetSent;

  /// Instead of authResetSent while the server sends no mail to anybody.
  ///
  /// In ar, this message translates to:
  /// **'ابعتلنا الإيميل اللي بتدخل بيه، وهنبعتلك رابط تختار بيه كلمة سر جديدة. لو إنت مساعد، المدرس يقدر يعملك واحدة من التطبيق عنده.'**
  String get authResetByHand;

  /// Back to login link.
  ///
  /// In ar, this message translates to:
  /// **'ارجع لتسجيل الدخول'**
  String get authBackToLogin;

  /// No HTTP answer (offline, DNS, timeout).
  ///
  /// In ar, this message translates to:
  /// **'مقدرناش نوصل للسيرفر. اتأكد من النت وجرّب تاني.'**
  String get authNetworkError;

  /// Login refused: another staff user has unsent commands on this phone (Review Focus 1).
  ///
  /// In ar, this message translates to:
  /// **'فيه عمليات لسه ماتبعتتش من حساب {name}. ادخل بنفس الحساب الأول.'**
  String authOtherUserPending(String name);

  /// The refresh token was refused.
  ///
  /// In ar, this message translates to:
  /// **'خرجت من حسابك. سجّل الدخول تاني.'**
  String get authSessionExpired;

  /// Five wrong PINs: a password login is required.
  ///
  /// In ar, this message translates to:
  /// **'رمز القفل وقف بعد محاولات غلط كتير. ادخل بكلمة السر.'**
  String get authPinLockedOut;

  /// PIN lock screen title.
  ///
  /// In ar, this message translates to:
  /// **'التطبيق مقفل'**
  String get pinLockTitle;

  /// PIN lock screen explanation.
  ///
  /// In ar, this message translates to:
  /// **'اكتب رمز القفل عشان تكمّل.'**
  String get pinLockBody;

  /// PIN field label.
  ///
  /// In ar, this message translates to:
  /// **'رمز القفل'**
  String get pinLabel;

  /// Unlock button.
  ///
  /// In ar, this message translates to:
  /// **'فتح'**
  String get pinUnlock;

  /// Wrong PIN; remaining tries before lockout (Western digits).
  ///
  /// In ar, this message translates to:
  /// **'الرمز غلط. المحاولات اللي فاضلة: {remaining}'**
  String pinWrong(String remaining);

  /// Leave the lock screen for a password login.
  ///
  /// In ar, this message translates to:
  /// **'ادخل بكلمة السر'**
  String get pinUsePassword;

  /// Login refused: another user's unsent work, when that user's name is unknown.
  ///
  /// In ar, this message translates to:
  /// **'فيه عمليات لسه ماتبعتتش من حساب تاني. ادخل بنفس الحساب الأول.'**
  String get authOtherUserPendingUnknown;

  /// Startup could not read the stored session (retryable).
  ///
  /// In ar, this message translates to:
  /// **'مقدرناش نفتح حسابك المحفوظ.'**
  String get authStartFailed;

  /// Retry button.
  ///
  /// In ar, this message translates to:
  /// **'جرّب تاني'**
  String get authRetry;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['ar', 'en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
