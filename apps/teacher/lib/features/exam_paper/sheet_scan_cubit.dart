import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../data/repos/exam_results_repository.dart';
import '../exams/paper_sheet.dart';
import 'exam_paper_kit.dart';
import 'sheet_camera.dart';
import 'sheet_layout.dart';
import 'sheet_photo.dart';
import 'sheet_reader.dart';

/// Reads one photo; tests put their own readings here.
typedef ReadPhoto =
    Future<SheetScan> Function(
      Uint8List jpeg,
      SheetLayout layout,
      List<int> options,
    );

/// What the page says over the camera.
enum ScanHint {
  /// Point the camera at a sheet.
  looking,

  /// Hold it: the sheet was seen once and is being looked at again.
  reading,

  /// A corner square is out of the picture.
  corners,
  light,

  /// A code of something else.
  notSheet,
  otherExam,

  /// Printed before the exam was changed.
  oldPrint,

  /// The student took this exam on a phone.
  online,
}

/// A sheet the teacher has to look at before it is saved: some rows are in doubt, or it has no name.
class SheetToCheck {
  const SheetToCheck({
    required this.code,
    required this.rows,
    required this.reading,
    required this.strips,
    this.studentId,
  });

  final SheetCode code;
  final SheetRows rows;
  final List<RowReading> reading;
  final Map<int, Uint8List> strips;
  final String? studentId;

  /// The rows in doubt.
  List<int> get doubtful => [
    for (final (i, r) in reading.indexed)
      if (!r.sure) i,
  ];

  PaperQuestion questionOf(int row) => rows.rows[row];
}

/// A sheet that was saved, for the list under the camera.
class SheetSaved {
  const SheetSaved(this.studentId, this.mark, {required this.again});

  final String studentId;
  final SheetMark mark;

  /// It replaced an earlier one.
  final bool again;
}

class SheetScanState {
  const SheetScanState({
    this.hint = ScanHint.looking,
    this.check,
    this.saved = const [],
    this.done = const {},
    this.online = const {},
    this.failed = false,
  });

  final ScanHint hint;

  /// The camera waits while this is on the screen.
  final SheetToCheck? check;

  /// This visit's sheets, the last one first.
  final List<SheetSaved> saved;

  /// Every student with a paper: this visit's and the ones from before.
  final Set<String> done;

  /// Who took the exam on a phone: a paper never replaces that.
  final Set<String> online;

  /// The last sheet could not be saved.
  final bool failed;

  SheetScanState copyWith({
    ScanHint? hint,
    SheetToCheck? Function()? check,
    List<SheetSaved>? saved,
    Set<String>? done,
    Set<String>? online,
    bool failed = false,
  }) => SheetScanState(
    hint: hint ?? this.hint,
    check: check == null ? this.check : check(),
    saved: saved ?? this.saved,
    done: done ?? this.done,
    online: online ?? this.online,
    failed: failed,
  );
}

/// The marking of a stack of answer sheets by camera: hold the phone over one after the other. A sheet is taken only when
/// two photos of it say the same, so a blurred one never becomes a mark; anything in doubt is put to the teacher.
class SheetScanCubit extends Cubit<SheetScanState> {
  SheetScanCubit({
    required this.kit,
    required ExamResultsAccess results,
    required Stream<SheetShot> shots,
    ReadPhoto read = scanPhoto,
    DateTime Function() now = DateTime.now,
  }) : _results = results,
       _read = read,
       _now = now,
       super(const SheetScanState()) {
    _known = results.watchForExam(kit.exam.id).listen((list) {
      Set<String> by(ResultSource source) => {
        for (final r in list)
          if (r.row.source == source) r.row.studentId,
      };
      if (isClosed) return;
      emit(
        state.copyWith(
          done: {...state.done, ...by(ResultSource.paper)},
          online: by(ResultSource.online),
        ),
      );
    }, onError: (Object _) {});
    _shots = shots.listen(_onShot);
  }

  final ExamPaperKit kit;
  final ExamResultsAccess _results;
  final ReadPhoto _read;
  final DateTime Function() _now;
  late final StreamSubscription<Object?> _known;
  late final StreamSubscription<SheetShot> _shots;
  bool _busy = false;

  /// The last reading that was not yet confirmed by a second one.
  ({String code, SheetScan scan})? _once;

  /// The sheet that was dealt with last. It stays under the camera until the teacher takes it away, which shows as a
  /// moment without any code ([_gone]) or, on sheets without names, as other answers under the same code.
  ({String code, List<int?> picked})? _finished;
  bool _gone = true;
  DateTime _seen = DateTime.fromMillisecondsSinceEpoch(0);
  static const _away = Duration(milliseconds: 900);

  void _say(ScanHint h) {
    if (!isClosed && state.hint != h) emit(state.copyWith(hint: h));
  }

