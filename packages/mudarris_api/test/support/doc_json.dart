import 'dart:convert';
import 'dart:io';

/// The repo root, found from the package directory `dart test` runs in.
final Directory repoRoot = Directory('../..');

/// Reads `docs/<name>` from the monorepo.
String readDoc(String name) =>
    File('${repoRoot.path}/docs/$name').readAsStringSync();

/// Decodes the first ```json fenced block that follows the first line containing [marker]
/// in `docs/<doc>`, so tests parse the very examples the contract shows.
Object? docJson(String doc, String marker) {
  final text = readDoc(doc);
  final at = text.indexOf(marker);
  if (at < 0) throw StateError('"$marker" not found in docs/$doc');
  final open = text.indexOf('```json', at);
  if (open < 0) throw StateError('no json block after "$marker" in docs/$doc');
  final start = text.indexOf('\n', open) + 1;
  final end = text.indexOf('```', start);
  return jsonDecode(text.substring(start, end));
}

Map<String, dynamic> docJsonMap(String doc, String marker) =>
    (docJson(doc, marker) as Map).cast<String, dynamic>();

/// Reads `test/fixtures/<path>` as JSON.
Object? fixture(String path) =>
    jsonDecode(File('test/fixtures/$path').readAsStringSync());
