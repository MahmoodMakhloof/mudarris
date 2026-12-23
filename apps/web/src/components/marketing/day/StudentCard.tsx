import { MARK_D } from '@mudarris/brand';

/** The logo's tile in one colour (the logo component keeps its own green). */
export function MarkTile({ size, className }: { size: number; className?: string }) {
  return (
    <svg viewBox="0 0 100 100" width={size} height={size} aria-hidden="true" className={['shrink-0', className ?? ''].filter(Boolean).join(' ')}>
      <rect width="100" height="100" rx="22.5" fill="var(--md-tile)" />
      <path d={MARK_D} fill="var(--md-tile-mark)" fillRule="evenodd" />
    </svg>
  );
}

// A real code (it opens the site), 25 modules a side.
const QR = 'M0 0h7v1h-7zM8 0h2v1h-2zM11 0h2v1h-2zM14 0h1v1h-1zM18 0h7v1h-7zM0 1h1v1h-1zM6 1h1v1h-1zM10 1h2v1h-2zM13 1h2v1h-2zM18 1h1v1h-1zM24 1h1v1h-1zM0 2h1v1h-1zM2 2h3v1h-3zM6 2h1v1h-1zM8 2h3v1h-3zM12 2h2v1h-2zM18 2h1v1h-1zM20 2h3v1h-3zM24 2h1v1h-1zM0 3h1v1h-1zM2 3h3v1h-3zM6 3h1v1h-1zM9 3h2v1h-2zM13 3h3v1h-3zM18 3h1v1h-1zM20 3h3v1h-3zM24 3h1v1h-1zM0 4h1v1h-1zM2 4h3v1h-3zM6 4h1v1h-1zM9 4h4v1h-4zM14 4h1v1h-1zM16 4h1v1h-1zM18 4h1v1h-1zM20 4h3v1h-3zM24 4h1v1h-1zM0 5h1v1h-1zM6 5h1v1h-1zM8 5h2v1h-2zM11 5h4v1h-4zM16 5h1v1h-1zM18 5h1v1h-1zM24 5h1v1h-1zM0 6h7v1h-7zM8 6h1v1h-1zM10 6h1v1h-1zM12 6h1v1h-1zM14 6h1v1h-1zM16 6h1v1h-1zM18 6h7v1h-7zM9 7h4v1h-4zM15 7h1v1h-1zM0 8h1v1h-1zM2 8h1v1h-1zM6 8h2v1h-2zM15 8h1v1h-1zM19 8h1v1h-1zM22 8h1v1h-1zM24 8h1v1h-1zM2 9h1v1h-1zM9 9h3v1h-3zM13 9h1v1h-1zM15 9h5v1h-5zM21 9h1v1h-1zM23 9h2v1h-2zM0 10h2v1h-2zM3 10h1v1h-1zM5 10h2v1h-2zM8 10h6v1h-6zM15 10h1v1h-1zM18 10h1v1h-1zM20 10h3v1h-3zM24 10h1v1h-1zM1 11h1v1h-1zM3 11h1v1h-1zM9 11h1v1h-1zM17 11h1v1h-1zM19 11h3v1h-3zM2 12h2v1h-2zM6 12h1v1h-1zM8 12h4v1h-4zM16 12h1v1h-1zM18 12h2v1h-2zM24 12h1v1h-1zM1 13h3v1h-3zM9 13h1v1h-1zM13 13h1v1h-1zM15 13h2v1h-2zM18 13h2v1h-2zM23 13h2v1h-2zM0 14h3v1h-3zM4 14h5v1h-5zM11 14h1v1h-1zM13 14h4v1h-4zM18 14h1v1h-1zM21 14h2v1h-2zM24 14h1v1h-1zM3 15h2v1h-2zM8 15h1v1h-1zM10 15h1v1h-1zM14 15h2v1h-2zM19 15h3v1h-3zM0 16h4v1h-4zM6 16h1v1h-1zM8 16h1v1h-1zM10 16h3v1h-3zM15 16h6v1h-6zM23 16h1v1h-1zM8 17h1v1h-1zM12 17h2v1h-2zM15 17h2v1h-2zM20 17h1v1h-1zM24 17h1v1h-1zM0 18h7v1h-7zM8 18h3v1h-3zM12 18h1v1h-1zM16 18h1v1h-1zM18 18h1v1h-1zM20 18h1v1h-1zM24 18h1v1h-1zM0 19h1v1h-1zM6 19h1v1h-1zM9 19h1v1h-1zM11 19h2v1h-2zM15 19h2v1h-2zM20 19h1v1h-1zM23 19h2v1h-2zM0 20h1v1h-1zM2 20h3v1h-3zM6 20h1v1h-1zM9 20h1v1h-1zM12 20h1v1h-1zM15 20h6v1h-6zM24 20h1v1h-1zM0 21h1v1h-1zM2 21h3v1h-3zM6 21h1v1h-1zM10 21h1v1h-1zM16 21h2v1h-2zM20 21h1v1h-1zM22 21h2v1h-2zM0 22h1v1h-1zM2 22h3v1h-3zM6 22h1v1h-1zM8 22h6v1h-6zM15 22h3v1h-3zM19 22h3v1h-3zM23 22h2v1h-2zM0 23h1v1h-1zM6 23h1v1h-1zM9 23h1v1h-1zM14 23h3v1h-3zM19 23h2v1h-2zM0 24h7v1h-7zM8 24h2v1h-2zM11 24h4v1h-4zM16 24h1v1h-1zM18 24h1v1h-1zM21 24h1v1h-1zM24 24h1v1h-1z';

/** A student's printed card. */
export function StudentCard({ title, name, code }: { title: string; name: string; code: string }) {
  return (
    <>
      <span className="md-idcard__bar" data-accent="blue">
        {title}
        <MarkTile size={26} />
      </span>
      <span className="md-idcard__body">
        <span>
          <b>{name}</b>
          <span className="md-idcard__code">{code}</span>
        </span>
        <svg viewBox="0 0 25 25" shapeRendering="crispEdges" aria-hidden="true">
          <path d={QR} fill="currentColor" />
        </svg>
      </span>
    </>
  );
}
