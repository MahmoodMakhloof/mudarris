'use client';

import { useId, useState } from 'react';
import type { ReactNode, SelectHTMLAttributes } from 'react';
import { Button, type ButtonKind } from '@/components/ui/Button';
import { Dialog } from '@/components/ui/Dialog';
import { Select as BaseSelect } from '@/components/ui/Select';
import { ApiError } from '@/lib/api';
import { errorAr } from './format';

/** Shared by every admin action: the reason goes to the audit log. */
export const REASON_MIN = 3;
export const REASON_MAX = 500;
const CONTROL = 'w-full rounded-md border border-outline bg-surface text-[15px] text-text focus-visible:outline-2 focus-visible:outline-focus';

export function Alert({ children }: { children: ReactNode }) {
  return (
    <p role="alert" className="rounded-md bg-warn-soft px-4 py-3 text-warn">
      {children}
    </p>
  );
}

type SelectProps = Omit<SelectHTMLAttributes<HTMLSelectElement>, 'className'>;

export const Select = (props: SelectProps) => <BaseSelect {...props} compact />;

export function SelectField({ label, ...rest }: { label: string } & Omit<SelectProps, 'id'>) {
  const id = useId();
  return (
    <div className="flex flex-col gap-1">
      <label htmlFor={id} className="text-[13px] font-semibold text-text">
        {label}
      </label>
      <Select {...rest} id={id} />
    </div>
  );
}

export function NumberField({ label, value, onChange, min, max }: { label: string; value: string; onChange: (v: string) => void; min: number; max: number }) {
  const id = useId();
  return (
    <div className="flex flex-col gap-1">
      <label htmlFor={id} className="text-[13px] font-semibold text-text">
        {label}
      </label>
      <input id={id} type="number" inputMode="numeric" min={min} max={max} step={1} value={value} onChange={(e) => onChange(e.target.value)} className={`${CONTROL} min-h-11 px-3`} />
    </div>
  );
}

/** One line of text with its own hint or error under it. */
export function TextField({ label, value, onChange, hint, error, maxLength, inputMode, dir, disabled }: {
  label: string;
  value: string;
  onChange: (v: string) => void;
  hint?: string;
  error?: string;
  maxLength?: number;
  inputMode?: 'text' | 'decimal' | 'numeric' | 'tel' | 'email';
  /** `ltr` for a number with a + or an address: it still starts on the right, like the fields around it. */
  dir?: 'ltr';
  disabled?: boolean;
}) {
  const id = useId();
  const note = error ?? hint;
  return (
    <div className="flex flex-col gap-1">
      <label htmlFor={id} className="text-[13px] font-semibold text-text">
        {label}
      </label>
      <input
        id={id}
        type="text"
        inputMode={inputMode}
        dir={dir}
        maxLength={maxLength}
        disabled={disabled}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        aria-invalid={error ? true : undefined}
        aria-describedby={note ? `${id}-note` : undefined}
        className={`${CONTROL} min-h-11 px-3 aria-invalid:border-warn disabled:opacity-40 ${dir ? 'text-right' : ''}`}
      />
      {note && (
        <p id={`${id}-note`} className={`text-[13px] ${error ? 'text-warn' : 'text-text-muted'}`}>
          {note}
        </p>
      )}
    </div>
  );
}

export function CheckField({ label, checked, onChange }: { label: string; checked: boolean; onChange: (v: boolean) => void }) {
  return (
    <label className="inline-flex min-h-11 cursor-pointer items-center gap-2.5 text-[15px] text-text">
      <input type="checkbox" checked={checked} onChange={(e) => onChange(e.target.checked)} className="size-5 accent-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus" />
      {label}
    </label>
  );
}

export function TextAreaField({ label, value, onChange, rows, maxLength, error }: { label: string; value: string; onChange: (v: string) => void; rows: number; maxLength: number; error?: string }) {
  const id = useId();
  return (
    <div className="flex flex-col gap-1">
      <label htmlFor={id} className="text-[13px] font-semibold text-text">
        {label}
      </label>
      <textarea
        id={id}
        rows={rows}
        maxLength={maxLength}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        aria-invalid={error ? true : undefined}
        aria-describedby={error ? `${id}-note` : undefined}
        className={`${CONTROL} p-3 leading-[1.9] aria-invalid:border-warn`}
      />
      {error && (
        <p id={`${id}-note`} className="text-[13px] text-warn">
          {error}
        </p>
      )}
    </div>
  );
}

