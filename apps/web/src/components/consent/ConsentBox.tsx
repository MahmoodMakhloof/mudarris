'use client';

import { useId } from 'react';
import { Field } from '@/components/ui/Field';

export type ConsentErrors = { guardianName?: string; agree?: string };

export const CONSENT_ERR = {
  guardianName: 'اكتب اسم ولي الأمر',
  agree: 'لازم ولي الأمر يوافق الأول',
  changed: 'النص اتغيّر. اقراه تاني ووافق عليه.',
} as const;

/** What is missing before a guardian's yes can be sent; empty when nothing is. */
export function consentErrors(name: string, agree: boolean): ConsentErrors {
  const e: ConsentErrors = {};
  const length = [...name.trim().replace(/\s+/g, ' ')].length;
  if (length < 2 || length > 80) e.guardianName = CONSENT_ERR.guardianName;
  if (!agree) e.agree = CONSENT_ERR.agree;
  return e;
}

/** The text a guardian agrees to, his name and his tick: on a teacher's registration form and on the parent's page. */
export function ConsentBox({
  text,
  name,
  onName,
  agree,
  onAgree,
  errors,
}: {
  text: string;
  name: string;
  onName: (v: string) => void;
  agree: boolean;
  onAgree: (v: boolean) => void;
  errors: ConsentErrors;
}) {
  const id = useId();
  return (
    <fieldset className="flex min-w-0 flex-col gap-4 border-0 p-0">
      <legend className="mb-2 text-[17px] font-bold">موافقة ولي الأمر</legend>
      <div
        tabIndex={0}
        role="region"
        aria-label="نص الموافقة"
        className="max-h-[70vh] overflow-y-auto rounded-md border border-hairline bg-surface-sunken p-4 text-[14px] leading-[1.9] whitespace-pre-line focus-visible:outline-2 focus-visible:outline-focus"
      >
        {text}
      </div>
      <Field label="اسم ولي الأمر" name="guardianName" autoComplete="name" maxLength={100} value={name} onChange={(e) => onName(e.target.value)} error={errors.guardianName} />
      <div className="flex flex-col gap-2">
        <label className="flex min-h-11 cursor-pointer items-start gap-3 text-[15px] leading-[1.8]">
          <input
            type="checkbox"
            name="consent"
            checked={agree}
            onChange={(e) => onAgree(e.target.checked)}
            aria-invalid={errors.agree ? true : undefined}
            aria-describedby={errors.agree ? `${id}-agree` : undefined}
            className="mt-1 size-5 shrink-0 accent-primary"
          />
          <span>أنا ولي أمر الطالب، وقريت النص وموافق عليه.</span>
        </label>
        {errors.agree && (
          <span id={`${id}-agree`} role="alert" className="text-xs leading-normal text-warn">
            {errors.agree}
          </span>
        )}
      </div>
    </fieldset>
  );
}
