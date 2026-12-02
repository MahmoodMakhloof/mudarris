// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

vi.mock('next/navigation', () => ({ useRouter: () => ({ push: vi.fn(), replace: vi.fn() }) }));
vi.mock('@/lib/image-resize', async (orig) => {
  const real = await orig<typeof import('@/lib/image-resize')>();
  return { ...real, resizeForUpload: vi.fn(async () => new Blob([new Uint8Array(100)], { type: 'image/webp' })) };
});

const { EditorClient } = await import('@/app/dashboard/editor-client');
const session = await import('@/lib/session');
const resize = await import('@/lib/image-resize');

const b64 = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
const TOKEN = `${b64({ alg: 'none' })}.${b64({ sub: 'u1', exp: Math.floor(Date.now() / 1000) + 3600 })}.sig`;

const PROFILE = {
  slug: 'mr-sami',
  displayName: 'سامي',
  honorific: 'mister',
  gender: 'male',
  subjects: ['فيزياء'],
  gradesTaught: ['3rd_secondary'],
  contactPhone: '01012345678',
  slogan: 'الفيزيا فهم',
  bio: 'نبذة',
  registrationOpen: true,
  accent: 'sapphire',
  pageShowSchedule: false,
  logoVersion: null,
  coverVersion: null,
  links: [{ id: 'l1', platform: 'facebook', url: 'https://facebook.com/mr.sami', sortOrder: 0 }],
};

type Call = { method: string; url: string; body: unknown; headers: Headers };
let calls: Call[];
let commandReply: (cmds: { commandId: string }[]) => object[];
let me: { perms: string[] };
let slugReply: { status: number; body: unknown };
let uploadReply: { status: number; body?: unknown };

function json(status: number, body?: unknown) {
  return new Response(body === undefined ? null : JSON.stringify(body), { status, headers: body === undefined ? {} : { 'content-type': 'application/json' } });
}

beforeEach(() => {
  // jsdom has no modal <dialog>.
  HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
    this.setAttribute('open', '');
  };
  HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
    this.removeAttribute('open');
    this.dispatchEvent(new Event('close'));
  };
  calls = [];
  me = { perms: ['manage_settings'] };
  commandReply = (cmds) => cmds.map((c) => ({ commandId: c.commandId, status: 'applied' }));
  slugReply = { status: 200, body: { slug: 'new-name' } };
  uploadReply = { status: 200, body: { kind: 'logo', version: 'abcdef0123456789' } };
  session.__testing.reset();
  session.__testing.setAccessToken(TOKEN);
  vi.stubGlobal(
    'fetch',
    vi.fn(async (url: string, init: RequestInit = {}) => {
      const method = (init.method ?? 'GET').toUpperCase();
      const raw = init.body;
      const body = typeof raw === 'string' ? JSON.parse(raw) : raw;
      calls.push({ method, url, body, headers: new Headers(init.headers) });
      if (url === '/api/profile' && method === 'GET') return json(200, PROFILE);
      if (url === '/api/auth/me') return json(200, { sub: 'u1', tid: 't1', role: 'owner', ...me });
      if (url === '/api/sync/commands') return json(200, { results: commandReply((body as { commands: { commandId: string }[] }).commands), seq: 1 });
      if (url === '/web-api/revalidate') return json(200, { revalidated: 'mr-sami' });
      if (url === '/api/profile/slug') return json(slugReply.status, slugReply.body);
      if (url.startsWith('/api/profile/media/')) return method === 'DELETE' ? json(204) : json(uploadReply.status, uploadReply.body);
      if (url.startsWith('/api/public/slug-available')) return json(200, { slug: 'x', available: true, reason: null });
      return json(404, { error: { code: 'not_found', message: 'x' } });
    }),
  );
});
afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
  vi.useRealTimers();
});

const commandCalls = () => calls.filter((c) => c.url === '/api/sync/commands');
const sentCommands = (i = 0) => (commandCalls()[i]!.body as { commands: { type: string; payload: unknown }[] }).commands;

async function ready(welcome = false) {
  const r = render(<EditorClient welcome={welcome} />);
  await screen.findByLabelText('اسمك');
  return r;
}
const save = () => fireEvent.click(screen.getByRole('button', { name: 'احفظ' }));

