import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart'
    show FontWeight, TextAlign, TextDirection;
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/count_label.dart';
import '../../core/text_stamps.dart';
import '../exams/paper_sheet.dart';
import '../exams/result_labels.dart' show markText;

/// The questions as one student gets them, or a whole class when it is photocopied.
class QuestionPaper {
  const QuestionPaper(
    this.questions, {
    this.studentName,
    this.groupName,
    this.modelLetter,
  });

  final List<PaperQuestion> questions;
  final String? studentName;
  final String? groupName;
  final String? modelLetter;
}

/// The top of the first page.
class QuestionPaperHead {
  const QuestionPaperHead({
    required this.title,
    required this.teacher,
    required this.subject,
    required this.day,
    required this.time,
    required this.total,
    this.ltr = false,
    this.onSheet = false,
  });

  final String title;
  final String teacher;
  final String subject;
  final String day;

  /// `45 دقيقة`.
  final String time;

  /// `من 30 درجة`.
  final String total;

  /// Most of the questions are in English: the page starts from the left.
  final bool ltr;

  /// The circles are on another sheet, so the letters here are only read.
  final bool onSheet;
}

const _mm = PdfPageFormat.mm;
const _pageW = 210 * _mm, _pageH = 297 * _mm;
const _marginX = 13 * _mm, _top = 11 * _mm, _foot = 13 * _mm;
const _gutter = 9 * _mm;

/// Something at its place on a page, in points from the top left corner.
sealed class PaperItem {
  const PaperItem(this.x, this.y, this.w, this.h);

  final double x;
  final double y;
  final double w;
  final double h;
}

class PaperPicture extends PaperItem {
  const PaperPicture(this.image, super.x, super.y, super.w, super.h);

  final pw.ImageProvider image;
}

/// A straight line; dotted where the student writes on it.
class PaperRule extends PaperItem {
  const PaperRule(
    double x,
    double y,
    double w, {
    this.dotted = false,
    double tall = 0,
  }) : super(x, y, w, tall);

  final bool dotted;
}

/// A ring around a number or a letter.
class PaperRing extends PaperItem {
  const PaperRing(double x, double y, double r, {this.dark = false})
    : super(x - r, y - r, 2 * r, 2 * r);

  final bool dark;
}

class PaperDigits extends PaperItem {
  const PaperDigits(this.text, this.size, double x, double y)
    : super(x, y, 0, 0);

  final String text;
  final double size;
}

/// The laid out pages of a paper.
typedef PaperPages = List<List<PaperItem>>;

/// Lays a paper out: questions run down the page (or down two columns, which saves paper), and none is cut between two
/// pages. [images] are the pictures of the questions by id.
class QuestionPaperLayout {
  QuestionPaperLayout({
    required this.head,
    required this.stamps,
    required this.images,
    this.columns = 1,
  });

  final QuestionPaperHead head;
  final TextStamps stamps;
  final Map<String, pw.ImageProvider> images;
  final int columns;

  double get _columnW =>
      (_pageW - 2 * _marginX - (columns - 1) * _gutter) / columns;
  double get _size => columns == 1 ? 12.5 : 11.5;

  TextDirection get _dir => head.ltr ? TextDirection.ltr : TextDirection.rtl;
  List<String> get _letters => head.ltr ? kLatinOptionLetters : kOptionLetters;

  /// From the side the page is read from: [from] that side, [width] wide.
  double _x(double from, double width, [double? span]) =>
      head.ltr ? from : (span ?? _pageW) - from - width;

  Future<Stamp> _text(
    String s,
    double size, {
    double maxWidth = double.infinity,
    bool bold = false,
    bool own = false,
    int? maxLines,
  }) {
    final dir = own ? readingDirection(s) : _dir;
    return stamps.text(
      s,
      size: size,
      maxWidth: maxWidth,
      weight: bold ? FontWeight.w700 : FontWeight.w400,
      direction: dir,
      // English under an Arabic page is read from the left and still stands on the page's side.
      align: dir == _dir ? TextAlign.start : TextAlign.end,
      maxLines: maxLines,
    );
  }

