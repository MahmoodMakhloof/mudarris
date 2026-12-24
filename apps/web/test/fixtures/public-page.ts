import type { PublicPage } from '@/lib/public-page';

/** A full `GET /public/t/:slug` page payload (Task 3 shape). */
export function pageFixture(over: Partial<PublicPage> = {}): PublicPage {
  return {
    kind: 'page',
    slug: 'mr-sami',
    displayName: 'سامي',
    honorific: 'mister',
    gender: 'male',
    subjects: ['فيزياء'],
    gradesTaught: ['1st_secondary', '3rd_secondary'],
    slogan: 'الفيزيا مش حفظ… الفيزيا فهم.',
    bio: 'سطر أول\nسطر تاني',
    contactPhone: '01012345678',
    accent: 'blue',
    logoUrl: '/api/public/t/mr-sami/media/logo?v=0123456789abcdef',
    coverUrl: null,
    links: [
      { platform: 'facebook', url: 'https://facebook.com/mr.sami' },
      { platform: 'youtube', url: 'https://youtube.com/@mrsami' },
    ],
    registrationOpen: true,
    schedule: [
      {
        id: '0192a6f0-0000-7000-8000-000000000001',
        name: 'تالتة ثانوي – أ',
        subject: 'فيزياء',
        gradeYear: '3rd_secondary',
        isOnline: false,
        full: false,
        slots: [
          { day: 'saturday', time: '16:00', durationMinutes: 90, location: 'سنتر النور' },
          { day: 'tuesday', time: '16:00', durationMinutes: 90 },
        ],
      },
      {
        id: '0192a6f0-0000-7000-8000-000000000002',
        name: 'أونلاين',
        subject: 'فيزياء',
        gradeYear: '1st_secondary',
        isOnline: true,
        full: true,
        slots: [{ day: 'friday', time: '11:00', durationMinutes: 60 }],
      },
    ],
    updatedAt: '2026-11-30T10:00:00.000Z',
    ...over,
  };
}
