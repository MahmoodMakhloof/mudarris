import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/features/settings/settings_widgets.dart';

/// A form longer than the phone: what is wrong is at its top, the save button at
/// its end.
class _LongForm extends StatefulWidget {
  const _LongForm({required this.ofAChoice});

  final bool ofAChoice;

  @override
  State<_LongForm> createState() => _LongFormState();
}

class _LongFormState extends State<_LongForm> {
  bool wrong = false;

  @override
  Widget build(BuildContext context) => FormList(
    children: [
      const SizedBox(height: 40),
      if (widget.ofAChoice)
        Column(
          key: const Key('field'),
          children: [
            const Text('الصف'),
            if (wrong) const FieldError('اختار الصف'),
          ],
        )
      else
        MdTextField(
          key: const Key('field'),
          label: 'الاسم',
          controller: TextEditingController(),
          error: wrong ? 'اكتب الاسم' : null,
        ),
      const SizedBox(height: 1500),
      MdButton(
        key: const Key('save'),
        label: 'حفظ',
        onPressed: () {
          setState(() => wrong = true);
          showFirstError(context);
        },
      ),
    ],
  );
}

void main() {
  for (final ofAChoice in [false, true]) {
    testWidgets(
      'the save brings what is wrong into view (${ofAChoice ? 'a choice' : 'a box'})',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: MdTheme.light(),
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(body: _LongForm(ofAChoice: ofAChoice)),
            ),
          ),
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('save')),
          400,
          // A text box scrolls too: the form is the first one.
          scrollable: find.byType(Scrollable).first,
        );
        final field = find.byKey(const Key('field'));
        expect(tester.getRect(field).bottom, lessThan(0));
        await tester.tap(find.byKey(const Key('save')));
        await tester.pumpAndSettle();
        expect(tester.getRect(field).top, greaterThanOrEqualTo(0));
        expect(tester.getRect(field).bottom, lessThan(600));
      },
    );
  }
}
