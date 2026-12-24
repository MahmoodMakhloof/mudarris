/// Shown once after the local database could not be read and was replaced by a
/// fresh one: the stored keys are gone (P4-15e).
const rescanCodesNotice = 'امسح الأكواد من جديد';

// Startup failure (a key or the database cannot be opened): recovery screen.
const startupFailedTitle = 'بيانات التطبيق مش راضية تفتح';
const startupFailedBody =
    'الأكواد المحفوظة على الموبايل ده مش بتفتح، وده ممكن يحصل بعد تغيير قفل الشاشة أو تحديث النظام.';
const startupReset = 'مسح البيانات والبدء من جديد';
const startupResetConfirmTitle = 'مسح بيانات التطبيق؟';
const startupResetConfirmBody =
    'هتتمسح الأكواد من الموبايل ده بس، وبعدها تمسح الكروت من جديد. اللي عند المدرس مش هيتأثر.';
const startupResetConfirm = 'مسح';
const startupResetFailed = 'متمسحتش. جرّب تاني أو اقفل الموبايل وافتحه.';

// Child shell tabs (Task 8). Parent mode: home, attendance, homework, accounts,
// exams. Student mode swaps accounts for a live-exam tab and never shows money.
const tabHome = 'الرئيسية';
const tabAttendance = 'الحضور';
const tabHomework = 'الواجب';
const tabAccounts = 'الحسابات';
const tabExams = 'الامتحانات';
const tabExamNow = 'امتحان دلوقتي';
const examNowHint =
    'لو المدرس بدأ امتحان، وصّل موبايلك بالواي فاي بتاعه ودوس الزرار، وهندوّر عليه.';
const examNowOpen = 'دوّر على الامتحان';

// A code the server no longer accepts (401): never a silent disappearance.
const keyExpiredNotice =
    'الكود ده وقف. اطلب من المدرس كود جديد أو امسح الكارت تاني.';
const keyExpiredScanAgain = 'امسح الكارت تاني';

// The QR scanner's camera errors.
const scanCameraDenied =
    'التطبيق محتاج إذن الكاميرا. اسمح له بيها من إعدادات الموبايل، أو ارجع واكتب الكود بإيدك.';
const scanCameraUnavailable = 'الكاميرا مش متاحة. اكتب الكود بإيدك.';
const scanTitleFallback = 'مسح الكود';

// The way into an exam on the teacher's network: the three things that happen, and what the student does.
const lanStepFind = 'نلاقي موبايل المدرس';
const lanStepCheck = 'نتأكد إنه هو';
const lanStepApprove = 'المدرس يوافق على دخولك';
const lanKeepOpen = 'خلي الصفحة دي مفتوحة، وهتدخل لوحدك أول ما المدرس يوافق.';
const lanJoinTitle = 'اتوصّل بالواي فاي بتاع المدرس';
const lanJoinBody =
    'اسم الشبكة وكلمة السر مع المدرس. اتوصّل وارجع هنا، وهنلاقي الامتحان لوحدنا.';
const lanOpenWifi = 'افتح الواي فاي';
const lanSearchAgain = 'دوّر تاني';

// LAN login refusals (docs/LAN_EXAM_PROTOCOL.md, the 403 bodies).
const lanOtherPhone =
    'الامتحان مفتوح على موبايل تاني. بلّغنا المدرس إنك عايز تكمّل من هنا، وهتدخل لوحدك أول ما يوافق.';
const lanAlreadyInExam =
    'الامتحان مفتوح على موبايل تاني، والمدرس لسه ما وافقش إنك تكمّل من هنا. كلّمه وجرّب تاني.';
const lanRejected =
    'المدرس ما وافقش على دخولك من الموبايل ده. كلّمه وجرّب تاني.';
const lanBlocked = 'المدرس وقّفك عن الامتحان ده. كلّمه.';
const lanOnPaper = 'المدرس مسجّلك تمتحن ورقي، فمش هتدخل الامتحان من التطبيق.';
const lanAlreadySubmitted = 'إنت سلّمت الامتحان ده خلاص.';

