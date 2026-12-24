import 'feed_enums.dart';
import 'feed_json.dart';

/// A `billing.exemptionReasons` entry.
class ExemptionReason {
  const ExemptionReason({required this.key, required this.label});

  factory ExemptionReason.fromJson(Map<String, dynamic> json) =>
      ExemptionReason(
        key: json['key'] as String,
        label: json['label'] as String,
      );

  final String key;
  final String label;

  Map<String, Object?> toJson() => {'key': key, 'label': label};
}

/// The nested `billing` object of a `teacher_profiles` row. `profile.patch` sends these
/// fields flat (`billingMode`, `billDay`, …), the feed nests them here.
class TeacherBilling {
  TeacherBilling.fromJson(this.raw)
    : mode = BillingMode.decode(raw['mode']),
      billDay = raw['billDay'] as int,
      halfMonthThreshold = raw['halfMonthThreshold'] as int,
      graceDays = raw['graceDays'] as int,
      siblingDiscountPercent = raw['siblingDiscountPercent'] as String,
      exemptionReasons = mapList(
        raw['exemptionReasons'],
        ExemptionReason.fromJson,
      );

  final Map<String, dynamic> raw;
  final BillingMode mode;
  final int billDay;
  final int halfMonthThreshold;
  final int graceDays;

  /// A 2-decimal string (`"12.50"`). `profile.patch` sends it as a JSON number (ruling P3-11).
  final String siblingDiscountPercent;
  final List<ExemptionReason> exemptionReasons;
}

/// The `teacher_profiles` feed row (any staff). Its id is the tenant id.
///
/// `GET /profile` returns the same view without `id`, so [id] is null there.
class TeacherProfileRow extends FeedRow {
  TeacherProfileRow.fromJson(this.raw)
    : idOrNull = raw['id'] as String?,
      displayName = raw['displayName'] as String,
      honorific = Honorific.decode(raw['honorific']),
      gender = Gender.decode(raw['gender']),
      subjects = stringList(raw['subjects']),
      gradesTaught = stringList(raw['gradesTaught']),
      timezone = raw['timezone'] as String,
      currency = raw['currency'] as String,
      contactPhone = raw['contactPhone'] as String?,
      payWallet = raw['payWallet'] as String?,
      payInstapay = raw['payInstapay'] as String?,
      slogan = raw['slogan'] as String?,
      bio = raw['bio'] as String?,
      registrationOpen = raw['registrationOpen'] as bool,
      accent = raw['accent'] as String? ?? 'green',
      pageShowSchedule = raw['pageShowSchedule'] as bool? ?? false,
      logoVersion = raw['logoVersion'] as String?,
      coverVersion = raw['coverVersion'] as String?,
      dailySummaryEnabled = raw['dailySummaryEnabled'] as bool,
      dailySummaryHour = raw['dailySummaryHour'] as int,
      quietHoursStart = raw['quietHoursStart'] as int?,
      quietHoursEnd = raw['quietHoursEnd'] as int?,
      feeReminders = raw['feeReminders'] as bool? ?? false,
      billing = TeacherBilling.fromJson(jsonMap(raw['billing']));

  @override
  final Map<String, dynamic> raw;

  /// The tenant id; null only when decoded from `GET /profile`.
  final String? idOrNull;
  final String displayName;
  final Honorific honorific;
  final Gender gender;
  final List<String> subjects;
  final List<String> gradesTaught;
  final String timezone;
  final String currency;
  final String? contactPhone;

  /// Where parents transfer the fees: a phone wallet, and an InstaPay address, mobile or link.
  final String? payWallet;
  final String? payInstapay;
  final String? slogan;
  final String? bio;
  final bool registrationOpen;

  /// The colour of the teacher's page and of his part of the family app: a name of the shared accents.
  final String accent;
  final bool pageShowSchedule;

  /// The `v` of the picture's public address; null when there is none.
  final String? logoVersion;
  final String? coverVersion;
  final bool dailySummaryEnabled;
  final int dailySummaryHour;
  final int? quietHoursStart;
  final int? quietHoursEnd;

  /// Parents are reminded of unpaid fees by themselves.
  final bool feeReminders;
  final TeacherBilling billing;

  /// The tenant id (feed rows always carry it).
  @override
  String get id =>
      idOrNull ?? (throw StateError('profile without id (GET /profile)'));

  @override
  Map<String, Enum?> get enumFields => {
    'honorific': honorific,
    'gender': gender,
    'billing.mode': billing.mode,
  };
}
