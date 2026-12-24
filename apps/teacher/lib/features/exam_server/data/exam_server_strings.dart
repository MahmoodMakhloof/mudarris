/// The words on the pages and in the answers of the LAN exam server (Arabic only,
/// Egyptian register). [the] is the teacher's definite title from `TeacherCopy`
/// (the teacher's own title word), the one place that word is allowed to come from,
/// and [she] says whether the verbs about the teacher are feminine.
class ExamServerStrings {
  const ExamServerStrings(this.the, {this.she = false});

  final String the;
  final bool she;

  String _v(String he, String hers) => she ? hers : he;

  Map<String, String> get login => {
    'pageTitle': 'دخول الامتحان',
    'enterCodeLabel': 'كود الكارت',
    'placeholder': '7K3M9PQ2',
    'helpText': '8 حروف وأرقام مكتوبة على كارت الطالب.',
    'or': 'أو',
    'uploadQrLabel': 'صوّر الـ QR اللي على الكارت',
    'qrNoCodeInImage': 'مفيش QR واضح في الصورة. قرّب من الكارت وجرّب تاني.',
    'qrReaderNotLoaded': 'قارئ الـ QR مش شغال. اكتب الكود بإيدك.',
    'enterBtn': 'ادخل الامتحان',
    'processingQr': 'بنقرا الـ QR...',
    'errPleaseEnterId': 'اكتب كود الكارت الأول.',
    'connecting': 'بنوصّل...',
    'waitingTitle': 'مستني موافقة $the',
    'waitingText':
        'خلي الصفحة مفتوحة. أول ما ${_v('يوافق', 'توافق')} هتدخل لوحدك.',
    'otherPhoneTitle': 'الكود ده داخل من موبايل تاني',
    'otherPhoneText':
        'بلّغنا $the إنك عايز تكمّل من هنا. خلي الصفحة مفتوحة لحد ما ${_v('يوافق', 'توافق')}.',
    'waitingBack': 'ده مش الكود بتاعي',
    'errCouldNotConnect':
        'مش قادرين نوصل للامتحان. اتأكد إنك على واي فاي $the.',
    'errLoginFailed': 'الدخول فشل. راجع الكود أو اسأل $the.',
    'noStudentForQr': 'مفيش طالب بالكود $kCodePlaceholder. اسأل $the.',
    'err_student_not_found': 'مفيش طالب بالكود ده. راجعه من على الكارت.',
    'err_bad_ticket': 'الدخول فشل. راجع الكود أو اسأل $the.',
    'err_exam_not_running': 'الامتحان لسه ما بدأش أو خلص.',
    'err_not_in_exam': 'الامتحان ده مش ليك. اسأل $the.',
    'err_on_paper': 'إنت بتمتحن الامتحان ده على ورقة.',
    'err_blocked': 'اتمنعت من الامتحان ده.',
    'err_already_submitted':
        'إنت سلّمت الامتحان ده قبل كده. ماينفعش تدخل تاني.',
    'err_rate_limited':
        'محاولات كتير. استنى $kSecondsPlaceholder ثانية وجرّب تاني.',
    'err_too_many_attempts':
        'محاولات غلط كتير. استنى $kSecondsPlaceholder ثانية وجرّب تاني.',
    'err_rejected': '$the ${_v('مارضيش يدخّلك', 'مارضيتش تدخّلك')}.',
  };

