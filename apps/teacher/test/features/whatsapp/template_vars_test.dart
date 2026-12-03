import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/core/teacher_copy.dart';
import 'package:mudarris_teacher/features/whatsapp/template_vars.dart';

import '../../support/fake_profile.dart';
import '../../support/fake_students.dart';

const _s1 = '00000000-0000-4000-8000-0000000000a1';

TeacherCopy _copy({String honorific = 'mister', String gender = 'male'}) =>
    TeacherCopy(
      TeacherProfileRow.fromJson(
        profileJson(honorific: honorific, gender: gender),
      ),
    );

StudentRow _student({String? phone, String? parentPhone, String? parentName}) =>
    StudentRow.fromJson(
      studentJson(
        _s1,
        name: 'منى سعيد',
        phone: phone,
        parentPhone: parentPhone,
        parentName: parentName,
      ),
    );

void main() {
  group('renderTemplate', () {
    test('known variables are replaced', () {
      final out = renderTemplate(
        'الطالب {اسم_الطالب} - {الشهر} - {المبلغ} - {المتبقي}',
        {
          kVarStudent: 'منى',
          kVarMonth: 'ديسمبر 2026',
          kVarAmount: '300 ج.م',
          kVarRemaining: '100 ج.م',
        },
      );
      expect(out, 'الطالب منى - ديسمبر 2026 - 300 ج.م - 100 ج.م');
    });

    test('an unknown variable stays literal', () {
      expect(
        renderTemplate('أهلاً {اسم_غريب} و {اسم_الطالب}', {kVarStudent: 'منى'}),
        'أهلاً {اسم_غريب} و منى',
      );
    });

    test('a known variable with no value renders empty', () {
      expect(
        renderTemplate('ولي أمر {اسم_ولي_الأمر}!', {kVarStudent: 'منى'}),
        'ولي أمر !',
      );
      expect(
        renderTemplate('ولي أمر {اسم_ولي_الأمر}!', {kVarGuardian: null}),
        'ولي أمر !',
      );
    });

    test('a value is never re-scanned for variables', () {
      expect(
        renderTemplate('{اسم_الطالب}', {kVarStudent: '{المبلغ}'}),
        '{المبلغ}',
      );
    });

    test('an empty value drops its line and the label line above', () {
      const t = 'أ\nالمجموعة:\n{المجموعة}\nب';
      expect(renderTemplate(t, {kVarGroup: ''}), 'أ\nب');
      expect(renderTemplate(t, {kVarGroup: 'ثالثة'}), 'أ\nالمجموعة:\nثالثة\nب');
    });

    test('the teacher variable is the title with the name', () {
      final values = templateValues(student: _student(), copy: _copy());
      expect(values[kVarTeacher], 'مستر سامي');
      expect(renderTemplate('مع {المدرس}', values), 'مع مستر سامي');
      final f = templateValues(
        student: _student(),
        copy: _copy(honorific: 'ustaza', gender: 'female'),
      );
      expect(f[kVarTeacher], 'أستاذة سامي');
    });
  });

  group('templateValues', () {
    test('fills student, guardian, group, month and money', () {
      final v = templateValues(
        student: _student(parentName: 'سعيد'),
        copy: _copy(),
        groupName: 'ثالثة ثانوي',
        month: '2026-12',
        amount: Money.parse('300.00'),
        remaining: Money.parse('100.50'),
      );
      expect(v[kVarStudent], 'منى سعيد');
      expect(v[kVarGuardian], 'سعيد');
      expect(v[kVarGroup], 'ثالثة ثانوي');
      expect(v[kVarMonth], contains('2026'));
      expect(v[kVarAmount], '300 ج.م');
      expect(v[kVarRemaining], '100.50 ج.م');
    });

    test('absent facts are empty strings, not "null"', () {
      final v = templateValues(student: _student(), copy: _copy());
      expect(v[kVarGuardian], '');
      expect(v[kVarGroup], '');
      expect(v[kVarMonth], '');
      expect(v[kVarAmount], '');
      expect(v[kVarRemaining], '');
    });
  });

  group('wa.me link (Egypt +20)', () {
    test('the guardian phone is normalised into the URL', () {
      final r = whatsAppRecipient(_student(parentPhone: '+20 101 234 5678'))!;
      expect(r.phone, '201012345678');
      expect(r.isGuardian, isTrue);
      final uri = whatsAppUri(r, 'مرحبا بك')!;
      expect(uri.toString(), startsWith('https://wa.me/201012345678?text='));
      expect(Uri.parse(uri.toString()).queryParameters['text'], 'مرحبا بك');
    });

    test('Arabic-Indic digits and a leading 0 are normalised', () {
      final r = whatsAppRecipient(_student(parentPhone: '٠١٠١٢٣٤٥٦٧٨'))!;
      expect(r.phone, '201012345678');
    });

    test('without a valid guardian phone the student phone is used', () {
      final r = whatsAppRecipient(
        _student(parentPhone: '123', phone: '01112345678'),
      )!;
      expect(r.phone, '201112345678');
      expect(r.isGuardian, isFalse);
    });

    test('no valid phone: no recipient and no link', () {
      expect(whatsAppRecipient(_student()), isNull);
      expect(whatsAppRecipient(_student(parentPhone: '12345')), isNull);
      expect(whatsAppRecipient(_student(parentPhone: '0501234567')), isNull);
      expect(kInvalidPhoneAr, isNotEmpty);
    });
  });
}
