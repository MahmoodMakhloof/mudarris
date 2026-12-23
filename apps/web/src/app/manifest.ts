import type { MetadataRoute } from 'next';
import { tokens } from '@mudarris/tokens';

export default function manifest(): MetadataRoute.Manifest {
  return {
    name: 'مدرِس',
    short_name: 'مدرِس',
    description: 'إدارة الدروس الخصوصية للمدرس ومساعدينه: الحضور والحسابات والامتحانات ومتابعة ولي الأمر.',
    lang: 'ar',
    dir: 'rtl',
    start_url: '/',
    display: 'browser',
    background_color: tokens.color.light.bg,
    theme_color: tokens.brand.green,
    icons: [
      { src: '/icon-192.png', sizes: '192x192', type: 'image/png' },
      { src: '/icon-512.png', sizes: '512x512', type: 'image/png' },
    ],
  };
}
