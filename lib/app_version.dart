import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;

/// The day [version] first ran on this device, kept in [support]: the day it
/// was installed or updated, as far as the app can tell. [now] when this is
/// that first run.
Future<DateTime> installedDay(
  Directory support,
  String version, {
  DateTime? now,
}) async {
  final file = File('${support.path}/installed_version.json');
  try {
    if (jsonDecode(await file.readAsString()) case {
      'version': final String was,
      'day': final String day,
    } when was == version) {
      return DateTime.parse(day);
    }
  } on FileSystemException {
    // Not written yet.
  } on FormatException {
    // A cut file is written again.
  }
  final day = now ?? DateTime.now();
  await support.create(recursive: true);
  await file.writeAsString(
    jsonEncode({'version': version, 'day': day.toIso8601String()}),
  );
  return day;
}

Future<String> appVersion() async =>
    RegExp(r'^version:\s*(.+)$', multiLine: true)
        .firstMatch(await rootBundle.loadString('pubspec.yaml'))
        ?.group(1)
        ?.trim() ??
    'unknown';
