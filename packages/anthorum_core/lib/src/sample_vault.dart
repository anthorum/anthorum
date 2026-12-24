import 'dart:convert';

import 'storage.dart';

final _dateToken = RegExp(r'__(iso|ymd|ym)_([pm])(\d+)__');

/// Fills in the days of a sample file or path, so the sample always looks
/// like it was written this week: `__iso_p3__` is 2026-12-27 three days from
/// [today], `__ymd_m1__` is 20261223 a day ago and `__ym_m0__` is 2026/12.
String sampleDates(String text, DateTime today) =>
    text.replaceAllMapped(_dateToken, (match) {
      final days = int.parse(match[3]!) * (match[2] == 'm' ? -1 : 1);
      final day = DateTime(today.year, today.month, today.day + days);
      final year = '${day.year}'.padLeft(4, '0');
      final month = '${day.month}'.padLeft(2, '0');
      final date = '${day.day}'.padLeft(2, '0');
      return switch (match[1]) {
        'iso' => '$year-$month-$date',
        'ymd' => '$year$month$date',
        _ => '$year/$month',
      };
    });

/// Writes the sample (made-up notes that show what the app can do) into the
/// empty vault at [storage], dated around [today]. [files] are by path in the
/// vault, with their date tokens still open (docs/sample-vault.md).
Future<void> writeSampleVault(
  VaultStorage storage,
  Map<String, List<int>> files, {
  required DateTime today,
}) async {
  for (final MapEntry(key: path, value: bytes) in files.entries) {
    final target = sampleDates(path, today);
    if (RegExp(r'\.(typ|json|yml|csv)$').hasMatch(path)) {
      await storage.writeText(target, sampleDates(utf8.decode(bytes), today));
    } else {
      await storage.writeBytes(target, bytes);
    }
  }
}
