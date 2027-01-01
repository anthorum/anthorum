// Feature: vaults
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart' show diskFree;
import 'package:anthorum_ui/anthorum_home.dart' show appSupportDirectory;
import 'package:flutter/services.dart';

import 'mac_crash.dart';

const _channel = MethodChannel('org.anthorum.app/exits');

/// Model, system and space of this device, as far as the system says.
Future<Map<String, Object?>> readDevice() async {
  if (Platform.isAndroid) {
    return await _channel.invokeMapMethod<String, Object?>('space') ?? const {};
  }
  final space = await diskFree((await appSupportDirectory()).path);
  return {
    if (space != null) ...{'free': space.free, 'total': space.total},
  };
}

/// Why the system ended the app since [since], in the shape that
/// `ErrorReports.exits` wants. Empty where the system keeps no record.
Future<List<Map<String, Object?>>> readExits(DateTime since) async {
  if (Platform.isAndroid) {
    final ends = await _channel.invokeListMethod<Map>('exits', {
      'since': since.millisecondsSinceEpoch,
    });
    return androidEnds(ends ?? const []);
  }
  if (Platform.isMacOS) {
    return [for (final crash in await macCrashesSince(since)) macEnd(crash)];
  }
  return const [];
}

/// [ends] as ExitReports.kt tells them, without a clean-up of Android's: an app
/// in the back that makes room did not fail.
List<Map<String, Object?>> androidEnds(List<Map> ends) => [
  for (final end in ends)
    if (end['reason'] != 'low_memory' || end['foreground'] != false)
      androidEnd(end.cast()),
];

/// One end as ExitReports.kt tells it.
Map<String, Object?> androidEnd(Map<String, Object?> end) {
  final lines = [...?(end['frames'] as List?)?.cast<String>()];
  // A native crash begins with its signal.
  final signal = end['reason'] == 'crash_native' && lines.isNotEmpty
      ? _signal.stringMatch(lines.first)
      : null;
  if (signal != null) lines.removeAt(0);
  return {
    'type': switch (end['reason']) {
      'crash' => 'AndroidCrash',
      'crash_native' => 'NativeCrash',
      'anr' => 'NotResponding',
      'low_memory' => 'OutOfMemory',
      'init' => 'StartFailed',
      _ => 'EndedByAndroid',
    },
    'value': signal ?? '',
    'at': end['at'],
    'frames': lines,
    'extra': {
      for (final key in const ['foreground', 'pssKb', 'rssKb', 'status'])
        key: ?end[key],
    },
  };
}

final _signal = RegExp(r'^SIG[A-Z0-9]+( [A-Z0-9_?]+)?$');

/// One end as [readMacCrash] tells it.
Map<String, Object?> macEnd(Map<String, Object?> crash) => {
  'type': 'MacCrash',
  'value': '${crash['exception'] ?? ''} ${crash['signal'] ?? ''}'.trim(),
  'at': switch (crash['at']) {
    final String at => DateTime.parse(at).millisecondsSinceEpoch,
    _ => null,
  },
  'frames': crash['frames'],
  if ((crash['version'], crash['build']) case (final version?, final build?))
    'version': '$version+$build',
  'extra': {
    for (final key in const ['namespace', 'code', 'queue', 'images'])
      key: ?crash[key],
  },
};