  Future<void> _onShot(SheetShot shot) async {
    final now = _now();
    if (now.difference(_seen) > _away) _gone = true;
    _seen = now;
    if (_busy || isClosed || state.check != null) return;
    final code = SheetCode.decode(shot.code);
    if (code == null) return _say(ScanHint.notSheet);
    if (code.examId != kit.exam.id) return _say(ScanHint.otherExam);
    final rows = kit.rowsFor(code);
    if (rows == null) return _say(ScanHint.oldPrint);
    final still = !_gone && _finished?.code == shot.code;
    if (still && code.studentId != null) return;
    if (state.online.contains(code.studentId)) return _say(ScanHint.online);
    _busy = true;
    try {
      final scan = await _read(shot.jpeg, rows.layout, rows.options);
      if (isClosed) return;
      final read = scan.rows;
      if (read == null) {
        return _say(
          scan.problem == SheetProblem.light
              ? ScanHint.light
              : ScanHint.corners,
        );
      }
      final before = _once;
      if (before == null || before.code != shot.code) {
        _once = (code: shot.code, scan: scan);
        return _say(ScanHint.reading);
      }
      final both = _agree(before.scan.rows!, read);
      if (both == null) {
        _once = (code: shot.code, scan: scan);
        return _say(ScanHint.reading);
      }
      _once = null;
      final picked = [for (final r in both) r.picked];
      if (still && listEquals(picked, _finished!.picked)) return;
      final sheet = SheetToCheck(
        code: code,
        rows: rows,
        reading: both,
        strips: {...before.scan.strips, ...scan.strips},
        studentId: code.studentId,
      );
      _finished = (code: shot.code, picked: picked);
      _gone = false;
      if (sheet.studentId == null || sheet.doubtful.isNotEmpty) {
        emit(state.copyWith(check: () => sheet, hint: ScanHint.looking));
        return;
      }
      await _save(sheet, sheet.studentId!, picked);
    } on Object {
      // It is still under the camera: the next photos try again.
      _finished = null;
      if (!isClosed) emit(state.copyWith(failed: true));
    } finally {
      _busy = false;
    }
  }

  /// Two photos of a sheet as one reading; null when they say different things. A row that one of them is sure of and the
  /// other only guesses the same way is sure.
  static List<RowReading>? _agree(List<RowReading> a, List<RowReading> b) {
    if (a.length != b.length) return null;
    final out = <RowReading>[];
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (x.sure && y.sure) {
        if (x.picked != y.picked) return null;
        out.add(y);
      } else if (x.sure != y.sure &&
          x.picked == y.picked &&
          x.state != RowState.several &&
          y.state != RowState.several) {
        out.add(x.sure ? x : y);
      } else {
        out.add(x.sure ? y : x);
      }
    }
    return out;
  }

  /// The teacher settled the rows in doubt and whose sheet it is. False when it could not be saved: it stays to be settled.
  Future<bool> settle(String studentId, Map<int, int?> chosen) async {
    final sheet = state.check;
    if (sheet == null) return true;
    try {
      await _save(sheet, studentId, [
        for (final (i, r) in sheet.reading.indexed)
          chosen.containsKey(i) ? chosen[i] : r.picked,
      ]);
      return true;
    } on Object {
      return false;
    }
  }

  /// Left for later. The sheet is read again when it comes back under the camera, not while it still lies there.
  void skip() {
    _once = null;
    emit(state.copyWith(check: () => null, hint: ScanHint.looking));
  }

  Future<void> _save(
    SheetToCheck sheet,
    String studentId,
    List<int?> picked,
  ) async {
    final mark = kit.markOf(sheet.rows, picked);
    final paper = sheet.rows.sheet;
    // The numbers the teacher marked by hand stay when the circles are read again.
    final copy = await _results.paperCopy(kit.exam.id, studentId);
    final answers = [
      ...mark.answers,
      for (final a in copy?.answers ?? const <PaperAnswer>[])
        if (a.numericMarkedCorrect != null) a,
    ];
    String text(List<PaperAnswer> l) =>
        ([for (final a in l) '${a.toJson()}']..sort()).join();
    // The camera passes over the same sheet more than once: saving it again would only send the same thing again.
    final same =
        copy != null &&
        copy.overrideScore == null &&
        copy.model == sheet.code.model &&
        text(copy.answers) == text(answers);
    if (!same) {
      await _results.recordPaper(
        examId: kit.exam.id,
        studentId: studentId,
        answers: answers,
        totalMarks: paper.total,
        setHasEssays: paper.hasEssays,
        model: sheet.code.model,
      );
    }
    if (isClosed) return;
    emit(
      state.copyWith(
        check: () => null,
        hint: ScanHint.looking,
        saved: [
          SheetSaved(studentId, mark, again: state.done.contains(studentId)),
          for (final s in state.saved)
            if (s.studentId != studentId) s,
        ],
        done: {...state.done, studentId},
      ),
    );
  }

  @override
  Future<void> close() {
    unawaited(_known.cancel());
    unawaited(_shots.cancel());
    return super.close();
  }
}
