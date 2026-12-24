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
  String get authLoginSubtitle => 'أهلاً بيك في مدرِس';

  @override
  String get authEmail => 'الإيميل';

  @override
  String get authPassword => 'كلمة السر';

  @override
  String get authPhone => 'رقم الواتساب بتاعك (اختياري)';

  @override
  String get authPhoneWhy =>
      'لو نسيت كلمة السر أو وقفت في حاجة، نكلّمك عليه. مش بيظهر لأولياء الأمور.';

  @override
  String get authInvalidPhone => 'ده مش رقم موبايل مصري.';

  @override
  String get authShowPassword => 'إظهار كلمة السر';

  @override
  String get authHidePassword => 'إخفاء كلمة السر';

  @override
  String get authLoginButton => 'دخول';

  @override
  String get authForgotPassword => 'نسيت كلمة السر؟';

  @override
  String get authCreateAccount => 'إنشاء حساب جديد';

  @override
  String get authHaveAccount => 'عندك حساب؟ سجّل الدخول';

  @override
  String get authSignupTitle => 'حساب جديد';

  @override
  String get authSignupSubtitle => 'حساب المدرس، وتضيف مساعدينك من جواه.';

  @override
  String get authDisplayName => 'اسمك زي ما هيظهر لأولياء الأمور';

  @override
  String get authTeacherNameHint => 'الاسم بس، من غير لقب';

  @override
  String get authAcceptTerms => 'موافق على الشروط وسياسة الخصوصية';

  @override
  String get authTermsLink => 'الشروط';

  @override
  String get authPrivacyLink => 'سياسة الخصوصية';

  @override
  String get authSignupButton => 'إنشاء الحساب';

  @override
  String get authChangePasswordTitle => 'تغيير كلمة السر';

  @override
  String get authMustChangeBody => 'لازم تغيّر كلمة السر المؤقتة الأول.';

  @override
  String get authCurrentPassword => 'كلمة السر الحالية';

  @override
  String get authNewPassword => 'كلمة السر الجديدة';

  @override
  String get authConfirmPassword => 'كلمة السر الجديدة تاني';

  @override
  String get authChangePasswordButton => 'حفظ كلمة السر';

  @override
  String get authPasswordChanged => 'كلمة السر اتغيّرت.';

  @override
  String get authPasswordsDoNotMatch => 'الكلمتين مش زي بعض.';

  @override
  String authPasswordLength(String min, String max) {
    return 'كلمة السر من $min لـ $max حرف.';
  }

  @override
  String get authFieldRequired => 'الخانة دي مطلوبة.';

  @override
  String get authInvalidEmail => 'الإيميل ده مش مظبوط.';

  @override
  String get authForgotTitle => 'نسيت كلمة السر';

  @override
  String get authForgotBody =>
      'اكتب إيميلك وهنبعتلك رابط تختار بيه كلمة سر جديدة.';

  @override
  String get authForgotSend => 'ابعت';

  @override
  String get authResetSent =>
      'لو الإيميل متسجّل عندنا، هيوصلك رابط تغيير كلمة السر.';

  @override
  String get authResetByHand =>
      'ابعتلنا الإيميل اللي بتدخل بيه، وهنبعتلك رابط تختار بيه كلمة سر جديدة. لو إنت مساعد، المدرس يقدر يعملك واحدة من التطبيق عنده.';

  @override
  String get authBackToLogin => 'ارجع لتسجيل الدخول';

  @override
  String get authNetworkError =>
      'مقدرناش نوصل للسيرفر. اتأكد من النت وجرّب تاني.';

  @override
  String authOtherUserPending(String name) {
    return 'فيه عمليات لسه ماتبعتتش من حساب $name. ادخل بنفس الحساب الأول.';
  }

  @override
  String get authSessionExpired => 'خرجت من حسابك. سجّل الدخول تاني.';

  @override
  String get authPinLockedOut =>
      'رمز القفل وقف بعد محاولات غلط كتير. ادخل بكلمة السر.';

  @override
  String get pinLockTitle => 'التطبيق مقفل';

  @override
  String get pinLockBody => 'اكتب رمز القفل عشان تكمّل.';

  @override
  String get pinLabel => 'رمز القفل';

  @override
  String get pinUnlock => 'فتح';

  @override
  String pinWrong(String remaining) {
    return 'الرمز غلط. المحاولات اللي فاضلة: $remaining';
  }

  @override
  String get pinUsePassword => 'ادخل بكلمة السر';

  @override
  String get authOtherUserPendingUnknown =>
      'فيه عمليات لسه ماتبعتتش من حساب تاني. ادخل بنفس الحساب الأول.';

  @override
  String get authStartFailed => 'مقدرناش نفتح حسابك المحفوظ.';

  @override
  String get authRetry => 'جرّب تاني';
}
