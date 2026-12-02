import Link from 'next/link';

export default function NotFound() {
  return (
    <main className="mx-auto flex min-h-dvh max-w-xl flex-col items-center justify-center gap-4 p-6 text-center">
      <h1 className="font-display text-3xl font-bold">الصفحة دي مش موجودة</h1>
      <p className="text-text-muted">يمكن الرابط اتغيّر أو اتكتب غلط.</p>
      <Link href="/" className="rounded-pill bg-gold px-6 py-3 font-semibold text-on-gold">
        ارجع للرئيسية
      </Link>
    </main>
  );
}
