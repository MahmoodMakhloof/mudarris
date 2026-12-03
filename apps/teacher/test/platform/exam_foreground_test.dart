import 'package:flutter_test/flutter_test.dart';
import 'package:mudarris_teacher/features/exam_server/data/submission_sink.dart';
import 'package:mudarris_teacher/features/exam_server/presentation/exam_server_bloc.dart';
import 'package:mudarris_teacher/platform/exam_foreground.dart';

import '../support/fake_exams.dart';
import '../support/fake_lan.dart';

class FakeBackend implements ForegroundBackend {
  bool running = false;
  bool failing = false;
  final calls = <String>[];

  @override
  Future<bool> get isRunning async => running;

  @override
  Future<void> start(String title, String text) async {
    if (failing) throw StateError('platform');
    calls.add('start|$title|$text');
    running = true;
  }

  @override
  Future<void> update(String title, String text) async {
    if (failing) throw StateError('platform');
    calls.add('update|$title|$text');
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    running = false;
  }
}

void main() {
  late FakeLanServer server;
  late ExamServerCubit cubit;
  late FakeBackend backend;
  late DateTime now;
  late ExamForegroundCoordinator coordinator;

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    now = DateTime(2026, 12, 3, 10);
    server = FakeLanServer();
    cubit = ExamServerCubit(server: server, exams: FakeExamsAccess());
    backend = FakeBackend();
    coordinator = ExamForegroundCoordinator(
      cubit: cubit,
      backend: backend,
      now: () => now,
    )..start();
  });
  tearDown(() async {
    await coordinator.dispose();
    await cubit.close();
  });

  test('nothing runs while the server is idle', () async {
    await settle();
    expect(backend.calls, isEmpty);
  });

  test('the service starts with the clock and the head counts when the server '
      'goes live', () async {
    server
      ..isRunning = true
      ..examId = fakeExamId
      ..examStarted = true
      ..remainingTime = const Duration(minutes: 12, seconds: 5)
      ..sessionInfos = [
        session('a', 'أحمد'),
        session('b', 'منى', status: SnapshotStatus.submitted),
      ];
    cubit.syncFromServer();
    await settle();
    expect(backend.calls, hasLength(1));
    expect(backend.calls.single, startsWith('start|'));
    expect(backend.calls.single, contains('12:05'));
    expect(backend.calls.single, contains('1'));
  });

  test('updates are throttled to one every 4 seconds and skip an unchanged '
      'text', () async {
    server
      ..isRunning = true
      ..examId = fakeExamId
      ..remainingTime = const Duration(minutes: 10);
    cubit.syncFromServer();
    await settle();
    server.remainingTime = const Duration(minutes: 9);
    cubit.syncFromServer();
    await settle();
    expect(backend.calls, hasLength(1));
    now = now.add(const Duration(seconds: 5));
    cubit.syncFromServer();
    await settle();
    expect(backend.calls, hasLength(2));
    expect(backend.calls.last, startsWith('update|'));
    expect(backend.calls.last, contains('09:00'));
    now = now.add(const Duration(seconds: 5));
    cubit.syncFromServer();
    await settle();
    expect(backend.calls, hasLength(2));
  });

  test('a pause shows in the text', () async {
    server
      ..isRunning = true
      ..examId = fakeExamId
      ..examStarted = true
      ..isPaused = true;
    cubit.syncFromServer();
    await settle();
    expect(backend.calls.single, contains('متوقف مؤقتًا'));
  });

  test('the service stops when the server stops', () async {
    server
      ..isRunning = true
      ..examId = fakeExamId;
    cubit.syncFromServer();
    await settle();
    server.isRunning = false;
    cubit.syncFromServer();
    await settle();
    expect(backend.calls.last, 'stop');
    expect(backend.running, isFalse);
  });

  test('a platform failure never reaches the exam', () async {
    backend.failing = true;
    server
      ..isRunning = true
      ..examId = fakeExamId;
    cubit.syncFromServer();
    await settle();
    expect(cubit.state.live, isTrue);
  });
}
