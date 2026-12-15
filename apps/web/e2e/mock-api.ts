// Programmable mock of the Mudarris API for Playwright (no network in tests).
//
// - In-process: `const mock = createMockApi(); mock.on('GET', '/public/t/:slug', (req, params) => ...)`.
// - As Playwright webServer[0]: `MOCK_API_MAIN=1 node e2e/mock-api.ts` listens on 127.0.0.1:4010. Specs program it over
//   HTTP with the `mock` client below (`await mock.on('GET', '/x', { status: 200, body: {...} })`),
//   since specs run in a different process from the server.
//
// Plain erasable TypeScript only (Node runs it with type stripping): no enums, no parameter properties.
import { createServer, type IncomingMessage, type Server, type ServerResponse } from 'node:http';

export const MOCK_API_PORT = 4010;
export const MOCK_API_URL = `http://127.0.0.1:${MOCK_API_PORT}`;
const CONTROL = '/__mock';

export type MockRequest = { method: string; path: string; query: URLSearchParams; headers: IncomingMessage['headers']; body: unknown };
export type MockReply = { status?: number; body?: unknown; headers?: Record<string, string> };
export type MockHandler = (req: MockRequest, params: Record<string, string>) => MockReply | Promise<MockReply>;

type Route = { method: string; pattern: string; regex: RegExp; keys: string[]; handler: MockHandler };

function compile(pattern: string): { regex: RegExp; keys: string[] } {
  const keys: string[] = [];
  const src = pattern
    .split('/')
    .map((seg) => {
      if (seg.startsWith(':')) {
        keys.push(seg.slice(1));
        return '([^/]+)';
      }
      return seg.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    })
    .join('/');
  return { regex: new RegExp(`^${src}$`), keys };
}

async function readBody(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  for await (const c of req) chunks.push(c as Buffer);
  const raw = Buffer.concat(chunks).toString('utf8');
  if (!raw) return undefined;
  try {
    return JSON.parse(raw);
  } catch {
    return raw;
  }
}

function send(res: ServerResponse, reply: MockReply): void {
  const status = reply.status ?? 200;
  const headers: Record<string, string> = { ...(reply.headers ?? {}) };
  if (status === 204 || reply.body === undefined) {
    res.writeHead(status, headers).end();
    return;
  }
  headers['content-type'] ??= 'application/json';
  res.writeHead(status, headers).end(typeof reply.body === 'string' ? reply.body : JSON.stringify(reply.body));
}

export function createMockApi() {
  let routes: Route[] = [];
  const calls: { method: string; path: string; headers: IncomingMessage['headers']; body: unknown }[] = [];

  function on(method: string, pattern: string, handler: MockHandler | MockReply): void {
    const h: MockHandler = typeof handler === 'function' ? handler : () => handler;
    const { regex, keys } = compile(pattern);
    routes = routes.filter((r) => !(r.method === method.toUpperCase() && r.pattern === pattern));
    routes.push({ method: method.toUpperCase(), pattern, regex, keys, handler: h });
  }

  function reset(): void {
    routes = [];
    calls.length = 0;
  }

  async function handle(req: IncomingMessage, res: ServerResponse): Promise<void> {
    const url = new URL(req.url ?? '/', MOCK_API_URL);
    const method = (req.method ?? 'GET').toUpperCase();
    const body = await readBody(req);

    if (url.pathname === `${CONTROL}/routes` && method === 'PUT') {
      const { method: m, path, reply } = body as { method: string; path: string; reply: MockReply };
      on(m, path, reply);
      return send(res, { status: 204 });
    }
    if (url.pathname === `${CONTROL}/reset` && method === 'POST') {
      reset();
      return send(res, { status: 204 });
    }
    if (url.pathname === `${CONTROL}/calls` && method === 'GET') return send(res, { body: calls });

    calls.push({ method, path: url.pathname + url.search, headers: req.headers, body });
    if (url.pathname === '/health' && !routes.some((r) => r.regex.test('/health'))) return send(res, { body: { status: 'ok' } });
    for (const r of routes) {
      if (r.method !== method) continue;
      const m = r.regex.exec(url.pathname);
      if (!m) continue;
      const params = Object.fromEntries(r.keys.map((k, i) => [k, decodeURIComponent(m[i + 1])]));
      try {
        return send(res, await r.handler({ method, path: url.pathname, query: url.searchParams, headers: req.headers, body }, params));
      } catch (e) {
        return send(res, { status: 500, body: { error: { code: 'mock_handler_error', message: String(e) } } });
      }
    }
    send(res, { status: 404, body: { error: { code: 'not_found', message: `mock: no route for ${method} ${url.pathname}` } } });
  }

  function listen(port = MOCK_API_PORT, host = '127.0.0.1'): Promise<Server> {
    const server = createServer((req, res) => void handle(req, res));
    return new Promise((resolve) => server.listen(port, host, () => resolve(server)));
  }

  return { on, reset, calls, handle, listen };
}

/** HTTP client for specs: programs the mock server started by Playwright webServer[0]. */
export const mock = {
  async on(method: string, path: string, reply: MockReply): Promise<void> {
    const r = await fetch(`${MOCK_API_URL}${CONTROL}/routes`, {
      method: 'PUT',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ method, path, reply }),
    });
    if (!r.ok) throw new Error(`mock.on failed: ${r.status}`);
  },
  async reset(): Promise<void> {
    await fetch(`${MOCK_API_URL}${CONTROL}/reset`, { method: 'POST' });
  },
  async calls(): Promise<{ method: string; path: string; headers: Record<string, string>; body: unknown }[]> {
    return (await fetch(`${MOCK_API_URL}${CONTROL}/calls`)).json();
  },
};

// Started as a process only when asked (Playwright webServer[0] sets MOCK_API_MAIN=1); importing it from a
// spec (CJS-transpiled by Playwright, so no import.meta) never starts a second server.
if (process.env.MOCK_API_MAIN === '1') {
  const port = Number(process.env.MOCK_API_PORT ?? MOCK_API_PORT);
  void createMockApi()
    .listen(port)
    .then(() => console.log(`mock-api listening on http://127.0.0.1:${port}`));
}
