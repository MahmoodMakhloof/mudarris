/// Every command rejection code the API can produce today (docs/SYNC_PROTOCOL.md, generic,
/// money and exams lists, plus `command_id_reused`). The set is open: a client must treat an
/// unknown code as a permanent rejection and show [kGenericErrorAr].
const Set<String> kCommandRejectionCodes = {
  'validation_failed',
  'forbidden',
  'not_found',
  'entity_deleted',
  'already_exists',
  'unknown_command',
  'command_id_reused',
  // Money.
  'not_billable',
  'invoice_has_payments',
  'adjustment_not_open',
  'insufficient_credit',
  'exceeds_remaining',
  'conflict_not_open',
  'net_would_be_negative',
  // Exams.
  'exam_locked',
  'invalid_transition',
  'result_not_found',
  'not_an_essay',
  'marks_exceed_question',
  'marks_exceed_exam',
  'result_is_online',
  'typed_score_with_essays',
};

/// Every `{error: {code}}` code a REST route can answer with.
const Set<String> kRestErrorCodes = {
  'validation_failed',
  'unauthorized',
  'invalid_token',
  'invalid_credentials',
  'token_reused',
  'wrong_password',
  'must_change_password',
  'forbidden',
  'forbidden_scope',
  'not_found',
  'invalid_code',
  'conflict',
  'cursor_ahead',
  'email_taken',
  'slug_taken',
  'too_many_pending',
  'captcha_failed',
  'rate_limited',
  'exam_file_out_of_date',
};

/// Shown for any code without its own message (never crash, never retry a rejection).
const String kGenericErrorAr =
    'تعذّر تنفيذ العملية. حاول مرة أخرى أو تواصل مع الدعم.';

/// Arabic messages for every code in [kCommandRejectionCodes] and [kRestErrorCodes]
/// (plus `essays_ungraded`, reported per student in `exam_result.approve`'s `data.skipped`).
/// Gender-neutral on purpose: gendered copy belongs to the app's `TeacherCopy`.
const Map<String, String> kErrorMessagesAr = {
  'validation_failed': 'البيانات المُدخلة غير صحيحة.',
  'forbidden': 'ليست لديك صلاحية لهذا الإجراء.',
  'not_found': 'العنصر غير موجود أو تم حذفه.',
  'entity_deleted': 'تم حذف هذا العنصر ولا يمكن تعديله.',
  'already_exists': 'هذا العنصر موجود بالفعل.',
  'unknown_command': 'هذا الإجراء غير مدعوم. حدّث التطبيق.',
  'command_id_reused': 'تعارض في رقم العملية. أعد تنفيذ الإجراء من جديد.',
  'not_billable': 'لا يوجد ما يُحاسَب عليه هذا الطالب في هذا الشهر.',
  'invoice_has_payments': 'لا يمكن إلغاء فاتورة عليها مدفوعات.',
  'adjustment_not_open': 'تم البتّ في هذا التعديل بالفعل.',
  'insufficient_credit': 'رصيد الطالب غير كافٍ.',
  'exceeds_remaining': 'المبلغ أكبر من المتبقي على الفاتورة.',
  'conflict_not_open': 'تمت تسوية هذا التعارض بالفعل.',
  'net_would_be_negative': 'لا يمكن أن يقل صافي الفاتورة عن صفر.',
  'exam_locked': 'لا يمكن تغيير أسئلة الامتحان أو إعداداته بعد بدئه.',
  'invalid_transition': 'لا يمكن نقل الامتحان إلى هذه الحالة.',
  'result_not_found': 'لا توجد نتيجة لهذا الطالب في هذا الامتحان.',
  'not_an_essay': 'هذا السؤال ليس سؤالاً مقالياً.',
  'marks_exceed_question': 'الدرجة أكبر من درجة السؤال.',
  'marks_exceed_exam': 'الدرجة أكبر من الدرجة الكلية للامتحان.',
  'result_is_online': 'للطالب إجابة إلكترونية بالفعل، ولا تُستبدل بورقة.',
  'typed_score_with_essays':
      'لا يمكن كتابة الدرجة الكلية مباشرة لأن في الامتحان أسئلة مقالية. صحّح كل سؤال مقالي.',
  'essays_ungraded': 'لم تُصحَّح كل الأسئلة المقالية بعد.',
  'unauthorized': 'انتهت الجلسة. سجّل الدخول مرة أخرى.',
  'invalid_token': 'انتهت الجلسة. سجّل الدخول مرة أخرى.',
  'token_reused': 'انتهت الجلسة. سجّل الدخول مرة أخرى.',
  'invalid_credentials': 'البريد الإلكتروني أو كلمة المرور غير صحيحة.',
  'wrong_password': 'كلمة المرور الحالية غير صحيحة.',
  'must_change_password': 'يجب تغيير كلمة المرور أولاً.',
  'forbidden_scope': 'ليست لديك صلاحية لهذا الإجراء.',
  'invalid_code': 'الكود غير صحيح.',
  'conflict': 'حدث تعارض. حاول مرة أخرى.',
  'cursor_ahead': 'تجري إعادة المزامنة من البداية.',
  'email_taken': 'هذا البريد الإلكتروني مسجّل بالفعل.',
  'slug_taken': 'هذا الرابط مستخدم بالفعل. اختر رابطاً آخر.',
  'too_many_pending': 'يوجد طلبات تسجيل كثيرة معلّقة لهذا الرقم.',
  'captcha_failed': 'فشل التحقق. حاول مرة أخرى.',
  'rate_limited': 'طلبات كثيرة. انتظر قليلاً ثم حاول مرة أخرى.',
  'exam_file_out_of_date': 'ملف الامتحان غير جاهز على الخادم. حاول لاحقاً.',
};

/// The Arabic message for [code], or [kGenericErrorAr].
String errorMessageAr(String code) => kErrorMessagesAr[code] ?? kGenericErrorAr;
