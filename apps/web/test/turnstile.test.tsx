// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { useEffect } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

// next/script double: the test decides whether the script "loads" or "errors".
let scriptOutcome: 'error' | 'never' | 'ready' = 'never';
vi.mock('next/script', () => ({
  default: function Script({ onError, onReady }: { onError?: (e: unknown) => void; onReady?: () => void }) {
    useEffect(() => {
      if (scriptOutcome === 'error') onError?.(new Event('error'));
      if (scriptOutcome === 'ready') onReady?.();
    }, [onError, onReady]);
    return null;
  },
}));

const { Turnstile } = await import('@/lib/turnstile');
const FAILED = 'التحقق ما اتحملش. حدّث الصفحة.';

beforeEach(() => {
  scriptOutcome = 'never';
});
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  delete window.turnstile;
});

describe('Turnstile', () => {
  it('renders nothing without a site key', () => {
    const { container } = render(<Turnstile siteKey="" onToken={() => {}} onExpire={() => {}} />);
    expect(container.innerHTML).toBe('');
  });

  it('script error: shows the failure message with a reload button', async () => {
    scriptOutcome = 'error';
    render(<Turnstile siteKey="k" onToken={() => {}} onExpire={() => {}} />);
    expect(await screen.findByText(FAILED)).toBeTruthy();
    expect(screen.getByRole('button', { name: 'حدّث الصفحة' })).toBeTruthy();
  });

  it('script never loads: the failure shows after 10 s instead of waiting forever', () => {
    vi.useFakeTimers();
    render(<Turnstile siteKey="k" onToken={() => {}} onExpire={() => {}} />);
    expect(screen.queryByText(FAILED)).toBeNull();
    act(() => {
      vi.advanceTimersByTime(10_000);
    });
    expect(screen.getByText(FAILED)).toBeTruthy();
  });

  it('loaded and rendered: no failure; error-callback resets the widget and clears the token', () => {
    vi.useFakeTimers();
    let opts: Record<string, (() => void) | ((t: string) => void) | string> = {};
    const reset = vi.fn();
    window.turnstile = {
      render: (_el, o) => {
        opts = o as unknown as typeof opts;
        return 'w1';
      },
      reset,
      remove: vi.fn(),
    };
    scriptOutcome = 'ready';
    const onExpire = vi.fn();
    render(<Turnstile siteKey="k" onToken={() => {}} onExpire={onExpire} />);
    act(() => {
      vi.advanceTimersByTime(15_000);
    });
    expect(screen.queryByText(FAILED)).toBeNull();
    act(() => (opts['error-callback'] as () => void)());
    expect(reset).toHaveBeenCalledWith('w1');
    expect(onExpire).toHaveBeenCalled();
  });

  it('reload button reloads the document', async () => {
    scriptOutcome = 'error';
    const reload = vi.fn();
    render(<Turnstile siteKey="k" onToken={() => {}} onExpire={() => {}} onReload={reload} />);
    fireEvent.click(await screen.findByRole('button', { name: 'حدّث الصفحة' }));
    expect(reload).toHaveBeenCalled();
  });
});
