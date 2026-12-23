// Home page copy (the owner may edit any string). Arabic only: Latin is allowed just for QR and LAN
// (test/content.test.ts). Links live in the page, not here. `icon`, `section`, `shot` and `href` are identifiers, not
// copy. Every claim here is something the apps do today; no numbers of users, ratings or testimonials.

export type FeatureIcon = 'qr' | 'invoice' | 'exam' | 'team' | 'page' | 'card';
/** The section colours of the apps (packages/tokens). */
export type Section = 'attendance' | 'money' | 'exam' | 'homework' | 'message' | 'info';

export type HomeContent = {
  hero: { title: string; subtitle: string; primaryCta: string; demoCta: string; facts: string[]; shotAlt: string; familyAlt: string };
  live: { title: string; lead: string; group: string; hint: string; states: { present: string; late: string; absent: string; none: string }; students: string[]; allPresent: string; reset: string };
  showcase: { title: string; lead: string; more: string; items: { section: Section; shot: string; alt: string; title: string; body: string; points: string[]; href: string }[] };
  features: { title: string; lead: string; items: { icon: FeatureIcon; section: Section; title: string; body: string }[] };
  steps: { title: string; items: { title: string; body: string }[] };
  family: { title: string; body: string; points: string[]; alt: string; more: string };
  trust: { title: string; lead: string; points: { title: string; body: string }[] };
  faq: { title: string; items: { q: string; a: string }[] };
  finalCta: { title: string; body: string; cta: string };
};

