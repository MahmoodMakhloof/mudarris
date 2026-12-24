import 'dart:convert';
import 'dart:ui' show Color;

import 'package:mudarris_design/mudarris_design.dart';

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

  /// The font files the pages ask for as `/font/<weight>`: the students' phones
  /// have no internet on the teacher's Wi-Fi.
  static const fontAssets = {
    '400': 'packages/mudarris_design/fonts/Zain-Regular-web.woff2',
    '700': 'packages/mudarris_design/fonts/Zain-Bold-web.woff2',
  };

  static String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

  /// The app's font and light colours (the exam's own violet leads), as the names
  /// the pages' CSS uses.
  static final _style = [
    '<style>',
    for (final w in fontAssets.keys)
      '@font-face{font-family:Zain;font-weight:$w;font-display:swap;'
          "src:url(/font/$w) format('woff2')}",
    ':root{color-scheme:light;',
    for (final MapEntry(:key, :value) in {
      'brand': mdLight.exam,
      'brand-soft': mdLight.examSoft,
      'page': mdLight.bg,
      'surface': mdLight.surface,
      'sunken': mdLight.surfaceSunken,
      'text': mdLight.text,
      'muted': mdLight.textMuted,
      'line': mdLight.hairline,
      'outline': mdLight.outline,
      'ok': mdLight.ok,
      'ok-soft': mdLight.okSoft,
      'warn': mdLight.warn,
      'warn-fill': mdLight.warnFill,
      'warn-soft': mdLight.warnSoft,
      'caution': mdLight.caution,
      'caution-fill': mdLight.cautionFill,
      'on-caution': mdLight.onCautionFill,
      'caution-soft': mdLight.cautionSoft,
    }.entries)
      '--$key:${_hex(value)};',
    '}</style>',
  ].join();

  String _headTags(ExamBrand b) =>
      '<meta name="theme-color" content="${_hex(mdLight.exam)}">'
      '<meta name="apple-mobile-web-app-title" content="${_esc(b.fullName)}">'
      '$_style';

  String _title(ExamBrand b, String page) =>
      b.fullName.isEmpty ? _esc(page) : '${_esc(page)} · ${_esc(b.fullName)}';

  /// `مستر سامي · رياضيات`, or whichever half there is.
  String _who(ExamBrand b) =>
      _esc([b.fullName, b.subject].where((s) => s.isNotEmpty).join(' · '));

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
        'who': _who(b),
        'jsqr': kJsQrSource,
        'loginL10nJson': _scriptJson(login),
      });

  /// The kiosk's exit page, `GET /done`. Static: it needs no session and shows
  /// nothing of the exam, the student or the teacher; [reason] only picks one of
  /// four fixed lines (anything else gets the plain one).
  static String donePage(String? reason) {
    final line = switch (reason) {
      'submitted' => 'إجاباتك اتسلّمت.',
      'timed_out' => 'الوقت خلص وإجاباتك اتسلّمت.',
      'blocked' => 'المدرس وقّفك عن الامتحان. كلّمه.',
      'ended' => 'المدرس أنهى الامتحان.',
      _ => 'الامتحان خلص.',
    };
    return '<!DOCTYPE html><html lang="ar" dir="rtl"><head>'
        '<meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<meta name="referrer" content="no-referrer">'
        '<meta name="robots" content="noindex">'
        '<title>الامتحان خلص</title>$_style'
        '<style>body{margin:0;min-height:100vh;display:flex;align-items:center;'
        'justify-content:center;background:var(--brand);color:var(--surface);'
        'font-family:Zain,system-ui,sans-serif;text-align:center}'
        'main{padding:24px}h1{font-size:1.9rem;margin:0 0 12px}'
        'p{font-size:1.2rem;margin:0}</style></head><body><main>'
        '<h1>الامتحان خلص</h1><p id="reason">$line</p>'
        '</main></body></html>';
  }

  Future<String> examPage(ExamBrand b) async =>
      _fill(await _load(examAsset), exam, b, {
        'headTags': _headTags(b),
        'who': _who(b),
        'examL10nJson': _scriptJson(exam),
      });
}
