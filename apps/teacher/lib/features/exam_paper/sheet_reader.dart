import 'dart:math' as math;
import 'dart:typed_data';

import 'sheet_layout.dart';

/// A photo in shades of grey, row by row, 0 is black.
class GreyPhoto {
  GreyPhoto(this.width, this.height, this.data)
    : assert(data.length == width * height);

  final int width;
  final int height;
  final Uint8List data;
}

/// How sure the reader is of one question.
enum RowState {
  /// One circle filled, nothing else near it.
  clear,

  /// Nothing filled.
  blank,

  /// A light mark, or one that was rubbed out beside another: the teacher looks at it.
  faint,

  /// Two circles or more.
  several,
}

/// What the reader saw in one row of circles.
class RowReading {
  const RowReading(this.state, this.picked, this.ink);

  final RowState state;

  /// The darkest circle; null in a blank row and in one that could not be seen. A guess unless [state] is
  /// [RowState.clear].
  final int? picked;

  /// How dark each circle is over an empty one, 0 to 1.
  final List<double> ink;

  bool get sure => state == RowState.clear || state == RowState.blank;
}

/// Why a photo could not be read.
enum SheetProblem {
  /// The four corner squares are not all in the picture.
  corners,

  /// Too dark, or washed out by a light: ink and paper look alike.
  light,
}

/// The answers on one photographed sheet, and where the sheet lies in the photo.
class SheetReading {
  const SheetReading(this.rows, this.inPhoto);

  final List<RowReading> rows;

  /// Where a point of the paper is in the photo.
  final SheetPoint Function(SheetPoint mm) inPhoto;

  bool get sure => rows.every((r) => r.sure);

  /// The same circles picked: two photos that agree are not both wrong.
  bool sameAs(SheetReading o) {
    if (rows.length != o.rows.length) return false;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].picked != o.rows[i].picked) return false;
      if (rows[i].state != o.rows[i].state) return false;
    }
    return true;
  }
}

class SheetResult {
  const SheetResult.read(SheetReading this.reading) : problem = null;
  const SheetResult.failed(SheetProblem this.problem) : reading = null;

  final SheetReading? reading;
  final SheetProblem? problem;
}

/// Reads the circles of a printed answer sheet out of a photo taken by hand: finds the four corner squares, works out how
/// the paper lies (turned, tilted, bent a little), looks at each circle where the layout says it is, and says how sure it
/// is. [options] is how many circles each row has. Plain arithmetic on the pixels, no network and no library.
SheetResult readSheet(GreyPhoto photo, SheetLayout layout, List<int> options) {
  assert(options.length == layout.questions);
  final blobs = _blobs(photo);
  final map = _findSheet(photo, blobs, layout);
  if (map == null) return const SheetResult.failed(SheetProblem.corners);
  final ink = _cornerInk(photo, map, layout);
  final raw = <List<double>>[];
  final unseen = <int>{};
  for (var q = 0; q < layout.questions; q++) {
    final row = <double>[];
    for (var o = 0; o < options[q]; o++) {
      final d = _darkness(photo, map, layout, layout.bubble(q, o), ink);
      if (d == null) unseen.add(q);
      row.add(d ?? 0);
    }
    raw.add(row);
  }
  // A row or two under a shadow or a glare are for the teacher; many are for another photo.
  if (unseen.length > 2) return const SheetResult.failed(SheetProblem.light);
  return SheetResult.read(
    SheetReading(_decide(raw, unseen), (mm) => map.at(mm.x, mm.y)),
  );
}

// ---- the black squares ------------------------------------------------------

class _Blob {
  _Blob(this.x, this.y, this.area);

  final double x;
  final double y;
  final double area;
}

