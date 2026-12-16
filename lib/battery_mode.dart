import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Battery mode on phones (LSP.16b, Tinymist's syntax-only practice): while
/// it is on, index scans parse changed notes from source instead of compiling
/// them, the split preview waits for a longer pause before it recompiles, and
/// the semantic search refresh waits. Leaving it re-queries the deferred notes.
///
/// 'auto' (the default) turns it on with the system power saver, or at
/// [lowBatteryPercent] or less while not charging.
enum BatteryModeSetting {
  auto('Automatic'),
  on('Always'),
  off('Never');

  const BatteryModeSetting(this.label);
  final String label;

  static BatteryModeSetting parse(String? name) => values.firstWhere(
    (value) => value.name == name,
    orElse: () => BatteryModeSetting.auto,
  );
}

/// At or below this level, unplugged, 'auto' turns battery mode on.
const lowBatteryPercent = 20;

/// The split preview's recompile pause: normal and in battery mode.
const previewDebounce = Duration(milliseconds: 400);
const batteryPreviewDebounce = Duration(seconds: 2);

@immutable
class PowerState {
  const PowerState({this.saver = false, this.level, this.charging = false});

  factory PowerState.fromMap(Map<Object?, Object?> map) => PowerState(
    saver: map['saver'] == true,
    level: (map['level'] as num?)?.toInt(),
    charging: map['charging'] == true,
  );

  /// The system power saver (Android Battery Saver, iOS Low Power Mode).
  final bool saver;

  /// Percent, null when the phone does not say.
  final int? level;
  final bool charging;

  bool get low => !charging && level != null && level! <= lowBatteryPercent;
}

/// Why battery mode is on, or null when it is off.
String? batteryModeReason(BatteryModeSetting setting, PowerState? power) =>
    switch (setting) {
      BatteryModeSetting.off => null,
      BatteryModeSetting.on => 'always',
      BatteryModeSetting.auto when power?.saver ?? false => 'power saver',
      BatteryModeSetting.auto when power?.low ?? false => 'low battery',
      BatteryModeSetting.auto => null,
    };

/// Reads the phone's power state and decides whether battery mode is on.
///
/// Polls the native bridge on start, on [refresh] (app resume) and every
/// [pollInterval] while running; the call is a cheap system property read.
class BatteryMode extends ChangeNotifier {
  BatteryMode({
    this._setting = BatteryModeSetting.auto,
    Future<PowerState?> Function()? readPower,
    this.pollInterval = const Duration(minutes: 2),
  }) : _readPower = readPower ?? readPlatformPower;

  /// Phones only: desktops and laptops keep full checks.
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static const channel = MethodChannel('org.anthorum.app/power');

  static Future<PowerState?> readPlatformPower() async {
    try {
      final map = await channel.invokeMapMethod<Object?, Object?>('powerState');
      return map == null ? null : PowerState.fromMap(map);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  final Future<PowerState?> Function() _readPower;
  final Duration pollInterval;
  BatteryModeSetting _setting;
  PowerState? _power;
  Timer? _poll;
  bool _disposed = false;

  BatteryModeSetting get setting => _setting;
  PowerState? get power => _power;
  String? get reason => batteryModeReason(_setting, _power);
  bool get active => reason != null;

  set setting(BatteryModeSetting value) {
    if (value == _setting) return;
    _setting = value;
    notifyListeners();
  }

  void start() {
    _poll ??= Timer.periodic(pollInterval, (_) => unawaited(refresh()));
    unawaited(refresh());
  }

  /// Stops polling while the app is in the background.
  void pause() {
    _poll?.cancel();
    _poll = null;
  }

  Future<void> refresh() async {
    final power = await _readPower();
    if (_disposed || power == null) return;
    final before = reason;
    _power = power;
    // Level ticks alone matter only when they change the answer.
    if (reason != before) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    super.dispose();
  }
}
