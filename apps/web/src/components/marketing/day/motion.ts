'use client';

// How the hours of the day move. The server's HTML, and any visit that asks for less motion, is every scene's finished
// look; the hooks below only ever run on top of it.
import { type RefObject, useEffect, useRef, useState, useSyncExternalStore } from 'react';

const query = () => (typeof window !== 'undefined' && typeof window.matchMedia === 'function' ? window.matchMedia('(prefers-reduced-motion: reduce)') : null);

function subscribe(changed: () => void) {
  const m = query();
  m?.addEventListener('change', changed);
  return () => m?.removeEventListener('change', changed);
}

/** False on the server, while hydrating, and for people who asked for less motion. */
export function useMotion(): boolean {
  return useSyncExternalStore(
    subscribe,
    () => query()?.matches === false,
    () => false,
  );
}

/** Whether at least `share` of the element is on screen; with `once` it stays true after the first time. */
export function useOnScreen<T extends Element>(share: number, once = false): [RefObject<T | null>, boolean] {
  const ref = useRef<T>(null);
  const [on, setOn] = useState(false);
  useEffect(() => {
    const el = ref.current;
    if (!el || !('IntersectionObserver' in window)) return;
    const io = new IntersectionObserver(
      (entries) => {
        const now = entries[entries.length - 1].intersectionRatio >= share;
        setOn(now);
        if (now && once) io.disconnect();
      },
      { threshold: [0, share] },
    );
    io.observe(el);
    return () => io.disconnect();
  }, [share, once]);
  return [ref, on];
}

export type Phase = 'rest' | 'wait' | 'play';

/** An entrance: `wait` until the element is reached, then `play` for good. `rest` when nothing should move. */
export function useEntrance<T extends Element>(share = 0.35): [RefObject<T | null>, Phase] {
  const motion = useMotion();
  const [ref, seen] = useOnScreen<T>(share, true);
  return [ref, motion ? (seen ? 'play' : 'wait') : 'rest'];
}

/** 0 before `run`, then eased up to 1 over `ms`. */
export function useProgress(run: boolean, ms: number): number {
  const [p, setP] = useState(0);
  useEffect(() => {
    if (!run) return;
    const t0 = performance.now();
    let frame = 0;
    const tick = (t: number) => {
      const x = Math.min(1, Math.max(0, (t - t0) / ms));
      setP(1 - (1 - x) ** 3);
      if (x < 1) frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
    return () => {
      cancelAnimationFrame(frame);
      setP(0);
    };
  }, [run, ms]);
  return run ? p : 0;
}

export type Beat = { step: number; round: number };

/** A loop that runs only while it is watched: step i lasts `ms[i]`, then the next round starts. Null at rest. */
export function useLoop(run: boolean, ms: readonly number[], delay = 0): Beat | null {
  const [beat, setBeat] = useState<Beat | null>(null);
  useEffect(() => {
    if (!run) return;
    let timer: ReturnType<typeof setTimeout>;
    const go = (step: number, round: number) => {
      setBeat({ step, round });
      timer = setTimeout(() => (step + 1 < ms.length ? go(step + 1, round) : go(0, round + 1)), ms[step]);
    };
    timer = setTimeout(() => go(0, 0), delay);
    return () => {
      clearTimeout(timer);
      setBeat(null);
    };
  }, [run, ms, delay]);
  return run ? beat : null;
}
