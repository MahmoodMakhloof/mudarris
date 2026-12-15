'use client';

import { Field } from '@/components/ui/Field';
import { PLATFORM_LABELS, type Platform } from '@/lib/labels';
import { PLATFORMS, type FieldErrors } from './editor-model';

const PLACEHOLDER: Record<Platform, string> = {
  website: 'https://example.com',
  youtube: 'https://youtube.com/@name',
  facebook: 'https://facebook.com/name',
  tiktok: 'https://tiktok.com/@name',
  instagram: 'https://instagram.com/name',
  telegram: 'https://t.me/name',
  x: 'https://x.com/name',
  whatsapp: '01012345678',
};

/** The 8 platforms, one https URL each. WhatsApp also takes a mobile number and turns it into a wa.me link on save. */
export function LinksEditor({
  links,
  errors,
  onChange,
}: {
  links: Record<Platform, string>;
  errors: FieldErrors;
  onChange: (platform: Platform, value: string) => void;
}) {
  return (
    <div className="grid gap-4 sm:grid-cols-2">
      {PLATFORMS.map((p) => (
        <Field
          key={p}
          label={PLATFORM_LABELS[p]}
          name={`link-${p}`}
          type={p === 'whatsapp' ? 'text' : 'url'}
          dir="ltr"
          autoComplete="off"
          autoCapitalize="none"
          spellCheck={false}
          inputMode={p === 'whatsapp' ? 'tel' : 'url'}
          maxLength={500}
          placeholder={PLACEHOLDER[p]}
          className="text-end"
          hint={p === 'whatsapp' ? 'اكتب رقم الموبايل ونحوّله لرابط واتساب' : undefined}
          value={links[p]}
          onChange={(e) => onChange(p, e.target.value)}
          error={errors[`link:${p}`]}
        />
      ))}
    </div>
  );
}
