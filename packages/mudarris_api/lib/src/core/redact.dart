/// Masks secrets before anything is logged or shown.
String redact(String s) {
  return s
      // JWTs (staff access tokens), wherever they appear.
      .replaceAll(
          RegExp(r'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*'), '***')
      .replaceAllMapped(RegExp(r'(Bearer\s+)\S+', caseSensitive: false),
          (m) => '${m[1]}***')
      .replaceAllMapped(
          RegExp(r'(Family\s+)\S+', caseSensitive: false), (m) => '${m[1]}***')
      .replaceAllMapped(
          RegExp(r'''("?refreshToken"?\s*[:=]\s*"?)[^"\s,}&]+''',
              caseSensitive: false),
          (m) => '${m[1]}***')
      .replaceAll(RegExp(r'(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{43}(?![A-Za-z0-9_-])'), '***')
      .replaceAll(
          RegExp(r'(?<![A-Za-z0-9])[0-9A-HJKMNP-TV-Z]{12}(?![A-Za-z0-9])',
              caseSensitive: false),
          '***');
}