  /// The pages of [paper].
  Future<PaperPages> pages(QuestionPaper paper) async {
    final blocks = <_Block>[];
    for (final q in paper.questions) {
      blocks.add(await _question(q));
    }
    final pages = <List<PaperItem>>[];
    var items = <PaperItem>[];
    var column = 0;
    late double y, start;
    Future<void> open() async {
      items = [];
      pages.add(items);
      start = pages.length == 1
          ? await _firstHead(items, paper)
          : await _nextHead(items, paper);
      column = 0;
      y = start;
    }

    await open();
    const bottom = _pageH - _foot;
    for (final b in blocks) {
      if (y + b.height > bottom && y > start) {
        column++;
        y = start;
        if (column == columns) await open();
      }
      final left = _marginX + column * (_columnW + _gutter);
      for (final i in b.items) {
        items.add(_moved(i, head.ltr ? left : _pageW - left - _columnW, y));
      }
      y += b.height + (columns == 1 ? 13 : 11);
    }
    if (columns == 2) {
      for (final (n, p) in pages.indexed) {
        final top = n == 0 ? _firstHeight : _nextHeight;
        p.add(PaperRule(_pageW / 2, top, 0, tall: bottom - top));
      }
    }
    for (final (i, p) in pages.indexed) {
      await _footOf(p, i, pages.length);
    }
    return pages;
  }

  double _firstHeight = 0, _nextHeight = 0;

  PaperItem _moved(PaperItem i, double dx, double dy) => switch (i) {
    PaperPicture() => PaperPicture(i.image, i.x + dx, i.y + dy, i.w, i.h),
    PaperRule() => PaperRule(
      i.x + dx,
      i.y + dy,
      i.w,
      dotted: i.dotted,
      tall: i.h,
    ),
    PaperRing() => PaperRing(
      i.x + i.w / 2 + dx,
      i.y + i.h / 2 + dy,
      i.w / 2,
      dark: i.dark,
    ),
    PaperDigits() => PaperDigits(i.text, i.size, i.x + dx, i.y + dy),
  };

  // ---- the top of a page ----------------------------------------------------

  Future<double> _firstHead(List<PaperItem> items, QuestionPaper p) async {
    const wide = _pageW - 2 * _marginX;
    void put(Stamp s, double from, double y) => items.add(
      PaperPicture(s.image, _x(_marginX + from, s.width), y, s.width, s.height),
    );
    void end(Stamp s, double y, [double from = 0]) =>
        put(s, wide - s.width - from, y);

    final teacher = await _text(
      head.teacher,
      12,
      bold: true,
      maxWidth: wide * 0.32,
    );
    final subject = await _text(head.subject, 10.5, maxWidth: wide * 0.32);
    final time = await _text(head.time, 10.5, maxWidth: wide * 0.28);
    final total = await _text(head.total, 10.5, maxWidth: wide * 0.28);
    final title = await stamps.text(
      head.title,
      size: 17,
      weight: FontWeight.w800,
      height: 1.25,
      maxWidth: wide * 0.38,
      direction: _dir,
      align: TextAlign.center,
    );
    final day = await _text(head.day, 10.5);
    var y = _top;
    put(teacher, 0, y);
    put(subject, 0, y + teacher.height);
    items
      ..add(
        PaperPicture(
          title.image,
          (_pageW - title.width) / 2,
          y - 2,
          title.width,
          title.height,
        ),
      )
      ..add(
        PaperPicture(
          day.image,
          (_pageW - day.width) / 2,
          y - 2 + title.height,
          day.width,
          day.height,
        ),
      );
    final model = p.modelLetter == null
        ? null
        : await stamps.text(
            p.modelLetter!,
            size: 20,
            weight: FontWeight.w800,
            height: 1.2,
          );
    final aside = model == null ? 0.0 : 34.0;
    if (model != null) {
      final word = await _text(head.ltr ? 'Model' : 'نموذج', 9);
      final middle = _x(_marginX + wide - 13, 0);
      items
        ..add(
          PaperPicture(
            word.image,
            middle - word.width / 2,
            y,
            word.width,
            word.height,
          ),
        )
        ..add(
          PaperPicture(
            model.image,
            middle - model.width / 2,
            y + 10,
            model.width,
            model.height,
          ),
        );
    }
    end(time, y, aside);
    end(total, y + time.height, aside);
    y += math.max(
      math.max(teacher.height + subject.height, title.height + day.height - 2),
      time.height + total.height,
    );
    y += 5;
    final nameWord = await _text(head.ltr ? 'Name:' : 'الاسم:', 11.5);
    put(nameWord, 0, y);
    if (p.studentName != null) {
      put(
        await _text(
          p.studentName!,
          13,
          bold: true,
          maxWidth: wide * 0.5,
          maxLines: 1,
        ),
        nameWord.width + 5,
        y - 1.5,
      );
    } else {
      items.add(
        PaperRule(
          _x(_marginX + nameWord.width + 5, wide * 0.46),
          y + nameWord.height * 0.72,
          wide * 0.46,
          dotted: true,
        ),
      );
    }
    final groupWord = await _text(head.ltr ? 'Group:' : 'المجموعة:', 11.5);
    final groupAt = nameWord.width + wide * 0.46 + 16;
    put(groupWord, groupAt, y);
    final room = wide - groupAt - groupWord.width - 5;
    if (p.groupName != null) {
      put(
        await _text(p.groupName!, 11.5, maxWidth: room, maxLines: 1),
        groupAt + groupWord.width + 5,
        y,
      );
    } else {
      items.add(
        PaperRule(
          _x(_marginX + groupAt + groupWord.width + 5, room),
          y + groupWord.height * 0.72,
          room,
          dotted: true,
        ),
      );
    }
    y += nameWord.height + 5;
    items.add(PaperRule(_marginX, y, wide));
    return _firstHeight = y + 11;
  }

