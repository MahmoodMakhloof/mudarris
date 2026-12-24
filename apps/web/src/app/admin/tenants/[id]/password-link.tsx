'use client';

import { useState } from 'react';
import { Button } from '@/components/ui/Button';
import { Dialog } from '@/components/ui/Dialog';
import { adminFetch } from '@/lib/admin-session';
import { ApiError } from '@/lib/api';
import { dateTimeAr } from '../../format';
import { waTo } from '../../reach';

type Issued = { email: string; link: string; expiresAt: string };

/** What the admin sends with it. No name in it: the admin can add one. */
export const passwordMessage = (link: string) =>
  `ده رابط كلمة سر جديدة لحسابك على مدرِس. افتحه واكتب كلمة السر، وبعدها ادخل بيها من التطبيق.\nالرابط بيشتغل مرة واحدة ولمدة 24 ساعة، وماتبعتوش لحد:\n${link}`;

/** A teacher who forgot the password and whom the email does not reach: the admin makes the link and sends it himself. */
export function PasswordLink({ id, phone, onIssued }: { id: string; phone: string | null; onIssued: () => void }) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(false);
  const [copied, setCopied] = useState(false);
  const [issued, setIssued] = useState<Issued | null>(null);

  const close = () => {
    setOpen(false);
    // The link opens the account: it is not kept on the page once the dialog is closed.
    setIssued(null);
    setCopied(false);
    setError(false);
  };

  async function issue() {
    setBusy(true);
    setError(false);
    try {
      setIssued(await adminFetch<Issued>(`/admin/tenants/${id}/password-link`, { method: 'POST', body: '{}' }));
      onIssued();
    } catch (e) {
      if (!(e instanceof ApiError && e.status === 401)) setError(true);
    } finally {
      setBusy(false);
    }
  }

  async function copy() {
    if (!issued) return;
    try {
      await navigator.clipboard.writeText(passwordMessage(issued.link));
      setCopied(true);
    } catch {
      // Clipboard blocked: the link is on the screen, to be selected by hand.
    }
  }

  return (
    <>
      <Button kind="ghost" onClick={() => setOpen(true)}>
        رابط كلمة سر جديدة
      </Button>
      <Dialog
        open={open}
        onClose={close}
        title="رابط كلمة سر جديدة"
        actions={
          issued ? (
            <>
              {/* To his own number when it is known: the link opens the account, so it must not go to whoever asked. */}
              <Button
                href={phone ? waTo(phone, passwordMessage(issued.link)) : `https://wa.me/?text=${encodeURIComponent(passwordMessage(issued.link))}`}
                target="_blank"
                rel="noopener noreferrer"
              >
                ابعته واتساب
              </Button>
              <Button kind="ghost" onClick={() => void copy()}>
                {copied ? 'اتنسخ' : 'انسخ الرسالة'}
              </Button>
            </>
          ) : (
            <>
              <Button loading={busy} onClick={() => void issue()}>
                اعمل الرابط
              </Button>
              <Button kind="ghost" onClick={close}>
                إلغاء
              </Button>
            </>
          )
        }
      >
        {issued ? (
          <div className="flex flex-col gap-3">
            <p>
              لحساب <span dir="ltr">{issued.email}</span>. بيشتغل مرة واحدة، لحد {dateTimeAr(issued.expiresAt)}.
            </p>
            <p dir="ltr" className="rounded-md bg-bg p-3 text-[13px] break-all text-text select-all" data-testid="password-link">
              {issued.link}
            </p>
          </div>
        ) : (
          <div className="flex flex-col gap-3">
            <p>للمدرس اللي نسي كلمة السر والإيميل مش واصله. اللي معاه الرابط يدخل على الحساب، فاتأكد إنك بتكلم صاحبه وابعته له هو بس.</p>
            {phone ? (
              <p>
                رقمه المتسجّل عندنا <b dir="ltr">{phone}</b>. لو اللي بيكلمك من رقم تاني، ابعت الرابط على الرقم ده برضه.
              </p>
            ) : (
              <p>مفيش رقم متسجّل للمدرس ده. اسأله عن حاجة ميعرفهاش غيره، زي اسم مجموعة عنده.</p>
            )}
          </div>
        )}
        {error && (
          <p role="alert" className="mt-3 text-[13px] text-warn">
            حصلت مشكلة، جرّب تاني
          </p>
        )}
      </Dialog>
    </>
  );
}
