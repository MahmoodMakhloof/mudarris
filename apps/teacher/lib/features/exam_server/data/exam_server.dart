import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show ByteData, BytesBuilder, Uint8List;

import 'package:flutter/foundation.dart';
import 'package:mudarris_api/mudarris_api.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../../core/teacher_copy.dart';
import '../../../data/db/tables.dart';
import '../../../data/repos/exam_files_repository.dart';
import '../../../data/sync/outbox.dart';
import 'exam_beacon.dart';
import 'exam_live_store.dart';
import 'exam_server_content.dart';
import 'exam_server_pages.dart';
import 'exam_server_strings.dart';
import 'lan_auth.dart';
import 'lan_secret_store.dart';
import 'submission_sink.dart';

export 'exam_server_pages.dart' show ExamBrand;

part 'exam_server_admin_routes.dart';
part 'exam_server_auth_routes.dart';
part 'exam_server_photos_routes.dart';
part 'exam_server_student_routes.dart';

/// Why [ExamServer.start] refused. [messageAr] is the line for the teacher.
enum ExamStartProblem {
  alreadyRunning,
  examNotFound,
  paperExam,
  noQuestions,
  filesMissing,
  secretMissing,
  noPort,
}

class ExamServerStartError implements Exception {
  const ExamServerStartError(this.problem, this.messageAr, [this.cause]);

  final ExamStartProblem problem;
  final String messageAr;
  final Object? cause;

  @override
  String toString() => 'ExamServerStartError($problem)';
}

// ---------------------------------------------------------------------------
// Notices and session info (consumed by the control UI, Task 31)
// ---------------------------------------------------------------------------

/// A student left the exam page or the app, or came back.
class ExamPresenceNotice {
  const ExamPresenceNotice({
    required this.examId,
    required this.studentId,
    required this.studentName,
    required this.away,
    required this.leftCount,
  });

  final String examId;
  final String studentId;
  final String studentName;
  final bool away;
  final int leftCount;
}

/// A student submitted (not a teacher force-submit or a time-up).
class ExamSubmissionNotice {
  const ExamSubmissionNotice({
    required this.examId,
    required this.examTitle,
    required this.studentName,
    required this.submittedCount,
    required this.totalCount,
  });

  final String examId;
  final String examTitle;
  final String studentName;
  final int submittedCount;
  final int totalCount;
}

/// One student as the control screen shows them.
class StudentSessionInfo {
  const StudentSessionInfo({
    required this.studentId,
    required this.studentName,
    required this.status,
    required this.isHeartbeatLost,
    required this.answeredCount,
    required this.totalQuestions,
    required this.tabSwitchCount,
    required this.lastHeartbeat,
    required this.extraMinutes,
    required this.finishedAt,
    required this.clientKind,
    required this.pendingApproval,
    required this.isAway,
    required this.handRaised,
    required this.handNote,
    required this.allowNewDevice,
    required this.attempt,
    this.newDeviceAsked = false,
  });

  final String studentId;
  final String studentName;
  final SnapshotStatus status;
  final bool isHeartbeatLost;
  final int answeredCount;
  final int totalQuestions;
  final int tabSwitchCount;
  final DateTime lastHeartbeat;
  final int extraMinutes;
  final DateTime? finishedAt;

  /// `kiosk` (the Family app) or `browser`.
  final String clientKind;
  final bool pendingApproval;
  final bool isAway;
  final bool handRaised;
  final String? handNote;
  final bool allowNewDevice;
  final int attempt;

  /// Somebody signed in as this student from another phone and was turned away.
  final bool newDeviceAsked;

  bool get isSubmitted => status == SnapshotStatus.submitted;
  bool get isBlocked => status == SnapshotStatus.blocked;
  bool get isTimedOut => status == SnapshotStatus.timedOut;
}

// ---------------------------------------------------------------------------
// Sliding-window limiter (login failures and challenge requests)
// ---------------------------------------------------------------------------

/// At most [limit] events per [window] per key. In memory, bounded.
class _Window {
  _Window(this.limit, this.window, this._now);

  final int limit;
  final Duration window;
  final DateTime Function() _now;
  static const maxKeys = 4096;
  final Map<String, List<DateTime>> _events = {};

  List<DateTime> _live(String key) {
    final cutoff = _now().subtract(window);
    final list = _events[key];
    if (list == null) return const [];
    list.removeWhere((t) => !t.isAfter(cutoff));
    if (list.isEmpty) _events.remove(key);
    return list;
  }

  /// How long [key] still has to wait, or null when it is under the limit.
  Duration? blockedFor(String key) {
    final list = _live(key);
    if (list.length < limit) return null;
    final until = list.first.add(window);
    final left = until.difference(_now());
    return left > Duration.zero ? left : null;
  }

  void add(String key) {
    if (_events.length >= maxKeys && !_events.containsKey(key)) {
      _events.remove(_events.keys.first);
    }
    _events.putIfAbsent(key, () => []).add(_now());
  }

  void clear(String key) => _events.remove(key);
}

// ---------------------------------------------------------------------------
// Session
// ---------------------------------------------------------------------------

class LanSession {
  LanSession({
    required this.studentId,
    required this.studentName,
    required this.token,
    required this.ip,
    required this.attempt,
    required this.set,
    required this.startedAt,
    required this.lastHeartbeat,
    required this.clientKind,
    this.deviceId,
  });

  final String studentId;
  final String studentName;

  /// Rotated when the teacher lets the student continue on a new device.
  String token;
  String ip;
  String? deviceId;
  int attempt;
  QuestionSet set;

  /// The questions shown, in order: the set, then the bonus ones.
  List<String> get shownIds => [...set.questionIds, ...set.bonusIds];

  /// Selected option as the student sees it (the displayed position).
  final Map<String, int?> answers = {};
  final Map<String, String> text = {};
  final Map<String, List<String>> photos = {};
  final Map<String, DateTime> answeredAt = {};

  SnapshotStatus status = SnapshotStatus.inProgress;
  final List<TabEvent> tabSwitches = [];
  int get tabSwitchCount =>
      tabSwitches.where((t) => t.event == 'hidden').length;
  int screenshotAttempts = 0;
  bool isAway = false;
  DateTime lastHeartbeat;
  DateTime startedAt;
  DateTime? finishedAt;
  DateTime? timedOutAt;
  String? blockedReason;
  int extraMinutes = 0;
  bool forceSubmitted = false;
  bool lateMergeDone = false;
  bool allowNewDevice = false;
  bool newDeviceAsked = false;

