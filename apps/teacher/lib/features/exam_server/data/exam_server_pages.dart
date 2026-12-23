import 'dart:convert';

import 'jsqr_source.dart';

/// The teacher's identity on the student pages: `/api/brand` and nothing else.
/// There is no logo and no brand art (Global Constraints, no copying from the old
/// app): a name, a title (`TeacherCopy.title`) and the subject.
class ExamBrand {
  const ExamBrand({
    required this.displayName,
    required this.title,
    this.subject = '',
  });

  const ExamBrand.empty() : displayName = '', title = '', subject = '';

  final String displayName;
  final String title;
  final String subject;

  /// What `GET /api/brand` answers.
  Map<String, dynamic> toJson() => {
    'displayName': displayName,
    'title': title,
    'subject': subject,
    'logoUrl': null,
  };

  /// `title name`, as the pages show it.
  String get fullName =>
      [title, displayName].where((s) => s.isNotEmpty).join(' ');
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// JSON for a `<script>`: `<`, `>`, `&` and the line separators U+2028/2029 are
/// written as `\uXXXX` escapes, so the text can never end the tag or the line.
String _scriptJson(Object o) => jsonEncode(o)
    .replaceAll('<', r'\u003c')
    .replaceAll('>', r'\u003e')
    .replaceAll('&', r'\u0026')
    .replaceAll('\u2028', r'\u2028')
    .replaceAll('\u2029', r'\u2029');

/// Builds the two pages from `assets/exam_server/{login,exam}.html`. [loadAsset]
/// is `rootBundle.loadString` in the app and a file read in tests.
class ExamPages {
  ExamPages({
    required Future<String> Function(String path) loadAsset,
    required this.login,
    required this.exam,
  }) : _load = loadAsset;

  final Future<String> Function(String path) _load;

  /// Strings of the login page (`Map` of key to Arabic text) and the exam page.
  final Map<String, String> login;
  final Map<String, String> exam;

  static const loginAsset = 'assets/exam_server/login.html';
  static const examAsset = 'assets/exam_server/exam.html';

  static const _style =
      '<style>:root{--brand-ink:#111917;--brand:#0B7A5C;--brand-accent:#0B7A5C;'
      '--brand-soft:#E3F4EE;--brand-line:#C5E4D9}</style>';

  String _headTags(ExamBrand b) =>
      '<meta name="theme-color" content="#0B7A5C">'
      '<meta name="apple-mobile-web-app-title" content="${_esc(b.fullName)}">'
      '$_style';

  String _title(ExamBrand b, String page) =>
      b.fullName.isEmpty ? _esc(page) : '${_esc(page)} · ${_esc(b.fullName)}';

  String _brandHtml(ExamBrand b) {
    if (b.fullName.isEmpty && b.subject.isEmpty) return '';
    final name = b.fullName.isEmpty
        ? ''
        : '<div class="brand-name">${_esc(b.fullName)}</div>';
    final sub = b.subject.isEmpty
        ? ''
        : '<div class="brand-slogan">${_esc(b.subject)}</div>';
    return '<div class="brand"><div class="brand-text">$name$sub</div></div>';
  }

  String _fill(
    String html,
    Map<String, String> strings,
    ExamBrand b,
    Map<String, String> extra,
  ) {
    return html.replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (m) {
      final key = m.group(1)!;
      if (extra.containsKey(key)) return extra[key]!;
      if (key.startsWith('title_')) {
        return _title(b, strings[key.substring(6)] ?? '');
      }
      return _esc(strings[key] ?? '');
    });
  }

  Future<String> loginPage(ExamBrand b) async =>
      _fill(await _load(loginAsset), login, b, {
        'headTags': _headTags(b),
        'brandHtml': _brandHtml(b),
        'jsqr': kJsQrSource,
        'loginL10nJson': _scriptJson(login),
      });

  /// The kiosk's exit page, `GET /done`. Static: it needs no session and shows
  /// nothing of the exam, the student or the teacher; [reason] only picks one of
  /// four fixed lines (anything else gets the plain one).
  static String donePage(String? reason) {
    final line = switch (reason) {
      'submitted' => 'تم تسليم إجاباتك.',
      'timed_out' => 'الوقت خلص وتم تسليم إجاباتك.',
      'blocked' => 'تم إيقافك عن الامتحان. كلّم المعلّم.',
      'ended' => 'المعلّم أنهى الامتحان.',
      _ => 'الامتحان خلص.',
    };
    return '<!DOCTYPE html><html lang="ar" dir="rtl"><head>'
        '<meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<meta name="referrer" content="no-referrer">'
        '<meta name="robots" content="noindex">'
        '<title>تم إنهاء الامتحان</title>'
        '<style>body{margin:0;min-height:100vh;display:flex;align-items:center;'
        'justify-content:center;background:#0B7A5C;color:#FFFFFF;'
        'font-family:system-ui,sans-serif;text-align:center}'
        'main{padding:24px}h1{font-size:1.6rem;margin:0 0 12px;color:#FFFFFF}'
        'p{font-size:1.1rem;margin:0}</style></head><body><main>'
        '<h1>تم إنهاء الامتحان</h1><p id="reason">$line</p>'
        '</main></body></html>';
  }

  Future<String> examPage(ExamBrand b) async =>
      _fill(await _load(examAsset), exam, b, {
        'headTags': _headTags(b),
        'brandName': _esc(b.fullName),
        'brandSubtitle': _esc(b.subject),
        'examL10nJson': _scriptJson(exam),
      });
}
