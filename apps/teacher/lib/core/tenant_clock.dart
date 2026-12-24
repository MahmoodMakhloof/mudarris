import 'package:mudarris_api/mudarris_api.dart' show ymd;
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'egypt_defaults.dart';

/// The phone's clock. The pictures for the site put a fixed afternoon here, so they always show the same day.
DateTime Function() phoneClock = DateTime.now;

bool _loaded = false;

tz.Location _location(String name) {
  if (!_loaded) {
    tzdata.initializeTimeZones();
    _loaded = true;
  }
  try {
    return tz.getLocation(name);
  } on tz.LocationNotFoundException {
    return tz.getLocation(EgyptDefaults.timezone);
  }
}

/// The calendar date (`YYYY-MM-DD`) in the tenant's [timezone] at [now] (default:
/// the real clock). Never the device's own zone; an unknown zone name falls back
/// to the Egyptian default.
String tenantToday(String timezone, {DateTime? now}) {
  final t = tz.TZDateTime.from(now ?? phoneClock(), _location(timezone));
  return ymd(DateTime(t.year, t.month, t.day));
}

/// [date] (`YYYY-MM-DD`) moved by [days] calendar days.
String addDays(String date, int days) {
  final p = date.split('-').map(int.parse).toList();
  final d = DateTime.utc(p[0], p[1], p[2]).add(Duration(days: days));
  return ymd(d);
}

/// Minutes since local midnight in the tenant's [timezone] at [now] (default:
/// the real clock).
int tenantMinutesOfDay(String timezone, {DateTime? now}) {
  final t = tz.TZDateTime.from(now ?? phoneClock(), _location(timezone));
  return t.hour * 60 + t.minute;
}

/// The wall-clock time of [instant] in the tenant's [timezone] (never the device's
/// zone). The result is a plain `DateTime` whose fields are the tenant's local fields.
DateTime tenantWallClock(String timezone, DateTime instant) {
  final t = tz.TZDateTime.from(instant, _location(timezone));
  return DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
}
