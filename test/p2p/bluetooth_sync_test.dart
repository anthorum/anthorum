import 'package:anthorum/p2p/bluetooth_sync.dart';
import 'package:anthorum/widgets/settings/bluetooth_tiles.dart';
import 'package:anthorum/widgets/settings/sync_parts.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_bluetooth.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('nothing starts before the switch is on', () async {
    final phone = FakeBluetooth();
    final sync = phone.sync();
    await sync.follow('a', ['b']);
    expect(phone.running, isNull);

    await sync.choose(true);
    expect(phone.asked, 1);
    expect(phone.running, 'a: b');

    // A device more, then the tunnel stops.
    await sync.follow('a', ['b', 'c']);
    expect(phone.running, 'a: b c');
    await sync.leave();
    expect(phone.running, isNull);

    await sync.follow('a', ['b']);
    await sync.choose(false);
    expect(phone.running, isNull);
  });

  test('a phone without Bluetooth has no switch and is not asked', () async {
    final phone = FakeBluetooth()..supported = false;
    final sync = phone.sync();
    await sync.follow('a', ['b']);
    expect(sync.supported, isFalse);
    expect(phone.running, isNull);

    final desktop = BluetoothSync(android: false);
    await desktop.follow('a', ['b']);
    await desktop.refresh();
    expect(desktop.supported, isFalse);
  });

  test('tells when a paired phone comes near, and how fast it is', () async {
    final phone = FakeBluetooth()..chosen = true;
    final sync = phone.sync();
    await sync.follow('a', ['b']);
    final linked = <String>[];
    sync.linked.listen(linked.add);

    phone.links = [
      {'peer': 'b', 'kind': 'le', 'speed': 0},
    ];
    await phone.tell('linked', 'b');
    await pumpEventQueue();
    expect(linked, ['b']);
    expect(sync.links['b']!.largestFile, 512 * 1024);

    phone.links = [
      {'peer': 'b', 'kind': 'classic', 'speed': 180000},
    ];
    await phone.tell('changed');
    expect(linked, ['b']);
    expect(sync.links['b']!.classic, isTrue);
    expect(sync.links['b']!.largestFile, greaterThan(10 * 1024 * 1024));
  });

  test('says what is missing', () async {
    final phone = FakeBluetooth()..chosen = true;
    final sync = phone.sync();
    String status() => bluetoothStatus(sync, const {'b': 'Pixel 8'});
    phone.granted = false;
    await sync.follow('a', ['b']);
    expect(status(), startsWith('Not allowed yet'));
    phone
      ..granted = true
      ..on = false;
    await sync.refresh();
    expect(status(), "This phone's Bluetooth is off");
    phone
      ..on = true
      ..locationOff = true;
    await sync.refresh();
    expect(status(), startsWith('Turn location on'));
    phone.locationOff = false;
    await sync.refresh();
    expect(status(), startsWith('Ready while Anthorum is open'));
    phone.fault = 'calling out 2';
    await sync.refresh();
    expect(status(), startsWith('Bluetooth does not work right now'));
    phone.links = [
      {'peer': 'b', 'kind': 'le', 'speed': 61200},
    ];
    await sync.refresh();
    expect(status(), startsWith('Connected to Pixel 8 (62 KB/s)'));
  });

  test('speeds read as people say them', () {
    expect(speedLabel(900), '1 KB/s');
    expect(speedLabel(61200), '62 KB/s');
    expect(speedLabel(1400000), '1.4 MB/s');
    expect(routeSuffix('bluetooth'), ' · over Bluetooth');
  });

  testWidgets('the faster kind is one tap on the device page', (tester) async {
    final phone = FakeBluetooth()
      ..chosen = true
      ..links = [
        {'peer': 'b', 'kind': 'le', 'speed': 61200},
      ]
      ..speeds = {
        'b': {'kind': 'le', 'speed': 61200, 'at': 0},
      };
    final sync = phone.sync();
    await sync.follow('a', ['b']);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BluetoothSpeedTiles(bluetooth: sync, nodeId: 'b'),
        ),
      ),
    );
    expect(find.textContaining('62 KB/s'), findsOneWidget);
    await tester.tap(find.text('Use faster Bluetooth'));
    await tester.pumpAndSettle();
    expect(phone.fasterFor, ['b']);
    expect(
      find.text('The other phone looks for this one now.'),
      findsOneWidget,
    );

    phone.links = [
      {'peer': 'b', 'kind': 'classic', 'speed': 180000},
    ];
    await phone.tell('changed');
    await tester.pumpAndSettle();
    expect(find.text('Use faster Bluetooth'), findsNothing);
  });

  test('a switch that fails says so to the person who turned it', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      BluetoothSync.channel,
      (_) async => throw PlatformException(code: 'gone'),
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(BluetoothSync.channel, null),
    );
    await expectLater(
      BluetoothSync(android: true).choose(true),
      throwsA(isA<PlatformException>()),
    );
  });

  test('a fault of the phone is no crash', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          BluetoothSync.channel,
          (_) async => throw PlatformException(code: 'gone'),
        );
    final sync = BluetoothSync(android: true);
    await sync.follow('a', ['b']);
    expect(sync.supported, isFalse);
  });
}