// Child switcher and group edit sheet.
const switcherTitle = 'اختار الابن';
const switcherAddCode = 'إضافة كود';
const modeParentLabel = 'ولي أمر';
const modeStudentLabel = 'طالب';
const groupEditTitle = 'تعديل بيانات الطفل';
const groupNameLabel = 'اسم الطفل';
const groupSave = 'حفظ';
const groupMergeTitle = 'ضيف ابن تاني على ده';
const groupSplitTitle = 'فصل كود في طفل مستقل';
const groupEditTooltip = 'تعديل';
const shellNoChildren = 'لسه مفيش أكواد مضافة';
const shellNotifications = 'الإشعارات';
const shellSettings = 'الإعدادات';
const dismissLabel = 'إغلاق';

// Home (Task 9).
const homeAttendance = 'حضور الشهر ده';
const homeHomework = 'واجب الشهر ده';
const homeNoSessions = 'مفيش حصص الشهر ده لسه';
const homeNoHomework = 'مفيش واجب الشهر ده لسه';
const homeAllPresent = 'حضر كل الحصص';
const homeAllDone = 'كل الواجب اتسلّم';
const homeOf = 'من';
const homePercent = 'النسبة';
const homeNextTimes = 'المواعيد';
const homeGroupTitle = 'المجموعة';
const homeScheduleTitle = 'المواعيد';
const homeLatestExam = 'آخر امتحان';
const homeNoExam = 'لسه مفيش امتحانات';
const homeLoadFailed = 'الصفحة محمّلتش';
const homeRetry = 'جرّب تاني';
const homeRefreshFailed = 'متحدّثتش';
const homeSubscription = 'الاشتراك';
const homeMinutes = 'دقيقة';

const attendancePresent = 'حاضر';
const attendanceLate = 'متأخر';
const attendanceAbsent = 'غائب';
const homeworkDone = 'تم';
const homeworkNotDone = 'ماتعملش';
const homeworkLate = 'متأخر';
const homeworkNotSubmitted = 'ماتسلّمش';

// Classes: the next one, what the last one was about, and a month of them.
const classNext = 'الحصة الجاية';
const classToday = 'النهارده';
const classTomorrow = 'بكرة';
const classInsteadOf = 'بدل حصة';
const classExtra = 'حصة زيادة';
const classHomework = 'الواجب';
const homeworkAsked = 'المطلوب للحصة الجاية';
const classTopic = 'اتشرح';
const classFrom = 'من حصة';
const classesAll = 'كل الحصص والواجبات';
const classesTitle = 'الحصص والواجبات';
const classesEmpty = 'المدرس لسه ماكتبش حاجة عن حصص الشهر ده';
const classesLoadFailed = 'الحصص محمّلتش';

// Money card (parent only).
const moneyTitle = 'الحساب';
const moneyNoInvoice = 'الشهر ده من غير فاتورة';
const moneyRemaining = 'المتبقي';
const moneyPayBy = 'آخر موعد للسداد';
const moneyOutstanding = 'إجمالي المستحق';
const moneyCredit = 'مدفوع مقدم';
const _moneyCreditNext = 'هيتخصم لوحده من الشهر الجاي';

/// What becomes of the money paid ahead: `يكفّي 5 حصص`, or the next month for who pays by the month ([classes] null).
String moneyCreditFor(int? classes) => switch (classes) {
  null || <= 0 => _moneyCreditNext,
  1 => 'يكفّي الحصة الجاية',
  2 => 'يكفّي حصتين',
  <= 10 => 'يكفّي $classes حصص',
  _ => 'يكفّي $classes حصة',
};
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
/// Where to transfer the fees.
const payToTitle = 'للتحويل';
const payToWallet = 'محفظة موبايل';
const payToInstapay = 'إنستاباي';
const payToCopy = 'نسخ';
const payToCopied = 'اتنسخ';
const payToOpen = 'فتح';
const payToAfter = 'بعد التحويل ابعت صورته للمدرس، عشان يسجّل الدفعة.';