  /// `kiosk` or `browser`.
  String clientKind;
  bool pendingApproval = false;
  DateTime? handRaisedAt;
  String? handNote;
  bool handAnswered = false;
  bool lostAnnounced = false;

  /// Answers changed since the last in_progress snapshot was made.
  bool dirty = false;

  bool get isSubmitted => status == SnapshotStatus.submitted;
  bool get isBlocked => status == SnapshotStatus.blocked;
  bool get isTimedOut => status == SnapshotStatus.timedOut;
  bool get isFinished => status != SnapshotStatus.inProgress;
  bool isSilentAt(DateTime now) => now.difference(lastHeartbeat).inSeconds > 15;

  /// Who handed in may close the page: that is not a lost connection.
  bool isLostAt(DateTime now) => !isFinished && isSilentAt(now);

  int get answeredCount => {
    for (final e in answers.entries)
      if (e.value != null) e.key,
    for (final e in text.entries)
      if (e.value.trim().isNotEmpty) e.key,
    for (final e in photos.entries)
      if (e.value.isNotEmpty) e.key,
  }.length;

  Map<String, dynamic> toJson() => {
    'studentName': studentName,
    'token': token,
    'ip': ip,
    'deviceId': deviceId,
    'attempt': attempt,
    'answers': answers,
    'text': text,
    'photos': photos,
    'answeredAt': {
      for (final e in answeredAt.entries)
        e.key: e.value.toUtc().toIso8601String(),
    },
    'status': status.wire,
    'tabSwitches': [
      for (final t in tabSwitches)
        {'ts': t.ts.toUtc().toIso8601String(), 'event': t.event},
    ],
    'screenshotAttempts': screenshotAttempts,
    'startedAt': startedAt.toUtc().toIso8601String(),
    'finishedAt': finishedAt?.toUtc().toIso8601String(),
    'blockedReason': blockedReason,
    'extraMinutes': extraMinutes,
    'forceSubmitted': forceSubmitted,
    'clientKind': clientKind,
    'pendingApproval': pendingApproval,
    'allowNewDevice': allowNewDevice,
    if (handRaisedAt != null)
      'handRaisedAt': handRaisedAt!.toUtc().toIso8601String(),
    if (handNote != null) 'handNote': handNote,
  };
}

// ---------------------------------------------------------------------------
// The server
// ---------------------------------------------------------------------------

/// The teacher's LAN exam server (docs/LAN_EXAM_PROTOCOL.md). Serves one exam
/// from the files already on the device ([ExamFilesAccess.readLocal], never the
/// network), logs students in with the per-tenant secret ([LanAuth]) and turns
/// their work into `exam_result.submit` snapshots through [SubmissionSink].
///
/// Route groups live in `exam_server_{auth,student,admin,photos}_routes.dart`.
class ExamServer {
  ExamServer({
    required Database db,
    required Outbox outbox,
    required ExamFilesAccess files,
    required LanSecretStore Function(String tenantId) secretStore,
    required Future<String> Function(String path) loadAsset,
    required Future<ByteData> Function(String path) loadBytes,
    SubmissionSink? sink,
    ExamLiveStore? liveStore,
    ExamBeacon? beacon,
    this.ports = const [
      8080,
      8081,
      8082,
      8083,
      8084,
      8085,
      8086,
      8087,
      8088,
      8089,
      8090,
    ],
    InternetAddress? bindAddress,
    DateTime Function()? now,
    this.endExamGrace = const Duration(seconds: 6),
    this.tickInterval = const Duration(seconds: 1),
    this.maintenanceInterval = const Duration(seconds: 2),
    this.snapshotInterval = const Duration(seconds: 5),
    Random? random,
  }) : _db = db,
       _files = files,
       _secretStore = secretStore,
       _loadAsset = loadAsset,
       _loadBytes = loadBytes,
       _sink = sink ?? SubmissionSink(db: db, outbox: outbox, now: now),
       _live = liveStore ?? ExamLiveStore(db, now: now),
       _beacon = beacon ?? ExamBeacon(),
       _bind = bindAddress ?? InternetAddress.anyIPv4,
       _clock = now ?? DateTime.now,
       _random = random ?? Random.secure() {
    _failures = _Window(5, const Duration(minutes: 10), _clock);
    _challenges = _Window(10, const Duration(seconds: 10), _clock);
  }

  final Database _db;
  final ExamFilesAccess _files;
  final LanSecretStore Function(String tenantId) _secretStore;
  final Future<String> Function(String path) _loadAsset;
  final Future<ByteData> Function(String path) _loadBytes;
  final SubmissionSink _sink;
  final ExamLiveStore _live;
  final ExamBeacon _beacon;
  final InternetAddress _bind;
  final DateTime Function() _clock;
  final Random _random;

  /// Ports tried in order (docs: 8080, else the next free one up to 8090). Tests
  /// pass `[0]` to take any free port.
  final List<int> ports;

  /// How long [endExam] keeps the server up so pages learn that it ended.
  Duration endExamGrace;
  final Duration tickInterval;
  final Duration maintenanceInterval;
  final Duration snapshotInterval;

  /// A saved live state older than this is another sitting, not a crash.
  static const liveSnapshotMaxAge = Duration(hours: 6);

  /// How long a timed-out student's last answers and final submit are still
  /// taken: they may have been on their way when the clock ran out.
  static const lateAnswerGrace = Duration(seconds: 30);

  static const maxBodyBytes = 64 * 1024;
  static const maxPhotoBodyBytes = 5 * 1024 * 1024;
  static const maxPhotoBytes = 3 * 1024 * 1024;
  static const maxPhotosPerQuestion = 3;
  static const maxTextAnswerLength = 4000;

  late final _Window _failures;
  late final _Window _challenges;

  HttpServer? _server;
  Timer? _tickTimer;
  Timer? _maintenanceTimer;
  Timer? _snapshotTimer;

  String _tenantId = '';
  ExamBrand _brand = const ExamBrand.empty();
  ExamPages? _pages;
  ExamContent? _content;
  LanAuth? _auth;
  String _adminToken = '';
  final Map<String, LanSession> _sessions = {};
  final Set<String> _onPaper = {};
  final Set<String> _rejectedTokens = {};

  /// Students whose last request (to enter, or to move to another phone) was refused.
  final Set<String> _refused = {};
  final Set<WebSocketChannel> _adminChannels = {};
  final List<({int id, String text, String? studentId, DateTime at})>
  _messages = [];
  final Map<String, DateTime> _firstEntryAt = {};
  final List<(DateTime, DateTime?)> _pauses = [];
  final Map<String, int> _photoUploadsInFlight = {};
  final Map<String, String> _persisted = {};

