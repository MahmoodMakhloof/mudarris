import { arabicDate, type Rendered } from '../notifications/copy';
import { PLANS, type PlanCode } from './plans';

/**
 * Arabic copy for the dunning emails and the staff alerts sent by the billing job. Simple on purpose:
 * Task 9 adds trial/lifecycle nudges and may consolidate. Money is the plan price as a decimal string.
 */
export interface Mail { subject: string; text: string; html: string }

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function mail(subject: string, lines: string[], url?: string): Mail {
  const text = [...lines, ...(url ? [`رابط الدفع: ${url}`] : [])].join('\n');
  const html = [...lines.map((l) => `<p>${esc(l)}</p>`), ...(url ? [`<p>رابط الدفع: <a href="${esc(url)}">${esc(url)}</a></p>`] : [])].join('');
  return { subject, text, html: `<div dir="rtl" style="font-family:sans-serif">${html}</div>` };
}

const planName = (c: PlanCode) => PLANS[c].nameAr;

export const billingMail = {
  renewalReminder(a: { planCode: PlanCode; periodEnd: string; amountEgp: string; autoCharge: boolean; checkoutUrl?: string }): Mail {
    const when = arabicDate(a.periodEnd);
    const how = a.autoCharge
      ? 'هيتم خصم المبلغ تلقائيًا من بطاقتك المحفوظة.'
      : 'ادفع من الرابط تحت عشان اشتراكك يتجدد من غير انقطاع.';
    return mail('اشتراكك في مدرّس هيتجدد قريب', [`اشتراكك في خطة ${planName(a.planCode)} ينتهي يوم ${when}.`, `قيمة التجديد ${a.amountEgp} ج.م. ${how}`], a.autoCharge ? undefined : a.checkoutUrl);
  },
  paymentFailed(a: { planCode: PlanCode; checkoutUrl?: string }): Mail {
    return mail('تعذّر تجديد اشتراكك، حدّث وسيلة الدفع', [
      `ماقدرناش نجدد اشتراكك في خطة ${planName(a.planCode)}.`,
      'حسابك شغال بكل مميزاته لمدة ٥ أيام. حدّث وسيلة الدفع قبل ما المهلة تخلص.',
    ], a.checkoutUrl);
  },
  lastDay(a: { planCode: PlanCode; checkoutUrl?: string }): Mail {
    return mail('آخر يوم في مهلة التجديد', [
      `النهاردة آخر يوم في مهلة اشتراكك في خطة ${planName(a.planCode)}.`,
      'لو ماتجددش، هيتوقف إضافة طلاب أو مساعدين جدد، وبياناتك كلها هتفضل محفوظة.',
    ], a.checkoutUrl);
  },
  suspended(a: { planCode: PlanCode; checkoutUrl?: string }): Mail {
    return mail('تم إيقاف اشتراكك مؤقتًا', [
      `اشتراكك في خطة ${planName(a.planCode)} اتوقف لأن التجديد ماتمش.`,
      'تقدر تفتح بياناتك وتسجل الدفعات والحضور زي ما هو، بس مش هتقدر تضيف طلاب أو مساعدين جدد لحد ما تجدد.',
    ], a.checkoutUrl);
  },
};

const alert = (title: string, body: string): Rendered => ({ title, body, containsMoney: false });

export const billingAlert = {
  renewalReminder: (a: { periodEnd: string }): Rendered => alert('اشتراكك هيتجدد قريب', `اشتراكك ينتهي يوم ${arabicDate(a.periodEnd)}.`),
  paymentFailed: (): Rendered => alert('تعذّر تجديد الاشتراك', 'ماقدرناش نخصم قيمة التجديد. حدّث وسيلة الدفع خلال ٥ أيام عشان حسابك مايتوقفش.'),
  lastDay: (): Rendered => alert('آخر يوم في مهلة التجديد', 'جدد اشتراكك النهاردة عشان تفضل تضيف طلاب جدد.'),
  suspended: (): Rendered => alert('تم إيقاف الاشتراك مؤقتًا', 'جدد اشتراكك عشان ترجع تضيف طلاب ومساعدين جدد.'),
  cardUnusable: (): Rendered => alert('بطاقتك المحفوظة مش شغالة', 'ماقدرناش نستخدم بطاقتك المحفوظة. أضف بطاقتك من جديد من شاشة الاشتراك عشان التجديد يكمل.'),
  planChangeDropped: (): Rendered => alert('اتلغى تغيير الخطة', 'عدد الطلاب أو المساعدين أكبر من حد الخطة اللي اخترتها، فاتجدد اشتراكك على خطتك الحالية.'),
};
