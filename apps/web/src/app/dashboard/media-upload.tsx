'use client';

import { useEffect, useRef, useState, type ChangeEvent } from 'react';
import { MSG, generalMessage, isRateLimited } from '@/components/auth/AuthUi';
import { Button } from '@/components/ui/Button';
import { ApiError } from '@/lib/api';
import { ImageRejected, checkPickedFile, resizeForUpload } from '@/lib/image-resize';
import { authedFetch } from '@/lib/session';

type Kind = 'logo' | 'cover';

const HINT: Record<Kind, string> = {
  logo: 'مربع، 128 بكسل على الأقل. بنصغّره ونضغطه لوحدنا.',
  cover: 'عريض بنسبة 3:1، 960×320 بكسل على الأقل. بنصغّره ونضغطه لوحدنا.',
};

function uploadError(e: unknown): string {
  if (e instanceof ImageRejected) return e.message;
  if (e instanceof ApiError) {
    if (isRateLimited(e)) return MSG.rateLimited;
    if (e.status === 415 || e.code === 'unsupported_media') return 'نوع الصورة مش مدعوم';
    if (e.status === 413) return 'الصورة كبيرة أوي';
    if (e.code === 'validation_failed') return 'مقاس الصورة أو حجمها مش مناسب';
  }
  return generalMessage(e);
}

/**
 * Logo / cover picker. The picked file is checked (type, size), resized and re-encoded in the browser, previewed from an
 * object URL (revoked as soon as the upload ends, fails or the component unmounts), then POSTed raw to
 * `/profile/media/:kind`. The server URL replaces the preview once the API answers with the new version.
 */
export function MediaUpload({
  kind,
  label,
  serverUrl,
  onPreview,
  onChanged,
}: {
  kind: Kind;
  label: string;
  serverUrl: string | null;
  /** The object URL while an upload is in flight, else null (feeds the live preview). */
  onPreview: (url: string | null) => void;
  /** The new version after an upload, or null after a removal. */
  onChanged: (version: string | null) => void;
}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [local, setLocal] = useState<string | null>(null);
  const localRef = useRef<string | null>(null);

  function release() {
    if (localRef.current) URL.revokeObjectURL(localRef.current);
    localRef.current = null;
    setLocal(null);
    onPreview(null);
  }
  useEffect(
    () => () => {
      if (localRef.current) URL.revokeObjectURL(localRef.current);
    },
    [],
  );

  async function onPick(e: ChangeEvent<HTMLInputElement>) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    const bad = checkPickedFile(file);
    if (bad) return setError(bad);
    setError(null);
    setBusy(true);
    try {
      const blob = await resizeForUpload(file, kind);
      const url = URL.createObjectURL(blob);
      localRef.current = url;
      setLocal(url);
      onPreview(url);
      const r = await authedFetch<{ version: string }>(`/profile/media/${kind}`, {
        method: 'POST',
        body: blob,
        headers: { 'content-type': blob.type },
      });
      release();
      onChanged(r.version);
    } catch (err) {
      release();
      setError(uploadError(err));
    } finally {
      setBusy(false);
    }
  }

  async function onRemove() {
    setError(null);
    setBusy(true);
    try {
      await authedFetch<void>(`/profile/media/${kind}`, { method: 'DELETE' });
      onChanged(null);
    } catch (err) {
      if (err instanceof ApiError && err.status === 404) onChanged(null); // already gone
      else setError(uploadError(err));
    } finally {
      setBusy(false);
    }
  }

  const shown = local ?? serverUrl;
  const inputId = `media-${kind}`;
  return (
    <div className="flex flex-col gap-2">
      <span className="text-[13px] leading-[1.6] font-semibold">{label}</span>
      <div className="flex items-center gap-4">
        {shown ? (
          // eslint-disable-next-line @next/next/no-img-element -- object URL or same-origin API media
          <img src={shown} alt="" className={kind === 'logo' ? 'size-20 rounded-md border border-hairline object-cover' : 'h-20 w-40 rounded-md border border-hairline object-cover'} />
        ) : (
          <span aria-hidden="true" className={`${kind === 'logo' ? 'size-20' : 'h-20 w-40'} rounded-md border border-dashed border-hairline bg-surface`} />
        )}
        <div className="flex flex-wrap gap-2">
          <label htmlFor={inputId} aria-disabled={busy || undefined}>
            <input
              id={inputId}
              data-kind={kind}
              type="file"
              accept="image/png,image/jpeg,image/webp"
              className="sr-only"
              disabled={busy}
              onChange={onPick}
            />
            <span className="relative inline-flex min-h-12 min-w-16 cursor-pointer items-center justify-center rounded-md border border-hairline bg-transparent px-5 font-ui text-[15px] leading-[1.6] font-semibold">
              {busy ? 'بنرفع…' : serverUrl ? 'غيّر الصورة' : 'اختار صورة'}
            </span>
          </label>
          {serverUrl && !busy && (
            <Button kind="ghost" onClick={onRemove}>
              إزالة
            </Button>
          )}
        </div>
      </div>
      <span className="text-xs leading-normal text-text-muted">{HINT[kind]}</span>
      {error && (
        <span role="alert" className="text-xs leading-normal text-warn">
          {error}
        </span>
      )}
    </div>
  );
}
