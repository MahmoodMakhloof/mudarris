import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mudarris_api/mudarris_api.dart';

import '../../../data/repos/exams_repository.dart';
import '../data/exam_server.dart';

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

  bool get live => phase == LanPhase.running;
  List<StudentSessionInfo> get waiting => [
    for (final s in sessions)
      if (s.pendingApproval) s,
  ];
}

/// Drives the LAN exam server from the UI. Owns the server's single-slot
/// callbacks, so one cubit lives for the whole tenant session (the foreground
/// notification listens to it too).
///
/// The exam's own `status` is moved with `exam.set_status`: running when the
/// server starts, finished once it ended (the server never touches it).
class ExamServerCubit extends Cubit<ExamServerState> {
  ExamServerCubit({required ExamServer server, required ExamsAccess exams})
    : _server = server,
      _exams = exams,
      super(const ExamServerState()) {
    _server.onSessionsChanged = (_) => _refresh();
    _server.onError = (_) => _problem();
    syncFromServer();
  }

  final ExamServer _server;
  final ExamsAccess _exams;

  /// Whether the server is serving an exam other than [examId].
  bool liveElsewhere(String examId) =>
      state.live && state.examId != null && state.examId != examId;

  /// Re-reads the server (after navigation back, or a change made elsewhere).
  void syncFromServer() => _refresh();

  void _refresh() {
    if (isClosed) return;
    if (!_server.isRunning) {
      if (state.phase == LanPhase.running) emit(const ExamServerState());
      return;
    }
    emit(
      ExamServerState(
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

  void _problem() {
    if (isClosed) return;
    emit(
      ExamServerState(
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
      await _server.stop();
      emit(const ExamServerState(phase: LanPhase.error, error: kStartFailedAr));
      return;
    }
    _refresh();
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
      emit(const ExamServerState(phase: LanPhase.error, error: kEndFailedAr));
      return;
    }
    try {
      await _exams.setStatus(examId, ExamStatus.finished);
    } on Object {
      emit(const ExamServerState(phase: LanPhase.error, error: kEndFailedAr));
      return;
    }
    emit(const ExamServerState());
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
    'حصلت مشكلة في السيرفر. الامتحان لسه شغّال، بس راجع الأجهزة والاتصال.';
const kStartFailedAr = 'تعذّر تشغيل سيرفر الامتحان. جرّب مرة أخرى.';
const kEndFailedAr = 'تعذّر إنهاء الامتحان. جرّب مرة أخرى.';
