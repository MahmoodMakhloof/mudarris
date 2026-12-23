/// Shown once after the local database could not be read and was replaced by a
/// fresh one: the stored keys are gone (P4-15e).
const rescanCodesNotice = 'يرجى إعادة مسح الأكواد';

// Startup failure (a key or the database cannot be opened): recovery screen.
const startupFailedTitle = 'تعذر فتح بيانات التطبيق';
const startupFailedBody =
    'بيانات الأكواد المحفوظة على هذا الهاتف مش بتفتح، وده ممكن يحصل بعد تغيير قفل الشاشة أو تحديث النظام.';
const startupReset = 'مسح البيانات والبدء من جديد';
const startupResetConfirmTitle = 'مسح بيانات التطبيق؟';
const startupResetConfirmBody =
    'هتتمسح الأكواد المحفوظة على هذا الهاتف فقط، وبعدها تمسح الكروت من جديد. معلومات المدرس مش هتتأثر.';
const startupResetConfirm = 'مسح';
const startupResetFailed = 'تعذر المسح. جرّب تاني أو أعد تشغيل الهاتف.';

// Child shell tabs (Task 8). Parent mode: home, attendance, homework, accounts,
// exams. Student mode swaps accounts for a live-exam tab and never shows money.
const tabHome = 'الرئيسية';
const tabAttendance = 'الحضور';
const tabHomework = 'الواجب';
const tabAccounts = 'الحسابات';
const tabExams = 'الامتحانات';
const tabExamNow = 'امتحان الآن';
const examNowHint =
    'لو المدرس بدأ امتحان على شبكته، وصّل موبايلك بشبكة المدرس واضغط الزر وهندوّر عليه.';
const examNowOpen = 'ابحث عن الامتحان';

// A code the server no longer accepts (401): never a silent disappearance.
const keyExpiredNotice =
    'انتهت صلاحية هذا الكود. اطلب من المدرس كودًا جديدًا أو امسح الكارت مرة أخرى.';
const keyExpiredScanAgain = 'مسح الكارت مرة أخرى';

// The QR scanner's camera errors.
const scanCameraDenied =
    'التطبيق محتاج إذن الكاميرا. افتح إعدادات الهاتف واسمح له باستخدام الكاميرا، أو ارجع واكتب الكود بإيدك.';
const scanCameraUnavailable = 'الكاميرا مش متاحة. اكتب الكود بإيدك.';
const scanTitleFallback = 'مسح الكود';

// LAN login refusals (docs/LAN_EXAM_PROTOCOL.md, the five 403 bodies).
const lanAlreadyInExam =
    'الامتحان مفتوح على جهاز تاني بالفعل. اطلب من المدرس يسمح لك بجهاز جديد وجرّب تاني.';
const lanBlocked = 'المدرس أوقفك عن هذا الامتحان. كلّمه.';
const lanOnPaper = 'المدرس مسجّلك تمتحن ورقي، فمش هتدخل الامتحان من التطبيق.';
const lanAlreadySubmitted = 'إنت سلّمت هذا الامتحان خلاص.';

// Child switcher and group edit sheet.
const switcherTitle = 'اختر الطفل';
const switcherAddCode = 'إضافة كود';
const modeParentLabel = 'ولي أمر';
const modeStudentLabel = 'طالب';
const groupEditTitle = 'تعديل بيانات الطفل';
const groupNameLabel = 'اسم الطفل';
const groupSave = 'حفظ';
const groupMergeTitle = 'ضم طفل آخر لهذا الطفل';
const groupSplitTitle = 'فصل كود في طفل مستقل';
const groupEditTooltip = 'تعديل';
const shellNoChildren = 'لسه مفيش أكواد مضافة';
const shellNotifications = 'الإشعارات';
const shellSettings = 'الإعدادات';
const dismissLabel = 'إغلاق';

// Home (Task 9).
const homeAttendance = 'الحضور هذا الشهر';
const homeHomework = 'الواجب هذا الشهر';
const homeNoSessions = 'مفيش حصص الشهر ده لسه';
const homeAllPresent = 'حضر كل الحصص';
const homeAllDone = 'كل الواجب اتسلّم';
const homeOf = 'من';
const homePercent = 'النسبة';
const homeNextTimes = 'المواعيد';
const homeGroupTitle = 'المجموعة';
const homeScheduleTitle = 'المواعيد';
const homeLatestExam = 'آخر امتحان';
const homeNoExam = 'لا توجد امتحانات بعد';
const homeLoadFailed = 'تعذر تحميل الصفحة';
const homeRetry = 'إعادة المحاولة';
const homeRefreshFailed = 'تعذر التحديث';
const homeSubscription = 'الاشتراك';
const homeMinutes = 'دقيقة';

