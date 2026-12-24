import { arabicDate, type Rendered } from '../notifications/copy';

/**
 * Arabic copy for the dunning emails and the staff alerts sent by the billing job. Simple on purpose:
 * Task 9 adds trial/lifecycle nudges and may consolidate. Money is what the renewal costs, as a decimal string.
 */
export interface Mail { subject: string; text: string; html: string }

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function mail(subject: string, lines: string[], url?: string): Mail {
  const text = [...lines, ...(url ? [`رابط الدفع: ${url}`] : [])].join('\n');
  const html = [...lines.map((l) => `<p>${esc(l)}</p>`), ...(url ? [`<p>رابط الدفع: <a href="${esc(url)}">${esc(url)}</a></p>`] : [])].join('');
  return { subject, text, html: `<div dir="rtl" style="font-family:sans-serif">${html}</div>` };
}

export const billingMail = {
  renewalReminder(a: { planName: string; periodEnd: string; amountEgp: string; autoCharge: boolean; checkoutUrl?: string }): Mail {
    const when = arabicDate(a.periodEnd);
    const how = a.autoCharge
      ? 'المبلغ هيتخصم لوحده من بطاقتك المحفوظة.'
      : 'ادفع من الرابط تحت عشان اشتراكك يتجدد من غير انقطاع.';
    return mail('اشتراكك في مدرِس هيتجدد قريب', [`اشتراكك في باقة ${a.planName} بيخلص يوم ${when}.`, `قيمة التجديد ${a.amountEgp} ج.م. ${how}`], a.autoCharge ? undefined : a.checkoutUrl);
  },
  paymentFailed(a: { planName: string; checkoutUrl?: string }): Mail {
    return mail('اشتراكك ما اتجددش، حدّث وسيلة الدفع', [
      `ماقدرناش نجدد اشتراكك في باقة ${a.planName}.`,
      'حسابك شغال بكل مميزاته لمدة 5 أيام. حدّث وسيلة الدفع قبل ما المهلة تخلص.',
    ], a.checkoutUrl);
  },
  lastDay(a: { planName: string; checkoutUrl?: string }): Mail {
    return mail('آخر يوم في مهلة التجديد', [
      `النهاردة آخر يوم في مهلة اشتراكك في باقة ${a.planName}.`,
      'لو ماتجددش، هيتوقف إضافة طلاب أو مساعدين جدد، وبياناتك كلها هتفضل محفوظة.',
    ], a.checkoutUrl);
  },
  suspended(a: { planName: string; checkoutUrl?: string }): Mail {
    return mail('اشتراكك وقف مؤقتًا', [
      `اشتراكك في باقة ${a.planName} وقف عشان ما اتجددش.`,
      'تقدر تفتح بياناتك وتسجل الدفعات والحضور زي ما هو، بس مش هتقدر تضيف طلاب أو مساعدين جدد لحد ما تجدد.',
    ], a.checkoutUrl);
  },
};

const alert = (title: string, body: string): Rendered => ({ title, body, containsMoney: false });

export const billingAlert = {
  renewalReminder: (a: { periodEnd: string }): Rendered => alert('اشتراكك هيتجدد قريب', `اشتراكك بيخلص يوم ${arabicDate(a.periodEnd)}.`),
  paymentFailed: (): Rendered => alert('اشتراكك ما اتجددش', 'ماقدرناش نخصم قيمة التجديد. حدّث وسيلة الدفع خلال 5 أيام عشان حسابك مايتوقفش.'),
  lastDay: (): Rendered => alert('آخر يوم في مهلة التجديد', 'جدد اشتراكك النهاردة عشان تفضل تضيف طلاب جدد.'),
  suspended: (): Rendered => alert('اشتراكك وقف مؤقتًا', 'جدد اشتراكك عشان ترجع تضيف طلاب ومساعدين جدد.'),
  cardUnusable: (): Rendered => alert('بطاقتك المحفوظة مش شغالة', 'ماقدرناش نستخدم بطاقتك المحفوظة. أضف بطاقتك من جديد من شاشة الاشتراك عشان التجديد يكمل.'),
  planChangeDropped: (): Rendered => alert('تغيير الباقة اتلغى', 'عدد الطلاب أو المساعدين أكبر من حد الباقة اللي اخترتها، فاشتراكك اتجدد على باقتك الحالية.'),
};