  Future<double> _nextHead(List<PaperItem> items, QuestionPaper p) async {
    const wide = _pageW - 2 * _marginX;
    final s = await _text(
      [
        head.title,
        ?p.studentName,
        if (p.modelLetter != null)
          '${head.ltr ? 'Model' : 'نموذج'} ${p.modelLetter}',
      ].join('  |  '),
      9.5,
      maxWidth: wide,
      maxLines: 1,
    );
    items
      ..add(
        PaperPicture(
          s.image,
          _x(_marginX, s.width),
          _top - 4,
          s.width,
          s.height,
        ),
      )
      ..add(PaperRule(_marginX, _top - 4 + s.height + 3, wide));
    return _nextHeight = _top + s.height + 9;
  }

  Future<void> _footOf(List<PaperItem> items, int i, int of) async {
    final last = i == of - 1;
    final s = await _text(
      [
        if (of > 1) head.ltr ? 'Page ${i + 1} of $of' : 'صفحة ${i + 1} من $of',
        if (last) head.ltr ? 'Good luck!' : 'بالتوفيق إن شاء الله',
      ].join('  |  '),
      9.5,
    );
    items.add(
      PaperPicture(
        s.image,
        (_pageW - s.width) / 2,
        _pageH - _foot + 9,
        s.width,
        s.height,
      ),
    );
  }

  // ---- one question ---------------------------------------------------------

  Future<_Block> _question(PaperQuestion pq) async {
    final q = pq.question;
    final w = _columnW;
    final items = <PaperItem>[];
    double x(double from, double width) => _x(from, width, w);
    const ring = 9.5, side = 27.0;
    items
      ..add(PaperRing(x(ring, 0), ring, ring, dark: true))
      ..add(PaperDigits('${pq.number}', 10.5, x(ring, 0), ring));
    final marks = markText(q.marks);
    final worth = await _text(
      [
        if (head.ltr)
          marks == '1' ? '1 mark' : '$marks marks'
        else
          marksAr(marks),
        if (pq.bonus) head.ltr ? 'bonus' : 'إضافي',
      ].join(head.ltr ? ', ' : '، '),
      9,
    );
    items.add(
      PaperPicture(
        worth.image,
        x(w - worth.width, worth.width),
        2,
        worth.width,
        worth.height,
      ),
    );
    var y = 0.0;
    final words = (q.text ?? q.textAr ?? '').trim();
    if (words.isNotEmpty) {
      final t = await _text(
        words,
        _size,
        bold: true,
        own: true,
        maxWidth: w - side - worth.width - 8,
      );
      items.add(PaperPicture(t.image, x(side, t.width), 0, t.width, t.height));
      y = t.height;
    }
    y = math.max(y, 2 * ring);
    final picture = q.imageId == null ? null : images[q.imageId];
    if (picture != null) {
      final iw = (picture.width ?? 1).toDouble(),
          ih = (picture.height ?? 1).toDouble();
      final k = math.min(math.min((w - side) / iw, 230 / iw), 150 / ih);
      y += 4;
      items.add(PaperPicture(picture, x(side, iw * k), y, iw * k, ih * k));
      y += ih * k + 2;
    }
    switch (q.type) {
      case QuestionType.mcq:
        y = await _options(pq, items, y, w, side);
      case QuestionType.essay:
        final lines = (q.marks.hundredths / 100 * 1.5).round().clamp(4, 10);
        for (var i = 0; i < lines; i++) {
          y += i == 0 ? 20 : 22;
          items.add(PaperRule(head.ltr ? side : 0, y, w - side, dotted: true));
        }
        y += 4;
      default:
        final word = await _text(head.ltr ? 'Answer:' : 'الناتج:', _size);
        y += 7;
        items
          ..add(
            PaperPicture(
              word.image,
              x(side, word.width),
              y,
              word.width,
              word.height,
            ),
          )
          ..add(
            PaperRule(
              x(side + word.width + 5, 150),
              y + word.height * 0.72,
              150,
              dotted: true,
            ),
          );
        y += word.height;
    }
    return _Block(items, y);
  }