const attendancePresent = 'حاضر';
const attendanceLate = 'متأخر';
const attendanceAbsent = 'غائب';
const homeworkDone = 'تم';
const homeworkNotDone = 'لم يتم';
const homeworkLate = 'متأخر';
const homeworkNotSubmitted = 'لم يُسلَّم';

// Money card (parent only).
const moneyTitle = 'الحساب';
const moneyNoInvoice = 'لا توجد فاتورة لهذا الشهر';
const moneyRemaining = 'المتبقي';
const moneyPayBy = 'آخر موعد للسداد';
const moneyOutstanding = 'إجمالي المستحق';
const moneyCredit = 'رصيد دائن';
const moneyLastPayment = 'آخر دفعة';
const invoicePending = 'مطلوب سداد';
const invoicePartial = 'مسدد جزئيًا';
const invoicePaid = 'مسدد';
const invoiceOverdue = 'متأخر';
const invoiceCancelled = 'ملغاة';
const methodCash = 'نقدًا';
const methodInstapay = 'إنستاباي';
const methodWallet = 'محفظة';
const methodOther = 'أخرى';

// Student subscription reminder (no amount).
const subOverdue = 'متأخر';
const subDue = 'مطلوب سداد';
const subPaid = 'مسدد';

// Month screens (attendance and homework).
const monthPrev = 'الشهر السابق';
const monthNext = 'الشهر التالي';
const monthEmpty = 'لا توجد سجلات في هذا الشهر';
const monthLoadFailed = 'تعذر تحميل السجل';
const monthTeacherNote = 'ملاحظة المدرّس';
const monthWeekdayInitials = ['س', 'ح', 'ن', 'ث', 'ر', 'خ', 'ج'];

// Money page (parent only).
const moneyPageTitle = 'الحسابات';
const moneyInvoicesTitle = 'الفواتير';
const moneyPaymentsTitle = 'المدفوعات';
const moneyNoInvoices = 'لا توجد فواتير بعد';
const moneyNoPayments = 'لا توجد مدفوعات بعد';
const moneyPaid = 'المدفوع';
const moneyOf = 'من';
const moneyContactTeacher = 'تواصل مع المدرس';
const moneyContactFailed = 'تعذر فتح واتساب';
const moneyDash = '—';
const cancelManual = 'ألغاها المدرس';
const cancelHoliday = 'إجازة';
const cancelNoSessions = 'لا حصص';
const paymentKindPayment = 'دفعة';
const paymentKindCredit = 'خصم من الرصيد';
const paymentKindRefund = 'استرداد';
const payMethodCash = 'نقدي';
const payMethodInstapay = 'إنستاباي';
const payMethodWallet = 'محفظة';
const payMethodOther = 'أخرى';

// Exams (Task 12).
const examsTrendTitle = 'مستوى الدرجات';
const examsTrendEmpty = 'لا توجد نتائج امتحانات حتى الآن';
const examsEmpty = 'لا توجد نتائج امتحانات بعد';
const examsLoadMore = 'عرض المزيد';
const examsLoadMoreFailed = 'تعذر تحميل المزيد';
const examPending = 'قيد التصحيح';
const examAbsent = 'غائب';
const examGraded = 'تم التصحيح';
const examGone = 'هذه النتيجة لم تعد متاحة';
const examScoreLabel = 'الدرجة';
const examPercentLabel = 'النسبة';
const examAnswersTitle = 'الإجابات';
const examNoAnswers = 'لا توجد إجابات لعرضها';
const examAwaitingGrading = 'بانتظار التصحيح';
const examCorrectLabel = 'إجابة صحيحة';
const examWrongLabel = 'إجابة خاطئة';
const examKindMcq = 'اختيار من متعدد';
const examKindNumeric = 'إجابة رقمية';
const examKindEssay = 'مقالي';
const examPaperTitle = 'الورقة المصححة';
const examPaperImageFailed = 'تعذر تحميل الصورة';
const examPaperRetry = 'إعادة تحميل الصورة';

/// The spoken label of one graded-paper photo (1-based page of total).
String examPaperPage(int n, int total) => 'ورقة الإجابة، صفحة $n من $total';

/// A closed server value this build does not know.
const genericUnknown = 'غير معروف';