  // clock
  bool _examStarted = false;
  bool _countdownStarted = false;
  bool _isPaused = false;
  bool _reviewMode = false;
  bool _ending = false;
  DateTime? _examStartedAt;
  DateTime? _globalEndTime;
  Duration _remainingBase = Duration.zero;
  DateTime? _clockRunningSince;
  int _timeVersion = 0;

  // callbacks
  void Function(List<StudentSessionInfo>)? onSessionsChanged;
  void Function(ExamSubmissionNotice notice)? onStudentSubmitted;
  void Function(ExamPresenceNotice notice)? onStudentPresenceChanged;

  /// Something in the room needs the teacher: `hand`, `approval` or `lost`.
  void Function(
    String kind,
    String studentId,
    String studentName,
    String? note,
  )?
  onStudentNeedsTeacher;
  void Function(String message)? onError;
  void Function()? onExamEnded;

  // ---- read access --------------------------------------------------------

  bool get isRunning => _server != null;

  /// Whether a killed app left a live snapshot of [examId] that [start] would
  /// restore (same age rule as the restore itself).
  Future<bool> hasRestorableSnapshot(String examId) async {
    final snap = await _live.load(examId);
    if (snap == null) return false;
    final savedAt = DateTime.tryParse(snap.state['savedAt'] as String? ?? '');
    return savedAt != null &&
        _clock().difference(savedAt) <= liveSnapshotMaxAge;
  }

  int? get port => _server?.port;
  String get tenantId => _tenantId;
  String? get examId => _content?.exam.id;
  String get adminToken => _adminToken;
  ExamBrand get brand => _brand;
  bool get isPaused => _isPaused;
  bool get examStarted => _examStarted;
  bool get isReviewMode => _reviewMode;
  Duration get remainingTime => _remainingTime;
  Set<String> get onPaperStudentIds => Set.unmodifiable(_onPaper);

  /// The control screen's view of the room.
  List<StudentSessionInfo> get sessionInfos => [
    for (final s in _sessions.values)
      StudentSessionInfo(
        studentId: s.studentId,
        studentName: s.studentName,
        status: s.status,
        isHeartbeatLost: s.isLostAt(_clock()),
        answeredCount: s.answeredCount,
        totalQuestions: s.set.questionIds.length + s.set.bonusIds.length,
        tabSwitchCount: s.tabSwitchCount,
        lastHeartbeat: s.lastHeartbeat,
        extraMinutes: s.extraMinutes,
        finishedAt: s.finishedAt,
        clientKind: s.clientKind,
        pendingApproval: s.pendingApproval,
        isAway: s.isAway && !s.isFinished,
        handRaised: s.handRaisedAt != null,
        handNote: s.handNote,
        allowNewDevice: s.allowNewDevice,
        attempt: s.attempt,
        newDeviceAsked: s.newDeviceAsked && !s.isFinished,
      ),
  ];

  // ---- clock --------------------------------------------------------------

  Duration get _remainingTime {
    final since = _clockRunningSince;
    if (since == null) return _remainingBase;
    final left = _remainingBase - _clock().difference(since);
    return left.isNegative ? Duration.zero : left;
  }

  set _remainingTime(Duration value) {
    _remainingBase = value.isNegative ? Duration.zero : value;
    if (_clockRunningSince != null) _clockRunningSince = _clock();
  }

  /// Starts or stops the wall clock to match the exam's state.
  void _syncClock() {
    final shouldRun =
        _countdownStarted &&
        !_isPaused &&
        _globalEndTime == null &&
        !_ending &&
        _server != null;
    if (shouldRun && _clockRunningSince == null) {
      _clockRunningSince = _clock();
    } else if (!shouldRun && _clockRunningSince != null) {
      _remainingBase = _remainingTime;
      _clockRunningSince = null;
    }
  }

  int _effectiveRemainingSeconds(LanSession s) {
    final end = _globalEndTime;
    if (end != null) {
      final personalEnd = end.add(Duration(minutes: s.extraMinutes));
      final diff = personalEnd.difference(_clock()).inSeconds;
      return diff > 0 ? diff : 0;
    }
    return _remainingTime.inSeconds + s.extraMinutes * 60;
  }

  int pausedSecondsBetween(DateTime from, DateTime to) {
    var total = 0;
    for (final (start, end) in _pauses) {
      final s = start.isAfter(from) ? start : from;
      final pauseEnd = end ?? _clock();
      final e = pauseEnd.isBefore(to) ? pauseEnd : to;
      if (e.isAfter(s)) total += e.difference(s).inSeconds;
    }
    return total;
  }

  DateTime _effectiveStart(LanSession s) {
    final first = _firstEntryAt[s.studentId] ?? s.startedAt;
    final released = _examStartedAt;
    if (released != null && released.isAfter(first)) return released;
    return first;
  }

  bool _isTimeUpFor(LanSession s) {
    if (s.isTimedOut) return true;
    if (!_reviewMode) return false;
    return s.isFinished || _effectiveRemainingSeconds(s) <= 0;
  }

  bool _inLateGrace(LanSession s) {
    final at = s.timedOutAt;
    return s.isTimedOut &&
        at != null &&
        _clock().isBefore(at.add(lateAnswerGrace));
  }

  // ---- lifecycle ----------------------------------------------------------

  Future<ExamRow?> _readExam(String examId) async {
    final data = await feedData(_db, 'exams', examId);
    return data == null ? null : ExamRow.fromJson({'id': examId, ...data});
  }

  Future<StudentRow?> _readStudent(String id) async {
    final data = await feedData(_db, 'students', id);
    return data == null ? null : StudentRow.fromJson({'id': id, ...data});
  }

  /// The teacher's identity: tenant id (the profile row's id), brand, and the
  /// definite title and gender for the pages' copy. Null without a profile row.
  Future<({String tenantId, ExamBrand brand, String the, bool she})?>
  _readProfile() async {
    final rows = await _db.query('teacher_profiles', limit: 1);
    if (rows.isEmpty) return null;
    final id = rows.first['id']! as String;
    final data = (jsonDecode(rows.first['data']! as String) as Map)
        .cast<String, dynamic>();
    final p = TeacherProfileRow.fromJson({'id': id, ...data});
    final copy = TeacherCopy(p);
    return (
      tenantId: id,
      brand: ExamBrand(
        displayName: p.displayName,
        title: copy.title,
        subject: p.subjects.isEmpty ? '' : p.subjects.first,
      ),
      the: copy.the,
      she: copy.she,
    );
  }

