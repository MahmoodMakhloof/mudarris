// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get appTitle => 'مدرّس للعائلة';

  @override
  String get comingSoon => 'قريبًا';

  @override
  String get welcomeTitle => 'أهلًا بيك في مدرّس';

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
  String get codeSubmit => 'تأكيد';

  @override
  String get codeScan => 'مسح الكود بالكاميرا';

  @override
  String get codeErrInvalid => 'الكود غير صحيح: 12 حرفًا/رقمًا';

  @override
  String get codeErrCard => 'هذا كود الحضور. امسح كود ولي الأمر أو الطالب.';

  @override
  String get codeErrWrong => 'الكود غير صحيح أو تم تغييره';

  @override
  String get codeErrRate => 'محاولات كثيرة، حاول بعد دقيقة';

  @override
  String get codeErrNetwork => 'تحقق من الاتصال بالإنترنت';

  @override
  String get codeErrUnknown => 'حصل خطأ غير متوقع، حاول تاني';

  @override
  String codeAdded(String student, String tenant) {
    return 'تمت إضافة $student مع $tenant';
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
  String get lanSearching => 'ابحث عن امتحان المدرس…';

  @override
  String get lanTimeoutHint => 'تأكد أنك متصل بشبكة الـ Hotspot الخاصة بالمدرس';

  @override
  String get lanPickTitle => 'اختار الابن والمدرس';

  @override
  String get lanVerifying => 'بنتأكد إن ده سيرفر المدرس الحقيقي…';

  @override
  String get lanLoggingIn => 'بنفتحلك الامتحان…';

  @override
  String get lanAwaiting => 'مستنيين موافقة المدرس…';

  @override
  String get lanUnverifiedTitle => 'مقدرناش نتأكد من السيرفر';

  @override
  String get lanUnverifiedBody =>
      'مفيش بيانات كفاية على الموبايل نتأكد بيها إن ده سيرفر المدرس. كلمة السر الخاصة بيك مش بتتبعت للسيرفر في كل الأحوال، لأن الرد بيتربط بالامتحان والجهاز والرقم المؤقت. تكمّل؟';

  @override
  String get lanUnverifiedContinue => 'كمّل';

  @override
  String get lanUnverifiedCancel => 'إلغاء';

  @override
  String get lanFakeServer =>
      'ده مش سيرفر المدرس. اتأكد إنك على الـ Hotspot الصح وماتدخلش.';

  @override
  String get lanUnknownVersion =>
      'بيانات الامتحان على موبايلك قديمة. اتصل بالإنترنت وافتح التطبيق، وبعدين جرّب تاني';

  @override
  String get lanBadTicket =>
      'بياناتك مش متطابقة مع السيرفر. افتح التطبيق وانت متصل بالإنترنت عشان تتحدّث وجرّب تاني.';

  @override
  String get lanExamNotRunning => 'الامتحان لسه ماابتداش أو خلص.';

  @override
  String get lanRateLimited => 'محاولات كتير. استنى شوية وجرّب تاني.';

  @override
  String get lanNetwork => 'مقدرناش نوصل للسيرفر. اتأكد من الشبكة وجرّب تاني.';

  @override
  String get lanRetry => 'حاول تاني';

  @override
  String get lanReady => 'تمام، هنفتحلك الامتحان.';

  @override
  String get lanUnreachable =>
      'مش قادرين نوصل لجهاز المدرس. اتأكد إنك على شبكة الـ Hotspot وجرّب تاني';

  @override
  String get kioskOpening => 'بنفتح الامتحان…';

  @override
  String get kioskLost => 'الاتصال فصل · إجاباتك محفوظة';

  @override
  String get kioskCannotExit => 'مش هينفع تخرج والامتحان شغال. سلّم الأول.';

  @override
  String get kioskError =>
      'مش قادرين نفتح الامتحان. اتأكد إنك على شبكة المدرس وجرّب تاني.';

  @override
  String get kioskExit => 'خروج';

  @override
  String get kioskDoneSubmitted => 'تم تسليم الامتحان';

  @override
  String get kioskDoneTimedOut => 'انتهى وقت الامتحان';

  @override
  String get kioskDoneBlocked => 'المدرس أوقفك عن الامتحان';

  @override
  String get kioskDoneEnded => 'المدرس أنهى الامتحان';

  @override
  String get kioskDoneGeneric => 'خلص الامتحان';
}
