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
}
