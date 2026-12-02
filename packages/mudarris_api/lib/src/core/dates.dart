String _p(int n, [int w = 2]) => n.toString().padLeft(w, '0');

/// `YYYY-MM-DD` from the date's own fields.
String ymd(DateTime d) => '${_p(d.year, 4)}-${_p(d.month)}-${_p(d.day)}';

/// `YYYY-MM`.
String ym(DateTime d) => '${_p(d.year, 4)}-${_p(d.month)}';

/// ISO-8601 with seconds and the `+HH:MM` offset of [local].
String clientTs(DateTime local) {
  final o = local.timeZoneOffset;
  final mins = o.inMinutes.abs();
  return '${ymd(local)}T${_p(local.hour)}:${_p(local.minute)}:${_p(local.second)}'
      '${o.isNegative ? '-' : '+'}${_p(mins ~/ 60)}:${_p(mins % 60)}';
}