  /// Starts serving [examId]. Throws [ExamServerStartError] when the exam cannot
  /// run: no such exam, a paper exam, files or the LAN secret not on this device.
  Future<void> start(String examId) async {
    if (_server != null) {
      throw const ExamServerStartError(
        ExamStartProblem.alreadyRunning,
        'فيه امتحان شغّال فعلًا.',
      );
    }
    final exam = await _readExam(examId);
    if (exam == null) {
      throw const ExamServerStartError(
        ExamStartProblem.examNotFound,
        'الامتحان ده مش على الموبايل.',
      );
    }
    if (exam.kind == ExamKind.paper) {
      throw const ExamServerStartError(
        ExamStartProblem.paperExam,
        'ده امتحان ورقي. مفيش سيرفر أونلاين ليه.',
      );
    }
    final ExamContent content;
    try {
      content = await ExamContent.load(exam, _files);
    } on ExamFileMissing catch (e) {
      throw ExamServerStartError(
        ExamStartProblem.filesMissing,
        'أسئلة الامتحان مش على الموبايل. جهّز الامتحان بالإنترنت الأول.',
        e,
      );
    }
    if (content.byId.isEmpty) {
      throw const ExamServerStartError(
        ExamStartProblem.noQuestions,
        'مفيش أسئلة في الامتحان ده.',
      );
    }
    final profile = await _readProfile();
    final secrets = profile == null
        ? null
        : await _secretStore(profile.tenantId).read();
    if (profile == null || secrets == null) {
      throw const ExamServerStartError(
        ExamStartProblem.secretMissing,
        'سر الامتحان مش على الموبايل. جهّز الامتحان بالإنترنت الأول.',
      );
    }
    _tenantId = profile.tenantId;
    _brand = profile.brand;
    _content = content;
    _auth = LanAuth(
      secrets: secrets,
      tenantId: profile.tenantId,
      now: _clock,
      random: _random,
    );
    final strings = ExamServerStrings(profile.the, she: profile.she);
    _pages = ExamPages(
      loadAsset: _loadAsset,
      login: strings.login,
      exam: strings.exam,
    );

    _resetState(exam);
    await _restoreLiveSnapshot(exam);
    _adminToken = _token();
    final handler = const Pipeline()
        .addMiddleware(_cors())
        .addMiddleware(_bodyLimit())
        .addMiddleware(_adminAuth())
        .addMiddleware(_gzip())
        .addHandler(_router().call);

    HttpServer? server;
    Object? lastError;
    for (final p in ports) {
      try {
        server = await io.serve(handler, _bind, p);
        break;
      } on SocketException catch (e) {
        lastError = e;
      }
    }
    if (server == null) {
      _content = null;
      throw ExamServerStartError(
        ExamStartProblem.noPort,
        'مفيش بورت فاضي للسيرفر. اقفل أي تطبيق تاني وجرّب.',
        lastError,
      );
    }
    _server = server;
    unawaited(
      _beacon.start(
        serverPort: server.port,
        tenantId: _tenantId,
        examId: examId,
      ),
    );
    _tickTimer = Timer.periodic(tickInterval, (_) => unawaited(runTick()));
    _maintenanceTimer = Timer.periodic(
      maintenanceInterval,
      (_) => unawaited(_maintain()),
    );
    _snapshotTimer = Timer.periodic(
      snapshotInterval,
      (_) => unawaited(flushSnapshots()),
    );
  }

  void _resetState(ExamRow exam) {
    _sessions.clear();
    _persisted.clear();
    _messages.clear();
    _pauses.clear();
    _firstEntryAt.clear();
    _nextAttempt.clear();
    _onPaper.clear();
    _rejectedTokens.clear();
    _refused.clear();
    _photoUploadsInFlight.clear();
    _timeVersion = 0;
    _examStarted = false;
    _countdownStarted = false;
    _isPaused = false;
    _reviewMode = false;
    _ending = false;
    _examStartedAt = null;
    _globalEndTime = null;
    _clockRunningSince = null;
    _remainingBase = Duration(minutes: exam.durationMinutes);
  }

  /// The attempt a student's next login starts (a retake allowed by the teacher
  /// is a new attempt, a new question set, revision 0 again).
  final Map<String, int> _nextAttempt = {};

  /// Stops serving. Students' answers are kept on disk so [start] resumes them;
  /// [endExam] clears them.
  Future<void> stop() async {
    // Late-grace saves started without waiting finish first.
    await Future.wait(_quietSnapshots.toList());
    final content = _content;
    _tickTimer?.cancel();
    _maintenanceTimer?.cancel();
    _snapshotTimer?.cancel();
    _tickTimer = _maintenanceTimer = _snapshotTimer = null;
    if (content != null && !_ending) {
      try {
        await flushSnapshots();
        await _persist(force: true);
      } on Object catch (e) {
        _reportError('Saving the room failed: $e');
      }
    }
    for (final c in _adminChannels.toList()) {
      await c.sink.close();
    }
    _adminChannels.clear();
    await _beacon.stop();
    await _server?.close(force: true);
    _server = null;
    _syncClock();
    _sessions.clear();
    _content = null;
    _auth = null;
  }

  // ---- crash recovery -----------------------------------------------------

  Map<String, dynamic> _stateJson() => {
    'examStarted': _examStarted,
    'countdownStarted': _countdownStarted,
    'examStartedAt': _examStartedAt?.toUtc().toIso8601String(),
    'pauses': [
      for (final (s, e) in _pauses)
        [s.toUtc().toIso8601String(), e?.toUtc().toIso8601String()],
    ],
    'remainingSeconds': _remainingTime.inSeconds,
    'savedAt': _clock().toUtc().toIso8601String(),
    'isPaused': _isPaused,
    'globalEndTime': _globalEndTime?.toUtc().toIso8601String(),
    'reviewMode': _reviewMode,
    'firstEntryAt': {
      for (final e in _firstEntryAt.entries)
        e.key: e.value.toUtc().toIso8601String(),
    },
    'nextAttempt': _nextAttempt,
    'timeVersion': _timeVersion,
    'onPaper': _onPaper.toList(),
    'messages': [
      for (final m in _messages)
        {
          'id': m.id,
          'text': m.text,
          'studentId': m.studentId,
          'at': m.at.toUtc().toIso8601String(),
        },
    ],
  };

