// @vitest-environment jsdom
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { useState } from 'react';
import { renderToString } from 'react-dom/server';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { Button } from '@/components/ui/Button';
import { Card } from '@/components/ui/Card';
import { Dialog } from '@/components/ui/Dialog';
import { EmptyState } from '@/components/ui/EmptyState';
import { Field } from '@/components/ui/Field';
import { Footer } from '@/components/ui/Footer';
import { GoldNumber } from '@/components/ui/GoldNumber';
import { Header } from '@/components/ui/Header';
import { Logo } from '@/components/ui/Logo';
import { Pill } from '@/components/ui/Pill';

afterEach(cleanup);

describe('Button', () => {
  it('loading: aria-busy, disabled, click ignored', () => {
    const onClick = vi.fn();
    render(<Button loading onClick={onClick}>حفظ</Button>);
    const b = screen.getByRole('button', { name: 'حفظ' });
    expect(b.getAttribute('aria-busy')).toBe('true');
    expect((b as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(b);
    expect(onClick).not.toHaveBeenCalled();
  });

  it('calls onClick and defaults to type=button', () => {
    const onClick = vi.fn();
    render(<Button onClick={onClick}>حفظ</Button>);
    const b = screen.getByRole('button', { name: 'حفظ' });
    expect(b.getAttribute('type')).toBe('button');
    fireEvent.click(b);
    expect(onClick).toHaveBeenCalledTimes(1);
  });

  it('renders an anchor when href is given', () => {
    render(<Button href="/signup" kind="secondary">ابدأ</Button>);
    expect(screen.getByRole('link', { name: 'ابدأ' }).getAttribute('href')).toBe('/signup');
  });

  it('loading anchor does not navigate', () => {
    render(<Button href="/signup" loading>ابدأ</Button>);
    const a = screen.getByRole('link', { name: 'ابدأ' });
    expect(a.getAttribute('aria-busy')).toBe('true');
    expect(fireEvent.click(a)).toBe(false); // preventDefault called
  });

  it('a submit button is disabled in the server HTML (no native submit before hydration) and enabled on the client', () => {
    const html = renderToString(<Button type="submit">ادخل</Button>);
    expect(html).toMatch(/<button[^>]*\sdisabled=""/);
    expect(html).toContain('data-hydrating="true"');
    // A plain button has no form to submit: it is never held back.
    expect(renderToString(<Button>حفظ</Button>)).not.toMatch(/\sdisabled=""/);

    render(<Button type="submit">ادخل</Button>);
    const b = screen.getByRole('button', { name: 'ادخل' }) as HTMLButtonElement;
    expect(b.disabled).toBe(false);
    expect(b.hasAttribute('data-hydrating')).toBe(false);
  });

  it('every form posts: a native submission must never put its fields in the URL', () => {
    const forms = ['app/(auth)/login/login-form.tsx', 'app/(auth)/signup/signup-form.tsx', 'app/(auth)/forgot-password/forgot-form.tsx', 'app/(auth)/reset-password/reset-form.tsx', 'app/admin/login/login-form.tsx', 'app/[slug]/register/register-form.tsx', 'app/dashboard/editor-client.tsx'];
    for (const f of forms) {
      const src = readFileSync(join(__dirname, '../src', f), 'utf8');
      const tags = [...src.matchAll(/<form\b[^>]*?>/gs)].map((m) => m[0]);
      expect([f, tags.length > 0, tags.every((t) => /method="post"/.test(t))]).toEqual([f, true, true]);
    }
  });
});

describe('Field', () => {
  it('links label to the input', () => {
    render(<Field label="الاسم" name="name" />);
    const input = screen.getByLabelText('الاسم');
    expect(input.getAttribute('name')).toBe('name');
    expect(input.getAttribute('aria-invalid')).toBeNull();
  });

  it('error: aria-invalid and describedby the error text', () => {
    render(<Field label="الموبايل" name="phone" error="الرقم مش صحيح" hint="01xxxxxxxxx" />);
    const input = screen.getByLabelText('الموبايل');
    expect(input.getAttribute('aria-invalid')).toBe('true');
    const ids = (input.getAttribute('aria-describedby') ?? '').split(' ');
    const texts = ids.map((id) => document.getElementById(id)?.textContent);
    expect(texts).toContain('الرقم مش صحيح');
    expect(texts).toContain('01xxxxxxxxx');
  });

  it.each(['email', 'tel', 'url', 'password'])('type=%s is dir=ltr', (type) => {
    render(<Field label="x" name="x" type={type} />);
    expect(screen.getByLabelText('x').getAttribute('dir')).toBe('ltr');
  });

  it('text field has no forced dir', () => {
    render(<Field label="x" name="x" />);
    expect(screen.getByLabelText('x').getAttribute('dir')).toBeNull();
  });

  it('a password field can be shown and hidden again; the toggle never steals the label', () => {
    render(<Field label="كلمة السر" name="password" type="password" />);
    // exactly one element answers to the label: the input (the toggle is named by its verb only)
    const input = screen.getByLabelText('كلمة السر') as HTMLInputElement;
    expect(input.type).toBe('password');
    const show = screen.getByRole('button', { name: 'إظهار' });
    expect(show.getAttribute('type')).toBe('button'); // never submits the form
    expect(show.getAttribute('aria-pressed')).toBe('false');
    expect(show.getAttribute('aria-controls')).toBe(input.id);
    fireEvent.click(show);
    expect(input.type).toBe('text');
    expect(input.getAttribute('dir')).toBe('ltr');
    const hide = screen.getByRole('button', { name: 'إخفاء' });
    expect(hide.getAttribute('aria-pressed')).toBe('true');
    fireEvent.click(hide);
    expect(input.type).toBe('password');
  });

  it('only password fields get the toggle', () => {
    render(<Field label="الإيميل" name="email" type="email" />);
    expect(screen.queryByRole('button')).toBeNull();
  });
});

describe('Logo', () => {
  it.each(['wordmark', 'icon', 'lockup'] as const)('%s has role=img and the Arabic name', (variant) => {
    const { container } = render(<Logo variant={variant} size={32} />);
    expect(screen.getByRole('img', { name: 'مدرّس' })).toBeTruthy();
    expect(container.querySelector('svg')).not.toBeNull();
  });
});

describe('Card, Pill, GoldNumber, EmptyState', () => {
  it('Card renders as the requested element', () => {
    render(<Card as="section" inverse>محتوى</Card>);
    expect(screen.getByText('محتوى').tagName).toBe('SECTION');
  });

  it('Pill renders its tone', () => {
    render(<Pill tone="ok">مدفوع</Pill>);
    expect(screen.getByText('مدفوع')).toBeTruthy();
  });

  it('GoldNumber formats with Western digits', () => {
    render(<GoldNumber value={12500} />);
    expect(screen.getByText('12,500')).toBeTruthy();
  });

  it('globals.css gives GoldNumber the champagne clip with a gold fallback', () => {
    const css = readFileSync(join(__dirname, '../src/app/globals.css'), 'utf8');
    expect(css).toContain('var(--md-gradient-champagne)');
    expect(css).toContain('-webkit-background-clip: text');
    expect(css).toMatch(/@supports not[^{]*background-clip[^{]*\{[^}]*\{[^}]*var\(--md-gold\)/s);
  });

  it('EmptyState shows title, body and action', () => {
    render(<EmptyState title="لا طلاب" body="ابدأ بإضافة طالب" action={<Button>إضافة</Button>} />);
    expect(screen.getByText('لا طلاب')).toBeTruthy();
    expect(screen.getByText('ابدأ بإضافة طالب')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'إضافة' })).toBeTruthy();
  });
});

describe('Header and Footer', () => {
  it('Header has logo, nav and the primary CTA', () => {
    render(<Header />);
    expect(screen.getByRole('img', { name: 'مدرّس' })).toBeTruthy();
    for (const t of ['المميزات', 'الأسعار', 'دخول']) expect(screen.getByRole('link', { name: t })).toBeTruthy();
    expect(screen.getByRole('link', { name: 'ابدأ مجاناً' }).getAttribute('href')).toBe('/signup');
  });

  it('Footer shows the year and made-in-Egypt', () => {
    render(<Footer year={2026} />);
    expect(screen.getByText(/© 2026/)).toBeTruthy();
    expect(screen.getByText(/صُنع في مصر/)).toBeTruthy();
  });
});

describe('Dialog', () => {
  // jsdom has no showModal/close; emulate the native behaviour (open attr + close event).
  const proto = HTMLDialogElement.prototype;
  proto.showModal = function (this: HTMLDialogElement) {
    this.setAttribute('open', '');
  };
  proto.close = function (this: HTMLDialogElement) {
    this.removeAttribute('open');
    this.dispatchEvent(new Event('close'));
  };

  function Harness() {
    const [open, setOpen] = useState(false);
    return (
      <>
        <button type="button" onClick={() => setOpen(true)}>فتح</button>
        <Dialog open={open} onClose={() => setOpen(false)} title="تأكيد">
          <button type="button">موافق</button>
        </Dialog>
      </>
    );
  }

  it('returns focus to the opener on close', () => {
    render(<Harness />);
    const opener = screen.getByRole('button', { name: 'فتح' });
    opener.focus();
    fireEvent.click(opener);
    const dialog = document.querySelector('dialog') as HTMLDialogElement;
    expect(dialog.hasAttribute('open')).toBe(true);
    expect(dialog.getAttribute('aria-labelledby')).toBeTruthy();
    // focus moves into the dialog, as the browser would do
    screen.getByRole('button', { name: 'موافق', hidden: true }).focus();
    expect(document.activeElement).not.toBe(opener);
    dialog.close();
    expect(document.activeElement).toBe(opener);
  });

  it('closes when the open prop turns false', () => {
    const { rerender } = render(<Dialog open onClose={() => {}} title="t">x</Dialog>);
    const dialog = document.querySelector('dialog') as HTMLDialogElement;
    expect(dialog.hasAttribute('open')).toBe(true);
    rerender(<Dialog open={false} onClose={() => {}} title="t">x</Dialog>);
    expect(dialog.hasAttribute('open')).toBe(false);
  });
});

describe('Dialog backdrop', () => {
  it('closes on a backdrop click but not on a click inside the content', () => {
    render(<Dialog open onClose={() => {}} title="t"><button type="button">داخل</button></Dialog>);
    const dialog = document.querySelector('dialog') as HTMLDialogElement;
    expect(dialog.hasAttribute('open')).toBe(true);
    fireEvent.click(screen.getByRole('button', { name: 'داخل', hidden: true }));
    fireEvent.click(screen.getByText('t')); // title / padding area
    fireEvent.click(dialog.firstElementChild as Element); // inner padded wrapper
    expect(dialog.hasAttribute('open')).toBe(true);
    fireEvent.click(dialog); // target is the <dialog> itself = backdrop
    expect(dialog.hasAttribute('open')).toBe(false);
  });
});

describe('Header on mobile', () => {
  it('hides the section links below sm but keeps دخول and the CTA, with 44px targets', () => {
    render(<Header />);
    for (const t of ['المميزات', 'الأسعار']) expect(screen.getByRole('link', { name: t }).className).toContain('max-sm:hidden');
    for (const t of ['دخول']) expect(screen.getByRole('link', { name: t }).className).not.toContain('max-sm:hidden');
    expect(screen.getByRole('link', { name: 'دخول' }).className).toContain('min-h-11');
  });
});
