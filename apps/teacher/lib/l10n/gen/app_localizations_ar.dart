// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get appTitle => 'مدرِس';

  @override
  String get comingSoon => 'قريبًا';

  @override
  String get authLoginTitle => 'تسجيل الدخول';

  @override
  String get authLoginSubtitle => 'أهلاً بك في مدرِس';

  @override
  String get authEmail => 'البريد الإلكتروني';

  @override
  String get authPassword => 'كلمة المرور';

  @override
  String get authShowPassword => 'إظهار كلمة المرور';

  @override
  String get authHidePassword => 'إخفاء كلمة المرور';

  @override
  String get authLoginButton => 'دخول';

  @override
  String get authForgotPassword => 'نسيت كلمة المرور؟';

  @override
  String get authCreateAccount => 'إنشاء حساب جديد';

  @override
  String get authHaveAccount => 'لديك حساب بالفعل؟ سجّل الدخول';

  @override
  String get authSignupTitle => 'حساب جديد';

  @override
  String get authSignupSubtitle =>
      'هذا حساب المدرس، وتضيف مساعديك من داخل التطبيق.';

  @override
  String get authDisplayName => 'اسمك';

  @override
  String get authTeacherName => 'اسم المدرس كما يظهر لأولياء الأمور';

  @override
  String get authTeacherNameHint => 'الاسم فقط، بدون لقب';

  @override
  String get authAcceptTerms => 'موافق على الشروط والأحكام وسياسة الخصوصية';

  @override
  String get authTermsLink => 'الشروط والأحكام';

  @override
  String get authPrivacyLink => 'سياسة الخصوصية';

  @override
  String get authSignupButton => 'إنشاء الحساب';

  @override
  String get authChangePasswordTitle => 'تغيير كلمة المرور';

  @override
  String get authMustChangeBody =>
      'يجب تغيير كلمة المرور المؤقتة قبل المتابعة.';

  @override
  String get authCurrentPassword => 'كلمة المرور الحالية';

  @override
  String get authNewPassword => 'كلمة المرور الجديدة';

  @override
  String get authConfirmPassword => 'تأكيد كلمة المرور الجديدة';

  @override
  String get authChangePasswordButton => 'حفظ كلمة المرور';

  @override
  String get authPasswordChanged => 'تم تغيير كلمة المرور.';

  @override
  String get authPasswordsDoNotMatch => 'كلمتا المرور غير متطابقتين.';

  @override
  String authPasswordLength(String min, String max) {
    return 'كلمة المرور من $min إلى $max حرفًا.';
  }

  @override
  String get authFieldRequired => 'هذا الحقل مطلوب.';

  @override
  String get authInvalidEmail => 'أدخل بريدًا إلكترونيًا صحيحًا.';

  @override
  String get authForgotTitle => 'استعادة كلمة المرور';

  @override
  String get authForgotBody =>
      'أدخل بريدك الإلكتروني وسنرسل لك رابط إعادة التعيين.';

  @override
  String get authForgotSend => 'إرسال';

  @override
  String get authResetSent =>
      'إذا كان البريد مسجلاً، ستصلك رسالة لإعادة تعيين كلمة المرور.';

  @override
  String get authBackToLogin => 'العودة لتسجيل الدخول';

  @override
  String get authNetworkError =>
      'تعذّر الاتصال بالخادم. تحقّق من الإنترنت وحاول مرة أخرى.';

  @override
  String authOtherUserPending(String name) {
    return 'يوجد عمليات لم تُرسل بعد لحساب $name. سجّل الدخول بنفس الحساب أولاً.';
  }

  @override
  String get authSessionExpired => 'انتهت الجلسة. سجّل الدخول مرة أخرى.';

  @override
  String get authPinLockedOut =>
      'تم إيقاف رمز القفل بعد محاولات خاطئة كثيرة. سجّل الدخول بكلمة المرور.';

  @override
  String get pinLockTitle => 'التطبيق مقفل';

  @override
  String get pinLockBody => 'أدخل رمز القفل للمتابعة.';

  @override
  String get pinLabel => 'رمز القفل';

  @override
  String get pinUnlock => 'فتح';

  @override
  String pinWrong(String remaining) {
    return 'رمز غير صحيح. المحاولات المتبقية: $remaining';
  }

  @override
  String get pinUsePassword => 'الدخول بكلمة المرور';

  @override
  String get authOtherUserPendingUnknown =>
      'يوجد عمليات لم تُرسل بعد لحساب مستخدم آخر. سجّل الدخول بنفس الحساب أولاً.';

  @override
  String get authStartFailed => 'تعذّر فتح الجلسة المحفوظة.';

  @override
  String get authRetry => 'إعادة المحاولة';

  @override
  String homeGroupsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count مجموعة',
      many: '$count مجموعة',
      few: '$count مجموعات',
      two: 'مجموعتان',
      one: 'مجموعة واحدة',
      zero: 'لا مجموعات',
    );
    return '$_temp0';
  }
}
