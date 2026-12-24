// Home page copy (the owner may edit any string). Arabic only: Latin is allowed just for QR and LAN
// (test/content.test.ts). `icon`, `accent`, `scene`, `id` and `href` are identifiers, not copy. Every claim here is
// something the apps do today; no numbers of users, ratings or testimonials. The people, sums and marks in the scenes are
// made up, and the page says so.
import type { IconName } from '@/components/marketing/Icons';

/** A solid colour of the site: the apps' group colours (packages/tokens), plus amber and ink. */
export type Accent = 'green' | 'blue' | 'cyan' | 'violet' | 'pink' | 'orange' | 'amber' | 'ink';

export type SceneKey = 'door' | 'absence' | 'payment' | 'exam' | 'family' | 'close';

/** One hour of the day: a full-width band with the clock, what happens then, and the app doing it. */
export type Scene = {
  scene: SceneKey;
  id: string;
  accent: Accent;
  time: string;
  part: string;
  /** Its name in the strip of hours. */
  tab: string;
  title: string;
  body?: string;
  /** What the moving picture shows, for people who do not see it. */
  alt?: string;
  more?: { label: string; href: string };
};

export type TilePoint = { icon: IconName; accent: Accent; title: string; body: string };

export type HomeContent = {
  hero: {
    title: string;
    subtitle: string;
    primaryCta: string;
    dayCta: string;
    note: string;
    shotAlt: string;
    chips: { icon: IconName; accent: Accent; title: string; note: string }[];
  };
  day: {
    label: string;
    scenes: Scene[];
    door: { title: string; of: string; card: string; code: string; pm: string; students: { name: string; code: number; came: string }[] };
    absence: { present: string; late: string; absent: string; students: { name: string; state: 'present' | 'late' | 'absent' }[]; note: { title: string; body: string; at: string } };
    payment: {
      name: string;
      invoice: string;
      total: number;
      paid: number;
      left: string;
      settled: string;
      paidLabel: string;
      leftLabel: string;
      currency: string;
      ways: { icon: IconName; label: string }[];
      collect: string;
      collected: string;
    };
    exam: { title: string; offline: string; marked: string; question: string; handedIn: string; of: string; students: { name: string; mark: number }[] };
    family: { shotAlt: string; notes: { title: string; body: string; at: string }[] };
    close: { totals: { accent: Accent; value: number; unit?: string; label: string }[]; note: string; cta: string };
  };
  setup: { title: string; lead: string; shotAlt: string; steps: { title: string; body: string }[]; demoCta: string };
  /** His own page on the web. */
  page: { accent: Accent; title: string; body: string; shotAlt: string; more: { label: string; href: string } };
  trust: { title: string; points: TilePoint[] };
  faq: { title: string; items: { q: string; a: string }[] };
  finalCta: { title: string; body: string; cta: string };
};

