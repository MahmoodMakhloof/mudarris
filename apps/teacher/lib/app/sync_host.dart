import 'dart:async';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../data/repos/attendance_repository.dart';
import '../data/repos/billing_repository.dart';
import '../data/repos/cash_repository.dart';
import '../data/repos/classes_repository.dart';
import '../data/repos/exam_files_repository.dart';
import '../data/repos/exam_results_repository.dart';
import '../data/repos/exams_repository.dart';
import '../data/repos/expenses_repository.dart';
import '../data/repos/follow_up_repository.dart';
import '../data/repos/groups_repository.dart';
import '../data/repos/homework_repository.dart';
import '../data/repos/money_repository.dart';
import '../data/repos/profile_repository.dart';
import '../data/repos/question_bank_repository.dart';
import '../data/repos/registrations_repository.dart';
import '../data/repos/students_repository.dart';
import '../data/sync/outbox.dart';
import '../data/sync/sync_coordinator.dart';
import '../features/auth/auth_cubit.dart';
import '../features/exam_server/data/exam_prep_service.dart';
import '../features/exam_server/data/exam_server.dart';
import '../features/exam_server/presentation/exam_server_bloc.dart';
import '../features/sync/sync_controls.dart';
import '../features/whatsapp/templates_repository.dart';

/// What the UI layer sees of the sync layer: the controls of the current session
/// (null before one exists) and the lifecycle hooks.
abstract class SyncAccess {
  SyncControls? get controls;

  /// The profile of the current session (null before one exists).
  ProfileAccess? get profile;

  /// The groups of the current session (null before one exists).
  GroupsAccess? get groups;

  /// The students of the current session (null before one exists).
  StudentsAccess? get students;

  /// Attendance of the current session (null before one exists).
  AttendanceAccess? get attendance;

  /// Homework of the current session (null before one exists).
  HomeworkAccess? get homework;

  /// What classes were about, and the ones not as the timetable says.
  ClassesAccess? get classes;

  /// Invoices and payment collection of the current session.
  MoneyAccess? get money;

  /// What was taken and given back, by the day it moved.
  CashAccess? get cash;

  /// What was spent (null before a session exists).
  ExpensesAccess? get expenses;

  /// Public sign-ups waiting for the teacher (null before a session exists).
  RegistrationsAccess? get registrations;

  /// The cached plan, status and limits (null before a session exists).
  BillingSummaryAccess? get billingSummary;

  /// Device-local WhatsApp templates (null before a session exists).
  TemplatesAccess? get templates;

  /// Who needs attention and each student's month, read from this phone's data.
  FollowUpAccess? get followUp;

  /// Lessons and the question bank of the current session.
  QuestionBankAccess? get questionBank;

  /// Exams of the current session (null before one exists).
  ExamsAccess? get exams;

  /// Exam results and grading of the current session.
  ExamResultsAccess? get examResults;

  /// Exam question files and images (verified cache); null without a network layer.
  ExamFilesAccess? get examFiles;

  /// The LAN exam control (server + exam status); null without a network layer.
  ExamServerCubit? get examControl;

  /// Prepares an exam for the LAN; null without a network layer.
  ExamPrepService? get examPrep;
  void onPaused();
  void onResumed();
}

/// Everything sync owns for one tenant database.
class SyncSession {
  SyncSession({
    required this.db,
    required this.coordinator,
    required this.controls,
    this.outbox,
    this.profile,
    this.groups,
    this.students,
    this.attendance,
    this.homework,
    this.classes,
    this.money,
    this.cash,
    this.expenses,
    this.registrations,
    this.billingSummary,
    this.templates,
    this.followUp,
    this.questionBank,
    this.exams,
    this.examResults,
    this.examFiles,
    this.examServer,
    this.examPrep,
    this.examControl,
    this.onDispose,
  });

  final Database db;
  final SyncCoordinator coordinator;
  final SyncControls controls;
  final Outbox? outbox;

  /// Reads the feed tables and writes through [outbox]; wired to the coordinator's
  /// status stream so it sees feed pulls.
  final ProfileAccess? profile;

  /// The groups repository of the same database and outbox.
  final GroupsAccess? groups;

  /// The students repository of the same database and outbox.
  final StudentsAccess? students;

  /// The attendance repository of the same database and outbox.
  final AttendanceAccess? attendance;

  /// The homework repository of the same database and outbox.
  final HomeworkAccess? homework;

  /// The classes repository of the same database and outbox.
  final ClassesAccess? classes;

  /// The money repository of the same database and outbox.
  final MoneyAccess? money;

  /// The drawer, read from the same database.
  final CashAccess? cash;

  /// The expenses repository of the same database and outbox.
  final ExpensesAccess? expenses;

  /// The registrations repository of the same database and outbox.
  final RegistrationsAccess? registrations;