/// The solid dark shapes that could be a printed square: about as wide as they are high, and full.
List<_Blob> _blobs(GreyPhoto p) {
  final w = p.width, h = p.height, d = p.data;
  // Paper is not equally bright all over: each pixel is held against the mean of what is around it.
  final sums = Uint32List((w + 1) * (h + 1));
  for (var y = 0; y < h; y++) {
    var line = 0;
    final at = (y + 1) * (w + 1), up = y * (w + 1);
    for (var x = 0; x < w; x++) {
      line += d[y * w + x];
      sums[at + x + 1] = sums[up + x + 1] + line;
    }
  }
  final r = math.max(w, h) ~/ 14;
  // Runs of ink in each line, joined with the runs they touch in the line above.
  final start = <int>[], end = <int>[], line = <int>[], parent = <int>[];
  int root(int i) {
    var a = i;
    while (parent[a] != a) {
      parent[a] = parent[parent[a]];
      a = parent[a];
    }
    return a;
  }

  var above = 0, aboveEnd = 0;
  for (var y = 0; y < h; y++) {
    final y0 = math.max(0, y - r), y1 = math.min(h, y + r + 1);
    final top = y0 * (w + 1), bottom = y1 * (w + 1);
    final first = start.length;
    var open = -1;
    for (var x = 0; x <= w; x++) {
      var ink = false;
      if (x < w) {
        final x0 = math.max(0, x - r), x1 = math.min(w, x + r + 1);
        final sum =
            sums[bottom + x1] -
            sums[top + x1] -
            sums[bottom + x0] +
            sums[top + x0];
        // Darker than 0.62 of the mean around it.
        ink = d[y * w + x] * (y1 - y0) * (x1 - x0) * 100 < sum * 62;
      }
      if (ink) {
        if (open < 0) open = x;
      } else if (open >= 0) {
        final me = start.length;
        start.add(open);
        end.add(x - 1);
        line.add(y);
        parent.add(me);
        while (above < aboveEnd && end[above] < open - 1) {
          above++;
        }
        for (var a = above; a < aboveEnd && start[a] <= x; a++) {
          final ra = root(a), rm = root(me);
          if (ra != rm) parent[math.max(ra, rm)] = math.min(ra, rm);
        }
        open = -1;
      }
    }
    above = first;
    aboveEnd = start.length;
  }
  final n = start.length;
  final area = Float64List(n), sx = Float64List(n), sy = Float64List(n);
  final sxx = Float64List(n), syy = Float64List(n), sxy = Float64List(n);
  for (var i = 0; i < n; i++) {
    final k = root(i);
    final a = start[i].toDouble(),
        b = end[i].toDouble(),
        y = line[i].toDouble();
    final c = b - a + 1;
    final s = (a + b) * c / 2;
    area[k] += c;
    sx[k] += s;
    sy[k] += y * c;
    sxx[k] += (b * (b + 1) * (2 * b + 1) - (a - 1) * a * (2 * a - 1)) / 6;
    syy[k] += y * y * c;
    sxy[k] += y * s;
  }
  final short = math.min(w, h);
  final least = math.pow(short * 0.0085, 2), most = math.pow(short * 0.085, 2);
  final out = <_Blob>[];
  for (var i = 0; i < n; i++) {
    final a = area[i];
    if (a < least || a > most) continue;
    final x = sx[i] / a, y = sy[i] / a;
    final vx = sxx[i] / a - x * x + 1 / 12, vy = syy[i] / a - y * y + 1 / 12;
    final vxy = sxy[i] / a - x * y;
    final det = vx * vy - vxy * vxy;
    if (det <= 0) continue;
    // 1 for a full square however it is turned and tilted, less for anything hollow or ragged.
    final full = a / (12 * math.sqrt(det));
    if (full < 0.82 || full > 1.12) continue;
    final half = (vx + vy) / 2;
    final spread = math.sqrt(math.max(0, half * half - det));
    if ((half - spread) / (half + spread) < 0.3) continue;
    out.add(_Blob(x, y, a));
  }
  return out;
}

// ---- how the paper lies -----------------------------------------------------

/// From millimetres on the paper to pixels in the photo: the tilt from the four corners, then the bend from the two marks
/// halfway down.
class _PaperMap {
  _PaperMap(this._h, this._layout);

  final Float64List _h;
  final SheetLayout _layout;
  double _lx = 0, _ly = 0, _rx = 0, _ry = 0;

  SheetPoint flat(double x, double y) {
    final w = _h[6] * x + _h[7] * y + 1;
    return (
      x: (_h[0] * x + _h[1] * y + _h[2]) / w,
      y: (_h[3] * x + _h[4] * y + _h[5]) / w,
    );
  }

  SheetPoint at(double x, double y) {
    final p = flat(x, y);
    final i = _layout.inset;
    final u = (x - i) / (_layout.size.width - 2 * i);
    final v = (y - i) / (_layout.size.height - 2 * i);
    final bend = 4 * v * (1 - v);
    return (
      x: p.x + ((1 - u) * _lx + u * _rx) * bend,
      y: p.y + ((1 - u) * _ly + u * _ry) * bend,
    );
  }

