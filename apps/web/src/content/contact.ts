import { contactEmail } from './legal';

// Words of «كلّمنا» (/contact), which both apps open from their settings. The number and the mail are not here: the owner
// sets them in the admin panel (/admin/contact) and the page reads them from the API (lib/site-contact.ts).

export type SiteContact = {
  /** As wa.me takes it: the country code, then the number, digits only. Null: there is only the mail. */
  whatsapp: string | null;
  email: string;
};

/** What the page shows when the API cannot be read. */
export const fallbackContact: SiteContact = { whatsapp: null, email: contactEmail };

export const contact = {
  title: 'كلّمنا',
  lead: 'عندك سؤال، أو حاجة وقفت معاك؟ ابعتلنا وهنساعدك.',
  description: 'تواصل مع فريق مدرِس على واتساب أو الإيميل.',
  toWhatsapp: 'ابعتلنا على واتساب',
  toEmail: 'ابعتلنا إيميل',
  whatsapp: 'واتساب',
  email: 'الإيميل',
  faster: {
    title: 'عشان نساعدك أسرع',
    items: [
      'اكتب اسمك، والإيميل اللي بتدخل بيه.',
      'قول كنت بتعمل إيه وإيه اللي حصل، ولو تقدر ابعت صورة من الشاشة.',
      'اكتب رقم النسخة: هتلاقيه تحت في صفحة «الإعدادات» في التطبيق.',
      'ماتبعتش كلمة السر لحد، ولا حتى لينا.',
    ],
  },
  family: {
    title: 'ولي أمر أو طالب؟',
    body: 'الدرجات والغياب والمصاريف عند المدرس نفسه، وتقدر تكلّمه من تطبيق العائلة. لو المشكلة في التطبيق، ابعتلنا.',
  },
  assistant: {
    title: 'مساعد ونسيت كلمة السر؟',
    body: 'المدرس يقدر يعملك واحدة جديدة من «المساعدين» في تطبيقه.',
  },
};

/** `201012345678` as people read it: `+20 101 234 5678`; another country's number keeps its digits together. */
export function readableNumber(wa: string): string {
  const m = /^20(1\d{2})(\d{3})(\d{4})$/.exec(wa);
  return m ? `+20 ${m[1]} ${m[2]} ${m[3]}` : `+${wa}`;
}