  /// The cached billing summary of the same database.
  final BillingSummaryAccess? billingSummary;

  /// The local WhatsApp templates of the same database.
  final TemplatesAccess? templates;

  /// The attention list and month records of the same database.
  final FollowUpAccess? followUp;

  /// The lessons and question bank repository of the same database and outbox.
  final QuestionBankAccess? questionBank;

  /// The exams repository of the same database and outbox.
  final ExamsAccess? exams;

  /// The results repository of the same database and outbox.
  final ExamResultsAccess? examResults;

  /// The exam files repository (verifier and cache) of the same database.
  final ExamFilesAccess? examFiles;

  /// The LAN exam server of this tenant (Task 31 builds the control UI on it).
  final ExamServer? examServer;

  /// Checks and prepares an exam for the LAN (files, images, secret).
  final ExamPrepService? examPrep;

  /// The LAN control cubit (server callbacks + exam status), one per session.
  final ExamServerCubit? examControl;

  /// Extra teardown after the coordinator (the engine's status stream).
  final Future<void> Function()? onDispose;

  Future<void> dispose() async {
    await coordinator.dispose();
    await onDispose?.call();
  }
}

/// Ties the sync session to the auth state: sync runs only while the state is
/// [AuthReady] (docs: not while locked, signed out or expired), restarts on every
/// new [AuthReady], and a different tenant database gets a session of its own.
class SyncHost implements SyncAccess {
  SyncHost({
    required AuthCubit auth,
    required SyncSession Function(Database db) build,
  }) : _auth = auth,
       _build = build {
    _sub = auth.stream.listen(_onAuth);
    _onAuth(auth.state);
  }

  final AuthCubit _auth;
  final SyncSession Function(Database db) _build;
  late final StreamSubscription<AuthState> _sub;

  // `bindReady` listens to this; one feed per session.
  StreamController<bool>? _ready;
  SyncSession? _session;

  @override
  SyncControls? get controls => _session?.controls;

  @override
  ProfileAccess? get profile => _session?.profile;

  @override
  GroupsAccess? get groups => _session?.groups;
  @override
  StudentsAccess? get students => _session?.students;
  @override
  AttendanceAccess? get attendance => _session?.attendance;
  @override
  HomeworkAccess? get homework => _session?.homework;
  @override
  ClassesAccess? get classes => _session?.classes;
  @override
  MoneyAccess? get money => _session?.money;
  @override
  CashAccess? get cash => _session?.cash;
  @override
  ExpensesAccess? get expenses => _session?.expenses;
  @override
  RegistrationsAccess? get registrations => _session?.registrations;
  @override
  BillingSummaryAccess? get billingSummary => _session?.billingSummary;
  @override
  TemplatesAccess? get templates => _session?.templates;
  @override
  FollowUpAccess? get followUp => _session?.followUp;
  @override
  QuestionBankAccess? get questionBank => _session?.questionBank;
  @override
  ExamsAccess? get exams => _session?.exams;
  @override
  ExamResultsAccess? get examResults => _session?.examResults;
  @override
  ExamFilesAccess? get examFiles => _session?.examFiles;
  ExamServer? get examServer => _session?.examServer;
  @override
  ExamServerCubit? get examControl => _session?.examControl;
  @override
  ExamPrepService? get examPrep => _session?.examPrep;

  void _onAuth(AuthState s) {
    if (s is AuthReady) {
      final db = _auth.database;
      if (db == null || !db.isOpen) {
        _drop();
        return;
      }
      var session = _session;
      if (session == null || !identical(session.db, db)) {
        _drop();
        session = _session = _build(db);
        final ready = _ready = StreamController<bool>.broadcast();
        session.coordinator.bindReady(ready.stream);
      }
      _ready!.add(true);
    } else if (s is AuthSignedOut ||
        s is AuthExpired ||
        s is AuthMustChangePassword) {
      // No session: release the coordinator, engine and database handle.
      _drop();
    } else {
      // Locked (same database on unlock), starting, start failed: only pause.
      _ready?.add(false);
    }
  }

  void _drop() {
    final old = _session;
    final ready = _ready;
    _session = null;
    _ready = null;
    if (old == null) return;
    // Stop first (the feed is still open), then release.
    ready?.add(false);
    unawaited(
      old
          .dispose()
          .whenComplete(() => ready?.close())
          .catchError((Object _) {}),
    );
  }

  @override
  void onPaused() => _session?.coordinator.onPaused();

  @override
  void onResumed() {
    final c = _session?.coordinator;
    if (c != null) unawaited(c.onResumed());
  }

  Future<void> dispose() async {
    await _sub.cancel();
    final old = _session;
    final ready = _ready;
    _session = null;
    _ready = null;
    await old?.dispose();
    await ready?.close();
  }
}
