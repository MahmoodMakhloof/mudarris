import 'dart:async';

import 'package:mudarris_teacher/app/sync_host.dart';
import 'package:mudarris_teacher/data/repos/attendance_repository.dart';
import 'package:mudarris_teacher/data/repos/billing_repository.dart';
import 'package:mudarris_teacher/data/repos/cash_repository.dart';
import 'package:mudarris_teacher/data/repos/classes_repository.dart';
import 'package:mudarris_teacher/data/repos/exam_files_repository.dart';
import 'package:mudarris_teacher/data/repos/exam_results_repository.dart';
import 'package:mudarris_teacher/data/repos/exams_repository.dart';
import 'package:mudarris_teacher/data/repos/expenses_repository.dart';
import 'package:mudarris_teacher/data/repos/follow_up_repository.dart';
import 'package:mudarris_teacher/data/repos/groups_repository.dart';
import 'package:mudarris_teacher/data/repos/homework_repository.dart';
import 'package:mudarris_teacher/data/repos/money_repository.dart';
import 'package:mudarris_teacher/data/repos/profile_repository.dart';
import 'package:mudarris_teacher/data/repos/question_bank_repository.dart';
import 'package:mudarris_teacher/data/repos/registrations_repository.dart';
import 'package:mudarris_teacher/data/repos/students_repository.dart';
import 'package:mudarris_teacher/data/sync/sync_engine.dart';
import 'package:mudarris_teacher/features/exam_server/data/exam_prep_service.dart';
import 'package:mudarris_teacher/features/exam_server/presentation/exam_server_bloc.dart';
import 'package:mudarris_teacher/features/shell/recovery_notice.dart';
import 'package:mudarris_teacher/features/sync/sync_controls.dart';
import 'package:mudarris_teacher/features/whatsapp/templates_repository.dart';

SyncStatus status({
  int pending = 0,
  bool sending = false,
  int rejectedUnacknowledged = 0,
  Map<String, int> quarantinedByType = const {},
  bool blockedPermanent = false,
  int? blockedCode,
  int stuckPhotos = 0,
  bool updateRequired = false,
  String? pullError,
}) => SyncStatus(
  pending: pending,
  sending: sending,
  lastError: null,
  rejectedUnacknowledged: rejectedUnacknowledged,
  quarantined: quarantinedByType.values.fold(0, (a, b) => a + b),
  quarantinedByType: quarantinedByType,
  blockedPermanent: blockedPermanent,
  blockedCode: blockedCode,
  stuckPhotos: stuckPhotos,
  updateRequired: updateRequired,
  pullError: pullError,
);

class FakeSyncControls implements SyncControls {
  FakeSyncControls(this.snap);

  SyncSnapshot snap;
  final calls = <String>[];
  final changes = StreamController<SyncStatus>.broadcast();

  @override
  Stream<SyncStatus> watch() async* {
    yield snap.status;
    yield* changes.stream;
  }

  bool failSnapshot = false;

  @override
  Future<SyncSnapshot> snapshot() async {
    if (failSnapshot) throw StateError('database_closed');
    return snap;
  }

  @override
  Future<void> retryQuarantined(String commandId) async {
    calls.add('retry:$commandId');
    // Like the real thing, the command leaves quarantine.
    snap = SyncSnapshot(
      status: snap.status,
      pending: snap.pending,
      quarantined: [
        for (final q in snap.quarantined)
          if (q.commandId != commandId) q,
      ],
      log: snap.log,
      lastPullAt: snap.lastPullAt,
    );
    changes.add(snap.status);
  }

  @override
  Future<void> acknowledge(String commandId) async {
    calls.add('ack:$commandId');
    snap = SyncSnapshot(
      status: snap.status,
      pending: snap.pending,
      quarantined: snap.quarantined,
      log: [
        for (final l in snap.log)
          if (l.commandId != commandId) l,
      ],
      lastPullAt: snap.lastPullAt,
    );
    changes.add(snap.status);
  }

  @override
  Future<void> syncNow() async => calls.add('syncNow');
}

class FakeSyncAccess implements SyncAccess {
  FakeSyncAccess([this.controls]);

  @override
  SyncControls? controls;
  @override
  ProfileAccess? profile;
  @override
  GroupsAccess? groups;
  @override
  StudentsAccess? students;
  @override
  AttendanceAccess? attendance;
  @override
  HomeworkAccess? homework;
  @override
  ClassesAccess? classes;
  @override
  MoneyAccess? money;
  @override
  CashAccess? cash;
  @override
  ExpensesAccess? expenses;
  @override
  RegistrationsAccess? registrations;
  @override
  BillingSummaryAccess? billingSummary;
  @override
  TemplatesAccess? templates;
  @override
  FollowUpAccess? followUp;
  @override
  QuestionBankAccess? questionBank;
  @override
  ExamsAccess? exams;
  @override
  ExamResultsAccess? examResults;
  @override
  ExamFilesAccess? examFiles;
  @override
  ExamServerCubit? examControl;
  @override
  ExamPrepService? examPrep;
  int paused = 0;
  int resumed = 0;

  @override
  void onPaused() => paused++;

  @override
  void onResumed() => resumed++;
}

class FakeRecoveryStore implements RecoveryNoticeSource {
  FakeRecoveryStore(this.notice);

  RecoveryNotice? notice;
  int dismissed = 0;

  @override
  Future<RecoveryNotice?> read() async => notice;

  @override
  Future<void> dismiss() async {
    dismissed++;
    notice = null;
  }
}
