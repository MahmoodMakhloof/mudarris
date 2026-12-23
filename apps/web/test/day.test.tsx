// @vitest-environment jsdom
import { act, cleanup, render, screen } from '@testing-library/react';
import { renderToString } from 'react-dom/server';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { Day } from '@/components/marketing/day/Day';
import { ExamScene } from '@/components/marketing/day/ExamScene';
import { PaymentScene } from '@/components/marketing/day/PaymentScene';
import { home } from '@/content/home';

const { day } = home;

/** jsdom has neither: every observer reports what `show` last said, and the motion setting is fixed per test. */
let observers: { report: (ratio: number) => void }[] = [];
const show = (ratio: number) => act(() => observers.forEach((o) => o.report(ratio)));

function stub(reduce: boolean) {
  observers = [];
  vi.stubGlobal(
    'IntersectionObserver',
    class {
      constructor(cb: (e: unknown[]) => void) {
        observers.push({ report: (r) => cb([{ intersectionRatio: r, isIntersecting: r > 0, target: document.body }]) });
      }
      observe() {}
      disconnect() {}
    },
  );
  vi.stubGlobal('matchMedia', () => ({ matches: reduce, addEventListener() {}, removeEventListener() {} }));
}

beforeEach(() => vi.useFakeTimers());
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe('the day on the home page', () => {
  it('the server sends every hour in its finished look, so the page is whole without scripts', () => {
    const html = renderToString(<Day day={day} />);
    for (const s of day.scenes) {
      expect(html).toContain(`id="${s.id}"`);
      expect(html).toContain(`href="#${s.id}"`);
      expect(html).toContain(s.title);
    }
    expect(html).toContain('6,450');
    expect(html).toContain('data-marked="true"');
    expect(html).not.toMatch(/data-phase="(wait|play)"/);
  });

  it('a payment goes in only while it is watched, and the scene goes back to where it started', () => {
    stub(false);
    render(<PaymentScene payment={day.payment} />);
    act(() => vi.advanceTimersByTime(5000));
    expect(screen.getByText(day.payment.collect)).toBeTruthy(); // off screen: nothing has moved
    show(1);
    act(() => vi.advanceTimersByTime(1600));
    expect(screen.getByText(day.payment.collected)).toBeTruthy();
    act(() => vi.advanceTimersByTime(1000));
    expect(screen.getByText(day.payment.settled)).toBeTruthy();
    show(0);
    expect(screen.getByText(day.payment.collect)).toBeTruthy();
  });

  it('marks never show while the exam is offline', () => {
    stub(false);
    render(<ExamScene exam={day.exam} />);
    show(1);
    act(() => vi.advanceTimersByTime(950));
    expect(screen.getByText(day.exam.offline)).toBeTruthy();
    expect(screen.queryByText(new RegExp(day.exam.of))).toBeNull();
    act(() => vi.advanceTimersByTime(5000));
    expect(screen.getByText(day.exam.marked)).toBeTruthy();
    expect(screen.getAllByText(new RegExp(day.exam.of))).toHaveLength(day.exam.students.length);
  });

  it('asked for less motion, it stays still', () => {
    stub(true);
    render(<PaymentScene payment={day.payment} />);
    show(1);
    act(() => vi.advanceTimersByTime(5000));
    expect(screen.getByText(day.payment.collect)).toBeTruthy();
  });
});