  /// Pixels to a square millimetre at a point of the paper.
  double density(SheetPoint mm) {
    final a = flat(mm.x, mm.y),
        b = flat(mm.x + 1, mm.y),
        c = flat(mm.x, mm.y + 1);
    return ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)).abs();
  }
}

/// The projection that takes the four [from] points to the four [to] points; null when they do not make a page.
Float64List? _projection(List<SheetPoint> from, List<SheetPoint> to) {
  final m = List.generate(8, (_) => Float64List(9));
  for (var i = 0; i < 4; i++) {
    final x = from[i].x, y = from[i].y, u = to[i].x, v = to[i].y;
    m[2 * i]
      ..[0] = x
      ..[1] = y
      ..[2] = 1
      ..[6] = -u * x
      ..[7] = -u * y
      ..[8] = u;
    m[2 * i + 1]
      ..[3] = x
      ..[4] = y
      ..[5] = 1
      ..[6] = -v * x
      ..[7] = -v * y
      ..[8] = v;
  }
  for (var c = 0; c < 8; c++) {
    var best = c;
    for (var r = c + 1; r < 8; r++) {
      if (m[r][c].abs() > m[best][c].abs()) best = r;
    }
    if (m[best][c].abs() < 1e-9) return null;
    final swap = m[c];
    m[c] = m[best];
    m[best] = swap;
    for (var r = 0; r < 8; r++) {
      if (r == c) continue;
      final k = m[r][c] / m[c][c];
      if (k == 0) continue;
      for (var j = c; j < 9; j++) {
        m[r][j] -= k * m[c][j];
      }
    }
  }
  return Float64List.fromList([for (var i = 0; i < 8; i++) m[i][8] / m[i][i]]);
}

_PaperMap? _findSheet(GreyPhoto p, List<_Blob> all, SheetLayout l) {
  if (all.length < 4) return null;
  // The corners are the largest printed squares. Things on the desk can be larger, so more than four are tried.
  final list = [...all]..sort((a, b) => b.area.compareTo(a.area));
  final big = list.take(18).toList();
  final corners = l.corners;
  final side = l.cornerSide * l.cornerSide;
  final found = <({_PaperMap map, double miss})>[];
  for (var a = 0; a < big.length - 3; a++) {
    for (var b = a + 1; b < big.length - 2; b++) {
      for (var c = b + 1; c < big.length - 1; c++) {
        for (var e = c + 1; e < big.length; e++) {
          // Sorted by size: the first is the largest of the four and the last the smallest.
          if (big[a].area > big[e].area * 3.2) break;
          final four = _clockwise([big[a], big[b], big[c], big[e]]);
          if (four == null) continue;
          for (var turn = 0; turn < 4; turn++) {
            final to = [for (var i = 0; i < 4; i++) four[(i + turn) % 4]];
            final h = _projection(corners, [
              for (final t in to) (x: t.x, y: t.y),
            ]);
            if (h == null) continue;
            final map = _PaperMap(h, l);
            // Each square has to be as large as this way of lying makes it.
            var miss = 0.0;
            for (var i = 0; i < 4 && miss < 2; i++) {
              final expected = side * map.density(corners[i]);
              final off = expected > 0
                  ? math.log(to[i].area / expected).abs()
                  : double.infinity;
              miss += off > 0.6 ? double.infinity : off;
            }
            if (miss < 2) found.add((map: map, miss: miss));
          }
        }
      }
    }
  }
  found.sort((a, b) => a.miss.compareTo(b.miss));
  var tried = 0;
  for (final f in found) {
    if (!_headUp(p, f.map, l)) continue;
    _bend(f.map, all, l);
    // Four other dark squares can lie like a page too; only the real one has its circles where they should be.
    if (_circlesThere(p, f.map, l)) return f.map;
    if (++tried == 12) break;
  }
  return null;
}

