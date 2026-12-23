import type { FeatureIcon } from '@/content/home';

// Stroke icons (currentColor), inline so the pages make no extra requests.
const PATHS: Record<FeatureIcon | 'check' | 'plus' | 'shield' | 'clock' | 'close' | 'family', string[]> = {
  qr: ['M4 4h6v6H4z', 'M14 4h6v6h-6z', 'M4 14h6v6H4z', 'M14 14h2v2h-2z', 'M18 14h2', 'M14 18h2v2', 'M18 18h2v2h-2'],
  invoice: ['M6 3h12v18l-3-2-3 2-3-2-3 2z', 'M9 8h6', 'M9 12h6', 'M9 16h3'],
  exam: ['M5 4h14v16H5z', 'M8 9l1.5 1.5L12 8', 'M14 9.5h2', 'M8 15l1.5 1.5L12 14', 'M14 15.5h2'],
  team: ['M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z', 'M3 20c.5-3.5 3-5.5 6-5.5s5.5 2 6 5.5', 'M16 4.5a3.5 3.5 0 0 1 0 6.5', 'M18 14.8c1.7.7 2.8 2.5 3 5.2'],
  page: ['M3 5h18v14H3z', 'M3 9h18', 'M6 7h.01', 'M8.5 7h.01', 'M7 13h6', 'M7 16h10'],
  card: ['M3 6h18v12H3z', 'M7 10h4v4H7z', 'M14 10.5h4', 'M14 13.5h3'],
  check: ['M5 12.5l4.5 4.5L19 7.5'],
  plus: ['M12 5v14', 'M5 12h14'],
  clock: ['M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z', 'M12 7.5V12l3 2'],
  close: ['M6.5 6.5l11 11', 'M17.5 6.5l-11 11'],
  family: ['M8 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6z', 'M2.5 19c.4-3 2.6-5 5.5-5s5.1 2 5.5 5', 'M17 13.5a2.2 2.2 0 1 0 0-4.4 2.2 2.2 0 0 0 0 4.4z', 'M15.8 16.2c2.7-.7 5 .8 5.5 2.8'],
  shield: ['M12 3l8 3v6c0 4.5-3.4 8-8 9-4.6-1-8-4.5-8-9V6z', 'M8.5 12l2.5 2.5 4.5-5'],
};

export function Icon({ name, className, size = 24 }: { name: keyof typeof PATHS; className?: string; size?: number }) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="none"
      stroke="currentColor"
      strokeWidth={1.9}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      className={className}
    >
      {PATHS[name].map((d) => (
        <path key={d} d={d} />
      ))}
    </svg>
  );
}
