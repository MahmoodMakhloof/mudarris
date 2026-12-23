// Pictures of the real apps over made-up data, 720 x 1480 (test/screens/site_shots_test.dart in each app draws them).
export function AppShot({ shot, alt, eager = false }: { shot: string; alt: string; eager?: boolean }) {
  return (
    <div className="md-phone">
      {/* eslint-disable-next-line @next/next/no-img-element -- already sized and compressed; next/image would add a runtime cost on the VPS */}
      <img src={`/app/${shot}.webp`} alt={alt} width={720} height={1480} loading={eager ? 'eager' : 'lazy'} fetchPriority={eager ? 'high' : undefined} decoding="async" />
    </div>
  );
}
