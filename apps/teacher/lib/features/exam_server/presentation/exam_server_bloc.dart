import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../../data/repos/exams_repository.dart';
import '../data/exam_server.dart';
import '../data/lan_address.dart';

/// Where the LAN exam server is, as the control UI sees it.
enum LanPhase { idle, starting, running, error }

class ExamServerState {
  const ExamServerState({
    this.phase = LanPhase.idle,
    this.examId,
    this.sessions = const [],
    this.remaining = Duration.zero,
    this.paused = false,
    this.started = false,
    this.port,
    this.error,
    this.problem,
    this.host,
    this.finishPending = false,
  });

  final LanPhase phase;

  /// The exam the server is serving (null when idle).
  final String? examId;
  final List<StudentSessionInfo> sessions;
  final Duration remaining;
  final bool paused;

  /// The teacher released the exam to the students.
  final bool started;
  final int? port;

  /// An Arabic line for a failed start or end.
  final String? error;

  /// A problem reported while the exam keeps running (Arabic, never the raw
  /// server text).
  final String? problem;

  /// This phone's IPv4 on the hotspot / Wi-Fi (null when none was found).
  final String? host;

  /// The server already stopped but `exam.set_status finished` is not queued
  /// yet: [ExamServerCubit.retryFinish] only re-enqueues that.
  final bool finishPending;

  /// `http://<ip>:<port>`, what a browser student types.
  String? get studentUrl =>
      host == null || port == null ? null : 'http://$host:$port';

  bool get live => phase == LanPhase.running;

  /// Who waits for the teacher's word: at the door, or with another phone.
  List<StudentSessionInfo> get waiting => [
    for (final s in sessions)
      if (s.pendingApproval || s.newDeviceAsked) s,
  ];

  /// How many need the teacher now: whoever is [waiting], and whoever has a hand up and still writes.
  int get asking => sessions
      .where(
        (s) =>
            s.pendingApproval ||
            s.newDeviceAsked ||
            s.handRaised && !s.isSubmitted && !s.isTimedOut && !s.isBlocked,
      )
      .length;
}

/// Drives the LAN exam server from the UI. Owns the server's single-slot
/// callbacks, so one cubit lives for the whole tenant session (the foreground
/// notification listens to it too).
///
/// The exam's own `status` is moved with `exam.set_status`: running when the
/// server starts, finished once it ended (the server never touches it).
class ExamServerCubit extends Cubit<ExamServerState> {
  ExamServerCubit({
    required ExamServer server,
    required ExamsAccess exams,
    Future<String?> Function()? localIp,
  }) : _server = server,
       _exams = exams,
       _localIp = localIp ?? findStudentIp,
       super(const ExamServerState()) {
    _server.onSessionsChanged = (_) => _refresh();
    _server.onError = (_) => _problem();
    syncFromServer();
  }

  final ExamServer _server;
  final ExamsAccess _exams;
  final Future<String?> Function() _localIp;
  String? _host;

  /// Whether the server is serving an exam other than [examId].
  bool liveElsewhere(String examId) =>
      state.live && state.examId != null && state.examId != examId;

  /// Re-reads the server (after navigation back, or a change made elsewhere).
  void syncFromServer() => _refresh();

  void _refresh({String? error}) {
    if (isClosed) return;
    if (state.finishPending) return;
    if (!_server.isRunning) {
      if (state.phase == LanPhase.running) emit(const ExamServerState());
      return;
    }
    if (_host == null) unawaited(_findHost());
    emit(
      ExamServerState(
        host: _host,
        error: error ?? (state.live ? state.error : null),
        phase: LanPhase.running,
        examId: _server.examId,
        sessions: List.of(_server.sessionInfos),
        remaining: _server.remainingTime,
        paused: _server.isPaused,
        started: _server.examStarted,
        port: _server.port,
        problem: state.problem,
      ),
    );
  }

  Future<void> _findHost() async {
    String? ip;
    try {
      ip = await _localIp();
    } on Object {
      ip = null;
    }
    if (isClosed || ip == null || ip == _host) return;
    _host = ip;
    if (state.live) emit(_with(host: ip));
  }

  ExamServerState _with({String? host, String? error, String? problem}) =>
      ExamServerState(
        phase: state.phase,
        examId: state.examId,
        sessions: state.sessions,
        remaining: state.remaining,
        paused: state.paused,
        started: state.started,
        port: state.port,
        host: host ?? state.host,
        error: error ?? state.error,
        problem: problem ?? state.problem,
        finishPending: state.finishPending,
      );

  void _problem() {
    if (isClosed) return;
    emit(
      ExamServerState(
        host: state.host,
        phase: state.phase,
        examId: state.examId,
        sessions: state.sessions,
        remaining: state.remaining,
        paused: state.paused,
        started: state.started,
        port: state.port,
        problem: kServerProblemAr,
      ),
    );
  }

