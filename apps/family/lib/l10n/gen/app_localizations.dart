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
  /// **'مدرّس للعائلة'**
  String get appTitle;

  /// Placeholder text on the stub routes until their tasks replace them.
  ///
  /// In ar, this message translates to:
  /// **'قريبًا'**
  String get comingSoon;

  /// No description provided for @welcomeTitle.
  ///
  /// In ar, this message translates to:
  /// **'أهلًا بيك في مدرّس'**
  String get welcomeTitle;

  /// No description provided for @welcomeBody.
  ///
  /// In ar, this message translates to:
  /// **'ضيف كود ولي الأمر أو الطالب اللي المدرس إداهولك، وتابع كل حاجة في مكان واحد.'**
  String get welcomeBody;

  /// No description provided for @welcomeAddCode.
  ///
  /// In ar, this message translates to:
  /// **'إضافة كود'**
  String get welcomeAddCode;

  /// No description provided for @codeEntryTitle.
  ///
  /// In ar, this message translates to:
  /// **'إضافة كود'**
  String get codeEntryTitle;

  /// No description provided for @codeFieldLabel.
  ///
  /// In ar, this message translates to:
  /// **'الكود'**
  String get codeFieldLabel;

  /// No description provided for @codeFieldHint.
  ///
  /// In ar, this message translates to:
  /// **'XXXX-XXXX-XXXX'**
  String get codeFieldHint;

  /// No description provided for @codeSubmit.
  ///
  /// In ar, this message translates to:
  /// **'تأكيد'**
  String get codeSubmit;

  /// No description provided for @codeScan.
  ///
  /// In ar, this message translates to:
  /// **'مسح الكود بالكاميرا'**
  String get codeScan;

  /// No description provided for @codeErrInvalid.
  ///
  /// In ar, this message translates to:
  /// **'الكود غير صحيح: 12 حرفًا/رقمًا'**
  String get codeErrInvalid;

  /// No description provided for @codeErrCard.
  ///
  /// In ar, this message translates to:
  /// **'هذا كود الحضور. امسح كود ولي الأمر أو الطالب.'**
  String get codeErrCard;

  /// No description provided for @codeErrWrong.
  ///
  /// In ar, this message translates to:
  /// **'الكود غير صحيح أو تم تغييره'**
  String get codeErrWrong;

  /// No description provided for @codeErrRate.
  ///
  /// In ar, this message translates to:
  /// **'محاولات كثيرة، حاول بعد دقيقة'**
  String get codeErrRate;

  /// No description provided for @codeErrNetwork.
  ///
  /// In ar, this message translates to:
  /// **'تحقق من الاتصال بالإنترنت'**
  String get codeErrNetwork;

  /// No description provided for @codeErrUnknown.
  ///
  /// In ar, this message translates to:
  /// **'حصل خطأ غير متوقع، حاول تاني'**
  String get codeErrUnknown;

  /// Shown after a code is redeemed.
  ///
  /// In ar, this message translates to:
  /// **'تمت إضافة {student} مع {tenant}'**
  String codeAdded(String student, String tenant);

  /// No description provided for @scanTitle.
  ///
  /// In ar, this message translates to:
  /// **'مسح الكود'**
  String get scanTitle;

  /// No description provided for @scanHint.
  ///
  /// In ar, this message translates to:
  /// **'وجّه الكاميرا ناحية كود QR'**
  String get scanHint;

  /// No description provided for @scanUnavailable.
  ///
  /// In ar, this message translates to:
  /// **'الكاميرا مش متاحة. اكتب الكود بإيدك.'**
  String get scanUnavailable;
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
