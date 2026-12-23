// Legal pages. DRAFTS: the owner must supply the final, reviewed text before launch, then set `draft: false`.
// While `draft` is true the page shows a muted «مسودة» banner.

export type LegalSection = { title: string; body: string[] };
export type LegalDocContent = { title: string; draft: boolean; updated: string; intro: string; sections: LegalSection[] };

export const draftBanner = 'مسودة — النص النهائي لسه بيتراجع، وممكن يتغيّر قبل الإطلاق.';

export const privacy: LegalDocContent = {
  title: 'سياسة الخصوصية',
  draft: true,
  updated: '2026-12-02',
  intro: 'الصفحة دي بتشرح إزاي مدرِس بيتعامل مع بياناتك وبيانات طلابك.',
  sections: [
    {
      title: 'البيانات اللي بنجمعها',
      body: [
        'بيانات حساب المدرس والمساعدين: الاسم والإيميل ورقم الموبايل.',
        'البيانات اللي المدرس بيسجلها عن طلابه: الأسماء والمجموعات والحضور والواجبات والفواتير والدفعات ونتايج الامتحانات.',
      ],
    },
    {
      title: 'إزاي بنستخدمها',
      body: ['بنستخدم البيانات عشان نشغّل الخدمة للمدرس بس، ومبنبيعش ولا بنشارك بيانات حد مع أي جهة إعلانية.'],
    },
    {
      title: 'عزل البيانات',
      body: ['بيانات كل مدرس معزولة عن باقي المدرسين، وكود ولي الأمر بيفتح بيانات الطالب عند المدرس اللي أصدره بس.'],
    },
    {
      title: 'حقوقك',
      body: ['تقدر تصدّر بياناتك أو تطلب مسحها في أي وقت عن طريق التواصل معانا.'],
    },
  ],
};

export const terms: LegalDocContent = {
  title: 'شروط الاستخدام',
  draft: true,
  updated: '2026-12-02',
  intro: 'باستخدامك لمدرِس انت موافق على الشروط دي.',
  sections: [
    {
      title: 'الحساب',
      body: ['انت مسؤول عن حسابك وحسابات مساعدينك وعن الحفاظ على سرية الباسورد.'],
    },
    {
      title: 'الاشتراك',
      body: ['تفاصيل الباقات والأسعار والتجديد هتتعلن في صفحة الأسعار قبل أي تحصيل.'],
    },
    {
      title: 'الاستخدام المقبول',
      body: ['ممنوع استخدام الخدمة في أي حاجة مخالفة للقانون أو لنشر محتوى مسيء على صفحات المدرسين.'],
    },
    {
      title: 'إنهاء الخدمة',
      body: ['تقدر تلغي اشتراكك في أي وقت، وبياناتك بتفضل متاحة للتصدير لمدة بنحددها في النص النهائي.'],
    },
  ],
};
