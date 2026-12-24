// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get appTitle => 'مدرِس للعائلة';

  @override
  String get comingSoon => 'قريبًا';

  @override
  String get welcomeTitle => 'أهلًا بيك في مدرِس';

  @override
  String get welcomeBody =>
      'ضيف كود ولي الأمر أو الطالب اللي المدرس إداهولك، وتابع كل حاجة في مكان واحد.';

  @override
  String get welcomeAddCode => 'إضافة كود';

  @override
  String get codeEntryTitle => 'إضافة كود';

  @override
  String get codeFieldLabel => 'الكود';

  @override
  String get codeFieldHint => 'XXXX-XXXX-XXXX';

  @override
  String get codeWhere =>
      'الكود بيوصلك من المدرس: على واتساب، أو مطبوع مع كارت الطالب. لو مش معاك اطلبه منه.';

  @override
  String get codeSubmit => 'تأكيد';

  @override
  String get codeScan => 'مسح الكود بالكاميرا';

  @override
  String get codeErrInvalid => 'الكود 12 حرف ورقم. راجعه تاني.';

  @override
  String get codeErrCard => 'ده كود الحضور. امسح كود ولي الأمر أو الطالب.';

  @override
  String get codeErrWrong => 'الكود ده غلط أو اتغيّر';

  @override
  String get codeErrRate => 'محاولات كتير. جرّب بعد دقيقة';

  @override
  String get codeErrNetwork => 'اتأكد من النت وجرّب تاني';

  @override
  String get codeErrUnknown => 'حصلت مشكلة. جرّب تاني';

  @override
  String codeAdded(String student, String tenant) {
    return '$student اتضاف مع $tenant';
  }

  @override
  String get scanTitle => 'مسح الكود';

  @override
  String get scanHint => 'وجّه الكاميرا ناحية كود QR';

  @override
  String get scanUnavailable => 'الكاميرا مش متاحة. اكتب الكود بإيدك.';

  @override
  String get lanTitle => 'امتحان على شبكة المدرس';

  @override
  String get lanSearching => 'بندوّر على امتحان المدرس…';

  @override
  String get lanTimeoutHint =>
      'اتأكد إنك على الواي فاي (الـ Hotspot) بتاع المدرس';

  @override
  String get lanPickTitle => 'اختار الابن والمدرس';

  @override
  String get lanVerifying => 'بنتأكد إن ده موبايل المدرس…';

  @override
  String get lanLoggingIn => 'بنفتحلك الامتحان…';

  @override
  String get lanAwaiting => 'مستنيين موافقة المدرس…';

  @override
  String get lanUnverifiedTitle => 'مقدرناش نتأكد من موبايل المدرس';

  @override
  String get lanUnverifiedBody =>
      'مفيش بيانات كفاية على موبايلك نتأكد بيها إن ده موبايل المدرس. كودك السري مش بيتبعت في كل الأحوال. تكمّل؟';

  @override
  String get lanUnverifiedContinue => 'كمّل';

  @override
  String get lanUnverifiedCancel => 'إلغاء';

  @override
  String get lanFakeServer =>
      'ده مش موبايل المدرس. ماتدخلش، واتأكد إنك على الـ Hotspot الصح.';

  @override
  String get lanUnknownVersion =>
      'بيانات الامتحان على موبايلك قديمة. اتصل بالإنترنت وافتح التطبيق، وبعدين جرّب تاني';

  @override
  String get lanBadTicket =>
      'بياناتك على الموبايل قديمة. افتح التطبيق وإنت على النت عشان تتحدّث، وجرّب تاني.';

  @override
  String get lanExamNotRunning => 'الامتحان لسه ماابتداش أو خلص.';

  @override
  String get lanRateLimited => 'محاولات كتير. استنى شوية وجرّب تاني.';

  @override
  String get lanNetwork =>
      'مقدرناش نوصل لموبايل المدرس. اتأكد من الشبكة وجرّب تاني.';

  @override
  String get lanRetry => 'جرّب تاني';

  @override
  String get lanReady => 'تمام، هنفتحلك الامتحان.';

  @override
  String get lanUnreachable =>
      'مش قادرين نوصل لموبايل المدرس. اتأكد إنك على شبكة الـ Hotspot وجرّب تاني';

  @override
  String get kioskOpening => 'بنفتح الامتحان…';

  @override
  String get kioskLost => 'الاتصال فصل، إجاباتك محفوظة';

  @override
  String get kioskCannotExit => 'مش هينفع تخرج والامتحان شغال. سلّم الأول.';

  @override
  String get kioskError =>
      'مش قادرين نفتح الامتحان. اتأكد إنك على شبكة المدرس وجرّب تاني.';

  @override
  String get kioskExit => 'خروج';

  @override
  String get kioskDoneSubmitted => 'الامتحان اتسلّم';

  @override
  String get kioskDoneTimedOut => 'وقت الامتحان خلص';

  @override
  String get kioskDoneBlocked => 'المدرس وقّفك عن الامتحان';

  @override
  String get kioskDoneEnded => 'المدرس أنهى الامتحان';

  @override
  String get kioskDoneGeneric => 'خلص الامتحان';
}