  /// Starts the server for [examId] and moves the exam to `running`. Nothing is
  /// enqueued when the server cannot start; when the status cannot be enqueued
  /// the server is stopped again, so the two never disagree.
  Future<void> start(String examId) async {
    if (state.phase == LanPhase.starting) return;
    emit(const ExamServerState(phase: LanPhase.starting));
    try {
      await _server.start(examId);
    } on ExamServerStartError catch (e) {
      emit(ExamServerState(phase: LanPhase.error, error: e.messageAr));
      return;
    } on Object {
      emit(const ExamServerState(phase: LanPhase.error, error: kStartFailedAr));
      return;
    }
    try {
      await _exams.setStatus(examId, ExamStatus.running);
    } on Object {
      try {
        await _server.stop();
      } on Object {
        // Nothing more to do: the start already failed.
      }
      emit(const ExamServerState(phase: LanPhase.error, error: kStartFailedAr));
      return;
    }
    _refresh();
  }

  /// Whether a killed app left a restorable live snapshot of [examId].
  Future<bool> canResume(String examId) async {
    try {
      return !state.live && await _server.hasRestorableSnapshot(examId);
    } on Object {
      return false;
    }
  }

  void begin() {
    _server.beginExam();
    _refresh();
  }

  void pause() {
    _server.pause();
    _refresh();
  }

  void resume() {
    _server.resume();
    _refresh();
  }

  void extend(int minutes) {
    _server.extendTime(minutes);
    _refresh();
  }

  void broadcast(String text) {
    if (text.trim().isEmpty) return;
    _server.sendMessageToStudents(text);
  }

  void approve(String studentId) {
    _server.approveStudent(studentId);
    _refresh();
  }

  /// The student goes on from another phone, with his answers and his time.
  void allowNewDevice(String studentId) {
    _server.allowNewDevice(studentId);
    _refresh();
  }

  void refuseNewDevice(String studentId) {
    _server.refuseNewDevice(studentId);
    _refresh();
  }

  /// A student who handed in sits again, with other questions.
  void allowReEnter(String studentId) {
    _server.allowReEnterStudent(studentId);
    _refresh();
  }

  void approveAll() {
    _server.approveAllPending();
    _refresh();
  }

  void reject(String studentId) {
    _server.rejectStudent(studentId);
    _refresh();
  }

  void answerHand(String studentId) {
    _server.answerHand(studentId);
    _refresh();
  }

  /// Ends the exam: the server sends every final snapshot and stops, then the
  /// exam moves to `finished`. The order matters: the student routes refuse
  /// anything once the exam row is no longer running or paused.
  Future<void> end() async {
    final examId = state.examId ?? _server.examId;
    if (examId == null) return;
    try {
      await _server.endExam();
    } on Object {
      // The server may still be running: keep the controls and let the
      // teacher try again.
      if (_server.isRunning) {
        _refresh(error: kEndFailedAr);
        if (state.error == null) emit(_with(error: kEndFailedAr));
      } else {
        // It did stop: only the exam row is left to move.
        emit(_pendingFinish(examId));
      }
      return;
    }
    await _finishRow(examId);
  }

  /// Retries only `exam.set_status finished` after the server stopped.
  Future<void> retryFinish() async {
    final examId = state.examId;
    if (!state.finishPending || examId == null) return;
    await _finishRow(examId);
  }

  Future<void> _finishRow(String examId) async {
    try {
      await _exams.setStatus(examId, ExamStatus.finished);
    } on Object {
      emit(_pendingFinish(examId));
      return;
    }
    emit(const ExamServerState());
  }

  ExamServerState _pendingFinish(String examId) => ExamServerState(
    phase: LanPhase.error,
    examId: examId,
    error: kFinishPendingAr,
    finishPending: true,
  );

  /// Blocks one student (their paper is finished as blocked).
  Future<void> block(String studentId) =>
      _control(() => _server.blockStudent(studentId, kBlockReasonAr));

  /// Lets a blocked student continue, or sit again with new questions.
  Future<void> unblock(String studentId, {bool newQuestions = false}) =>
      _control(
        () => _server.unblockStudent(studentId, newQuestions: newQuestions),
      );

  /// Hands in a student's paper on the teacher's behalf.
  Future<void> forceSubmit(String studentId) =>
      _control(() => _server.submitStudent(studentId));

  Future<void> _control(Future<void> Function() action) async {
    try {
      await action();
    } on Object {
      _problem();
      return;
    }
    _refresh();
  }

  @override
  Future<void> close() {
    // Only clear what is still ours.
    _server.onSessionsChanged = null;
    _server.onError = null;
    return super.close();
  }
}

const kServerProblemAr =
    'حصلت مشكلة. الامتحان لسه شغّال، بس راجع موبايلات الطلاب والواي فاي.';
const kStartFailedAr = 'الامتحان مش راضي يفتح. جرّب تاني.';
const kEndFailedAr = 'الامتحان مخلصش ولسه شغّال. جرّب تاني.';
const kFinishPendingAr =
    'الورق كله اتسلّم، بس مقدرناش نسجّل إن الامتحان خلص. دوس «جرّب تاني».';
const kBlockReasonAr = 'المدرس وقّفك عن الامتحان.';