  /// Writes the exam-wide state and every session that changed since the last
  /// write. Runs with the maintenance timer.
  Future<void> _persist({bool force = false}) async {
    final exam = _content?.exam;
    if (exam == null) return;
    final changed = <String, Map<String, dynamic>>{};
    for (final s in _sessions.values) {
      final json = s.toJson();
      final text = jsonEncode(json);
      if (_persisted[s.studentId] != text) {
        changed[s.studentId] = json;
        _persisted[s.studentId] = text;
      }
    }
    final state = _stateJson();
    final stateText = jsonEncode(
      {...state}
        ..remove('savedAt')
        ..remove('remainingSeconds'),
    );
    if (!force && changed.isEmpty && _persisted['\u0000state'] == stateText) {
      return;
    }
    _persisted['\u0000state'] = stateText;
    await _live.save(exam.id, state, changed);
  }

  Future<void> _restoreLiveSnapshot(ExamRow exam) async {
    final snap = await _live.load(exam.id);
    if (snap == null) return;
    final now = _clock();
    final savedAt = DateTime.tryParse(snap.state['savedAt'] as String? ?? '');
    if (savedAt == null || now.difference(savedAt) > liveSnapshotMaxAge) {
      await _live.clear(exam.id);
      return;
    }
    DateTime? ts(Object? v) =>
        v is String ? DateTime.tryParse(v)?.toLocal() : null;
    final st = snap.state;
    _examStarted = st['examStarted'] as bool? ?? false;
    _countdownStarted = st['countdownStarted'] as bool? ?? false;
    _examStartedAt = ts(st['examStartedAt']);
    _isPaused = st['isPaused'] as bool? ?? false;
    _reviewMode = st['reviewMode'] as bool? ?? false;
    _globalEndTime = ts(st['globalEndTime']);
    _timeVersion = (st['timeVersion'] as num?)?.toInt() ?? 0;
    for (final p in (st['pauses'] as List? ?? const [])) {
      final l = p as List;
      final a = ts(l[0]);
      if (a != null) _pauses.add((a, ts(l[1])));
    }
    (st['firstEntryAt'] as Map? ?? const {}).forEach((k, v) {
      final t = ts(v);
      if (t != null) _firstEntryAt[k as String] = t;
    });
    (st['nextAttempt'] as Map? ?? const {}).forEach((k, v) {
      _nextAttempt[k as String] = (v as num).toInt();
    });
    _onPaper.addAll([
      for (final x in (st['onPaper'] as List? ?? const [])) x as String,
    ]);
    for (final m in (st['messages'] as List? ?? const [])) {
      final mm = (m as Map).cast<String, dynamic>();
      _messages.add((
        id: (mm['id'] as num).toInt(),
        text: mm['text'] as String,
        studentId: mm['studentId'] as String?,
        at: ts(mm['at']) ?? now,
      ));
    }
    var remaining = Duration(
      seconds: (st['remainingSeconds'] as num?)?.toInt() ?? 0,
    );
    // The clock was running while the app was away: only until it was killed.
    if (_countdownStarted && !_isPaused && _globalEndTime == null) {
      remaining -= now.difference(savedAt);
    }
    _remainingBase = remaining.isNegative ? Duration.zero : remaining;
    final content = _content!;
    for (final e in snap.sessions.entries) {
      final j = e.value;
      final attempt = (j['attempt'] as num?)?.toInt() ?? 0;
      final s = LanSession(
        studentId: e.key,
        studentName: j['studentName'] as String? ?? '',
        token: j['token'] as String? ?? _token(),
        ip: j['ip'] as String? ?? 'unknown',
        attempt: attempt,
        set: content.setFor(e.key, attempt),
        startedAt: ts(j['startedAt']) ?? now,
        lastHeartbeat: now,
        clientKind: j['clientKind'] as String? ?? 'browser',
        deviceId: j['deviceId'] as String?,
      );
      final shown = s.shownIds.toSet();
      (j['answers'] as Map? ?? const {}).forEach((k, v) {
        if (shown.contains(k)) s.answers[k as String] = (v as num?)?.toInt();
      });
      (j['text'] as Map? ?? const {}).forEach((k, v) {
        if (shown.contains(k)) s.text[k as String] = v as String;
      });
      (j['photos'] as Map? ?? const {}).forEach((k, v) {
        if (shown.contains(k) && v is List) {
          s.photos[k as String] = [for (final x in v) x as String];
        }
      });
      (j['answeredAt'] as Map? ?? const {}).forEach((k, v) {
        final t = ts(v);
        if (t != null) s.answeredAt[k as String] = t;
      });
      s
        ..status = SnapshotStatus.values.firstWhere(
          (x) => x.wire == j['status'],
          orElse: () => SnapshotStatus.inProgress,
        )
        ..screenshotAttempts = (j['screenshotAttempts'] as num?)?.toInt() ?? 0
        ..finishedAt = ts(j['finishedAt'])
        ..blockedReason = j['blockedReason'] as String?
        ..extraMinutes = (j['extraMinutes'] as num?)?.toInt() ?? 0
        ..forceSubmitted = j['forceSubmitted'] as bool? ?? false
        ..pendingApproval = j['pendingApproval'] as bool? ?? false
        ..allowNewDevice = j['allowNewDevice'] as bool? ?? false
        ..handRaisedAt = ts(j['handRaisedAt'])
        ..handNote = j['handNote'] as String?
        ..dirty = s.status == SnapshotStatus.inProgress;
      for (final t in (j['tabSwitches'] as List? ?? const [])) {
        final m = (t as Map).cast<String, dynamic>();
        final at = ts(m['ts']);
        if (at != null) s.tabSwitches.add(TabEvent(at, m['event'] as String));
      }
      _sessions[e.key] = s;
      _persisted[e.key] = jsonEncode(s.toJson());
    }
  }

  // ---- timers -------------------------------------------------------------

  /// One clock tick (every [tickInterval]); public so tests can drive it.
  @visibleForTesting
  Future<void> runTick() async {
    _syncClock();
    if (_clockRunningSince != null) {
      if (_remainingTime.inMilliseconds <= 0) await _handleTimeUp();
    } else if (_globalEndTime != null) {
      await _checkPerSessionTimeUp();
    }
  }

  Future<void> _handleTimeUp() async {
    if (_globalEndTime != null) return;
    final now = _clock();
    _globalEndTime = now;
    _syncClock();
    _remainingTime = Duration.zero;
    for (final s in _sessions.values.toList()) {
      if (s.status == SnapshotStatus.inProgress &&
          s.extraMinutes == 0 &&
          !s.pendingApproval) {
        await _finish(s, SnapshotStatus.timedOut, now);
      }
    }
    _broadcast({'event': 'time_up'});
    await _checkPerSessionTimeUp();
  }

