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
    return [for (final end in ends ?? const <Map>[]) androidEnd(end.cast())];
  }
  if (Platform.isMacOS) {
    return [for (final crash in await macCrashesSince(since)) macEnd(crash)];
  }
  return const [];
}

/// One end as ExitReports.kt tells it.
Map<String, Object?> androidEnd(Map<String, Object?> end) => {
  'type': switch (end['reason']) {
    'crash' => 'AndroidCrash',
    'crash_native' => 'NativeCrash',
    'anr' => 'NotResponding',
    'low_memory' => 'OutOfMemory',
    'init' => 'StartFailed',
    _ => 'EndedByAndroid',
  },
  'value': '${end['signal'] ?? ''}',
  'at': end['at'],
  'frames': _frames(end['frames']),
  'extra': {
    for (final key in const ['foreground', 'pssKb', 'rssKb', 'status'])
      key: ?end[key],
  },
};

/// One end as [readMacCrash] tells it.
Map<String, Object?> macEnd(Map<String, Object?> crash) => {
  'type': 'MacCrash',
  'value': '${crash['type'] ?? ''} ${crash['signal'] ?? ''}'.trim(),
  'at': crash['at'],
  'frames': _frames(crash['frames']),
  if ((crash['version'], crash['build']) case (final version?, final build?))
    'version': '$version+$build',
  'extra': {
    for (final key in const ['namespace', 'code', 'queue', 'uuids'])
      key: ?crash[key],
  },
};

// Sentry wants the newest call last.
List<Map<String, Object?>> _frames(Object? lines) => [
  for (final line in (lines as List? ?? const []).reversed)
    {'function': '$line', 'in_app': '$line'.contains('anthorum')},
];
