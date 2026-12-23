'use client';

import { useState } from 'react';
import type { attendanceDemo } from '@/content/features';
import { Icon } from './Icons';

type State = 'present' | 'late' | 'absent';
const STATES: { key: State; icon: 'check' | 'clock' | 'close'; fill: string; on: string }[] = [
  { key: 'present', icon: 'check', fill: 'var(--md-ok)', on: 'var(--md-surface)' },
  { key: 'late', icon: 'clock', fill: 'var(--md-caution-fill)', on: 'var(--md-on-caution-fill)' },
  { key: 'absent', icon: 'close', fill: 'var(--md-warn-fill)', on: 'var(--md-on-warn-fill)' },
];

const BUTTON =
  'min-h-13 grow cursor-pointer rounded-md px-4 text-[16px] font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus';

/** The app's attendance screen in miniature. Nothing is sent or saved: the names are made up. */
export function AttendanceDemo({ live }: { live: typeof attendanceDemo }) {
  const [marks, setMarks] = useState<(State | null)[]>(() => live.students.map((_, i) => (i === 0 ? 'present' : null)));
  const count = (s: State | null) => marks.filter((m) => m === s).length;
  const legend = [...STATES.map((s) => ({ key: s.key as string, label: live.states[s.key], fill: s.fill, n: count(s.key) })), { key: 'none', label: live.states.none, fill: 'var(--md-outline)', n: count(null) }];
  const done = count(null) === 0;
  const rest = (s: State) => setMarks((m) => m.map((v) => v ?? s));

  return (
    <div className="overflow-hidden rounded-card border border-hairline bg-surface">
      <div data-accent="blue" className="p-5" style={{ background: 'var(--md-accent)', color: 'var(--md-on-accent)' }}>
        <p className="text-[20px] font-bold">{live.group}</p>
        <div className="mt-4 rounded-card bg-surface p-4 text-text">
          <ul className="flex justify-between gap-2 text-center text-[13px]" aria-live="polite">
            {legend.map((l) => (
              <li key={l.key} className="grow">
                <b className="md-key-number block text-[30px] leading-[1.2] font-bold">{l.n}</b>
                {l.label}
              </li>
            ))}
          </ul>
          <div className="md-stack mt-3" aria-hidden="true">
            {legend.map((l) => (
              <span key={l.key} style={{ flexGrow: l.n, background: l.fill }} />
            ))}
          </div>
        </div>
      </div>
      <ul>
        {live.students.map((name, i) => {
          const at = STATES.findIndex((s) => s.key === marks[i]);
          return (
            <li key={name} className="flex items-center justify-between gap-3 border-t border-hairline px-5 py-3">
              <span className="min-w-0 truncate text-[15px] font-semibold">{name}</span>
              <span className="md-toggle shrink-0" role="group" aria-label={name}>
                <span
                  aria-hidden="true"
                  className="md-toggle__thumb"
                  style={{ insetInlineStart: 3 + Math.max(at, 0) * 44, background: at < 0 ? 'transparent' : STATES[at].fill, opacity: at < 0 ? 0 : 1 }}
                />
                {STATES.map((s, j) => (
                  <button
                    key={s.key}
                    type="button"
                    aria-label={live.states[s.key]}
                    aria-pressed={at === j}
                    style={at === j ? { color: s.on } : undefined}
                    onClick={() => setMarks((m) => m.map((v, k) => (k === i ? (v === s.key ? null : s.key) : v)))}
                  >
                    <Icon name={s.icon} size={20} />
                  </button>
                ))}
              </span>
            </li>
          );
        })}
      </ul>
      <div className="border-t border-hairline px-5 py-4">
        <div className="flex gap-3">
          {done ? (
            <button type="button" onClick={() => setMarks((m) => m.map(() => null))} className={`${BUTTON} border border-outline`}>
              {live.reset}
            </button>
          ) : (
            <>
              <button type="button" onClick={() => rest('absent')} className={`${BUTTON} bg-primary text-on-primary`}>
                {live.restAbsent}
              </button>
              <button type="button" onClick={() => rest('present')} className={`${BUTTON} border border-outline`}>
                {live.restPresent}
              </button>
            </>
          )}
        </div>
        <p className="mt-3 text-[13px] text-text-muted">{live.hint}</p>
      </div>
    </div>
  );
}