  Future<void> _checkPerSessionTimeUp() async {
    final now = _clock();
    final end = _globalEndTime;
    if (end == null) return;
    for (final s in _sessions.values.toList()) {
      if (s.status == SnapshotStatus.inProgress &&
          s.extraMinutes > 0 &&
          !now.isBefore(end.add(Duration(minutes: s.extraMinutes)))) {
        await _finish(s, SnapshotStatus.timedOut, now);
      }
    }
    final anyWorking = _sessions.values.any(
      (s) => s.status == SnapshotStatus.inProgress && !s.pendingApproval,
    );
    if (!anyWorking && !_reviewMode) {
      // Time is up for everyone. The server stays up for the corrections
      // until the teacher ends the exam ([endExam]).
      _reviewMode = true;
      _broadcast({'event': 'time_up'});
    }
  }

  /// Marks [s] finished in [status] and sends the final snapshot.
  Future<void> _finish(LanSession s, SnapshotStatus status, DateTime at) async {
    s.status = status;
    s.finishedAt ??= at;
    if (status == SnapshotStatus.timedOut) s.timedOutAt = at;
    await _snapshotQuietly(s);
    _changed();
  }

  Future<void> _maintain() async {
    for (final s in _sessions.values) {
      final lost = s.isLostAt(_clock());
      if (!lost) s.lostAnnounced = false;
      if (!_examStarted || s.pendingApproval) continue;
      if (lost) {
        if (!s.lostAnnounced) {
          s.lostAnnounced = true;
          _needsTeacher(s, 'lost');
        }
        _broadcast({
          'event': 'heartbeat_lost',
          'studentId': s.studentId,
          'studentName': s.studentName,
        });
      }
    }
    _broadcastSnapshot();
    _changed();
    try {
      await _persist();
    } on Object catch (e) {
      _reportError('Saving the room failed: $e');
    }
  }

  // ---- snapshots ----------------------------------------------------------

  /// The student's answers in the exam's ORIGINAL option order.
  List<Answer> _answersOf(LanSession s) {
    final content = _content!;
    final out = <Answer>[];
    for (final id in s.shownIds) {
      final q = content.byId[id];
      if (q == null) continue;
      final at = s.answeredAt[id];
      switch (q.type) {
        case QuestionType.mcq:
          final shown = s.answers[id];
          if (shown == null) continue;
          final order = s.set.optionOrder[id];
          final original = order != null && shown >= 0 && shown < order.length
              ? order[shown]
              : shown;
          out.add(
            Answer(questionId: id, selectedOption: original, answeredAt: at),
          );
        case QuestionType.numeric:
          final t = s.text[id];
          if (t == null || t.trim().isEmpty) continue;
          out.add(
            Answer(questionId: id, numericAnswer: t.trim(), answeredAt: at),
          );
        case QuestionType.essay:
          final t = s.text[id];
          final p = s.photos[id] ?? const <String>[];
          if ((t == null || t.trim().isEmpty) && p.isEmpty) continue;
          out.add(
            Answer(
              questionId: id,
              textAnswer: t == null || t.trim().isEmpty ? null : t,
              photoIds: p,
              answeredAt: at,
            ),
          );
        default:
          continue;
      }
    }
    return out;
  }

  Future<bool> _snapshot(LanSession s) {
    final end = s.finishedAt;
    final start = _effectiveStart(s);
    int? taken;
    if (end != null) {
      taken = end.isAfter(start)
          ? end.difference(start).inSeconds - pausedSecondsBetween(start, end)
          : 0;
    }
    return _sink.snapshot(
      _content!.exam.id,
      s.studentId,
      s.attempt,
      s.status,
      _answersOf(s),
      startedAt: start,
      submittedAt: s.isFinished ? end : null,
      timeTakenSeconds: taken == null ? null : max(0, taken),
      blockedReason: s.blockedReason,
      tabSwitches: s.tabSwitches,
    );
  }

  final Set<Future<void>> _quietSnapshots = {};

  Future<void> _snapshotQuietly(LanSession s) {
    late final Future<void> run;
    run = () async {
      try {
        await _snapshot(s);
      } on Object catch (e) {
        _reportError('Saving ${s.studentName}\'s result failed: $e');
      }
    }().whenComplete(() => _quietSnapshots.remove(run));
    _quietSnapshots.add(run);
    return run;
  }

  /// Sends an `in_progress` snapshot for every student whose answers changed
  /// (the sink keeps it to one per 60 s each, and only on a change).
  Future<void> flushSnapshots() async {
    if (_content == null) return;
    for (final s in _sessions.values.toList()) {
      if (!s.dirty ||
          s.pendingApproval ||
          s.status != SnapshotStatus.inProgress) {
        continue;
      }
      // Cleared before the await: an answer saved while the snapshot is being
      // written sets it again and is not lost. Put back when nothing went out
      // (throttled, or an error), so the next flush tries again.
      s.dirty = false;
      try {
        if (!await _snapshot(s)) s.dirty = true;
      } on Object catch (e) {
        s.dirty = true;
        _reportError('Saving ${s.studentName}\'s answers failed: $e');
      }
    }
  }

  // ---- teacher controls ---------------------------------------------------

  void _changed() => onSessionsChanged?.call(sessionInfos);

  void _reportError(String message) {
    debugPrint('[ExamServer] $message');
    try {
      onError?.call(message);
    } on Object {
      // A broken listener must not stop the server.
    }
  }

  void _needsTeacher(LanSession s, String kind, [String? note]) {
    try {
      onStudentNeedsTeacher?.call(kind, s.studentId, s.studentName, note);
    } on Object catch (e) {
      debugPrint('[ExamServer] onStudentNeedsTeacher failed: $e');
    }
  }

  void _maybeStartCountdown() {
    if (_countdownStarted || _sessions.isEmpty) return;
    _countdownStarted = true;
    _syncClock();
  }

  /// The teacher releases the exam: the clock starts and questions are served.
  void beginExam() {
    if (_examStarted) return;
    _examStarted = true;
    _examStartedAt = _clock();
    _countdownStarted = true;
    _syncClock();
    _broadcast({'event': 'exam_started'});
    _changed();
  }

  void pause() {
    _timeVersion++;
    if (!_isPaused) _pauses.add((_clock(), null));
    _isPaused = true;
    _syncClock();
    _broadcast({'event': 'exam_paused'});
  }

  void resume() {
    _timeVersion++;
    if (_pauses.isNotEmpty && _pauses.last.$2 == null) {
      _pauses[_pauses.length - 1] = (_pauses.last.$1, _clock());
    }
    _isPaused = false;
    _syncClock();
    _broadcast({'event': 'exam_resumed'});
  }