  /// The options in as many columns as their words leave room for: four short ones on one line, long ones under each other.
  Future<double> _options(
    PaperQuestion pq,
    List<PaperItem> items,
    double y,
    double w,
    double side,
  ) async {
    final q = pq.question;
    double x(double from, double width) => _x(from, width, w);
    final words = q.options ?? q.optionsAr;
    // They are in the picture, with their letters.
    if (q.optionsInImage || words == null) return y;
    const letterR = 7.5, letterSide = 21.0;
    final room = w - side;
    final whole = <Stamp>[];
    for (var i = 0; i < pq.optionCount; i++) {
      final original = pq.originalOf(i);
      whole.add(
        await _text(
          original < words.length ? words[original] : '',
          _size,
          own: true,
          maxWidth: room - letterSide,
        ),
      );
    }
    final widest = whole.fold(0.0, (m, s) => math.max(m, s.width));
    final tall = whole.fold(0.0, (m, s) => math.max(m, s.height));
    final oneLine = tall < _size * 1.45 * 1.6;
    final count = whole.length;
    var per = 1;
    for (final n in [if (count != 5) count, 3, 2]) {
      if (n > 1 &&
          oneLine &&
          widest + letterSide + 8 <= room / n &&
          count % n == 0) {
        per = n;
        break;
      }
    }
    y += 5;
    for (var i = 0; i < count; i += per) {
      final row = whole.sublist(i, math.min(i + per, count));
      final high = row.fold(2 * letterR, (m, s) => math.max(m, s.height));
      for (final (j, s) in row.indexed) {
        final from = side + j * room / per;
        final first = math.min(high, _size * 1.45);
        final letter = await stamps.text(
          _letters[i + j],
          size: 9.5,
          height: 1.2,
        );
        final cx = x(from + letterR, 0), cy = y + math.max(first / 2, letterR);
        items
          ..add(PaperRing(cx, cy, letterR))
          ..add(
            PaperPicture(
              letter.image,
              cx - letter.width / 2,
              cy - letter.height / 2,
              letter.width,
              letter.height,
            ),
          )
          ..add(
            PaperPicture(
              s.image,
              x(from + letterSide, s.width),
              y,
              s.width,
              s.height,
            ),
          );
      }
      y += high + 3;
    }
    return y;
  }
}

class _Block {
  const _Block(this.items, this.height);

  final List<PaperItem> items;
  final double height;
}

/// The papers as a PDF, one after the other. [evenPages] ends each on an even number of pages, so that printing on both
/// sides never puts two students on one sheet.
Future<Uint8List> buildQuestionPapers(
  List<PaperPages> papers, {
  required String title,
  bool evenPages = false,
}) async {
  final doc = pw.Document(title: title);
  for (final p in papers) {
    for (final items in [
      ...p,
      if (evenPages && p.length.isOdd) const <PaperItem>[],
    ]) {
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (_) => _PageOf(items),
        ),
      );
    }
  }
  return doc.save(enableEventLoopBalancing: true);
}

final _digits = pw.Font.helveticaBold();

class _PageOf extends pw.Widget {
  _PageOf(this.items);

  final List<PaperItem> items;

  @override
  void layout(
    pw.Context context,
    pw.BoxConstraints constraints, {
    bool parentUsesSize = false,
  }) => box = const PdfRect(0, 0, _pageW, _pageH);

  @override
  void paint(pw.Context context) {
    super.paint(context);
    final g = context.canvas;
    final digits = _digits.getFont(context);
    PdfColor grey(double v) => PdfColor(v, v, v);
    for (final i in items) {
      final bottom = _pageH - i.y - i.h;
      switch (i) {
        case PaperPicture():
          g.drawImage(
            i.image.resolve(context, PdfPoint.zero),
            i.x,
            bottom,
            i.w,
            i.h,
          );
        case PaperRule():
          g
            ..setStrokeColor(grey(i.dotted ? 0.4 : 0.55))
            ..setLineWidth(i.dotted ? 0.7 : 0.6)
            ..setLineDashPattern(i.dotted ? [1, 2.6] : [])
            ..drawLine(i.x, _pageH - i.y, i.x + i.w, bottom)
            ..strokePath()
            ..setLineDashPattern();
        case PaperRing():
          final r = i.w / 2;
          g
            ..setStrokeColor(grey(i.dark ? 0.1 : 0.45))
            ..setLineWidth(i.dark ? 1.1 : 0.7)
            ..drawEllipse(i.x + r, bottom + r, r, r)
            ..strokePath();
        case PaperDigits():
          final width = digits.stringMetrics(i.text).advanceWidth * i.size;
          g
            ..setFillColor(PdfColors.black)
            ..drawString(
              digits,
              i.size,
              i.text,
              i.x - width / 2,
              bottom - i.size * 0.35,
            );
      }
    }
  }
}