export const home: HomeContent = {
  hero: {
    title: 'شغل دروسك كله متظبط في تطبيق واحد',
    subtitle: 'برنامج لإدارة الدروس الخصوصية والسنتر: حضور بالـQR، فواتير ودفعات جزئية، امتحانات من غير نت، وتطبيق يتابع منه ولي الأمر.',
    primaryCta: 'ابدأ مجاناً',
    demoCta: 'شوف صفحة مدرس',
    facts: ['شغّال من غير نت', 'من غير كارت بنك', 'بياناتك ليك لوحدك'],
    shotAlt: 'الشاشة الرئيسية في تطبيق المدرس: تحصيل الشهر والحصة الجاية',
    familyAlt: 'تطبيق الأسرة: آخر امتحان وحضور الشهر',
  },
  live: {
    title: 'جرّب الحضور بنفسك',
    lead: 'دي نفس الشاشة اللي في التطبيق. لمسة واحدة لكل طالب، والأرقام بتتحسب قدامك.',
    group: 'تالتة ثانوي، السبت والتلات',
    hint: 'أسماء تجريبية، ومفيش حاجة بتتسجّل.',
    states: { present: 'حاضر', late: 'متأخر', absent: 'غائب', none: 'لم يُسجَّل' },
    students: ['يوسف أحمد', 'مريم خالد', 'عمر حسام', 'سلمى وائل', 'كريم مصطفى'],
    allPresent: 'الكل حاضر',
    reset: 'من الأول',
  },
  showcase: {
    title: 'كل حاجة ليها مكانها ولونها',
    lead: 'صور من التطبيق نفسه، ببيانات تجريبية.',
    more: 'اعرف أكتر',
    items: [
      {
        section: 'money',
        shot: 'collect',
        alt: 'شاشة تحصيل دفعة: المتبقي والمبلغ وطريقة الدفع',
        title: 'تعرف مين دفع ومين عليه كام',
        body: 'كل دفعة بتتسجّل مرة واحدة، حتى لو مساعدينك شغالين على كذا موبايل في نفس الوقت.',
        points: ['دفعات جزئية والباقي محسوب لوحده', 'كاش وإنستا باي ومحفظة', 'إيصال على واتساب بضغطة'],
        href: '/features/payments',
      },
      {
        section: 'attendance',
        shot: 'groups',
        alt: 'جدول الأسبوع وكل مجموعة بلونها',
        title: 'أسبوعك كله قدامك',
        body: 'كل مجموعة ليها لون بتشوفه في الجدول وفي الحضور وعند كل طالب، فتعرفها من غير ما تقرا.',
        points: ['الحصة الجاية أول ما تفتح', 'حضور بمسح كارت الطالب', 'شغّال والنت قاطع'],
        href: '/features/attendance',
      },
      {
        section: 'exam',
        shot: 'student',
        alt: 'ملف الطالب: الحضور والمتبقي ومستوى الدرجات',
        title: 'ملف كامل لكل طالب',
        body: 'حضوره وواجبه وحسابه ودرجاته في صفحة واحدة، ومستواه من امتحان للتاني.',
        points: ['امتحانات على شبكة السنتر أو ورقي', 'تصحيح وترتيب أوتوماتيك', 'بنك أسئلة بتبنيه مرة وتستخدمه كل سنة'],
        href: '/features/exams',
      },
    ],
  },
  features: {
    title: 'كل اللي محتاجه في الدرس',
    lead: 'من أول ما الطالب يسجّل لحد ما ولي الأمر يشوف نتيجته.',
    items: [
      { icon: 'qr', section: 'attendance', title: 'حضور بالـQR', body: 'كل طالب له كارت بكود. امسح وخلاص، والحضور متسجل حتى من غير نت.' },
      { icon: 'invoice', section: 'money', title: 'فواتير ودفعات جزئية', body: 'فواتير شهرية أو بالحصة، خصومات للإخوة، ودفعات على أكتر من مرة.' },
      { icon: 'exam', section: 'exam', title: 'امتحانات على شبكة السنتر', body: 'امتحان على شبكة LAN من جهازك من غير نت، أو امتحان ورقي، وتصحيح للمقالي.' },
      { icon: 'team', section: 'info', title: 'مساعدينك بصلاحيات', body: 'كل مساعد بحسابه، وانت اللي بتحدد يعمل إيه ويشوف إيه، وكل حاجة متسجلة باسم اللي عملها.' },
      { icon: 'page', section: 'homework', title: 'صفحتك على مدرّس', body: 'صفحة باسمك فيها مواعيد مجموعاتك ووسائل التواصل واستمارة تسجيل، والطلبات بتوصلك على طول.' },
      { icon: 'card', section: 'message', title: 'كروت ورسايل جاهزة', body: 'اطبع كروت الطلاب، وابعت لأولياء الأمور رسايل جاهزة من موبايلك بضغطة.' },
    ],
  },
  steps: {
    title: 'تبدأ في 3 خطوات',
    items: [
      { title: 'اعمل حسابك', body: 'سجّل بإيميلك واختار رابط صفحتك، وفي دقايق حسابك جاهز.' },
      { title: 'ضيف مجموعاتك وطلابك', body: 'من تطبيق المدرس ضيف المجموعات والمواعيد والطلاب، وادعي مساعدينك.' },
      { title: 'اطبع الكروت وابعت الأكواد', body: 'كل طالب ياخد كارته، وولي الأمر يمسح الكود ويتابع من تطبيق الأسرة.' },
    ],
  },
  family: {
    title: 'ولي الأمر مطمّن وانت مرتاح',
    body: 'من غير حسابات ولا باسوردات: ولي الأمر بيمسح الكود اللي على كارت ابنه، ويشوف كل حاجة تخصه عندك انت بس.',
    points: [
      'الحضور والواجب والدرجات والفواتير أول بأول',
      'إشعار أول ما ابنه يحضر أو تنزل نتيجة',
      'الطالب له كود لوحده يشوف بيه من غير المبالغ',
      'التطبيق بيظهر بلونك وشعارك انت',
    ],
    alt: 'تطبيق الأسرة بلون المدرس: درجة آخر امتحان والحضور والواجب والحساب',
    more: 'تطبيق الأسرة بالتفصيل',
  },
  trust: {
    title: 'بياناتك ليك لوحدك',
    lead: 'إحنا عارفين إن بيانات طلابك وفلوسك أغلى حاجة عندك.',
    points: [
      { title: 'محدش يشوف بياناتك', body: 'بيانات كل مدرس معزولة تماماً، ومفيش مدرس تاني يقدر يشوف أي حاجة منها، حتى لو نفس الطالب بيدرس عند الاتنين.' },
      { title: 'كود ولي الأمر عندك انت بس', body: 'الكود بيفتح بيانات الطالب ده عندك انت وبس، وتقدر تغيّره في أي وقت فيقفل على أي موبايل قديم.' },
      { title: 'مفيش دفعة بتضيع', body: 'سجّل في السنتر والنت قاطع، وأول ما يرجع كل حاجة بتتزامن من غير ما دفعة تضيع أو تتكرر.' },
      { title: 'كل حاجة باسم اللي عملها', body: 'كل دفعة وكل تعديل متسجّل عليه مين عمله وإمتى، وكل مساعد بيشوف اللي انت سمحت بيه بس.' },
    ],
  },
  faq: {
    title: 'أسئلة بتتسأل كتير',
    items: [
      { q: 'لازم يكون فيه نت في السنتر؟', a: 'لأ. تطبيق المدرس شغال من غير نت، وبيزامن كل حاجة أول ما النت يرجع.' },
      { q: 'ولي الأمر محتاج يعمل حساب أو باسورد؟', a: 'لأ. بيمسح الكود اللي على كارت ابنه من تطبيق الأسرة وخلاص، ولو عنده أكتر من ابن أو أكتر من مدرس بيضيفهم كلهم في نفس التطبيق.' },
      { q: 'أقدر أضيف مساعدين؟', a: 'أيوه، كل مساعد بحساب لوحده، وانت بتحدد صلاحياته: حضور بس، أو تحصيل، أو امتحانات، أو كله.' },
      { q: 'امتحانات شبكة السنتر بتشتغل إزاي؟', a: 'جهازك بيبقى سيرفر الامتحان على شبكة LAN في السنتر، والطلاب بيدخلوا بكود الكارت من موبايلاتهم من غير نت.' },
      { q: 'التطبيقات على آيفون؟', a: 'حالياً تطبيق المدرس وتطبيق الأسرة على أندرويد، وصفحتك على مدرّس شغالة على أي موبايل.' },
      { q: 'الاشتراك بكام؟', a: 'الأسعار هتتعلن قريب. تقدر تبدأ دلوقتي مجاناً وتجرّب كل حاجة بنفسك.' },
    ],
  },
  finalCta: {
    title: 'ابدأ بأول مجموعة النهارده',
    body: 'اعمل حسابك، ضيف مجموعة واحدة، وشوف الفرق في أول حصة.',
    cta: 'ابدأ مجاناً',
  },
};