/// Whether the printed rings are where [map] puts them.
bool _circlesThere(GreyPhoto p, _PaperMap map, SheetLayout l) {
  var seen = 0, asked = 0;
  final every = math.max(1, l.questions ~/ 40);
  for (var q = 0; q < l.questions; q += every) {
    // Every row has at least two.
    for (var o = 0; o < 2; o++) {
      final c = l.bubble(q, o);
      final r = l.bubbleRadius;
      var ring = 0.0, out = 0.0, n = 0;
      for (var i = 0; i < 16; i++) {
        final a = i * math.pi / 8;
        final on = map.at(c.x + math.cos(a) * r, c.y + math.sin(a) * r);
        final off = map.at(
          c.x + math.cos(a) * r * 1.38,
          c.y + math.sin(a) * r * 1.38,
        );
        final v = _pixel(p, on.x, on.y), w = _pixel(p, off.x, off.y);
        if (v < 0 || w < 0) continue;
        ring += v;
        out += w;
        n++;
      }
      asked++;
      if (n >= 12 && ring < out * 0.95) seen++;
    }
  }
  return seen >= asked * 0.8;
}

/// The four in turn around their middle, as the corners of a page are; null when one is inside the others.
List<_Blob>? _clockwise(List<_Blob> four) {
  var x = 0.0, y = 0.0;
  for (final b in four) {
    x += b.x / 4;
    y += b.y / 4;
  }
  final s = [...four]
    ..sort(
      (a, b) =>
          math.atan2(a.y - y, a.x - x).compareTo(math.atan2(b.y - y, b.x - x)),
    );
  for (var i = 0; i < 4; i++) {
    final a = s[i], b = s[(i + 1) % 4], c = s[(i + 2) % 4];
    final cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
    if (cross <= 0) return null;
  }
  return s;
}

/// The small square is beside this corner and beside no other.
bool _headUp(GreyPhoto p, _PaperMap map, SheetLayout l) {
  double grey(double x, double y) {
    final at = map.flat(x, y);
    return _mean(
      p,
      at.x,
      at.y,
      math.sqrt(map.density((x: x, y: y))) * l.headSide * 0.25,
    );
  }

  final gap = l.head.x - l.inset;
  final w = l.size.width, h = l.size.height, i = l.inset;
  final here = grey(l.head.x, l.head.y);
  final others = [
    grey(w - i - gap, i),
    grey(i + gap, h - i),
    grey(w - i - gap, h - i),
  ];
  return here >= 0 && others.every((o) => o >= 0 && here < o * 0.62);
}

/// Finds the two marks halfway down the sides and takes how far they are from where a flat page has them.
void _bend(_PaperMap map, List<_Blob> all, SheetLayout l) {
  ({double x, double y}) off(SheetPoint mid) {
    final at = map.flat(mid.x, mid.y);
    final density = map.density(mid);
    final expected = l.midSide * l.midSide * density;
    final reach = 8 * math.sqrt(density);
    _Blob? near;
    var least = reach;
    for (final b in all) {
      final d = math.sqrt(math.pow(b.x - at.x, 2) + math.pow(b.y - at.y, 2));
      if (d >= least) continue;
      if (math.log(b.area / expected).abs() > 0.55) continue;
      near = b;
      least = d;
    }
    return near == null ? (x: 0, y: 0) : (x: near.x - at.x, y: near.y - at.y);
  }

  final left = off(l.midLeft), right = off(l.midRight);
  map
    .._lx = left.x
    .._ly = left.y
    .._rx = right.x
    .._ry = right.y;
}

// ---- the circles ------------------------------------------------------------

/// The mean grey of a small square of pixels; -1 outside the photo.
double _mean(GreyPhoto p, double x, double y, double r) {
  final k = math.max(1, r.round());
  final cx = x.round(), cy = y.round();
  if (cx < k || cy < k || cx + k >= p.width || cy + k >= p.height) return -1;
  var sum = 0;
  for (var j = -k; j <= k; j++) {
    for (var i = -k; i <= k; i++) {
      sum += p.data[(cy + j) * p.width + cx + i];
    }
  }
  return sum / ((2 * k + 1) * (2 * k + 1));
}

double _pixel(GreyPhoto p, double x, double y) {
  final x0 = x.floor(), y0 = y.floor();
  if (x0 < 0 || y0 < 0 || x0 + 1 >= p.width || y0 + 1 >= p.height) return -1;
  final fx = x - x0, fy = y - y0, at = y0 * p.width + x0;
  final d = p.data;
  return (d[at] * (1 - fx) + d[at + 1] * fx) * (1 - fy) +
      (d[at + p.width] * (1 - fx) + d[at + p.width + 1] * fx) * fy;
}

