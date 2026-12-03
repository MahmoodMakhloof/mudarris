import 'package:flutter/material.dart';

/// How a day is drawn: a design token, never a raw colour.
enum DayTone { good, bad, mid, neutral }

class DayMark {
  const DayMark({
    required this.date,
    required this.label,
    required this.tone,
    this.notes,
  });
  final String date;

  /// Localized status, or the server's raw text for a status we do not know.
  final String label;
  final DayTone tone;
  final String? notes;
}

class CountItem {
  const CountItem(this.key, this.label, this.value, this.tone);
  final String key;
  final String label;
  final int value;
  final DayTone tone;
}

/// What the shared month screen draws, for attendance or homework.
class MonthData {
  const MonthData({
    required this.month,
    required this.today,
    required this.days,
    required this.counts,
  });
  final String month;
  final String today;
  final List<DayMark> days;
  final List<CountItem> counts;
}

typedef ToneColors = Color Function(DayTone tone);