const monthPrev = 'الشهر اللي قبله';
const monthNext = 'الشهر اللي بعده';
const monthEmpty = 'الشهر ده مفيهوش حاجة متسجّلة';
const monthLoadFailed = 'السجل محمّلش';
const monthTeacherNote = 'ملاحظة المدرس';
const monthWeekdayInitials = ['س', 'ح', 'ن', 'ث', 'ر', 'خ', 'ج'];

// Money page (parent only).
const moneyPageTitle = 'الحسابات';
const moneyInvoicesTitle = 'الفواتير';
const moneyPaymentsTitle = 'المدفوعات';
const moneyNoInvoices = 'لسه مفيش فواتير';
const moneyNoPayments = 'لسه مفيش مدفوعات';
const moneyPaid = 'المدفوع';

/// What an invoice with a booklet or a book on it is made of.
const moneyMonthPart = 'مصاريف الشهر';
const moneyOf = 'من';
const moneyContactTeacher = 'تواصل مع المدرس';
const moneyContactFailed = 'واتساب مفتحش';
const moneyDash = '—';
const cancelManual = 'ألغاها المدرس';
const cancelHoliday = 'إجازة';
const cancelNoSessions = 'مفيش حصص';
const paymentKindPayment = 'دفعة';
const paymentKindCredit = 'من المدفوع مقدم';
const paymentKindRefund = 'استرداد';
const payMethodCash = 'نقدي';
const payMethodInstapay = 'إنستاباي';
const payMethodWallet = 'محفظة';
const payMethodOther = 'أخرى';

// Exams (Task 12).
const examsTrendTitle = 'مستوى الدرجات';
const examsTrendEmpty = 'لسه مفيش نتايج امتحانات';
const examsTrendNewest = 'آخر امتحان';
const examsTrendSame = 'زي اللي قبله';
String examsTrendUp(String n) => 'أعلى من اللي قبله بـ$n%';
String examsTrendDown(String n) => 'أقل من اللي قبله بـ$n%';
const examsEmpty = 'لسه مفيش نتايج امتحانات';
const examsLoadMore = 'عرض المزيد';
const examsLoadMoreFailed = 'الباقي محمّلش';
const examPending = 'لسه بيتصحّح';
const examAbsent = 'غائب';
const examGraded = 'اتصحّح';
const examGone = 'النتيجة دي مبقتش متاحة';
const examScoreLabel = 'الدرجة';
const examPercentLabel = 'النسبة';
const examAnswersTitle = 'الإجابات';
const examNoAnswers = 'مفيش إجابات تتعرض';
const examHandMarked =
    'الامتحان ده كان على الورق، والمدرس سجّل الدرجة. الأسئلة في ورقة الامتحان نفسها.';
const examAwaitingGrading = 'لسه ما اتصحّحش';
const examCorrectLabel = 'إجابة صحيحة';
const examWrongLabel = 'إجابة غلط';
const examBlank = 'ما اتحلّش';
const examRightCount = 'صح';
const examPartLabel = 'الدرجة مش كاملة';
const examWrongCount = 'غلط';
const examPartCount = 'درجته مش كاملة';
const examBlankCount = 'فاضي';
const examTeacherNote = 'ملاحظة المدرس';
String examQuestionLabel(int n) => 'سؤال $n';
const examKindMcq = 'اختيار من متعدد';
const examKindNumeric = 'إجابة رقمية';
const examKindEssay = 'مقالي';
const examPaperTitle = 'الورقة المصححة';
const examPaperImageFailed = 'الصورة محمّلتش';
const examPaperRetry = 'حمّل الصورة تاني';

/// The spoken label of one graded-paper photo (1-based page of total).
String examPaperPage(int n, int total) => 'ورقة الإجابة، صفحة $n من $total';

/// A closed server value this build does not know.
const genericUnknown = 'مش معروف';

