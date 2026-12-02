import 'dart:io';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:test/test.dart';

import '../support/doc_json.dart';

/// Every literal error code the API source can produce: command rejections
/// (`new CommandRejection('x'`, `code: 'x'`, the pg-error map) and REST errors (`apiError(n, 'x'`).
({Set<String> commands, Set<String> rest}) apiSourceCodes() {
  final src = Directory('${repoRoot.path}/apps/api/src');
  final commands = <String>{};
  final rest = <String>{};
  for (final f in src.listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.ts') || f.path.endsWith('.spec.ts')) continue;
    final text = f.readAsStringSync();
    for (final m in RegExp(
      r"new CommandRejection\(\s*'([a-z_]+)'",
    ).allMatches(text)) {
      commands.add(m.group(1)!);
    }
    for (final m in RegExp(
      r"apiError\(\s*\d+,\s*'([a-z_]+)'",
    ).allMatches(text)) {
      rest.add(m.group(1)!);
    }
    if (f.path.contains('/sync/commands/')) {
      for (final m in RegExp(r"code: '([a-z_]+)'").allMatches(text)) {
        commands.add(m.group(1)!);
      }
    }
  }
  return (commands: commands, rest: rest);
}

/// Backticked snake_case codes in a doc paragraph that starts at [marker].
Set<String> docCodes(String marker) {
  final text = readDoc('SYNC_PROTOCOL.md');
  var at = text.indexOf(marker);
  expect(at, isNonNegative, reason: marker);
  // A heading marker: the codes are in the paragraph under it.
  if (marker.startsWith('#')) at = text.indexOf('\n\n', at) + 2;
  final para = text.substring(at, text.indexOf('\n\n', at));
  return {
    for (final m in RegExp(r'`([a-z]+_[a-z_]+|[a-z]+)`').allMatches(para))
      m.group(1)!,
  };
}

void main() {
  final hasApi = Directory('${repoRoot.path}/apps/api/src').existsSync();

  test(
    'every command rejection code in the API source has a message',
    () {
      final codes = apiSourceCodes().commands;
      expect(
        codes,
        containsAll([
          'validation_failed',
          'command_id_reused',
          'unknown_command',
          'exam_locked',
        ]),
      );
      expect(kCommandRejectionCodes, containsAll(codes));
      for (final c in kCommandRejectionCodes) {
        expect(kErrorMessagesAr, contains(c), reason: c);
      }
    },
    skip: hasApi ? false : 'apps/api not present',
  );

  test(
    'every REST error code in the API source has a message',
    () {
      final codes = apiSourceCodes().rest;
      expect(codes, containsAll(['slug_taken', 'email_taken', 'cursor_ahead']));
      expect(kRestErrorCodes, containsAll(codes));
      for (final c in kRestErrorCodes) {
        expect(kErrorMessagesAr, contains(c), reason: c);
      }
    },
    skip: hasApi ? false : 'apps/api not present',
  );

  test('every rejection code the doc lists has a message', () {
    final listed = {
      ...docCodes('Rejection codes a command can produce today'),
      ...docCodes('### Rejection codes added by money'),
      ...docCodes('### Rejection codes added by exams'),
    }.where((c) => c.contains('_') || c == 'forbidden');
    // Only codes, not command names or statuses quoted in the same paragraphs.
    final codes = listed.where(
      (c) =>
          !c.contains('.') && !const {'draft', 'ready', 'finished'}.contains(c),
    );
    for (final c in codes) {
      expect(kErrorMessagesAr, contains(c), reason: c);
    }
    expect(
      codes,
      containsAll([
        'not_billable',
        'net_would_be_negative',
        'typed_score_with_essays',
      ]),
    );
  });

  test('an unknown code gets the generic message, never a crash', () {
    expect(errorMessageAr('foo_bar'), kGenericErrorAr);
    expect(errorMessageAr('slug_taken'), isNot(kGenericErrorAr));
    expect(errorMessageAr('essays_ungraded'), isNot(kGenericErrorAr));
  });
}