export const home: HomeContent = {
  hero: {
    title: 'يومك في السنتر على موبايلك',
    subtitle: 'برنامج إدارة الدروس الخصوصية للمدرس ومساعدينه: الحضور والفلوس والامتحانات ومتابعة ولي الأمر، من أول كارت لآخر جنيه.',
    primaryCta: 'ابدأ مجاناً',
    dayCta: 'شوف اليوم ماشي إزاي',
    note: 'من غير كارت بنك، وشغّال والنت قاطع.',
    shotAlt: 'الشاشة الرئيسية في تطبيق المدرس: تحصيل الشهر والحصة الجاية',
    chips: [
      { icon: 'check', accent: 'cyan', title: 'سلمى وائل حضرت', note: 'الساعة 3:52' },
      { icon: 'cash', accent: 'amber', title: 'اتحصّل 150 ج', note: 'من عمر حسام' },
      { icon: 'trophy', accent: 'pink', title: 'يوسف جاب 18 من 20', note: 'ولي أمره شافها' },
    ],
  },
  day: {
    label: 'ساعات اليوم',
    scenes: [
      {
        scene: 'door',
        id: 'attendance',
        accent: 'cyan',
        time: '3:50',
        part: 'العصر',
        tab: 'الحضور',
        title: 'الطلاب على الباب، والحضور بيتسجّل لوحده',
        body: 'المساعد يمسح كارت كل طالب، والاسم يطلع قدامه. اللي نسي الكارت اكتب اسمه، ومفيش حد بينده أسامي.',
        alt: 'مسح كروت الطلاب واحد ورا التاني، وكل اسم بيظهر معاه إنه حضر',
        more: { label: 'تسجيل الحضور بالتفصيل', href: '/features/attendance' },
      },
      {
        scene: 'absence',
        id: 'absence',
        accent: 'blue',
        time: '4:15',
        part: 'العصر',
        tab: 'الغياب',
        title: 'مروان مجاش، ووالدته عرفت من غير ما تتصل',
        body: 'الغياب بيوصل لولي الأمر إشعار في تطبيق العائلة. من غير ما تبعت رسالة ولا تعمل مكالمة.',
        alt: 'قايمة الحصة وفيها طالب غائب، وإشعار الغياب عند ولي أمره',
        more: { label: 'المتابعة وتقارير أولياء الأمور', href: '/features/follow-up' },
      },
      {
        scene: 'payment',
        id: 'payments',
        accent: 'amber',
        time: '6:10',
        part: 'المغرب',
        tab: 'التحصيل',
        title: 'مين دفع، ومين باقي عليه، وكام بالظبط',
        body: 'الطالب يدفع جزء النهارده وجزء بعدين، والباقي محسوب لوحده. ولو اتنين مساعدين حصّلوا في نفس الوقت، مفيش دفعة بتتحسب مرتين.',
        alt: 'فاتورة عليها باقي 150 جنيه، وبعد التحصيل بقت مسددة',
        more: { label: 'الحسابات والتحصيل بالتفصيل', href: '/features/payments' },
      },
      {
        scene: 'exam',
        id: 'exams',
        accent: 'violet',
        time: '8:00',
        part: 'بالليل',
        tab: 'الامتحان',
        title: 'امتحان على موبايلات الطلاب، والنت مقطوع',
        body: 'جهازك هو السيرفر على شبكة السنتر، وبتشوف كل طالب وصل لأنهي سؤال. ولو الامتحان على الورق، الكاميرا بتصحّحه.',
        alt: 'الطلاب بيحلّوا من غير نت، وبعدها الدرجات والترتيب ظهروا',
        more: { label: 'الامتحانات بالتفصيل', href: '/features/exams' },
      },
      {
        scene: 'family',
        id: 'family',
        accent: 'pink',
        time: '10:00',
        part: 'بالليل',
        tab: 'ولي الأمر',
        title: 'ولي الأمر شاف كل حاجة، ونام مطمّن',
        body: 'يمسح كود الكارت مرة واحدة، من غير حساب ولا باسورد، ويتابع ابنه عندك في تطبيق بلونك وشعارك انت.',
        more: { label: 'تطبيق العائلة بالتفصيل', href: '/features/family-app' },
      },
      { scene: 'close', id: 'day-end', accent: 'ink', time: '11:00', part: 'بالليل', tab: 'آخر اليوم', title: 'اليوم اتقفل، والكشكول لسه فاضي' },
    ],
    door: {
      title: 'مسح كارت الحضور',
      of: 'من 28',
      card: 'كارت الطالب',
      code: 'كود',
      pm: 'م',
      students: [
        { name: 'سلمى وائل', code: 1051, came: 'حاضرة' },
        { name: 'كريم مصطفى', code: 1052, came: 'حاضر' },
        { name: 'نور علاء', code: 1058, came: 'حاضرة' },
        { name: 'جنى محمود', code: 1060, came: 'حاضرة' },
      ],
    },
    absence: {
      present: 'حاضر',
      late: 'متأخر',
      absent: 'غائب',
      students: [
        { name: 'يوسف أحمد', state: 'present' },
        { name: 'مريم خالد', state: 'present' },
        { name: 'مروان سمير', state: 'absent' },
        { name: 'كريم مصطفى', state: 'late' },
        { name: 'حبيبة سامح', state: 'present' },
      ],
      note: { title: 'مروان مجاش حصة النهارده', body: 'تالتة ثانوي، حصة 4:00 م، مستر أحمد حسن', at: 'الآن' },
    },
    payment: {
      name: 'عمر حسام',
      invoice: 'فاتورة ديسمبر، 450 ج',
      total: 450,
      paid: 300,
      left: 'ج باقي',
      settled: 'ج، الفاتورة مسددة',
      paidLabel: 'مدفوع',
      leftLabel: 'باقي',
      currency: 'ج',
      ways: [
        { icon: 'cash', label: 'كاش' },
        { icon: 'transfer', label: 'إنستا باي' },
        { icon: 'phone', label: 'محفظة' },
      ],
      collect: 'تحصيل 150 ج',
      collected: 'اتحصّلت، وولي الأمر اتبلّغ',
    },
    exam: {
      title: 'امتحان الفصل التالت',
      offline: 'من غير نت',
      marked: 'اتصحّح',
      question: 'سؤال',
      handedIn: 'سلّم',
      of: 'من 20',
      students: [
        { name: 'مريم خالد', mark: 20 },
        { name: 'جنى محمود', mark: 19 },
        { name: 'نور علاء', mark: 19 },
        { name: 'يوسف أحمد', mark: 18 },
        { name: 'سلمى وائل', mark: 17 },
      ],
    },
    family: {
      shotAlt: 'تطبيق العائلة: درجة آخر امتحان والحضور والواجب والحساب',
      notes: [
        { title: 'نتيجة امتحان الشهر', body: 'يوسف جاب 18 من 20، وترتيبه الرابع', at: '9:58 م' },
        { title: 'الواجب متسلّم', body: 'واجب الفصل التالت كامل', at: '4:20 م' },
        { title: 'يوسف وصل الحصة', body: 'حضر الساعة 3:54 م، سنتر النور', at: '3:54 م' },
      ],
    },
    close: {
      totals: [
        { accent: 'cyan', value: 128, label: 'طالب حضر' },
        { accent: 'amber', value: 6450, unit: 'ج', label: 'اتحصّلت' },
        { accent: 'violet', value: 62, label: 'ورقة اتصحّحت' },
      ],
      note: 'أرقام يوم تجريبي.',
      cta: 'ابدأ يومك الجاي كده',
    },
  },
  setup: {
    title: 'بتجهّز مرة، واليوم يمشي كده على طول',
    lead: 'من الموبايل، خطوة ورا التانية.',
    shotAlt: 'جدول الأسبوع في تطبيق المدرس، وكل مجموعة بلونها',
    steps: [
      { title: 'اعمل حسابك', body: 'سجّل بإيميلك، وتاخد صفحة باسمك فيها مواعيدك واستمارة تسجيل، وطلبات الطلاب الجداد بتوصلك على طول.' },
      { title: 'ضيف مجموعاتك وطلابك', body: 'المواعيد والأسعار مرة واحدة، والأسماء الصقها قايمة كاملة من الإكسيل أو واتساب. وادعي مساعدينك، وكل واحد بصلاحياته.' },
      { title: 'اطبع الكروت وابعت الأكواد', body: 'التطبيق بيطلّع كارت لكل طالب جاهز للطباعة، وولي الأمر يمسح الكود ويتابع.' },
    ],
    demoCta: 'شوف صفحة مدرس',
  },
  page: {
    accent: 'orange',
    title: 'وصفحة باسمك، الطلاب يسجّلوا منها وانت نايم',
    body: 'ابعت الرابط، أو علّق الكود على باب السنتر. الطالب يشوف مواعيدك ويختار مجموعته، والطلب يوصلك على موبايلك تضيفه بلمسة.',
    shotAlt: 'صفحة مستر أحمد حسن: مادته وصفوفه ومواعيد مجموعاته وزرار التسجيل',
    more: { label: 'صفحتك بالتفصيل', href: '/features/teacher-page' },
  },
  trust: {
    title: 'وبيانات طلابك؟ ليك لوحدك.',
    points: [
      { icon: 'shield', accent: 'green', title: 'محدش يشوف بياناتك', body: 'بيانات كل مدرس معزولة. حتى لو نفس الطالب عند مدرس تاني، كل واحد شايف اللي عنده بس.' },
      { icon: 'person', accent: 'blue', title: 'كل مساعد بحسابه هو', body: 'انت اللي بتحدد كل مساعد يشوف إيه ويعمل إيه. ولو حد ساب الشغل، توقّف حسابه من غير ما تغيّر كلمة سرك.' },
      { icon: 'offline', accent: 'orange', title: 'النت يقطع والشغل يكمّل', body: 'سجّل عادي، وأول ما النت يرجع كل حاجة بتتزامن من غير ما حاجة تضيع أو تتكرر.' },
      { icon: 'key', accent: 'pink', title: 'كود ولي الأمر في إيدك', body: 'الكود بيفتح بيانات طالب واحد عندك انت. غيّره في أي وقت، فيقفل على أي موبايل قديم.' },
    ],
  },
  faq: {
    title: 'أسئلة قبل ما تبدأ',
    items: [
      { q: 'لازم يكون فيه نت في السنتر؟', a: 'لأ. تطبيق المدرس شغّال من غير نت، وبيزامن كل حاجة أول ما النت يرجع.' },
      { q: 'ولي الأمر محتاج يعمل حساب؟', a: 'لأ. بيمسح الكود اللي على كارت ابنه من تطبيق العائلة وخلاص. ولو عنده أكتر من ابن أو أكتر من مدرس، كلهم في نفس التطبيق.' },
      { q: 'عندي طلاب كتير، هكتبهم واحد واحد؟', a: 'لأ. انسخ القايمة من الإكسيل أو من واتساب والصقها مرة واحدة، والتطبيق بيقرا الاسم والموبايل ويضيفهم للمجموعة.' },
      { q: 'أقدر أضيف مساعدين؟', a: 'أيوه، كل مساعد بحساب لوحده، وانت بتحدد صلاحياته: حضور بس، أو تحصيل، أو امتحانات، أو كله.' },
      { q: 'ينفع لسنتر فيه كذا مدرس؟', a: 'مدرِس معمول لمدرس واحد ومساعدينه. لو معاك مدرسين في نفس السنتر، كل واحد يعمل حساب لوحده، وولي الأمر يشوفهم كلهم في تطبيق العائلة.' },
      { q: 'امتحانات شبكة السنتر بتشتغل إزاي؟', a: 'جهازك بيبقى سيرفر الامتحان على شبكة LAN في السنتر، والطلاب بيدخلوا بكود الكارت من موبايلاتهم من غير نت.' },
      { q: 'التطبيقات على آيفون؟', a: 'حالياً تطبيق المدرس وتطبيق العائلة على أندرويد، وصفحتك على مدرِس شغالة على أي موبايل.' },
      { q: 'الاشتراك بكام؟', a: 'تقدر تبدأ مجاناً وتجرّب كل حاجة بنفسك الأول، ومن غير كارت. وكل اللي يخص الباقات في صفحة «الأسعار».' },
    ],
  },
  finalCta: {
    title: 'ابدأ بأول مجموعة النهارده',
    body: 'اعمل حسابك، ضيف مجموعة واحدة، وشوف الفرق في أول حصة.',
    cta: 'ابدأ مجاناً',
  },
};
