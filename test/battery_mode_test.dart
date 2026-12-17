import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/battery_mode.dart';

void main() {
  test('auto follows the power saver and a low unplugged battery', () {
    const auto = BatteryModeSetting.auto;
    expect(batteryModeReason(auto, null), isNull);
    expect(batteryModeReason(auto, const PowerState(level: 80)), isNull);
    expect(
      batteryModeReason(auto, const PowerState(saver: true, level: 80)),
      'power saver',
    );
    expect(
      batteryModeReason(auto, const PowerState(level: lowBatteryPercent)),
      'low battery',
    );
    expect(
      batteryModeReason(auto, const PowerState(level: 10, charging: true)),
      isNull,
      reason: 'charging is not low',
    );
    expect(batteryModeReason(auto, const PowerState()), isNull);
  });

  test('on and off ignore the power state', () {
    const low = PowerState(saver: true, level: 5);
    expect(batteryModeReason(BatteryModeSetting.off, low), isNull);
    expect(batteryModeReason(BatteryModeSetting.on, null), 'always');
    expect(BatteryModeSetting.parse('on'), BatteryModeSetting.on);
    expect(BatteryModeSetting.parse('bogus'), BatteryModeSetting.auto);
  });

  test('notifies only when the answer changes', () async {
    var power = const PowerState(level: 60);
    final mode = BatteryMode(readPower: () async => power);
    addTearDown(mode.dispose);
    var notified = 0;
    mode.addListener(() => notified++);

    await mode.refresh();
    expect(mode.active, isFalse);
    power = const PowerState(level: 40);
    await mode.refresh();
    expect(notified, 0, reason: 'a level tick above the line is no change');

    power = const PowerState(level: 15);
    await mode.refresh();
    expect((mode.active, mode.reason, notified), (true, 'low battery', 1));

    power = const PowerState(level: 15, charging: true);
    await mode.refresh();
    expect((mode.active, notified), (false, 2));

    mode.setting = BatteryModeSetting.on;
    expect((mode.active, notified), (true, 3));
  });
}
