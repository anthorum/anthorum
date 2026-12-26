import 'package:anthorum_core/values.dart' show monthNames, weekdayNames;
import 'package:intl/intl.dart';

String isoDay(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

/// "July", or "Jul" when [short]; January is 1.
String monthName(int month, {bool short = false}) =>
    short ? monthNames[month - 1].substring(0, 3) : monthNames[month - 1];

/// "Monday", or "Mon" when [short]; Monday is 1.
String weekdayName(int weekday, {bool short = false}) => short
    ? weekdayNames[weekday - 1].substring(0, 3)
    : weekdayNames[weekday - 1];

/// "Mon, July 6"; the year is appended only when it is not the current year.
// ponytail: English-only names, add intl if localization is ever needed.
String humanDate(DateTime day, {DateTime? now}) {
  final label =
      '${weekdayName(day.weekday, short: true)}, ${monthName(day.month)} ${day.day}';
  return day.year == (now ?? DateTime.now()).year
      ? label
      : '$label, ${day.year}';
}

/// "Mon 5 Oct"; another year has no weekday: "5 Oct 2025". English like every
/// other word of the app, whatever language the phone has.
String compactHumanDate(DateTime day, {DateTime? now}) =>
    day.year == (now ?? DateTime.now()).year
    ? '${weekdayName(day.weekday, short: true)} ${dayMonth(day)}'
    : dayMonthYear(day);

/// A stored timestamp for status lines: 'today 03:01' or '8 Oct 09:05' in
/// local time; text that is not a timestamp is returned as is.
String shortStamp(String raw, {DateTime? now}) {
  final at = DateTime.tryParse(raw)?.toLocal();
  if (at == null) return raw;
  final today = now ?? DateTime.now();
  final hm = DateFormat('HH:mm').format(at);
  return at.year == today.year && at.month == today.month && at.day == today.day
      ? 'today $hm'
      : '${DateFormat('d MMM').format(at)} $hm';
}

/// [at] in this device's time: "09:05" today, else "19 Dec", with the year when
/// it is another one.
String sinceLabel(DateTime at, {DateTime? now}) {
  final local = at.toLocal();
  final today = (now ?? DateTime.now()).toLocal();
  if (isoDay(local) == isoDay(today)) return DateFormat('HH:mm').format(local);
  return local.year == today.year ? dayMonth(local) : dayMonthYear(local);
}

/// How long ago a sync was: "just now", "5 min ago", "3 h ago", "2 d ago".
String syncAgo(DateTime at) {
  final elapsed = DateTime.now().toUtc().difference(at.toUtc());
  if (elapsed.inMinutes < 1) return 'just now';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
  if (elapsed.inDays < 1) return '${elapsed.inHours} h ago';
  return '${elapsed.inDays} d ago';
}

String changesWaiting(int count) =>
    count == 1 ? '1 change waiting' : '$count changes waiting';

String monthYear(DateTime day) => '${monthName(day.month)} ${day.year}';

String dayMonth(DateTime day) =>
    '${day.day} ${monthName(day.month, short: true)}';

String dayMonthYear(DateTime day) => '${dayMonth(day)} ${day.year}';

String monthDay(DateTime day) =>
    '${monthName(day.month, short: true)} ${day.day}';
