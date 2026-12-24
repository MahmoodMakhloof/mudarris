import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_design/mudarris_design.dart';
import 'package:mudarris_teacher/data/session/pin_lock.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:mudarris_teacher/features/auth/change_password_page.dart';
import 'package:mudarris_teacher/features/auth/forgot_password_page.dart';
import 'package:mudarris_teacher/features/auth/login_page.dart';
import 'package:mudarris_teacher/features/auth/pin_lock_page.dart';
import 'package:mudarris_teacher/features/auth/signup_page.dart';
import 'package:mudarris_teacher/l10n/gen/app_localizations.dart';

import '../../support/pump_app.dart';

class _MockAuth extends MockCubit<AuthState> implements AuthCubit {}

const _user = StaffUser(id: 'u1', email: 'a@b.test', displayName: 'أحمد');
const _tenant = TenantRef(id: 't1', displayName: 'سنتر');
const _claims = Claims(userId: 'u1', tenantId: 't1', role: 'owner', perms: []);

Widget _app(AuthCubit cubit, Widget child) => MaterialApp(
  locale: const Locale('ar'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: MdTheme.light(),
  home: BlocProvider<AuthCubit>.value(value: cubit, child: child),
);

void main() {
  late _MockAuth cubit;

  setUp(() {
    cubit = _MockAuth();
    when(() => cubit.state).thenReturn(const AuthSignedOut());
  });

  Future<void> fillLogin(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).at(0), 'a@b.test');
    await tester.enterText(find.byType(TextField).at(1), 'secret-1');
    await tester.tap(find.text('دخول'));
    await tester.pumpAndSettle();
  }

  testWidgets('login shows the Arabic message for the code, never the server '
      'text', (tester) async {
    when(
      () => cubit.login(any(), any()),
    ).thenAnswer((_) async => const AuthFailure.api('invalid_credentials'));
    await tester.pumpWidget(_app(cubit, const LoginPage()));
    await fillLogin(tester);
    expect(find.text(errorMessageAr('invalid_credentials')), findsOneWidget);
    expect(find.textContaining('Invalid'), findsNothing);
    verify(() => cubit.login('a@b.test', 'secret-1')).called(1);
  });

  testWidgets('the form scrolls under the band behind the clock, not over it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 420);
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(cubit, const SignupPage()));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(MdLogo)).dy, lessThan(0));
    expect(
      tester.getRect(find.byKey(const Key('statusBarBand'))),
      const Rect.fromLTRB(0, 0, 360, 24),
    );
  });

  testWidgets('login refused for another user names that user', (tester) async {
    when(
      () => cubit.login(any(), any()),
    ).thenAnswer((_) async => const AuthFailure.otherUserPending('المالك'));
    await tester.pumpWidget(_app(cubit, const LoginPage()));
    await fillLogin(tester);
    expect(
      find.text(
        'فيه عمليات لسه ماتبعتتش من حساب المالك. ادخل بنفس الحساب الأول.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('login validates before calling the cubit', (tester) async {
    await tester.pumpWidget(_app(cubit, const LoginPage()));
    await tester.tap(find.text('دخول'));
    await tester.pumpAndSettle();
    expect(find.text('الخانة دي مطلوبة.'), findsNWidgets(2));
    verifyNever(() => cubit.login(any(), any()));
  });

  testWidgets('an expired session is explained on the login page', (
    tester,
  ) async {
    when(() => cubit.state).thenReturn(const AuthExpired('token_reused'));
    await tester.pumpWidget(_app(cubit, const LoginPage()));
    expect(find.text('خرجت من حسابك. سجّل الدخول تاني.'), findsOneWidget);
  });

  testWidgets('forgot-password posts and shows the fixed message', (
    tester,
  ) async {
    when(() => cubit.requestReset(any())).thenAnswer((_) async => null);
    await tester.pumpWidget(_app(cubit, const ForgotPasswordPage()));
    await tester.enterText(find.byType(TextField), 'who@b.test');
    await tester.tap(find.text('ابعت'));
    await tester.pumpAndSettle();
    verify(() => cubit.requestReset('who@b.test')).called(1);
    expect(
      find.text('لو الإيميل متسجّل عندنا، هيوصلك رابط تغيير كلمة السر.'),
      findsOneWidget,
    );
  });

  testWidgets('no mail can be sent: nobody waits for one, he is led to help', (
    tester,
  ) async {
    when(
      () => cubit.requestReset(any()),
    ).thenAnswer((_) async => const AuthFailure.mailOff());
    final launched = <Uri>[];
    await tester.pumpWidget(
      _app(
        cubit,
        ForgotPasswordPage(
          launch: (uri) async {
            launched.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'who@b.test');
    await tester.tap(find.text('ابعت'));
    await tester.pumpAndSettle();
    expect(find.textContaining('هيوصلك'), findsNothing);
    expect(find.byKey(const Key('resetByHand')), findsOneWidget);
    await tester.tap(find.byKey(const Key('contactButton')));
    expect(launched, [Uri.parse('https://mudarris.online/contact')]);
  });

  testWidgets('change-password checks the confirmation', (tester) async {
    tallScreen(tester);
    when(
      () => cubit.state,
    ).thenReturn(const AuthMustChangePassword(_user, _tenant));
    await tester.pumpWidget(_app(cubit, const ChangePasswordPage()));
    expect(find.text('لازم تغيّر كلمة السر المؤقتة الأول.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'old-pass-1');
    await tester.enterText(find.byType(TextField).at(1), 'new-pass-1');
    await tester.enterText(find.byType(TextField).at(2), 'new-pass-2');
    await tester.tap(find.text('حفظ كلمة السر'));
    await tester.pumpAndSettle();
    expect(find.text('الكلمتين مش زي بعض.'), findsOneWidget);
    verifyNever(
      () => cubit.changePassword(
        current: any(named: 'current'),
        next: any(named: 'next'),
      ),
    );
  });

  testWidgets('change-password shows the wrong_password message', (
    tester,
  ) async {
    when(
      () => cubit.changePassword(
        current: any(named: 'current'),
        next: any(named: 'next'),
      ),
    ).thenAnswer((_) async => const AuthFailure.api('wrong_password'));
    await tester.pumpWidget(_app(cubit, const ChangePasswordPage()));
    await tester.enterText(find.byType(TextField).at(0), 'old-pass-1');
    await tester.enterText(find.byType(TextField).at(1), 'new-pass-1');
    await tester.enterText(find.byType(TextField).at(2), 'new-pass-1');
    await tester.tap(find.text('حفظ كلمة السر'));
    await tester.pumpAndSettle();
    expect(find.text(errorMessageAr('wrong_password')), findsOneWidget);
  });

  testWidgets('PIN field hides the counter, takes Arabic digits and shows '
      'the remaining tries', (tester) async {
    when(
      () => cubit.state,
    ).thenReturn(const AuthLocked(_claims, _user, _tenant));
    when(
      () => cubit.unlock(any()),
    ).thenAnswer((_) async => const PinResult.wrong(4));
    await tester.pumpWidget(_app(cubit, const PinLockPage()));
    await tester.enterText(find.byType(TextField), '١٢٣٤');
    await tester.pump();
    expect(find.text('4/6'), findsNothing);
    expect(find.text('0/6'), findsNothing);
    await tester.tap(find.text('فتح'));
    await tester.pumpAndSettle();
    verify(() => cubit.unlock('1234')).called(1);
    expect(find.text('الرمز غلط. المحاولات اللي فاضلة: 4'), findsOneWidget);
  });

  testWidgets('an unknown pending user falls back to a generic phrase', (
    tester,
  ) async {
    when(
      () => cubit.login(any(), any()),
    ).thenAnswer((_) async => const AuthFailure.otherUserPending(' '));
    await tester.pumpWidget(_app(cubit, const LoginPage()));
    await fillLogin(tester);
    expect(
      find.text(
        'فيه عمليات لسه ماتبعتتش من حساب تاني. ادخل بنفس الحساب الأول.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a second tap while unlocking is ignored', (tester) async {
    when(
      () => cubit.state,
    ).thenReturn(const AuthLocked(_claims, _user, _tenant));
    final gate = Completer<PinResult>();
    when(() => cubit.unlock(any())).thenAnswer((_) => gate.future);
    await tester.pumpWidget(_app(cubit, const PinLockPage()));
    await tester.enterText(find.byType(TextField), '1111');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    verify(() => cubit.unlock('1111')).called(1);
    gate.complete(const PinResult.wrong(4));
    await tester.pumpAndSettle();
  });

  group('P3-SIGNUPTERMS: signup terms checkbox', () {
    Future<void> fillSignup(WidgetTester tester) async {
      await tester.enterText(find.byType(TextField).at(0), 'أ. سارة');
      await tester.enterText(find.byType(TextField).at(1), 'a@b.test');
      await tester.enterText(find.byType(TextField).at(2), 'signup-pass-1');
    }

    testWidgets(
      'submit is disabled until the box is checked, then sends acceptTerms',
      (tester) async {
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        when(
          () => cubit.signup(
            email: any(named: 'email'),
            password: any(named: 'password'),
            displayName: any(named: 'displayName'),
            teacherName: any(named: 'teacherName'),
            acceptTerms: any(named: 'acceptTerms'),
          ),
        ).thenAnswer((_) async => null);
        await tester.pumpWidget(_app(cubit, const SignupPage()));
        await fillSignup(tester);
        MdButton submit() =>
            tester.widget<MdButton>(find.byKey(const Key('signupSubmit')));
        expect(submit().onPressed, isNull);
        await tester.tap(
          find.byKey(const Key('signupSubmit')),
          warnIfMissed: false,
        );
        await tester.pump();
        verifyNever(
          () => cubit.signup(
            email: any(named: 'email'),
            password: any(named: 'password'),
            displayName: any(named: 'displayName'),
            teacherName: any(named: 'teacherName'),
            acceptTerms: any(named: 'acceptTerms'),
          ),
        );

        await tester.tap(find.byKey(const Key('acceptTerms')));
        await tester.pump();
        expect(submit().onPressed, isNotNull);
        await tester.tap(find.byKey(const Key('signupSubmit')));
        await tester.pumpAndSettle();
        verify(
          () => cubit.signup(
            email: 'a@b.test',
            password: 'signup-pass-1',
            // One name: it is the teacher's own account.
            displayName: 'أ. سارة',
            teacherName: 'أ. سارة',
            acceptTerms: true,
          ),
        ).called(1);
      },
    );

    testWidgets(
      'his own number is optional: a wrong one stops the form, a right one is sent the way it is stored',
      (tester) async {
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        when(
          () => cubit.signup(
            email: any(named: 'email'),
            password: any(named: 'password'),
            displayName: any(named: 'displayName'),
            teacherName: any(named: 'teacherName'),
            acceptTerms: any(named: 'acceptTerms'),
            phone: any(named: 'phone'),
          ),
        ).thenAnswer((_) async => null);
        await tester.pumpWidget(_app(cubit, const SignupPage()));
        await fillSignup(tester);
        await tester.tap(find.byKey(const Key('acceptTerms')));
        final field = find.descendant(
          of: find.byKey(const Key('signupPhone')),
          matching: find.byType(TextField),
        );
        await tester.enterText(field, '0101234');
        await tester.pump();
        await tester.tap(find.byKey(const Key('signupSubmit')));
        await tester.pumpAndSettle();
        expect(find.text('ده مش رقم موبايل مصري.'), findsOneWidget);

        await tester.enterText(field, '٠١٠١٢٣٤٥٦٧٨');
        await tester.tap(find.byKey(const Key('signupSubmit')));
        await tester.pumpAndSettle();
        verify(
          () => cubit.signup(
            email: 'a@b.test',
            password: 'signup-pass-1',
            displayName: 'أ. سارة',
            teacherName: 'أ. سارة',
            acceptTerms: true,
            phone: '01012345678',
          ),
        ).called(1);
      },
    );

    testWidgets('the terms and privacy links open the legal pages', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final seen = <Uri>[];
      await tester.pumpWidget(
        _app(
          cubit,
          SignupPage(
            launch: (u) async {
              seen.add(u);
              return true;
            },
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('termsLink')));
      await tester.tap(find.byKey(const Key('privacyLink')));
      expect(seen.map((u) => u.toString()), [
        'https://mudarris.online/terms',
        'https://mudarris.online/privacy',
      ]);
    });

    testWidgets(
      'the empty teacher name field says the title is not part of it',
      (tester) async {
        tester.view.physicalSize = const Size(800, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_app(cubit, const SignupPage()));
        await tester.pump();
        expect(find.text('الاسم بس، من غير لقب'), findsOneWidget);
      },
    );
  });
}
