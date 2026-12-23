import type { Metadata, Viewport } from 'next';
import localFont from 'next/font/local';
import { tokens } from '@mudarris/tokens';
import type { ReactNode } from 'react';
import { siteUrl } from '@/lib/site';
import './globals.css';

// Self-hosted from packages/mudarris_design/fonts (no third-party font requests).
// next/font/local names the family after the const, so keep these names distinctive.
const plexArabic = localFont({
  src: [
    { path: '../../../../packages/mudarris_design/fonts/IBMPlexSansArabic-Regular.ttf', weight: '400', style: 'normal' },
    { path: '../../../../packages/mudarris_design/fonts/IBMPlexSansArabic-Medium.ttf', weight: '500', style: 'normal' },
    { path: '../../../../packages/mudarris_design/fonts/IBMPlexSansArabic-SemiBold.ttf', weight: '600', style: 'normal' },
    { path: '../../../../packages/mudarris_design/fonts/IBMPlexSansArabic-Bold.ttf', weight: '700', style: 'normal' },
  ],
  variable: '--font-plex',
  display: 'swap',
});

export const metadata: Metadata = {
  metadataBase: new URL(siteUrl()),
  title: { default: 'مدرّس', template: '%s · مدرّس' },
  applicationName: 'مدرّس',
  manifest: '/manifest.webmanifest',
  formatDetection: { telephone: false },
  icons: {
    icon: [
      { url: '/favicon.ico', sizes: 'any' },
      { url: '/favicon.svg', type: 'image/svg+xml' },
      { url: '/icon-192.png', type: 'image/png', sizes: '192x192' },
      { url: '/icon-512.png', type: 'image/png', sizes: '512x512' },
    ],
    apple: [{ url: '/icon-180.png', sizes: '180x180' }],
  },
  openGraph: {
    siteName: 'مدرّس',
    locale: 'ar_EG',
    type: 'website',
    images: [{ url: '/og-default-1200x630.png', width: 1200, height: 630, alt: 'مدرّس: إدارة الدروس والحضور والحسابات' }],
  },
  twitter: { card: 'summary_large_image', images: ['/og-default-1200x630.png'] },
};

export const viewport: Viewport = {
  colorScheme: 'light dark',
  themeColor: [
    { media: '(prefers-color-scheme: light)', color: tokens.color.light.bg },
    { media: '(prefers-color-scheme: dark)', color: tokens.color.dark.bg },
  ],
};

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="ar" dir="rtl" className={plexArabic.variable}>
      <body>{children}</body>
    </html>
  );
}