/// What black looks like in this photo: the darker part of the corner squares. A copying machine often leaves the middle
/// of a black square grey.
double _cornerInk(GreyPhoto p, _PaperMap map, SheetLayout l) {
  var sum = 0.0, n = 0;
  for (final c in l.corners) {
    final all = <double>[];
    for (var j = -3; j <= 3; j++) {
      for (var i = -3; i <= 3; i++) {
        final k = l.cornerSide * 0.13;
        final at = map.flat(c.x + i * k, c.y + j * k);
        final v = _pixel(p, at.x, at.y);
        if (v >= 0) all.add(v);
      }
    }
    all.sort();
    for (final v in all.take(all.length ~/ 3)) {
      sum += v;
      n++;
    }
  }
  return n == 0 ? 0 : sum / n;
}

/// Points inside a circle of radius 1, evenly spread.
final List<SheetPoint> _disc = [
  for (var y = -0.9; y <= 0.91; y += 0.2)
    for (var x = -0.9; x <= 0.91; x += 0.2)
      if (x * x + y * y <= 0.86) (x: x, y: y),
];

/// How much of the inside of a circle is ink: 0 paper, 1 black. Null where ink and paper cannot be told apart.
double? _darkness(
  GreyPhoto p,
  _PaperMap map,
  SheetLayout l,
  SheetPoint at,
  double black,
) {
  final r = l.bubbleRadius;
  // The paper right around it, past the printed ring.
  final around = <double>[];
  for (var i = 0; i < 24; i++) {
    final a = i * math.pi / 12;
    final q = map.at(
      at.x + math.cos(a) * r * 1.38,
      at.y + math.sin(a) * r * 1.38,
    );
    final v = _pixel(p, q.x, q.y);
    if (v >= 0) around.add(v);
  }
  if (around.length < 16) return null;
  around.sort();
  final paper = around[(around.length * 0.7).floor()];
  if (paper - black < 28) return null;
  var sum = 0.0;
  for (final d in _disc) {
    final q = map.at(at.x + d.x * r * 0.8, at.y + d.y * r * 0.8);
    final v = _pixel(p, q.x, q.y);
    sum += ((paper - v) / (paper - black)).clamp(0, 1);
  }
  return sum / _disc.length;
}

double _median(List<double> v) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  return s[s.length ~/ 2];
}

/// From how dark each circle is to which one the student meant.
List<RowReading> _decide(List<List<double>> raw, Set<int> unseen) {
  final widest = raw.fold(0, (w, r) => math.max(w, r.length));
  // An empty circle is not quite white: it has its letter. Most circles of a column are empty, so the middle one says how
  // dark empty is.
  final empty = [
    for (var o = 0; o < widest; o++)
      _median([
        for (final r in raw)
          if (o < r.length) r[o],
      ]),
  ];
  final all = _median(empty);
  final ink = [
    for (final r in raw)
      [
        for (final (o, v) in r.indexed)
          // In a short exam every answer can be the same letter: then its middle is a full circle, and the others tell.
          math.max(
            0.0,
            v -
                (raw.length >= 8
                    ? math.min(empty[o], all + 0.08)
                    : math.min(all, 0.16)),
          ),
      ],
  ];
  // Some press hard and some hardly touch the paper: what counts as filled follows the student.
  final tops = [
    for (final r in ink)
      if (r.reduce(math.max) case final m when m > 0.14) m,
  ];
  final hand = tops.isEmpty ? 0.6 : _median(tops);
  final filled = (hand * 0.55).clamp(0.2, 0.36);
  final trace = (hand * 0.22).clamp(0.06, 0.13);
  return [
    for (final (q, r) in ink.indexed)
      unseen.contains(q)
          ? RowReading(RowState.faint, null, r)
          : _row(r, filled, trace),
  ];
}

RowReading _row(List<double> r, double filled, double trace) {
  var best = 0;
  for (var o = 1; o < r.length; o++) {
    if (r[o] > r[best]) best = o;
  }
  var second = 0.0;
  for (var o = 0; o < r.length; o++) {
    if (o != best) second = math.max(second, r[o]);
  }
  final top = r[best];
  if (top < trace) return RowReading(RowState.blank, null, r);
  if (second >= filled) return RowReading(RowState.several, best, r);
  if (top < filled) return RowReading(RowState.faint, best, r);
  // A good fill with a trace beside it (a rubbed out one) is still an answer; when the trace is strong the teacher looks.
  if (second > math.max(trace, top * 0.42)) {
    return RowReading(RowState.faint, best, r);
  }
  return RowReading(RowState.clear, best, r);
}
