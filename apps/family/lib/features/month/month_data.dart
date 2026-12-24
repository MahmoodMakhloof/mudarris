import 'package:flutter/material.dart';

/// How a day is drawn: a design token, never a raw colour.
enum DayTone { good, bad, mid, neutral }

class DayMark {
  const DayMark({
    required this.date,
    required this.label,
    required this.tone,
    this.notes,
    this.words = const [],
  });
  final String date;

  /// Localized status, or the server's raw text for a status we do not know.
  final String label;
  final DayTone tone;
  final String? notes;

  /// What the teacher wrote about the class itself, each under its caption.
  final List<(String, String)> words;
}

class CountItem {
  const CountItem(this.key, this.label, this.value, this.tone);
  final String key;
  final String label;
  final int value;
  final DayTone tone;
}

/// Anything read a month at a time: its month, and the server's `today` that bounds the arrows.
abstract interface class MonthBody {
  String get month;
  String get today;
}

/// What the shared month screen draws, for attendance or homework.
class MonthData implements MonthBody {
  const MonthData({
    required this.month,
    required this.today,
    required this.days,
    required this.counts,
    this.ask,
  });
  @override
  final String month;
  @override
  final String today;
  final List<DayMark> days;
  final List<CountItem> counts;

  /// What is asked of the student now, above everything else: where it is from, and the words.
  final (String, String)? ask;
}

typedef ToneColors = Color Function(DayTone tone);