/** A setting: what it is now, and the button that changes it. */
export function SettingRow({ title, pill, children, action, onClick }: { title: string; pill?: ReactNode; children: ReactNode; action: string; onClick: () => void }) {
  return (
    <div className="flex flex-wrap items-center justify-between gap-x-6 gap-y-3 py-4 first:pt-0 last:pb-0">
      <div className="max-w-[62ch] flex-1 basis-72">
        <p className="flex flex-wrap items-center gap-2 font-semibold">
          {title}
          {pill}
        </p>
        <p className="text-[14px] leading-[1.7] text-text-muted">{children}</p>
      </div>
      <Button kind="ghost" onClick={onClick}>
        {action}
      </Button>
    </div>
  );
}

/** A whole number inside its bounds, or null. */
export function intWithin(v: string, min: number, max: number): number | null {
  const n = Number(v);
  return v.trim() !== '' && Number.isInteger(n) && n >= min && n <= max ? n : null;
}

/**
 * An admin action: its own fields, a mandatory reason, one confirm button. `onConfirm` throws to keep the dialog
 * open with the refusal in words, returns 'stay' when it needs another answer first; anything else closes it.
 * Mount it only while open, so each opening starts clean.
 */
export function ActionDialog({ title, confirm, kind = 'primary', ready = true, wide, onConfirm, onClose, children }: {
  title: string;
  confirm: string;
  kind?: ButtonKind;
  /** False while the action's own fields are not valid yet. */
  ready?: boolean;
  /** For a form of several fields. */
  wide?: boolean;
  onConfirm: (reason: string) => Promise<void | 'stay'>;
  onClose: () => void;
  children?: ReactNode;
}) {
  const id = useId();
  const [reason, setReason] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const trimmed = reason.trim();
  const valid = ready && trimmed.length >= REASON_MIN && trimmed.length <= REASON_MAX;

  async function submit() {
    if (!valid || busy) return;
    setBusy(true);
    setError(null);
    try {
      if ((await onConfirm(trimmed)) === 'stay') setBusy(false);
      else onClose();
    } catch (e) {
      // A 401 already sends the page to the login form.
      if (!(e instanceof ApiError && e.status === 401)) setError(errorAr(e instanceof ApiError ? e.code : ''));
      setBusy(false);
    }
  }

  return (
    <Dialog
      open
      onClose={onClose}
      title={title}
      wide={wide}
      actions={
        <>
          <Button kind={kind} loading={busy} disabled={!valid} onClick={() => void submit()}>
            {confirm}
          </Button>
          <Button kind="ghost" onClick={onClose}>
            إلغاء
          </Button>
        </>
      }
    >
      <div className="flex flex-col gap-4">
        {children}
        <div className="flex flex-col gap-1">
          <label htmlFor={id} className="text-[13px] font-semibold text-text">
            السبب (بيتسجل باسمك في السجل)
          </label>
          <textarea id={id} value={reason} maxLength={REASON_MAX} rows={2} onChange={(e) => setReason(e.target.value)} className={`${CONTROL} p-3`} />
        </div>
        {error && (
          <p role="alert" className="text-[13px] text-warn">
            {error}
          </p>
        )}
      </div>
    </Dialog>
  );
}

/** A wide table in its own scroll box, with the admin pages' look. */
export function Table({ head, minWidth, empty, children }: { head: string[]; minWidth: string; empty: boolean; children: ReactNode }) {
  return (
    <div className="overflow-x-auto rounded-card border border-hairline bg-surface">
      <table className={`w-full ${minWidth} border-collapse text-start text-[14px]`}>
        <thead>
          <tr className="border-b border-hairline bg-surface-sunken text-[13px] text-text-muted">
            {head.map((h) => (
              <th key={h} scope="col" className="px-3 py-3 text-start font-semibold">
                {h}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {children}
          {empty && (
            <tr>
              <td colSpan={head.length} className="px-3 py-8 text-center text-text-muted">
                مفيش حاجة هنا
              </td>
            </tr>
          )}
        </tbody>
      </table>
    </div>
  );
}
export const rowCls = 'border-b border-hairline last:border-0';
export const cellCls = 'px-3 py-3';
export const linkCls = 'font-semibold text-primary-text underline underline-offset-4';
/** A small in-table action, still a 44px target. */
export const rowButtonCls = 'min-h-11 cursor-pointer rounded-md bg-primary-soft px-3 text-[14px] font-semibold text-primary-text focus-visible:outline-2 focus-visible:outline-focus';
