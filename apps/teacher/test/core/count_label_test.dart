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

  test('cards, sheets and invoices agree with their number', () {
    expect([1, 2, 3, 12].map(cardsAr), [
      'بطاقة واحدة',
      'بطاقتين',
      '3 بطاقات',
      '12 بطاقة',
    ]);
    expect([1, 2, 3, 12].map(sheetsAr), [
      'ورقة واحدة',
      'ورقتين',
      '3 ورقات',
      '12 ورقة',
    ]);
    expect([0, 1, 2, 3, 12].map(invoicesAr), [
      'مفيش فواتير',
      'فاتورة',
      'فاتورتين',
      '3 فواتير',
      '12 فاتورة',
    ]);
  });
}
