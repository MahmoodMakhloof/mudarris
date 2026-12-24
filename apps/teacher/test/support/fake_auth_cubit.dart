import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:mudarris_teacher/features/auth/auth_cubit.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

const fakeUser = StaffUser(id: 'u1', email: 'a@b.test', displayName: 'أحمد');
const fakeTenant = TenantRef(id: 't1', displayName: 'سنتر');

AuthReady readyAs(String role, [List<String> perms = const []]) => AuthReady(
  Claims(userId: 'u1', tenantId: 't1', role: role, perms: perms),
  fakeUser,
  fakeTenant,
);

AuthLocked lockedAs(String role, [List<String> perms = const []]) => AuthLocked(
  Claims(userId: 'u1', tenantId: 't1', role: role, perms: perms),
  fakeUser,
  fakeTenant,
);

/// An [AuthCubit] whose state a test sets directly. Only what the app shell uses
/// is implemented; anything else throws.
class FakeAuthCubit extends Cubit<AuthState> implements AuthCubit {
  FakeAuthCubit(super.initial);

  /// What asking for a new password answers: null, a mail is on its way.
  AuthFailure? resetAnswer;

  int starts = 0;
  int paused = 0;
  int resumed = 0;
  Database? db;

  void set(AuthState s) => emit(s);

  @override
  Future<void> start() async => starts++;

  @override
  void appPaused() => paused++;

  @override
  Future<void> appResumed() async => resumed++;

  @override
  Future<AuthFailure?> requestReset(String email) async => resetAnswer;

  @override
  Database? get database => db;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
