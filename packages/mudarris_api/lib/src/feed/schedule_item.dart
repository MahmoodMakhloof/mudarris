/// One weekly slot of a group's `schedule` or a student's `privateSchedule`.
class ScheduleItem {
  const ScheduleItem({
    required this.day,
    required this.time,
    required this.durationMinutes,
    this.location,
  });

  factory ScheduleItem.fromJson(Map<String, dynamic> json) => ScheduleItem(
    day: json['day'] as String,
    time: json['time'] as String,
    durationMinutes: json['durationMinutes'] as int,
    location: json['location'] as String?,
  );

  /// `saturday` … `friday`, lowercase English.
  final String day;

  /// `HH:MM`, 24 h.
  final String time;
  final int durationMinutes;
  final String? location;

  Map<String, Object?> toJson() => {
    'day': day,
    'time': time,
    'durationMinutes': durationMinutes,
    'location': ?location,
  };
}
