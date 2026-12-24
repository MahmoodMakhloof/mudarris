import { connection } from 'next/server';
import { TopBand } from '@/components/marketing/HomeSections';
import { SitePage } from '@/components/marketing/SitePage';
import { Button } from '@/components/ui/Button';
import { contact, readableNumber } from '@/content/contact';
import { bandViewport, marketingMetadata } from '@/lib/site';
import { siteContact } from '@/lib/site-contact';

export const metadata = marketingMetadata({ title: contact.title, description: contact.description, path: '/contact' });
export const viewport = bandViewport('green');

// Rendered per request (connection()), as the pricing page: the build has no API to read the number from.
export default async function ContactPage() {
  await connection();
  const { whatsapp, email } = await siteContact();
  const { faster } = contact;
  return (
    <SitePage accent="green">
      <TopBand accent="green" title={contact.title} lead={contact.lead}>
        {whatsapp && (
          <Button native href={`https://wa.me/${whatsapp}`} target="_blank" rel="noopener noreferrer" className="md-cta">
            {contact.toWhatsapp}
          </Button>
        )}
        <Button native href={`mailto:${email}`} kind={whatsapp ? 'ghost' : 'primary'} className="md-cta">
          {contact.toEmail}
        </Button>
      </TopBand>
      <div className="md-part">
        <div className="md-wrap grid gap-x-16 gap-y-14 lg:grid-cols-[7fr_5fr]">
          <section aria-labelledby="faster-title">
            <h2 id="faster-title">{faster.title}</h2>
            <ul className="mt-6 flex max-w-[52ch] list-disc flex-col gap-3 ps-6 text-[18px] leading-[1.8]">
              {faster.items.map((s) => (
                <li key={s}>{s}</li>
              ))}
            </ul>
          </section>
          <div className="flex flex-col gap-10 text-[17px] leading-[1.85]">
            {/* To read out or to copy: not everybody opens this page on the phone he writes from. */}
            <dl className="grid grid-cols-[auto_1fr] gap-x-5 gap-y-3">
              {whatsapp && (
                <>
                  <dt className="text-text-muted">{contact.whatsapp}</dt>
                  <dd className="font-semibold">
                    <bdi dir="ltr">{readableNumber(whatsapp)}</bdi>
                  </dd>
                </>
              )}
              <dt className="text-text-muted">{contact.email}</dt>
              <dd className="font-semibold [overflow-wrap:anywhere]">
                <bdi dir="ltr">{email}</bdi>
              </dd>
            </dl>
            {[contact.family, contact.assistant].map((s) => (
              <section key={s.title}>
                <h3 className="text-[22px] leading-[1.5] font-bold">{s.title}</h3>
                <p className="mt-2 max-w-[46ch] text-text-muted">{s.body}</p>
              </section>
            ))}
          </div>
        </div>
      </div>
    </SitePage>
  );
}
