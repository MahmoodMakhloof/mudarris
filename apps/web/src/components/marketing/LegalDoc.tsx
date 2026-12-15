import { draftBanner, type LegalDocContent } from '@/content/legal';

export function LegalDoc({ doc }: { doc: LegalDocContent }) {
  return (
    <article className="mx-auto w-full max-w-3xl px-4 py-14 sm:px-6 md:py-20">
      {doc.draft && (
        <p role="note" className="mb-8 rounded-[var(--md-radius-md)] border border-hairline bg-surface px-4 py-3 text-[14px] text-text-muted">
          {draftBanner}
        </p>
      )}
      <h1 className="font-display text-[34px] leading-[1.25] font-bold md:text-[40px]">{doc.title}</h1>
      <p className="mt-2 text-[13px] text-text-muted">
        آخر تحديث: <time dateTime={doc.updated}>{doc.updated}</time>
      </p>
      <p className="mt-6 text-[16px] leading-[1.85]">{doc.intro}</p>
      {doc.sections.map((s) => (
        <section key={s.title} className="mt-10">
          <h2 className="font-display text-[22px] leading-[1.4] font-bold">{s.title}</h2>
          {s.body.map((para) => (
            <p key={para} className="mt-3 text-[15px] leading-[1.9] text-text-muted">
              {para}
            </p>
          ))}
        </section>
      ))}
    </article>
  );
}