  /// Adds [minutes] for everyone; after the clock ran out, each student still
  /// unfinished gets that much from now.
  void extendTime(int minutes) {
    if (minutes <= 0) return;
    if (_globalEndTime != null) {
      for (final s in _sessions.values.toList()) {
        if (s.isSubmitted || s.isBlocked || s.pendingApproval) continue;
        extendTimeForStudent(s.studentId, minutes);
      }
    } else {
      _timeVersion++;
      _remainingTime += Duration(minutes: minutes);
    }
    _broadcast({'event': 'time_extended', 'additionalMinutes': minutes});
  }

  void extendTimeForStudent(String studentId, int minutes) {
    _timeVersion++;
    final s = _sessions[studentId];
    if (s == null || s.isSubmitted || s.isBlocked || minutes <= 0) return;
    final end = _globalEndTime;
    if (end != null && s.status != SnapshotStatus.inProgress) {
      // "5 more minutes" is 5 from now, not from when the clock ran out.
      final behind = _clock().difference(end).inSeconds;
      final caughtUp = (behind / 60).ceil();
      if (caughtUp > s.extraMinutes) s.extraMinutes = caughtUp;
    }
    if (s.isTimedOut) {
      s.status = SnapshotStatus.inProgress;
      s.timedOutAt = null;
      s.lateMergeDone = false;
      s.finishedAt = null;
      s.dirty = true;
    }
    s.extraMinutes += minutes;
    if (end != null) _reviewMode = false;
    _broadcast({
      'event': 'time_extended_student',
      'studentId': studentId,
      'additionalMinutes': minutes,
    });
    _changed();
  }

  /// Shows [text] to everyone or one student, with their next heartbeat.
  void sendMessageToStudents(String text, {String? studentId}) {
    final t = text.trim();
    if (t.isEmpty) return;
    final id = (_messages.isEmpty ? 0 : _messages.last.id) + 1;
    _messages.add((id: id, text: t, studentId: studentId, at: _clock()));
    _broadcast({'event': 'message_sent', 'messageId': id});
  }

  void answerHand(String studentId) {
    final s = _sessions[studentId];
    if (s == null || s.handRaisedAt == null) return;
    s.handRaisedAt = null;
    s.handNote = null;
    s.handAnswered = true;
    _changed();
  }

  void markOnPaper(String studentId) {
    _onPaper.add(studentId);
    _changed();
  }

  void approveStudent(String studentId) {
    final s = _sessions[studentId];
    if (s == null || !s.pendingApproval) return;
    _approve(s, _clock());
    if (_examStarted) _maybeStartCountdown();
    _changed();
  }

  int approveAllPending() {
    final waiting = [
      for (final s in _sessions.values)
        if (s.pendingApproval) s,
    ];
    final now = _clock();
    for (final s in waiting) {
      _approve(s, now);
    }
    if (waiting.isNotEmpty) {
      if (_examStarted) _maybeStartCountdown();
      _changed();
    }
    return waiting.length;
  }

  void _approve(LanSession s, DateTime now) {
    s.pendingApproval = false;
    // Their exam time starts now, not when they asked.
    s.startedAt = now;
    _firstEntryAt[s.studentId] = now;
    _broadcast({'event': 'student_approved', 'studentId': s.studentId});
  }

  void rejectStudent(String studentId) {
    final s = _sessions[studentId];
    if (s == null || !s.pendingApproval) return;
    _rejectedTokens.add(s.token);
    _refused.add(studentId);
    _sessions.remove(studentId);
    _persisted.remove(studentId);
    final id = _content?.exam.id;
    if (id != null) unawaited(_live.removeSession(id, studentId));
    _broadcast({'event': 'student_rejected', 'studentId': studentId});
    _changed();
  }

  Future<void> blockStudent(String studentId, String reason) async {
    final s = _sessions[studentId];
    if (s == null || s.isSubmitted) return;
    s.blockedReason = reason;
    await _finish(s, SnapshotStatus.blocked, _clock());
    _broadcast({
      'event': 'student_blocked',
      'studentId': studentId,
      'studentName': s.studentName,
      'reason': reason,
    });
  }

  /// A blocked student continues with the same questions and answers, or (with
  /// [newQuestions]) as a new attempt with a fresh set and no answers.
  Future<void> unblockStudent(
    String studentId, {
    bool newQuestions = false,
  }) async {
    final s = _sessions[studentId];
    final content = _content;
    if (s == null || !s.isBlocked || content == null) return;
    if (newQuestions) {
      s.attempt += 1;
      s.set = content.setFor(studentId, s.attempt);
      s.answers.clear();
      s.text.clear();
      s.photos.clear();
      s.answeredAt.clear();
    }
    s.status = SnapshotStatus.inProgress;
    s.blockedReason = null;
    s.finishedAt = null;
    s.dirty = true;
    _broadcast({
      'event': 'student_unblocked',
      'studentId': studentId,
      'newQuestions': newQuestions,
    });
    _changed();
  }

  /// Force-submits a student's exam on the teacher's behalf.
  Future<void> submitStudent(String studentId) async {
    final s = _sessions[studentId];
    if (s == null || s.isSubmitted || s.pendingApproval) return;
    s.forceSubmitted = true;
    await _finish(s, SnapshotStatus.submitted, _clock());
    _broadcast({'event': 'student_force_submitted', 'studentId': studentId});
  }

  /// Lets a submitted student sit again: the next login is a new attempt.
  void allowReEnterStudent(String studentId) {
    final s = _sessions[studentId];
    if (s == null || !s.isSubmitted) return;
    _nextAttempt[studentId] = s.attempt + 1;
    _sessions.remove(studentId);
    _persisted.remove(studentId);
    final id = _content?.exam.id;
    if (id != null) unawaited(_live.removeSession(id, studentId));
    _broadcast({'event': 'student_allowed_reenter', 'studentId': studentId});
    _changed();
  }

  /// The next sign-in of [studentId] from another device takes over the session
  /// (answers and time kept, token rotated, the old device signed out).
  void allowNewDevice(String studentId) {
    final s = _sessions[studentId];
    if (s == null || s.isSubmitted || s.isBlocked) return;
    s
      ..allowNewDevice = true
      ..newDeviceAsked = false;
    _broadcast({'event': 'student_allowed_new_device', 'studentId': studentId});
    _changed();
  }

  /// The other phone is not this student's: the request goes, the session stays.
  void refuseNewDevice(String studentId) {
    final s = _sessions[studentId];
    if (s == null || !s.newDeviceAsked) return;
    s.newDeviceAsked = false;
    _refused.add(studentId);
    _changed();
  }

