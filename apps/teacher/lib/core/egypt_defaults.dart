/// Egyptian school-system defaults (contract values from `apps/api/src/common/egypt.ts`).
abstract final class EgyptDefaults {
  static const stages = ['primary', 'preparatory', 'secondary'];

  /// The 12 grade keys in contract order, with their Arabic labels.
  static const Map<String, String> grades = {
    '1st_primary': 'الصف الأول الابتدائي',
    '2nd_primary': 'الصف الثاني الابتدائي',
    '3rd_primary': 'الصف الثالث الابتدائي',
    '4th_primary': 'الصف الرابع الابتدائي',
    '5th_primary': 'الصف الخامس الابتدائي',
    '6th_primary': 'الصف السادس الابتدائي',
    '1st_preparatory': 'الصف الأول الإعدادي',
    '2nd_preparatory': 'الصف الثاني الإعدادي',
    '3rd_preparatory': 'الصف الثالث الإعدادي',
    '1st_secondary': 'الصف الأول الثانوي',
    '2nd_secondary': 'الصف الثاني الثانوي',
    '3rd_secondary': 'الصف الثالث الثانوي',
  };

  /// The subjects most teachers teach, to pick instead of typing; any other can be typed.
  static const subjects = [
    'رياضيات',
    'فيزياء',
    'كيمياء',
    'أحياء',
    'علوم',
    'لغة عربية',
    'لغة إنجليزية',
    'لغة فرنسية',
    'لغة ألمانية',
    'دراسات اجتماعية',
    'تاريخ',
    'جغرافيا',
    'فلسفة',
    'علم نفس',
    'جيولوجيا',
    'إحصاء',
    'برمجة',
  ];

  /// A grade the way teachers say it: `3rd_secondary` -> `تالتة ثانوي`.
  static String gradeSpoken(String grade) {
    const nth = ['أولى', 'تانية', 'تالتة', 'رابعة', 'خامسة', 'سادسة'];
    final n = int.tryParse(RegExp(r'^\d+').stringMatch(grade) ?? '');
    if (n == null || n < 1 || n > nth.length) return grades[grade] ?? grade;
    final stage = grade.endsWith('_secondary')
        ? 'ثانوي'
        : grade.endsWith('_preparatory')
        ? 'إعدادي'
        : 'ابتدائي';
    return '${nth[n - 1]} $stage';
  }

  /// `3rd_secondary` -> `3ث`, for a small tile. An unknown key gives its first
  /// character.
  static String gradeShort(String grade) {
    final n = RegExp(r'^\d+').stringMatch(grade);
    if (n == null) return grade.isEmpty ? '؟' : grade.substring(0, 1);
    final stage = grade.endsWith('_secondary')
        ? 'ث'
        : grade.endsWith('_preparatory')
        ? 'ع'
        : 'ب';
    return '$n$stage';
  }

  static const Map<String, String> terms = {
    'term1': 'الترم الأول',
    'term2': 'الترم الثاني',
  };

  static const timezone = 'Africa/Cairo';
  static const currencyLabel = 'ج.م';

  /// The stage of a grade key (`3rd_secondary` -> `secondary`).
  static String stageOf(String grade) =>
      stages.firstWhere((s) => grade.endsWith('_$s'));
}
