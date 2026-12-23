import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:anthorum_core/storage.dart';

import 'play_build.dart';

/// Family AI (decision 0059, AIP.7b): a shared space on an Android phone can
/// send the phone's new screenshots to the owner's AI by itself, on Wi-Fi,
/// each time the space checks for updates (on opening it, and by hand).
///
/// The choice and the last screenshot sent live in the space's own
/// `.anthorum/screenshots-send.json` (device-local, never synced): turning it
/// on starts from that moment, so older screenshots never leave.
const screenshotsSendPath = '.anthorum/screenshots-send.json';

class ScreenshotsSend {
  const ScreenshotsSend({this.on = false, this.since = 0});

  final bool on;

  /// Milliseconds since the epoch of the newest screenshot already sent (or
  /// of the moment sending was turned on).
  final int since;

  Map<String, Object?> toJson() => {'on': on, 'since': since};

  static ScreenshotsSend fromJson(Object? json) => json is Map
      ? ScreenshotsSend(
          on: json['on'] == true,
          since: json['since'] is int ? json['since'] as int : 0,
        )
      : const ScreenshotsSend();
}

Future<ScreenshotsSend> readScreenshotsSend(VaultStorage space) async {
  try {
    if (!await space.exists(screenshotsSendPath)) {
      return const ScreenshotsSend();
    }
    return ScreenshotsSend.fromJson(
      jsonDecode(await space.readText(screenshotsSendPath)),
    );
  } on FormatException {
    return const ScreenshotsSend();
  }
}

Future<void> writeScreenshotsSend(
  VaultStorage space,
  ScreenshotsSend value,
) async {
  await space.createDirectory('.anthorum');
  await space.writeText(screenshotsSendPath, jsonEncode(value.toJson()));
}

/// One screenshot from the phone.
typedef PhoneScreenshot = ({String name, int added, Uint8List bytes});

/// The phone side (Android MediaStore, `ScreenshotsBridge.kt`). Replaceable
/// in tests.
class ScreenshotsSource {
  const ScreenshotsSource();

  static const _channel = MethodChannel('org.anthorum.app/screenshots');

  bool get available => Platform.isAndroid && !playBuild;

  Future<bool> requestAccess() async =>
      available &&
      (await _channel.invokeMethod<bool>('requestAccess') ?? false);

  Future<bool> onWifi() async =>
      available && (await _channel.invokeMethod<bool>('onWifi') ?? false);

  Future<List<PhoneScreenshot>> newerThan(int since, {int limit = 20}) async {
    if (!available) return const [];
    final list =
        await _channel.invokeListMethod<Map>('newScreenshots', {
          'since': since,
          'limit': limit,
        }) ??
        const [];
    return [
      for (final item in list)
        if (item['name'] is String &&
            item['added'] is int &&
            item['bytes'] is Uint8List)
          (
            name: item['name'] as String,
            added: item['added'] as int,
            bytes: item['bytes'] as Uint8List,
          ),
    ];
  }
}

/// Sends screenshots newer than the last one sent, when sending is on and
/// the phone is on Wi-Fi. [send] posts them to the owner's device and returns
/// how many it took. Returns how many were sent. The mark moves only past
/// screenshots the owner's device was asked about, so an offline owner just
/// means a later try.
Future<int> sendNewScreenshots({
  required VaultStorage space,
  required Future<int> Function(List<(String, Uint8List)> files) send,
  ScreenshotsSource source = const ScreenshotsSource(),
}) async {
  final state = await readScreenshotsSend(space);
  if (!state.on || !source.available || !await source.onWifi()) return 0;
  var since = state.since;
  var sent = 0;
  // A few rounds of 20, so a long trip's backlog goes in one check.
  for (var round = 0; round < 5; round++) {
    final shots = await source.newerThan(since);
    if (shots.isEmpty) break;
    sent += await send([for (final s in shots) (s.name, s.bytes)]);
    since = shots.map((s) => s.added).reduce((a, b) => a > b ? a : b);
    await writeScreenshotsSend(space, ScreenshotsSend(on: true, since: since));
    if (shots.length < 20) break;
  }
  return sent;
}