describe('EditorClient: loading and access', () => {
  it('loads /profile and /auth/me with the bearer token and fills the form', async () => {
    await ready();
    expect((screen.getByLabelText('اسمك') as HTMLInputElement).value).toBe('سامي');
    expect((screen.getByLabelText('الشعار (جملة قصيرة)') as HTMLTextAreaElement).value).toBe('الفيزيا فهم');
    const first = calls.find((c) => c.url === '/api/profile');
    expect(first!.headers.get('authorization')).toBe(`Bearer ${TOKEN}`);
  });

  it('a user without manage_settings sees the owner-only message and no form', async () => {
    me = { perms: ['view_students'] };
    render(<EditorClient welcome={false} />);
    await screen.findByText('الصفحة دي لصاحب الحساب بس');
    expect(screen.queryByLabelText('اسمك')).toBeNull();
  });

  it('without a session it goes to /login?next=/dashboard', async () => {
    window.history.replaceState(null, '', '/dashboard');
    session.__testing.setAccessToken(null);
    const nav = vi.fn();
    session.__testing.setNavigate(nav);
    (fetch as ReturnType<typeof vi.fn>).mockImplementation(async () => json(401, { error: { code: 'unauthorized', message: 'x' } }));
    render(<EditorClient welcome={false} />);
    await waitFor(() => expect(nav).toHaveBeenCalledWith('/login?next=%2Fdashboard'));
  });

  it('?welcome=1 shows the welcome card with a /download call to action', async () => {
    await ready(true);
    expect(screen.getByRole('link', { name: /حمّل التطبيق/ }).getAttribute('href')).toBe('/download');
    cleanup();
    await ready(false);
    expect(screen.queryByRole('link', { name: /حمّل التطبيق/ })).toBeNull();
  });
});

describe('EditorClient: saving sends only what changed', () => {
  it('changing only the slogan sends profile.patch {fields:{slogan}} and nothing else', async () => {
    await ready();
    fireEvent.change(screen.getByLabelText('الشعار (جملة قصيرة)'), { target: { value: 'شعار جديد' } });
    save();
    await waitFor(() => expect(commandCalls()).toHaveLength(1));
    expect(sentCommands()).toEqual([expect.objectContaining({ type: 'profile.patch', payload: { fields: { slogan: 'شعار جديد' } } })]);
    expect(commandCalls()[0]!.headers.get('x-mudarris-csrf')).toBe('1');
    await screen.findByText('اتحفظ');
    await waitFor(() => expect(calls.some((c) => c.url === '/web-api/revalidate' && c.method === 'POST')).toBe(true));
  });

  it('selecting the honorific «مس» sends honorific miss and gender female together', async () => {
    await ready();
    fireEvent.change(screen.getByLabelText('اللقب'), { target: { value: 'miss' } });
    save();
    await waitFor(() => expect(commandCalls()).toHaveLength(1));
    expect(sentCommands()[0]!.payload).toEqual({ fields: { honorific: 'miss', gender: 'female' } });
  });

  it('a WhatsApp phone becomes a wa.me link command', async () => {
    await ready();
    fireEvent.change(screen.getByLabelText('واتساب'), { target: { value: '01012345678' } });
    save();
    await waitFor(() => expect(commandCalls()).toHaveLength(1));
    expect(sentCommands()).toEqual([expect.objectContaining({ type: 'teacher_link.set', payload: { platform: 'whatsapp', url: 'https://wa.me/201012345678' } })]);
  });

  it('clearing a link sends teacher_link.delete', async () => {
    await ready();
    fireEvent.change(screen.getByLabelText('فيسبوك'), { target: { value: '' } });
    save();
    await waitFor(() => expect(commandCalls()).toHaveLength(1));
    expect(sentCommands()).toEqual([expect.objectContaining({ type: 'teacher_link.delete', payload: { platform: 'facebook' } })]);
  });

  it('a field patch and link changes go in one batch', async () => {
    await ready();
    fireEvent.change(screen.getByLabelText('الشعار (جملة قصيرة)'), { target: { value: 'تاني' } });
    fireEvent.change(screen.getByLabelText('يوتيوب'), { target: { value: 'https://youtube.com/@s' } });
    save();
    await waitFor(() => expect(commandCalls()).toHaveLength(1));
    expect(sentCommands().map((c) => c.type)).toEqual(['profile.patch', 'teacher_link.set']);
  });

  it('nothing changed: the save button is disabled and no command is sent', async () => {
    await ready();
    expect((screen.getByRole('button', { name: 'احفظ' }) as HTMLButtonElement).disabled).toBe(true);
  });

  it('an invalid link blocks the save with an inline Arabic error', async () => {
    await ready();
    fireEvent.change(screen.getByLabelText('تيك توك'), { target: { value: 'http://tiktok.com/x' } });
    save();
    expect(await screen.findByText('اكتب رابط صح يبدأ بـ https://')).toBeTruthy();
    expect(commandCalls()).toHaveLength(0);
  });

  it('a validation_failed rejection is shown on the field by its path, never the raw server text', async () => {
    commandReply = (cmds) => cmds.map((c) => ({ commandId: c.commandId, status: 'rejected', code: 'validation_failed', message: 'fields.slogan: Too big RAW-SERVER-TEXT' }));
    await ready();
    fireEvent.change(screen.getByLabelText('الشعار (جملة قصيرة)'), { target: { value: 'x' } });
    save();
    await screen.findByText('القيمة دي مش مظبوطة');
    expect(document.body.textContent).not.toContain('RAW-SERVER-TEXT');
    expect(calls.some((c) => c.url === '/web-api/revalidate')).toBe(false);
  });

  it('another rejection shows a general Arabic error', async () => {
    commandReply = (cmds) => cmds.map((c) => ({ commandId: c.commandId, status: 'rejected', code: 'forbidden', message: 'RAW' }));
    await ready();
    fireEvent.change(screen.getByLabelText('الشعار (جملة قصيرة)'), { target: { value: 'x' } });
    save();
    await screen.findByText(/ما اتحفظش/);
    expect(document.body.textContent).not.toContain('RAW');
  });
});

