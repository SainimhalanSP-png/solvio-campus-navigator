import 'package:intl/intl.dart';

/// Reads a date from server or saved data without ever failing: a missing or malformed value
/// becomes today, so one bad item can't break a whole screen.
DateTime parseDate(String? s) => (s == null ? null : DateTime.tryParse(s)) ?? DateTime.now();

/// Date/time formatting shared across screens. Uses the device locale's conventions via intl.
class Fmt {
  /// Follows the phone's 24-hour setting (set from MediaQuery at the app root).
  static bool use24h = false;
  static final _time12 = DateFormat.jm();
  static final _time24 = DateFormat.Hm();
  static DateFormat get _time => use24h ? _time24 : _time12;
  static final _day = DateFormat('EEE d MMM');
  static final _dayLong = DateFormat('EEEE d MMMM');
  static final _month = DateFormat('MMMM y');

  static String time(DateTime t) => _time.format(t);
  static String day(DateTime t) => _day.format(t);
  static String dayLong(DateTime t) => _dayLong.format(t);
  static String month(DateTime t) => _month.format(t);
  static String weekdayShort(int isoWeekday) => const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][(isoWeekday - 1) % 7];

  /// "09:00" (24 h from the server) → locale time like "9:00 AM".
  static String hm(String? hhmm) {
    if (hhmm == null || !hhmm.contains(':')) return hhmm ?? '';
    final p = hhmm.split(':');
    final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
    if (h == null || m == null) return hhmm;
    return _time.format(DateTime(2000, 1, 1, h, m));
  }

  static String isoDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  /// Combines "2026-12-14" + "09:00" into a local DateTime.
  static DateTime at(String date, String hhmm) {
    final d = parseDate(date);
    final p = hhmm.split(':');
    return DateTime(d.year, d.month, d.day, int.tryParse(p[0]) ?? 0, p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0);
  }

  /// Friendly relative description: "in 25 min", "tomorrow 9:00 AM", "Mon 14 Dec".
  static String relative(DateTime t, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final diff = t.difference(n);
    final today = DateTime(n.year, n.month, n.day);
    final day = DateTime(t.year, t.month, t.day);
    final days = day.difference(today).inDays;
    if (diff.isNegative) {
      final ago = -diff.inMinutes;
      if (ago < 1) return 'just now';
      if (ago < 60) return '$ago min ago';
      if (days == 0) return 'today ${time(t)}';
      if (days == -1) return 'yesterday';
      if (days > -7) return '${-days} days ago';
      return Fmt.day(t);
    }
    if (diff.inMinutes < 1) return 'now';
    if (diff.inMinutes < 60) return 'in ${diff.inMinutes} min';
    if (days == 0) return 'today ${time(t)}';
    if (days == 1) return 'tomorrow ${time(t)}';
    if (days < 7) return '${DateFormat('EEEE').format(t)} ${time(t)}';
    return Fmt.day(t);
  }

  /// "3 days", "5 h", "12 min" — for countdowns.
  static String countdown(Duration d) {
    if (d.isNegative) return 'overdue';
    if (d.inDays >= 2) return '${d.inDays} days';
    if (d.inHours >= 1) return '${d.inHours} h ${d.inMinutes % 60} min';
    return '${d.inMinutes} min';
  }

  static String meters(double m) => m >= 1000 ? '${(m / 1000).toStringAsFixed(1)} km' : '${m.round()} m';

  static String minutes(int m) => m < 60 ? '$m min' : '${m ~/ 60} h ${m % 60 == 0 ? '' : '${m % 60} min'}'.trim();

  static String bytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  static String pct(num v, [int digits = 1]) => '${v.toStringAsFixed(digits)}%';

  static String greeting([DateTime? now]) {
    final h = (now ?? DateTime.now()).hour;
    if (h < 5) return 'Working late';
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  /// "NF23CS001" → "•••••S001" — IDs are only ever shown masked.
  static String masked(String? id) {
    if (id == null || id.isEmpty) return '—';
    if (id.length <= 4) return id;
    return '${'•' * (id.length - 4)}${id.substring(id.length - 4)}';
  }
}
