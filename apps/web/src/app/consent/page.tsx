import type { Metadata } from 'next';
import { notFound } from 'next/navigation';
import { Logo } from '@/components/ui/Logo';
import { ApiError, serverGet } from '@/lib/api-server';
import { PrintButton } from './print-button';

// The consent on paper, for a parent who signs by hand: the teacher prints it, keeps the signed sheet and marks it in the
// app. The text is the one the admin panel holds; while guardians are not asked there is no such page.
export const dynamic = 'force-dynamic';

export const metadata: Metadata = { title: 'ورقة موافقة ولي الأمر', robots: { index: false, follow: false } };

const LINES = [
  ['اسم المدرس', 'اسم الطالب'],
  ['الصف', 'المجموعة'],
];
const SIGN = [
  ['اسم ولي الأمر', 'رقم الموبايل'],
  ['التوقيع', 'التاريخ'],
];

function Blanks({ rows }: { rows: string[][] }) {
  return (
    <div className="grid grid-cols-2 gap-x-8 gap-y-7">
      {rows.flat().map((label) => (
        <div key={label} className="flex items-end gap-2">
          <span className="shrink-0 text-[15px] font-semibold">{label}:</span>
          <span aria-hidden="true" className="h-6 flex-1 border-b border-outline" />
        </div>
      ))}
    </div>
  );
}

export default async function ConsentPaperPage() {
  const consent = await serverGet<{ version: number; text: string }>('/public/consent').catch((e: unknown) => {
    if (e instanceof ApiError && e.status === 404) return null;
    throw e;
  });
  if (!consent) notFound();
  return (
    <main id="main" className="mx-auto flex min-h-dvh max-w-2xl flex-col gap-8 bg-surface px-6 py-10 text-text print:max-w-none print:p-0">
      <div className="print:hidden">
        <PrintButton />
      </div>
      <div className="flex items-center justify-between gap-4">
        <h1 className="text-[26px] leading-[1.3] font-bold">موافقة ولي الأمر</h1>
        <Logo variant="lockup" size={34} />
      </div>
      <Blanks rows={LINES} />
      <p className="text-[15px] leading-[2] whitespace-pre-line">{consent.text}</p>
      <Blanks rows={SIGN} />
      <p className="text-[12px] text-text-muted">نسخة النص رقم {consent.version}</p>
    </main>
  );
}