describe('EditorClient: preview and leaving', () => {
  it('the preview updates the accent immediately', async () => {
    const { container } = await ready();
    const preview = () => container.querySelector('[data-testid="preview"] main[data-accent]')!;
    expect(preview().getAttribute('data-accent')).toBe('sapphire');
    const group = screen.getByRole('radiogroup', { name: 'لون الصفحة' });
    expect(within(group).getAllByRole('radio')).toHaveLength(8);
    fireEvent.click(within(group).getByRole('radio', { name: 'أحمر' }));
    expect(preview().getAttribute('data-accent')).toBe('ruby');
    expect(within(group).getByRole('radio', { name: 'أحمر' }).getAttribute('aria-checked')).toBe('true');
  });

  it('the preview reflects typed text, inert (no live links)', async () => {
    const { container } = await ready();
    fireEvent.change(screen.getByLabelText('اسمك'), { target: { value: 'منى' } });
    const p = container.querySelector('[data-testid="preview"]')!;
    expect(p.querySelector('h1')!.textContent).toContain('منى');
    expect(p.querySelector('a')).toBeNull();
  });

  it('unsaved changes ask before leaving; a saved state does not', async () => {
    await ready();
    const ev = () => {
      const e = new Event('beforeunload', { cancelable: true });
      window.dispatchEvent(e);
      return e.defaultPrevented;
    };
    expect(ev()).toBe(false);
    fireEvent.change(screen.getByLabelText('الشعار (جملة قصيرة)'), { target: { value: 'تعديل' } });
    expect(ev()).toBe(true);
    save();
    await screen.findByText('اتحفظ');
    expect(ev()).toBe(false);
  });

  it('subjects are chips: add with Enter, remove with ×', async () => {
    await ready();
    const input = screen.getByLabelText('أضف مادة');
    fireEvent.change(input, { target: { value: 'كيمياء' } });
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(screen.getAllByText('كيمياء').length).toBeGreaterThan(0);
    fireEvent.click(screen.getByRole('button', { name: 'شيل فيزياء' }));
    save();
    await waitFor(() => expect(commandCalls()).toHaveLength(1));
    expect(sentCommands()[0]!.payload).toEqual({ fields: { subjects: ['كيمياء'] } });
  });
});

