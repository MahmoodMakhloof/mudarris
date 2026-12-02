import 'feed_json.dart';

// Every enum the feed carries (docs/SYNC_PROTOCOL.md "Conventions" and "Feed entities").
// Each has an `unknown` member: a value added by a newer server never throws.

enum Stage implements WireEnum {
  primary('primary'),
  preparatory('preparatory'),
  secondary('secondary'),
  unknown('');

  const Stage(this.wire);
  @override
  final String wire;
  static Stage decode(Object? v) => decodeEnum(values, v, unknown);
}

enum Term implements WireEnum {
  term1('term1'),
  term2('term2'),
  unknown('');

  const Term(this.wire);
  @override
  final String wire;
  static Term? decode(Object? v) => decodeEnumOrNull(values, v, unknown);
}

enum GroupStatus implements WireEnum {
  active('active'),

  /// Feed only: no v1 command sets it (ruling P3-10).
  archived('archived'),
  deleted('deleted'),
  unknown('');

  const GroupStatus(this.wire);
  @override
  final String wire;
  static GroupStatus decode(Object? v) => decodeEnum(values, v, unknown);
}

enum StudentStatus implements WireEnum {
  active('active'),
  inactive('inactive'),
  suspended('suspended'),
  unknown('');

  const StudentStatus(this.wire);
  @override
  final String wire;
  static StudentStatus decode(Object? v) => decodeEnum(values, v, unknown);
}

enum DiscountType implements WireEnum {
  none('none'),
  sibling('sibling'),
  free('free'),
  custom('custom'),
  unknown('');

  const DiscountType(this.wire);
  @override
  final String wire;
  static DiscountType decode(Object? v) => decodeEnum(values, v, unknown);
}

enum BillingMode implements WireEnum {
  monthly('monthly'),
  perSession('per_session'),
  unknown('');

  const BillingMode(this.wire);
  @override
  final String wire;
  static BillingMode decode(Object? v) => decodeEnum(values, v, unknown);
}

enum AttendanceStatus implements WireEnum {
  present('present'),
  absent('absent'),
  late('late'),
  unknown('');

  const AttendanceStatus(this.wire);
  @override
  final String wire;
  static AttendanceStatus decode(Object? v) => decodeEnum(values, v, unknown);
}

enum HomeworkStatus implements WireEnum {
  notSubmitted('not_submitted'),
  done('done'),
  notDone('not_done'),
  late('late'),
  unknown('');

  const HomeworkStatus(this.wire);
  @override
  final String wire;
  static HomeworkStatus decode(Object? v) => decodeEnum(values, v, unknown);
}

enum QuestionType implements WireEnum {
  mcq('mcq'),
  numeric('numeric'),
  essay('essay'),
  unknown('');

  const QuestionType(this.wire);
  @override
  final String wire;
  static QuestionType decode(Object? v) => decodeEnum(values, v, unknown);
}

enum Difficulty implements WireEnum {
  easy('easy'),
  medium('medium'),
  hard('hard'),
  unknown('');

  const Difficulty(this.wire);
  @override
  final String wire;
  static Difficulty? decode(Object? v) => decodeEnumOrNull(values, v, unknown);
}

enum ExamKind implements WireEnum {
  online('online'),
  paper('paper'),
  unknown('');

  const ExamKind(this.wire);
  @override
  final String wire;
  static ExamKind decode(Object? v) => decodeEnum(values, v, unknown);
}

enum ExamStatus implements WireEnum {
  draft('draft'),
  ready('ready'),
  running('running'),
  paused('paused'),
  finished('finished'),
  deleted('deleted'),
  unknown('');

  const ExamStatus(this.wire);
  @override
  final String wire;
  static ExamStatus decode(Object? v) => decodeEnum(values, v, unknown);
}

enum ResultSource implements WireEnum {
  online('online'),
  paper('paper'),
  unknown('');

  const ResultSource(this.wire);
  @override
  final String wire;
  static ResultSource? decode(Object? v) =>
      decodeEnumOrNull(values, v, unknown);
}

enum ResultStatus implements WireEnum {
  inProgress('in_progress'),
  submitted('submitted'),
  timedOut('timed_out'),
  blocked('blocked'),
  unknown('');

  const ResultStatus(this.wire);
  @override
  final String wire;

  /// `null` for a result with nothing counted (e.g. only ignored draft try-outs).
  static ResultStatus? decode(Object? v) =>
      decodeEnumOrNull(values, v, unknown);
}

enum EssayState implements WireEnum {
  none('none'),
  pending('pending'),
  approved('approved'),
  unknown('');

  const EssayState(this.wire);
  @override
  final String wire;
  static EssayState decode(Object? v) => decodeEnum(values, v, unknown);
}

