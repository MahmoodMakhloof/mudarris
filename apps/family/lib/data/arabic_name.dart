final _tashkeel = RegExp('[ً-ٰٟـ]');
final _spaces = RegExp(r'\s+');

/// Folds an Arabic name for matching: no tashkeel or tatweel, hamza and alef
/// forms to bare alef, ة to ه, ى and ئ to ي, ؤ to و; whitespace collapsed,
/// Latin lowercased.
String normalizeArabicName(String s) {
  final folded = s
      .replaceAll(_tashkeel, '')
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي');
  return folded.replaceAll(_spaces, ' ').trim().toLowerCase();
}