// Teacher page (Task 13).
const teacherPageTitle = 'عن المدرس';
const teacherSubjects = 'المواد';
const teacherGrades = 'الصفوف';
const teacherFollow = 'تابع المدرس';
const teacherContactWhatsapp = 'واتساب';
const teacherContactCall = 'اتصال';
const teacherLinkFailed = 'الرابط مفتحش';
const teacherWhatsappFailed = 'واتساب مفتحش';
const teacherOpenTooltip = 'عن المدرس';
const linkGeneric = 'رابط';
const inviteTeacherLabel = 'ادعي مدرس تاني';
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

// The guardian's consent (features/consent). The text itself comes from the platform.
const consentTitle = 'موافقة ولي الأمر';
const consentFor = 'محتاجين موافقتك على تسجيل بيانات:';
String consentChild(String child, String teacher) => '$child، مع $teacher';
const consentName = 'اسمك';
const consentNameMissing = 'اكتب اسمك.';
const consentTick = 'أنا ولي الأمر، وقريت النص وموافق عليه.';
const consentTickMissing = 'علّم إنك قريت النص وموافق عليه.';
const consentYes = 'موافق';
const consentLater = 'مش دلوقتي';
const consentDone = 'شكرًا، موافقتك اتسجلت.';
const consentChanged = 'النص اتغيّر. اقراه تاني ووافق عليه.';
const consentFailed = 'الموافقة ما اتبعتتش. اتأكد من النت وجرّب تاني.';

// Notifications inbox, seen marks and per-key mute (Task 14).
const inboxEmpty = 'مفيش إشعارات';
const inboxLoadMore = 'عرض المزيد';
const inboxPrefsTooltip = 'إعدادات الإشعارات';
const inboxPickKey = 'اختار الكود';
const inboxNew = 'جديد';
const prefsTitle = 'إعدادات الإشعارات';
const prefsHint = 'اختار الإشعارات اللي توصلك على الكود ده.';
const prefsSaveFailed = 'متحفظش. جرّب تاني.';

String notificationKindLabel(String wire) => switch (wire) {
  'attendance_present' => 'تسجيل الحضور',
  'attendance_absent' => 'تسجيل الغياب',
  'homework' => 'الواجب اتعمل ولا لأ',
  'homework_set' => 'واجب جديد',
  'class_change' => 'حصة اتلغت أو ميعادها اتغيّر',
  'payment_recorded' => 'المدفوعات',
  'invoice_extra' => 'مبلغ إضافي (ملزمة، كتاب)',
  'fees_due' => 'تذكير بالمصاريف',
  'exam_result' => 'نتايج الامتحانات',
  'daily_summary' => 'الملخص اليومي',
  _ => genericUnknown,
};

// Settings, key management and about (Task 18).
const settingsTitle = 'الإعدادات';
const settingsTheme = 'المظهر';
const settingsThemeSystem = 'زي إعدادات الموبايل';
const settingsNotifications = 'الإشعارات';
const settingsKeys = 'الأكواد المضافة';
const settingsAbout = 'عن التطبيق';
const settingsContact = 'كلّمنا';
const settingsContactNote = 'لو فيه مشكلة في التطبيق';
const settingsPrivacy = 'الخصوصية';
const settingsPrivacyNote = 'بيتسجّل إيه، ومين بيشوفه';
const keysTitle = 'الأكواد المضافة';
const keysEmpty = 'مفيش أكواد مضافة';
const keysAddedOn = 'اتضاف يوم';
const keyRemove = 'إزالة';
const keyRemoveConfirmTitle = 'تشيل الكود ده من الموبايل؟';
const keyRemoveConfirmBody =
    'هيتمسح من الموبايل ده بس، وتقدر تضيفه تاني بمسح الكارت.';
const keyRemoveCancel = 'إلغاء';
const keyRemoveFailed = 'متشالش. جرّب تاني.';
const lostPhoneHelp =
    'لو غيّرت الموبايل: امسح الكروت تاني، أو اطلب من كل مدرس يبعتلك الكود.';
const aboutTitle = 'عن التطبيق';
const aboutVersionLabel = 'الإصدار';
const aboutPrivacy =
    'مفيش حساب ولا كلمة سر. كل كود بيفتح بيانات طالب واحد عند مدرس واحد بس.';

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
