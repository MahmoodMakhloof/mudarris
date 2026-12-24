import 'package:mudarris_teacher/features/exam_server/data/exam_prep_service.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_server.dart';
import 'package:mudarris_teacher/features/exam_server/data/submission_sink.dart';

StudentSessionInfo session(
  String id,
  String name, {
  bool pending = false,
  bool hand = false,
  bool away = false,
  bool otherPhone = false,
  SnapshotStatus status = SnapshotStatus.inProgress,
}) => StudentSessionInfo(
  studentId: id,
  studentName: name,
  status: status,
  isHeartbeatLost: false,
  answeredCount: 3,
  totalQuestions: 10,
  tabSwitchCount: 0,
  lastHeartbeat: DateTime(2026, 12, 3),
  extraMinutes: 0,
  finishedAt: null,
  clientKind: 'browser',
  pendingApproval: pending,
  isAway: away,
  handRaised: hand,
  handNote: hand ? 'عندي سؤال' : null,
  allowNewDevice: false,
  newDeviceAsked: otherPhone,
  attempt: 1,
);

/// An [ExamServer] that records the control calls; no sockets.
class FakeLanServer implements ExamServer {
  @override
  bool isRunning = false;
  @override
  bool isPaused = false;
  @override
  bool examStarted = false;
  @override
  String? examId;
  @override
  int? get port => isRunning ? 8080 : null;
  @override
  Duration remainingTime = const Duration(minutes: 45);
  @override
  List<StudentSessionInfo> sessionInfos = [];
  @override
  void Function(List<StudentSessionInfo>)? onSessionsChanged;
  @override
  void Function(String message)? onError;
  @override
  void Function()? onExamEnded;

  final calls = <String>[];
  Object? startError;
  Object? endError;
  Object? stopError;
  bool restorable = false;

  /// The server stays up when [endError] is thrown (like a failed end).
  bool endStopsOnError = false;

  @override
  Future<bool> hasRestorableSnapshot(String id) async => restorable;

  @override
  void allowNewDevice(String studentId) => calls.add('newDevice:$studentId');

  @override
  void refuseNewDevice(String studentId) =>
      calls.add('refuseDevice:$studentId');

  @override
  void allowReEnterStudent(String studentId) => calls.add('reenter:$studentId');

  @override
  Future<void> blockStudent(String studentId, String reason) async =>
      calls.add('block:$studentId');

  @override
  Future<void> unblockStudent(
    String studentId, {
    bool newQuestions = false,
  }) async => calls.add('unblock:$studentId:$newQuestions');

  @override
  Future<void> submitStudent(String studentId) async =>
      calls.add('submit:$studentId');

  @override
  Future<void> start(String id) async {
    calls.add('start:$id');
    if (startError != null) throw startError!;
    isRunning = true;
    examId = id;
  }

  @override
  void beginExam() {
    calls.add('begin');
    examStarted = true;
  }

  @override
  void pause() {
    calls.add('pause');
    isPaused = true;
  }

  @override
  void resume() {
    calls.add('resume');
    isPaused = false;
  }

  @override
  void extendTime(int minutes) {
    calls.add('extend:$minutes');
    remainingTime += Duration(minutes: minutes);
  }

  @override
  void sendMessageToStudents(String text, {String? studentId}) =>
      calls.add('message:$text');

  @override
  void approveStudent(String studentId) {
    calls.add('approve:$studentId');
    sessionInfos = [
      for (final s in sessionInfos)
        if (s.studentId == studentId)
          session(s.studentId, s.studentName)
        else
          s,
    ];
    onSessionsChanged?.call(sessionInfos);
  }

  @override
  int approveAllPending() {
    calls.add('approveAll');
    return 0;
  }

  @override
  void rejectStudent(String studentId) => calls.add('reject:$studentId');

  @override
  void answerHand(String studentId) => calls.add('hand:$studentId');

  @override
  Future<void> endExam() async {
    calls.add('end');
    if (endError != null) {
      if (endStopsOnError) isRunning = false;
      throw endError!;
    }
    onExamEnded?.call();
    isRunning = false;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    if (stopError != null) throw stopError!;
    isRunning = false;
  }

  /// Pushes a sessions update like the real server's maintenance tick.
  void emit(List<StudentSessionInfo> s) {
    sessionInfos = s;
    onSessionsChanged?.call(s);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakePrep implements ExamPrepService {
  FakePrep(this.current);

  PrepStatus current;
  PrepReport? onPrepare;
  final prepared = <String>[];

  @override
  Future<PrepStatus> status(String examId) async => current;

  @override
  Future<PrepReport> prepare(String examId) async {
    prepared.add(examId);
    final r = onPrepare ?? PrepReport(status: current);
    current = r.status;
    return r;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
