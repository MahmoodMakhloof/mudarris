import type { IconName } from '@/components/marketing/Icons';
import type { Accent } from './home';

// Download page copy. The build files themselves come from /downloads/manifest.json at runtime.

export const download = {
  title: 'حمّل تطبيقات مدرِس',
  lead: 'تطبيق للمدرس ومساعدينه، وتطبيق للعائلة يتابع منه ولي الأمر والطالب.',
  apps: {
    teacher: { icon: 'phone' as IconName, accent: 'green' as Accent, name: 'تطبيق المدرس', body: 'للمدرس والمساعدين: الطلاب والحضور والتحصيل والامتحانات، شغال من غير نت.' },
    family: { icon: 'family' as IconName, accent: 'pink' as Accent, name: 'تطبيق العائلة', body: 'لولي الأمر والطالب: امسح كود الكارت وتابع الحضور والدرجات والفواتير.' },
  },
  button: 'تحميل',
  soon: 'قريباً',
  loading: 'بنجهّز الملفات…',
  version: 'الإصدار',
  size: 'الحجم',
  sizeUnit: 'ميجا',
  checksum: 'بصمة الملف للتحقق',
  installTitle: 'إزاي تنزّل التطبيق على أندرويد',
  installSteps: [
    'اضغط «تحميل» واستنى لحد ما الملف ينزل.',
    'افتح الملف من الإشعارات أو من «التنزيلات».',
    'لو الموبايل طلب، ادخل «الإعدادات» واسمح للمتصفح بـ«تثبيت التطبيقات غير المعروفة».',
    'ارجع واضغط «تثبيت»، وبعد ما يخلص تقدر تقفل الإذن ده تاني.',
  ],
  installNote: 'نزّل التطبيقات من الصفحة دي بس، ومتسطّبش نسخة جاتلك من حد.',
};
