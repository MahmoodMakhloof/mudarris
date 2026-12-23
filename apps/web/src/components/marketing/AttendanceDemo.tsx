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

/** The app's attendance screen in miniature. Nothing is sent or saved: the names are made up. */
export function AttendanceDemo({ live }: { live: typeof attendanceDemo }) {
  const [marks, setMarks] = useState<(State | null)[]>(() => live.students.map((_, i) => (i === 0 ? 'present' : null)));
  const count = (s: State | null) => marks.filter((m) => m === s).length;
  const legend = [...STATES.map((s) => ({ key: s.key as string, label: live.states[s.key], fill: s.fill, n: count(s.key) })), { key: 'none', label: live.states.none, fill: 'var(--md-outline)', n: count(null) }];
  const done = count(null) === 0;

  return (
    <div className="overflow-hidden rounded-card border border-hairline bg-surface">
      <div className="p-5" style={{ background: 'var(--md-attendance-soft)' }}>
        <p className="text-[17px] font-bold">{live.group}</p>
        <div className="md-stack mt-4" aria-hidden="true">
          {legend.map((l) => (
            <span key={l.key} style={{ flexGrow: l.n, background: l.fill }} />
          ))}
        </div>
        <ul className="mt-3 flex flex-wrap gap-x-5 gap-y-1 text-[13px]" aria-live="polite">
          {legend.map((l) => (
            <li key={l.key} className="inline-flex items-center gap-2">
              <span aria-hidden="true" className="size-2.5 rounded-pill" style={{ background: l.fill }} />
              {l.label} <b className="md-key-number">{l.n}</b>
            </li>
          ))}
        </ul>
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
      <div className="flex flex-wrap items-center justify-between gap-3 border-t border-hairline px-5 py-4">
        <span className="text-[13px] text-text-muted">{live.hint}</span>
        <button
          type="button"
          onClick={() => setMarks((m) => (done ? m.map(() => null) : m.map((v) => v ?? 'present')))}
          className="min-h-12 cursor-pointer rounded-md bg-primary-soft px-5 text-[15px] font-semibold text-primary-text focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-focus"
        >
          {done ? live.reset : live.allPresent}
        </button>
      </div>
    </div>
  );
}
