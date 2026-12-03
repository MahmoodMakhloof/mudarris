import 'dart:convert';

import 'package:mudarris_api/mudarris_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../../data/db/tables.dart';
import '../../../data/repos/exam_files_repository.dart';

/// The exam's frozen questions as the LAN server serves them. Read ONLY through
/// [ExamFilesAccess.readLocal] (never the network, P3-20): a missing file means
/// the exam cannot start ([ExamFileMissing]).
class ExamContent {
  ExamContent._(this.exam, this.byId, this.frozen);

  /// Loads the questions file and, when the exam has essays, the essays file.
  static Future<ExamContent> load(ExamRow exam, ExamFilesAccess files) async {
    final all = <ExamFileQuestion>[];
    if (exam.questionsHash != null) {
      all.addAll(
        (await files.readLocal(exam.id, ExamFileSet.questions)).questions,
      );
    }
    if (exam.essayCount > 0) {
      all.addAll(
        (await files.readLocal(exam.id, ExamFileSet.essays)).questions,
      );
    }
    return ExamContent._(
      exam,
      {for (final q in all) q.id.toLowerCase(): q},
      [for (final q in all) q.toFrozen()],
    );
  }

  final ExamRow exam;
  final Map<String, ExamFileQuestion> byId;
  final List<FrozenQuestion> frozen;

  /// The student's set; the same function the server and the kiosk compute.
  QuestionSet setFor(String studentId, int attempt) => studentQuestionSet(
    settings: exam.settings,
    questions: frozen,
    studentId: studentId,
    attempt: attempt,
  );

  /// Image bytes of this exam kept on the device (`exam_images`).
  static Future<List<int>?> imageBytes(
    Database db,
    String examId,
    String imageId,
  ) async {
    final rows = await db.query(
      LocalTables.examImages,
      columns: ['bytes'],
      where: 'exam_id = ? AND image_id = ?',
      whereArgs: [examId, imageId],
    );
    return rows.isEmpty ? null : rows.first['bytes']! as List<int>;
  }
}

/// `decodeData` of a feed row stored in [table] with id [id], or null.
Future<Map<String, dynamic>?> feedData(
  Database db,
  String table,
  String id,
) async {
  final rows = await db.query(
    table,
    columns: ['data'],
    where: 'id = ?',
    whereArgs: [id],
  );
  if (rows.isEmpty) return null;
  return (jsonDecode(rows.first['data']! as String) as Map)
      .cast<String, dynamic>();
}

final _decimal = RegExp(r'^-?\d+(\.\d+)?$');
final _fraction = RegExp(r'^-?\d+/\d+$');

/// A student string as a reduced rational, or null: Arabic-Indic/Persian digits,
/// `٫` or `,` as decimal point and `−` as minus are accepted (a port of
/// `normalizeNumeric` in apps/api/src/exams/numeric-answer.ts).
({BigInt num, BigInt den})? _normalizeNumeric(String s) {
  final buf = StringBuffer();
  for (final r in s.trim().runes) {
    if (r >= 0x0660 && r <= 0x0669) {
      buf.write(r - 0x0660);
    } else if (r >= 0x06f0 && r <= 0x06f9) {
      buf.write(r - 0x06f0);
    } else if (r == 0x066b || r == 0x2c) {
      buf.write('.');
    } else if (r == 0x2212) {
      buf.write('-');
    } else {
      buf.writeCharCode(r);
    }
  }
  final t = buf.toString();
  ({BigInt num, BigInt den}) reduce(BigInt n, BigInt d) {
    final g = n.abs().gcd(d);
    return (num: n ~/ g, den: d ~/ g);
  }

  if (_decimal.hasMatch(t)) {
    final neg = t.startsWith('-');
    final parts = (neg ? t.substring(1) : t).split('.');
    final frac = parts.length > 1 ? parts[1] : '';
    final den = BigInt.from(10).pow(frac.length);
    final n =
        BigInt.parse(parts[0]) * den +
        (frac.isEmpty ? BigInt.zero : BigInt.parse(frac));
    return reduce(neg ? -n : n, den);
  }
  if (_fraction.hasMatch(t)) {
    final p = t.split('/');
    final den = BigInt.parse(p[1]);
    if (den == BigInt.zero) return null;
    return reduce(BigInt.parse(p[0]), den);
  }
  return null;
}

/// Whether [given] equals any of [accepted] exactly (as rationals).
bool numericMatches(String? given, List<String>? accepted) {
  if (given == null || accepted == null) return false;
  final g = _normalizeNumeric(given);
  if (g == null) return false;
  return accepted.any((a) {
    final x = _normalizeNumeric(a);
    return x != null && x.num == g.num && x.den == g.den;
  });
}