  Map<String, String> get exam => {
    'pausedBanner': 'الامتحان واقف. استنى',
    'waitingForTeacherTitle': 'استنى شوية',
    'waitingForTeacherMsg':
        'مستنيين $the ${_v('يبدأ', 'تبدأ')} الامتحان. الأسئلة هتظهر هنا لوحدها.',
    'approvalTitle': 'مستني موافقة $the',
    'approvalMsg':
        'إنت داخل من المتصفح، فلازم $the ${_v('يوافق', 'توافق')} الأول.',
    'getTheAppHint': 'لو موبايلك أندرويد، ادخل من تطبيق العائلة.',
    'loadingExam': 'بنحمّل الامتحان...',
    'examTabTitle': 'الامتحان',
    'submitModalTitle': 'تسليم الامتحان؟',
    'submitConfirmFinal': 'بعد التسليم مش هتقدر تغيّر إجاباتك.',
    'reviewAnswers': 'راجع الإجابات',
    'continueExam': 'كمّل',
    'submitNow': 'سلّم دلوقتي',
    'changeAnswerModalTitle': 'تغيّر الإجابة؟',
    'changeAnswerModalMsg':
        'تغيّر إجابتك لـ $kOptionPlaceholder؟ اختيارك القديم هيتشال.',
    'changeAnswerCancel': 'إلغاء',
    'changeAnswerConfirm': 'غيّر الإجابة',
    'numericPlaceholder': 'اكتب الإجابة (رقم)',
    'essayTypeHere': 'اكتب الحل هنا (مش لازم لو صوّرته)',
    'essayAddPhoto': 'صوّر الحل',
    'handRaised': '$the ${_v('اتبلّغ', 'اتبلّغت')}',
    'handAnswered': '$the ${_v('شاف طلبك وجاي لك', 'شافت طلبك وجاية لك')}',
    'essayPhotosHint': 'لحد 3 صور. اكتب الحل على ورقة بخط واضح الأول.',
    'essayUploading': 'بنرفع الصورة...',
    'essayRemovePhoto': 'شيل',
    'blockedTitle': 'اتمنعت من الامتحان',
    'blockedReason': '$the ${_v('منعك', 'منعتك')} من الامتحان ده.',
    'resultTitle': 'الامتحان اتسلّم',
    'receivedNote':
        'إجاباتك وصلت. الدرجة بتظهر في تطبيق العائلة بعد ما الامتحان يخلص ويتصحّح.',
    'resultClose': 'تقدر تقفل الصفحة.',
    'failedToLoad': 'الامتحان ما اتحمّلش. حدّث الصفحة.',
    'screenshotWarning': 'لقطة الشاشة اتسجّلت.',
    'answeredOf': 'جاوبت $kCountPlaceholder من $kTotalPlaceholder',
    'questionOf': 'سؤال',
    'of': 'من',
    'marksOne': 'درجة واحدة',
    'marksTwo': 'درجتين',
    'marksFew': '$kCountPlaceholder درجات',
    'marksMany': '$kCountPlaceholder درجة',
    'previous': 'السابق',
    'next': 'التالي',
    'submitExamBtn': 'سلّم الامتحان',
    'saveSaved': 'الإجابات اتحفظت',
    'saveSaving': 'بيتحفظ...',
    'saveOffline': 'النت فصل. إجاباتك محفوظة وهتتبعت لما يرجع',
    'submitRetrying':
        'لسه مش قادرين نوصل لـ$the. إجاباتك محفوظة وبنحاول تاني...',
    'submitRetryBtn': 'جرّب تاني',
    'submitSessionGone': 'جلستك اتعملها إعادة. كلّم $the قبل ما تكمّل.',
    'timeAdded': 'اتزوّد $kMinutesPlaceholder دقيقة',
    'teacherMessage': 'رسالة من $the',
    'ok': 'تمام',
    'examEndedSaved': 'الامتحان خلص. إجاباتك اتحفظت.',
    'blockedByAdmin': 'اتمنعت من $the.',
    'allAnswered': 'جاوبت كل الأسئلة.',
    'leftOne': 'فاضل سؤال واحد من غير إجابة.',
    'leftTwo': 'فاضل سؤالين من غير إجابة.',
    'leftFew': 'فاضل $kCountPlaceholder أسئلة من غير إجابة.',
    'leftMany': 'فاضل $kCountPlaceholder سؤال من غير إجابة.',
    'wrongAnswersTitle': 'إجاباتك الغلط',
    'correctAnswerLabel': 'صح',
    'yourAnswerLabel': 'إجابتك',
    'unansweredLabel': 'من غير إجابة',
    'optionCorrectTag': '(الصح)',
    'optionWrongTag': '(إجابتك: غلط)',
    'viewQuestionsCorrections': 'الأسئلة والتصحيح',
    'backToCertificate': 'رجوع',
    'correctionsPageTitle': 'الأسئلة والتصحيح',
    'zoomHint': 'دوس في أي مكان عشان تقفل',
    'noQuestionsInExam': 'مفيش أسئلة في الامتحان ده. كلّم $the.',
    'alreadySubmittedMsg':
        'إنت سلّمت الامتحان ده قبل كده. ماينفعش تدخل تاني. تقدر تقفل الصفحة.',
    'noBackNavigation': 'ماينفعش تخرج من الامتحان. خليك في الصفحة.',
    'photosUploadingBeforeSubmit': 'بنبعت صور الحل الأول... سيب الصفحة مفتوحة.',
    'handNoteTitle': 'نادي $the',
    'handNotePlaceholder': 'محتاج إيه؟ (مش لازم)',
    'handSend': 'نادي',
    'rejected': '$the ${_v('مارضيش يدخّلك', 'مارضيتش تدخّلك')}.',
    'questionImage': 'صورة السؤال',
  };
}

/// Placeholders the pages substitute in the text (`{code}`, `{s}`, `{option}`,
/// `{minutes}`, `{n}`, `{all}`).
const kCodePlaceholder = '{code}';
const kSecondsPlaceholder = '{s}';
const kOptionPlaceholder = '{option}';
const kMinutesPlaceholder = '{minutes}';
const kCountPlaceholder = '{n}';
const kTotalPlaceholder = '{all}';