enum Honorific implements WireEnum {
  mister('mister'),
  ustaz('ustaz'),
  miss('miss'),
  ustaza('ustaza'),
  unknown('');

  const Honorific(this.wire);
  @override
  final String wire;
  static Honorific decode(Object? v) => decodeEnum(values, v, unknown);
}

enum Gender implements WireEnum {
  male('male'),
  female('female'),
  unknown('');

  const Gender(this.wire);
  @override
  final String wire;
  static Gender decode(Object? v) => decodeEnum(values, v, unknown);
}

enum LinkPlatform implements WireEnum {
  website('website'),
  youtube('youtube'),
  facebook('facebook'),
  tiktok('tiktok'),
  instagram('instagram'),
  telegram('telegram'),
  x('x'),
  whatsapp('whatsapp'),
  unknown('');

  const LinkPlatform(this.wire);
  @override
  final String wire;
  static LinkPlatform decode(Object? v) => decodeEnum(values, v, unknown);
}

enum InvoiceStatus implements WireEnum {
  pending('pending'),
  partial('partial'),
  paid('paid'),
  cancelled('cancelled'),
  unknown('');

  const InvoiceStatus(this.wire);
  @override
  final String wire;
  static InvoiceStatus decode(Object? v) => decodeEnum(values, v, unknown);
}

enum InvoiceOrigin implements WireEnum {
  job('job'),
  payment('payment'),
  attendance('attendance'),
  manual('manual'),
  unknown('');

  const InvoiceOrigin(this.wire);
  @override
  final String wire;
  static InvoiceOrigin decode(Object? v) => decodeEnum(values, v, unknown);
}

enum CancelReason implements WireEnum {
  manual('manual'),
  holiday('holiday'),
  noSessions('no_sessions'),
  unknown('');

  const CancelReason(this.wire);
  @override
  final String wire;
  static CancelReason? decode(Object? v) =>
      decodeEnumOrNull(values, v, unknown);
}

enum AdjustmentKind implements WireEnum {
  rules('rules'),
  manual('manual'),
  unknown('');

  const AdjustmentKind(this.wire);
  @override
  final String wire;
  static AdjustmentKind decode(Object? v) => decodeEnum(values, v, unknown);
}

enum AdjustmentReason implements WireEnum {
  studentChanged('student_changed'),
  groupChanged('group_changed'),
  rulesChanged('rules_changed'),
  calendarChanged('calendar_changed'),
  manual('manual'),
  unknown('');

  const AdjustmentReason(this.wire);
  @override
  final String wire;
  static AdjustmentReason decode(Object? v) => decodeEnum(values, v, unknown);
}

enum AdjustmentStatus implements WireEnum {
  proposed('proposed'),
  confirmed('confirmed'),
  dismissed('dismissed'),
  superseded('superseded'),
  unknown('');

  const AdjustmentStatus(this.wire);
  @override
  final String wire;
  static AdjustmentStatus decode(Object? v) => decodeEnum(values, v, unknown);
}

enum PaymentEventKind implements WireEnum {
  payment('payment'),
  credit('credit'),
  reopen('reopen'),
  refund('refund'),
  unknown('');

  const PaymentEventKind(this.wire);
  @override
  final String wire;
  static PaymentEventKind decode(Object? v) => decodeEnum(values, v, unknown);
}

enum PaymentMethod implements WireEnum {
  cash('cash'),
  instapay('instapay'),
  wallet('wallet'),
  other('other'),

  /// Server-only: a payment re-added by `money_conflict.resolve` `restore_payment`.
  restore('restore'),
  unknown('');

  const PaymentMethod(this.wire);
  @override
  final String wire;
  static PaymentMethod? decode(Object? v) =>
      decodeEnumOrNull(values, v, unknown);
}

enum MoneyConflictKind implements WireEnum {
  overpayment('overpayment'),
  voidedPayment('voided_payment'),
  creditOverdrawn('credit_overdrawn'),
  unknown('');

  const MoneyConflictKind(this.wire);
  @override
  final String wire;
  static MoneyConflictKind decode(Object? v) => decodeEnum(values, v, unknown);
}

enum MoneyConflictStatus implements WireEnum {
  open('open'),
  resolved('resolved'),
  unknown('');

  const MoneyConflictStatus(this.wire);
  @override
  final String wire;
  static MoneyConflictStatus decode(Object? v) =>
      decodeEnum(values, v, unknown);
}

enum MoneyConflictResolution implements WireEnum {
  acknowledged('acknowledged'),
  paymentRestored('payment_restored'),
  cleared('cleared'),
  unknown('');

  const MoneyConflictResolution(this.wire);
  @override
  final String wire;
  static MoneyConflictResolution? decode(Object? v) =>
      decodeEnumOrNull(values, v, unknown);
}
