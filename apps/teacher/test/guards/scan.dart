// Shared file walker for the source guards (preflight P3-2, P3-3, P3-4).
// Tests run with the package root (apps/teacher) as the working directory.
import 'dart:convert';
import 'dart:io';

/// Every file under [dirs] (recursively) plus the single [files] that exist.
/// Missing directories are skipped: `assets/` may be empty in early tasks.
List<File> walk({
  List<String> dirs = const [],
  List<String> files = const [],
  bool Function(String path)? where,
}) {
  final out = <File>[
    for (final d in dirs)
      if (Directory(d).existsSync())
        ...Directory(d).listSync(recursive: true).whereType<File>(),
    for (final f in files)
      if (File(f).existsSync()) File(f),
  ];
  final norm = out.where((f) => !_ignored(_posix(f.path))).toList();
  return where == null ? norm : norm.where((f) => where(_posix(f.path))).toList();
}

/// Never scan tool output, whatever directory it ends up in.
bool _ignored(String p) =>
    p.contains('/.dart_tool/') ||
    p.startsWith('.dart_tool/') ||
    p.contains('/build/') ||
    p.startsWith('build/') ||
    p.endsWith('.DS_Store');

String _posix(String p) => p.replaceAll(r'\', '/');

/// `path:line: text` for every line of [files] matching [re]. Binary files
/// (PNG icons) are decoded leniently, so a stray byte never throws.
List<String> hits(List<File> files, RegExp re, {Set<String> allow = const {}}) => [
  for (final f in files)
    if (!allow.contains(_posix(f.path)))
      for (final (i, line)
          in const LineSplitter()
              .convert(utf8.decode(f.readAsBytesSync(), allowMalformed: true))
              .indexed)
        if (re.hasMatch(line)) '${_posix(f.path)}:${i + 1}: ${line.trim()}',
];
