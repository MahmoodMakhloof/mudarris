import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/core/count_label.dart';

void main() {
  test('questions and marks agree with their number', () {
    expect([1, 2, 3, 10, 11, 100].map(questionsAr), [
      'سؤال',
      'سؤالين',
      '3 أسئلة',
      '10 أسئلة',
      '11 سؤال',
      '100 سؤال',
    ]);
    expect(['1', '2', '5', '12', '2.5'].map(marksAr), [
      'درجة',
      'درجتين',
      '5 درجات',
      '12 درجة',
      '2.5 درجة',
    ]);
  });
}