// Teacher page (Task 13).
const teacherPageTitle = 'عن المدرس';
const teacherSubjects = 'المواد';
const teacherGrades = 'الصفوف';
const teacherFollow = 'تابع المدرس';
const teacherContactWhatsapp = 'واتساب';
const teacherContactCall = 'اتصال';
const teacherLinkFailed = 'تعذر فتح الرابط';
const teacherWhatsappFailed = 'تعذر فتح واتساب';
const teacherOpenTooltip = 'عن المدرس';
const linkGeneric = 'رابط';
const inviteTeacherLabel = 'ادعُ مدرس تاني';
const inviteTeacherFailed = 'مش قادرين نجهّز الدعوة دلوقتي، جرّب تاني بعد شوية';

/// The Arabic name of a grade key the server sends (`1st_secondary`).
String gradeLabel(String key) => switch (key) {
  '1st_primary' => 'الصف الأول الابتدائي',
  '2nd_primary' => 'الصف الثاني الابتدائي',
  '3rd_primary' => 'الصف الثالث الابتدائي',
  '4th_primary' => 'الصف الرابع الابتدائي',
  '5th_primary' => 'الصف الخامس الابتدائي',
  '6th_primary' => 'الصف السادس الابتدائي',
  '1st_preparatory' => 'الصف الأول الإعدادي',
  '2nd_preparatory' => 'الصف الثاني الإعدادي',
  '3rd_preparatory' => 'الصف الثالث الإعدادي',
  '1st_secondary' => 'الصف الأول الثانوي',
  '2nd_secondary' => 'الصف الثاني الثانوي',
  '3rd_secondary' => 'الصف الثالث الثانوي',
  _ => genericUnknown,
};

// Notifications inbox, seen marks and per-key mute (Task 14).
const inboxEmpty = 'لا توجد إشعارات';
const inboxLoadMore = 'عرض المزيد';
const inboxPrefsTooltip = 'إعدادات الإشعارات';
const inboxPickKey = 'اختر الكود';
const inboxNew = 'جديد';
const prefsTitle = 'إعدادات الإشعارات';
const prefsHint = 'اختر الإشعارات اللي توصلك على هذا الكود.';
const prefsSaveFailed = 'تعذر الحفظ. حاول مرة أخرى.';

String notificationKindLabel(String wire) => switch (wire) {
  'attendance_present' => 'تسجيل الحضور',
  'attendance_absent' => 'تسجيل الغياب',
  'homework' => 'الواجب',
  'payment_recorded' => 'المدفوعات',
  'exam_result' => 'نتائج الامتحانات',
  'daily_summary' => 'الملخص اليومي',
  _ => genericUnknown,
};

// Settings, key management and about (Task 18).
const settingsTitle = 'الإعدادات';
const settingsTheme = 'المظهر';
const settingsThemeSystem = 'يتبع إعدادات الهاتف';
const settingsNotifications = 'الإشعارات';
const settingsKeys = 'الأكواد المضافة';
const settingsAbout = 'عن التطبيق';
const keysTitle = 'الأكواد المضافة';
const keysEmpty = 'لا توجد أكواد مضافة';
const keysAddedOn = 'أضيف في';
const keyRemove = 'إزالة';
const keyRemoveConfirmTitle = 'إزالة هذا الكود من الهاتف؟';
const keyRemoveConfirmBody =
    'هيتمسح من هذا الهاتف فقط، وتقدر تضيفه تاني بمسح الكارت.';
const keyRemoveCancel = 'إلغاء';
const keyRemoveFailed = 'تعذرت الإزالة. حاول مرة أخرى.';
const lostPhoneHelp =
    'في حالة تغيير الهاتف: امسح الكروت مرة أخرى أو اطلب من كل مدرس إرسال الكود.';
const aboutTitle = 'عن التطبيق';
const aboutVersionLabel = 'الإصدار';
const aboutPrivacy =
    'لا يوجد حساب ولا كلمة مرور. كل كود يفتح بيانات طالب واحد عند مدرس واحد فقط.';

const _arabicMonths = [
  'يناير',
  'فبراير',
  'مارس',
  'أبريل',
  'مايو',
  'يونيو',
  'يوليو',
  'أغسطس',
  'سبتمبر',
  'أكتوبر',
  'نوفمبر',
  'ديسمبر',
];

/// A stored UTC timestamp as `3 ديسمبر 2026` (Western digits, Arabic month,
/// device time zone for display only).
String arabicDate(int utcMillis) {
  final d = DateTime.fromMillisecondsSinceEpoch(
    utcMillis,
    isUtc: true,
  ).toLocal();
  return '${d.day} ${_arabicMonths[d.month - 1]} ${d.year}';
}