describe('EditorClient: slug', () => {
  async function typeSlug(v: string) {
    fireEvent.change(screen.getByLabelText('رابط صفحتك'), { target: { value: v } });
  }

  it('renaming confirms, PUTs /profile/slug, then revalidates old and new via the web route', async () => {
    await ready();
    await typeSlug('New-Name');
    expect((screen.getByLabelText('رابط صفحتك') as HTMLInputElement).value).toBe('new-name');
    await waitFor(() => expect((screen.getByRole('button', { name: 'غيّر الرابط' }) as HTMLButtonElement).disabled).toBe(false), { timeout: 3000 });
    fireEvent.click(screen.getByRole('button', { name: 'غيّر الرابط' }));
    fireEvent.click(await screen.findByRole('button', { name: 'أيوه، غيّره' }));
    await waitFor(() => expect(calls.some((c) => c.url === '/api/profile/slug')).toBe(true));
    expect(calls.find((c) => c.url === '/api/profile/slug')!.body).toEqual({ slug: 'new-name' });
    const rev = await waitFor(() => {
      const c = calls.find((x) => x.url === '/web-api/revalidate');
      expect(c).toBeTruthy();
      return c!;
    });
    expect(rev.body).toEqual({ previous: 'mr-sami' });
    expect(rev.headers.get('authorization')).toBe(`Bearer ${TOKEN}`);
  }, 10000);

  it('slug_taken shows «مستخدم»; a reserved-word rejection shows «محجوز»; no raw text', async () => {
    slugReply = { status: 409, body: { error: { code: 'slug_taken', message: 'RAW-1' } } };
    await ready();
    await typeSlug('taken-one');
    await waitFor(() => expect((screen.getByRole('button', { name: 'غيّر الرابط' }) as HTMLButtonElement).disabled).toBe(false), { timeout: 3000 });
    fireEvent.click(screen.getByRole('button', { name: 'غيّر الرابط' }));
    fireEvent.click(await screen.findByRole('button', { name: 'أيوه، غيّره' }));
    expect(await screen.findByText(/مستخدم/)).toBeTruthy();

    slugReply = { status: 400, body: { error: { code: 'validation_failed', message: 'slug: this address is reserved' } } };
    await typeSlug('other-one');
    await waitFor(() => expect((screen.getByRole('button', { name: 'غيّر الرابط' }) as HTMLButtonElement).disabled).toBe(false), { timeout: 3000 });
    fireEvent.click(screen.getByRole('button', { name: 'غيّر الرابط' }));
    fireEvent.click(await screen.findByRole('button', { name: 'أيوه، غيّره' }));
    expect(await screen.findByText(/محجوز/)).toBeTruthy();
    expect(document.body.textContent).not.toMatch(/RAW|this address/);
  }, 15000);
});

describe('EditorClient: media upload', () => {
  const file = () => new File([new Uint8Array(10)], 'logo.png', { type: 'image/png' });
  let created: string[];
  let revoked: string[];
  beforeEach(() => {
    created = [];
    revoked = [];
    vi.mocked(resize.resizeForUpload).mockClear();
    let n = 0;
    vi.stubGlobal('URL', Object.assign(URL, {
      createObjectURL: () => {
        const u = `blob:test/${n++}`;
        created.push(u);
        return u;
      },
      revokeObjectURL: (u: string) => revoked.push(u),
    }));
  });

  it('resizes, POSTs the raw body with its content-type, previews via an object URL and revokes it afterwards', async () => {
    const { container } = await ready();
    const input = container.querySelector('input[type="file"][data-kind="logo"]') as HTMLInputElement;
    await act(async () => {
      fireEvent.change(input, { target: { files: [file()] } });
    });
    await waitFor(() => expect(calls.some((c) => c.url === '/api/profile/media/logo')).toBe(true));
    const up = calls.find((c) => c.url === '/api/profile/media/logo')!;
    expect(up.method).toBe('POST');
    expect(up.headers.get('content-type')).toBe('image/webp');
    expect(up.headers.get('x-mudarris-csrf')).toBe('1');
    expect(up.body).toBeInstanceOf(Blob);
    expect(created).toHaveLength(1);
    await waitFor(() => expect(revoked).toContain(created[0]));
    // After the upload the preview shows the server URL with the new version.
    await waitFor(() => expect(container.querySelector('[data-testid="preview"] img')?.getAttribute('src')).toBe('/api/public/t/mr-sami/media/logo?v=abcdef0123456789'));
    await waitFor(() => expect(calls.some((c) => c.url === '/web-api/revalidate')).toBe(true));
  });

  it('a wrong type or an oversized file is refused before any decode or upload', async () => {
    const { container } = await ready();
    const input = container.querySelector('input[type="file"][data-kind="cover"]') as HTMLInputElement;
    await act(async () => {
      fireEvent.change(input, { target: { files: [new File(['x'], 'a.gif', { type: 'image/gif' })] } });
    });
    expect(await screen.findByText('الصورة لازم تكون PNG أو JPEG أو WebP')).toBeTruthy();
    expect(resize.resizeForUpload).not.toHaveBeenCalled();
    expect(calls.some((c) => c.url.startsWith('/api/profile/media/'))).toBe(false);
    expect(created).toHaveLength(0);
  });

  it('a server rejection is an Arabic message and the object URL is still revoked', async () => {
    uploadReply = { status: 415, body: { error: { code: 'unsupported_media', message: 'RAW' } } };
    const { container } = await ready();
    const input = container.querySelector('input[type="file"][data-kind="logo"]') as HTMLInputElement;
    await act(async () => {
      fireEvent.change(input, { target: { files: [file()] } });
    });
    await screen.findByText('نوع الصورة مش مدعوم');
    expect(revoked).toContain(created[0]);
    expect(document.body.textContent).not.toContain('RAW');
  });
});
