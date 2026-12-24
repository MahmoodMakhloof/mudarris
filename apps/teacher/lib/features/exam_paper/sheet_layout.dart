import 'dart:convert';
import 'dart:typed_data';

/// A point: millimetres on the paper, pixels in a photo.
typedef SheetPoint = ({double x, double y});

/// The paper an answer sheet is printed on: a whole A4 page, or half of one with two sheets side by side.
enum SheetSize {
  full('4', 210, 297),
  half('5', 148.5, 210);

  const SheetSize(this.wire, this.width, this.height);

  final String wire;

  /// Millimetres.
  final double width;
  final double height;

  static SheetSize? decode(String v) {
    for (final s in values) {
      if (s.wire == v) return s;
    }
    return null;
  }
}

/// Where everything stands on an answer sheet, in millimetres from its top left corner. The page that prints a sheet and
/// the camera that reads it back both go by this and by nothing else, so a number here must not change while printed
/// sheets are still in use: [version] is in the code on the sheet for that.
class SheetLayout {
  SheetLayout({
    required this.size,
    required this.questions,
    required this.options,
    this.ltr = false,
  }) : assert(questions > 0 && questions <= capacity(size, options)),
       assert(options >= 2 && options <= 6);

  static const version = 1;

  final SheetSize size;

  /// How many questions have a row of circles.
  final int questions;

  /// Circles in a row: the most options any question has.
  final int options;

  /// An English exam: the first column is on the left, and A is the leftmost circle.
  final bool ltr;

  bool get _full => size == SheetSize.full;

  /// The squares in the corners: their centres are this far from the edges.
  double get inset => _full ? 12 : 11;
  double get cornerSide => _full ? 7 : 6;

  /// Halfway down each side: tells how far the paper is bent.
  double get midSide => _full ? 4.6 : 4.2;

  /// Beside the top left corner only: tells which way is up.
  double get headSide => _full ? 3.6 : 3.2;
  double get _headGap => _full ? 13 : 12;

  double get bubbleRadius => _full ? 2.4 : 2.1;
  double get _pitchX => _full ? 7.2 : 6.2;
  double get _pitchY => _full ? 7.6 : 6.9;
  double get numberWidth => _full ? 9 : 8;
  double get _columnGap => _full ? 6 : 4;
  double get _side => 20;
  double get gridTop => _full ? 84 : 68;

  /// The code that says whose sheet this is.
  double get codeSide => _full ? 27 : 25;
  SheetPoint get codeAt => _full ? (x: 20, y: 20) : (x: 18, y: 17);

  static int _rowsMax(SheetSize s) => s == SheetSize.full ? 25 : 17;

  static int _columnsMax(SheetSize s, int options) {
    final l = SheetLayout._(s, options);
    return ((s.width - 2 * l._side + l._columnGap) /
            (l._blockWidth + l._columnGap))
        .floor();
  }

  SheetLayout._(this.size, this.options) : questions = 1, ltr = false;

  /// The most questions a sheet holds.
  static int capacity(SheetSize size, int options) =>
      _rowsMax(size) * _columnsMax(size, options);

  /// The smallest paper that holds the exam; null when not even a whole page does.
  static SheetSize? sizeFor(int questions, int options) {
    for (final s in [SheetSize.half, SheetSize.full]) {
      if (questions <= capacity(s, options)) return s;
    }
    return null;
  }

  double get _blockWidth => numberWidth + options * _pitchX;

  int get columns => (questions / _rowsMax(size)).ceil();

  /// Rows in each column: the columns are filled evenly, not one full and one with the few left over.
  int get rows => (questions / columns).ceil();

  double get gridBottom => gridTop + (rows - 1) * _pitchY;

  /// Top left, top right, bottom right, bottom left.
  List<SheetPoint> get corners => [
    (x: inset, y: inset),
    (x: size.width - inset, y: inset),
    (x: size.width - inset, y: size.height - inset),
    (x: inset, y: size.height - inset),
  ];

  SheetPoint get head => (x: inset + _headGap, y: inset);

  SheetPoint get midLeft => (x: inset, y: size.height / 2);
  SheetPoint get midRight => (x: size.width - inset, y: size.height / 2);

  double _columnStart(int column) {
    final all = columns * _blockWidth + (columns - 1) * _columnGap;
    return (size.width - all) / 2 + column * (_blockWidth + _columnGap);
  }

  double _mirror(double x) => ltr ? x : size.width - x;

  /// The middle of question [question]'s number, both counting from 0.
  SheetPoint number(int question) => (
    x: _mirror(_columnStart(question ~/ rows) + numberWidth / 2 - 1),
    y: gridTop + (question % rows) * _pitchY,
  );

  /// The centre of circle [option] of [question], both counting from 0.
  SheetPoint bubble(int question, int option) => (
    x: _mirror(
      _columnStart(question ~/ rows) + numberWidth + (option + 0.5) * _pitchX,
    ),
    y: gridTop + (question % rows) * _pitchY,
  );

  /// The box around one row of circles with its number, to show it to the teacher.
  ({SheetPoint from, SheetPoint to}) row(int question) {
    final a = _columnStart(question ~/ rows);
    final b = a + _blockWidth;
    final y = gridTop + (question % rows) * _pitchY;
    final (l, r) = ltr ? (a, b) : (size.width - b, size.width - a);
    return (from: (x: l, y: y - _pitchY / 2), to: (x: r, y: y + _pitchY / 2));
  }
}

/// What the code on a sheet says: the exam, whose sheet it is (null on one that was photocopied for everybody), the model of
/// the questions, the paper, and which questions it was printed for.
class SheetCode {
  const SheetCode({
    required this.examId,
    required this.size,
    required this.mark,
    this.studentId,
    this.model,
    this.ltr = false,
  });

  static const _prefix = 'mdr${SheetLayout.version}';

  final String examId;
  final String? studentId;

  /// From 1; null when every student has the exam's own order or their own.
  final int? model;
  final SheetSize size;
  final bool ltr;

  /// What the questions and their order were when it was printed: a sheet from before the exam was changed does not fit it
  /// any more.
  final String mark;

  String encode() => [
    _prefix,
    _pack(examId),
    studentId == null ? '' : _pack(studentId!),
    '${size.wire}${ltr ? 'l' : 'r'}${model ?? 0}',
    mark,
  ].join('.');

  static SheetCode? decode(String? text) {
    final p = (text ?? '').split('.');
    if (p.length != 5 || p[0] != _prefix || p[3].length < 3) return null;
    final exam = _unpack(p[1]);
    final student = p[2].isEmpty ? null : _unpack(p[2]);
    final size = SheetSize.decode(p[3][0]);
    final model = int.tryParse(p[3].substring(2));
    if (exam == null || size == null || model == null) return null;
    if (p[2].isNotEmpty && student == null) return null;
    return SheetCode(
      examId: exam,
      studentId: student,
      size: size,
      ltr: p[3][1] == 'l',
      model: model == 0 ? null : model,
      mark: p[4],
    );
  }

  static String _pack(String uuid) {
    final hex = uuid.replaceAll('-', '');
    return base64Url
        .encode([
          for (var i = 0; i < 32; i += 2)
            int.parse(hex.substring(i, i + 2), radix: 16),
        ])
        .replaceAll('=', '');
  }

  static String? _unpack(String text) {
    if (text.length != 22) return null;
    final Uint8List b;
    try {
      b = base64Url.decode('$text==');
    } on FormatException {
      return null;
    }
    final h = [for (final v in b) v.toRadixString(16).padLeft(2, '0')].join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
        '${h.substring(16, 20)}-${h.substring(20)}';
  }
}
