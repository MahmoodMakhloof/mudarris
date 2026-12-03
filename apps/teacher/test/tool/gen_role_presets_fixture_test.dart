import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The generator (tool/gen_role_presets_fixture.mjs) must refuse a source whose role keys
// or token counts are not the ones the Dart presets were written against, so a silent
// change in role-presets.ts cannot regenerate a "matching" fixture.
final _api = Directory('../api/src/permissions');

Future<ProcessResult> _run(String presets, String out) => Process.run(
  'node',
  ['tool/gen_role_presets_fixture.mjs'],
  environment: {'PRESETS_SRC_DIR': presets, 'PRESETS_OUT': out},
);

void main() {
  late Directory tmp;
  late bool hasNode;

  setUpAll(() async {
    try {
      hasNode = (await Process.run('node', ['--version'])).exitCode == 0;
    } on Object {
      hasNode = false;
    }
  });
  setUp(() => tmp = Directory.systemTemp.createTempSync('presets_gen'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Directory copyWith(String Function(String) edit) {
    final dir = Directory('${tmp.path}/src')..createSync();
    File(
      '${_api.path}/permission.enum.ts',
    ).copySync('${dir.path}/permission.enum.ts');
    final presets = File('${_api.path}/role-presets.ts').readAsStringSync();
    File('${dir.path}/role-presets.ts').writeAsStringSync(edit(presets));
    return dir;
  }

  test('the unmodified sources regenerate the committed fixture', () async {
    if (!hasNode) return markTestSkipped('node missing');
    final out = '${tmp.path}/out.json';
    final r = await _run(_api.path, out);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(
      File(out).readAsStringSync(),
      File('test/fixtures/role_presets.json').readAsStringSync(),
    );
  });

  test('a renamed role key exits non-zero and writes nothing', () async {
    if (!hasNode) return markTestSkipped('node missing');
    final dir = copyWith((s) => s.replaceFirst('cashier:', 'accountant:'));
    final out = '${tmp.path}/out.json';
    final r = await _run(dir.path, out);
    expect(r.exitCode, isNot(0));
    expect('${r.stderr}', contains('supervisor, cashier, assistant'));
    expect(File(out).existsSync(), isFalse);
  });

  test('a changed token count exits non-zero', () async {
    if (!hasNode) return markTestSkipped('node missing');
    final dir = copyWith(
      (s) =>
          s.replaceFirst('P.MarkHomework, P.ViewHomework,', 'P.MarkHomework,'),
    );
    final r = await _run(dir.path, '${tmp.path}/out.json');
    expect(r.exitCode, isNot(0));
    expect('${r.stderr}', contains('cashier'));
  });
}