  /// Ends the exam: everyone still working is timed out, every final snapshot is
  /// enqueued, then the server stops. The exam's `status` is not touched here;
  /// the control screen moves it with `exam.set_status`.
  Future<void> endExam() async {
    if (_server == null || _ending) return;
    final examId = _content!.exam.id;
    _ending = true;
    _syncClock();
    _remainingTime = Duration.zero;
    final now = _clock();
    for (final s in _sessions.values.toList()) {
      if (s.pendingApproval) {
        _sessions.remove(s.studentId);
        continue;
      }
      if (s.status == SnapshotStatus.inProgress) {
        await _finish(s, SnapshotStatus.timedOut, now);
      } else {
        // Their own final snapshot may have failed: send it again (the sink
        // would skip nothing for a final status).
        await _snapshotQuietly(s);
      }
    }
    _broadcast({'event': 'exam_ended'});
    // Pages learn it from their next heartbeat and send their last save.
    if (endExamGrace > Duration.zero) await Future<void>.delayed(endExamGrace);
    await _live.clear(examId);
    onExamEnded?.call();
    await stop();
  }

  // ---- middleware and helpers ----------------------------------------------

  Router _router() {
    final r = Router(
      notFoundHandler: (_) => _json({'error': 'not_found'}, status: 404),
    );
    _mountAuthRoutes(r);
    _mountStudentRoutes(r);
    _mountPhotoRoutes(r);
    _mountAdminRoutes(r);
    return r;
  }

  Map<String, String> _corsHeaders() => const {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers':
        'Origin, Content-Type, Authorization, X-Admin-Token',
  };

  Middleware _cors() =>
      (inner) => (request) async {
        if (request.method == 'OPTIONS') {
          return Response.ok('', headers: _corsHeaders());
        }
        return (await inner(request)).change(headers: _corsHeaders());
      };

  /// Refuses oversized bodies with 413, by the declared length and by counting
  /// while reading. Anyone on the hotspot can reach `/auth`.
  Middleware _bodyLimit() =>
      (inner) => (request) async {
        if (request.method != 'POST') return inner(request);
        final limit = request.url.path == 'api/answer-photo'
            ? maxPhotoBodyBytes
            : maxBodyBytes;
        final declared = request.contentLength;
        if (declared != null && declared > limit) {
          return _json({'error': 'too_large'}, status: 413);
        }
        final bytes = BytesBuilder(copy: false);
        try {
          await for (final chunk in request.read()) {
            bytes.add(chunk);
            if (bytes.length > limit) {
              return _json({'error': 'too_large'}, status: 413);
            }
          }
        } on Object {
          return _json({'error': 'bad_request'}, status: 400);
        }
        return inner(request.change(body: bytes.takeBytes()));
      };

  /// Refuses every `/admin/*` request that does not carry [adminToken].
  Middleware _adminAuth() =>
      (inner) => (request) {
        if (!request.url.path.startsWith('admin')) return inner(request);
        final given =
            request.headers['x-admin-token'] ??
            request.url.queryParameters['admin_token'] ??
            '';
        if (_adminToken.isEmpty || !constantTimeEquals(given, _adminToken)) {
          return _json({'error': 'forbidden'}, status: 403);
        }
        return inner(request);
      };

  static const _gzippable = {
    'application/json',
    'application/javascript',
    'text/html',
    'text/css',
    'text/plain',
  };

  Middleware _gzip() =>
      (inner) => (request) async {
        final response = await inner(request);
        final accept = request.headers['accept-encoding'] ?? '';
        if (!accept.toLowerCase().contains('gzip')) return response;
        if ((response.headers['content-encoding'] ?? '').isNotEmpty) {
          return response;
        }
        final base = (response.headers['content-type'] ?? '')
            .toLowerCase()
            .split(';')
            .first
            .trim();
        if (!_gzippable.contains(base)) return response;
        final bytes = [for (final c in await response.read().toList()) ...c];
        if (bytes.length < 256) return response.change(body: bytes);
        final packed = gzip.encode(bytes);
        return response.change(
          body: packed,
          headers: {
            ...response.headers,
            'Content-Encoding': 'gzip',
            'Content-Length': '${packed.length}',
            'Vary': 'Accept-Encoding',
          },
        );
      };

  Response _json(
    Object data, {
    int status = 200,
    Map<String, String>? headers,
  }) => Response(
    status,
    body: jsonEncode(data),
    headers: {'Content-Type': 'application/json', ...?headers},
  );

  Response _unauthorized() => _json({'error': 'unauthorized'}, status: 401);

  /// A request body as a JSON object, or empty when missing or malformed.
  Future<Map<String, dynamic>> _readJson(Request request) async {
    try {
      final decoded = jsonDecode(await request.readAsString());
      return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } on Object {
      return <String, dynamic>{};
    }
  }

  String _clientIp(Request request) {
    final info = request.context['shelf.io.connection_info'];
    if (info is HttpConnectionInfo) return info.remoteAddress.address;
    return request.headers['x-forwarded-for'] ?? 'unknown';
  }

  String _token() => [
    for (var i = 0; i < 32; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  /// The session of a request: `?s=<session>`, `Authorization: Bearer <session>`
  /// or `?t=<session>` (an `<img>` cannot set headers).
  LanSession? _sessionOf(Request request) {
    final q = request.url.queryParameters;
    final auth = request.headers['Authorization'] ?? '';
    final token =
        q['s'] ?? (auth.startsWith('Bearer ') ? auth.substring(7) : q['t']);
    if (token == null || token.isEmpty) return null;
    for (final s in _sessions.values) {
      if (s.token == token) return s;
    }
    return null;
  }

  String get _statusWire => _ending
      ? 'finished'
      : _isPaused
      ? 'paused'
      : 'running';

  // ---- admin websocket ------------------------------------------------------

  void _broadcast(Map<String, dynamic> data) {
    if (_adminChannels.isEmpty) return;
    final text = jsonEncode(data);
    for (final ch in _adminChannels.toList()) {
      try {
        ch.sink.add(text);
      } on Object {
        _adminChannels.remove(ch);
      }
    }
  }

  void _broadcastSnapshot() => _broadcast({
    'event': 'state_snapshot',
    'examStatus': _statusWire,
    'isPaused': _isPaused,
    'remainingSeconds': _remainingTime.inSeconds,
    'students': [
      for (final s in _sessions.values)
        {
          'studentId': s.studentId,
          'studentName': s.studentName,
          'status': s.status.wire,
          'answeredCount': s.answeredCount,
          'totalQuestions': s.set.questionIds.length + s.set.bonusIds.length,
          'tabSwitchCount': s.tabSwitchCount,
          'heartbeatLost': s.isLostAt(_clock()),
        },
    ],
  });
}
