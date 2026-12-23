import Link from 'next/link';
import { Logo } from '@/components/ui/Logo';

export default function NotFound() {
  return (
    <main className="mx-auto flex min-h-dvh max-w-xl flex-col items-center justify-center gap-4 p-6 text-center">
      <Logo variant="icon" size={64} />
      <h1 className="text-3xl font-bold">الصفحة دي مش موجودة</h1>
      <p className="text-text-muted">يمكن الرابط اتغيّر أو اتكتب غلط.</p>
      <Link href="/" className="inline-flex min-h-12 items-center rounded-md bg-primary px-6 font-semibold text-on-primary">
        ارجع للرئيسية
      </Link>
    </main>
  );
}
