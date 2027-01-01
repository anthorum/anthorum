import 'package:anthorum/sync_when.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone with a clock, a network and a last sync that the test sets.
class _Phone {
  _Phone(Map<String, String> paces, {this.net = 'wifi', DateTime? lastAt}) {
    messenger.setMockMethodCallHandler(SyncWhen.channel, (_) async => net);
    when.start(
      paces: paces,
      lastAt: lastAt,
      save: (_, at) async => kept = at,
      lastSynced: () => synced,
      busy: () => busy,
    );
    when.stop();
  }

  static final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  String net;
  var now = DateTime(2027, 1, 1, 14, 10);
  DateTime? synced;
  DateTime? kept;
  var busy = false;
  late final when = SyncWhen(now: () => now);

  Future<void> goTo(String kind) async {
    net = kind;
    await messenger.handlePlatformMessage(
      SyncWhen.channel.name,
      SyncWhen.channel.codec.encodeMethodCall(MethodCall('changed', kind)),
      (_) {},
    );
  }

  void at(int hour, [int minute = 0, int day = 1]) {
    now = DateTime(2027, 1, day, hour, minute);
    when.look();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    _Phone.messenger.setMockMethodCallHandler(SyncWhen.channel, null);
  });

  test('nothing waits until a person chooses otherwise', () async {
    final phone = _Phone(const {}, net: 'roaming');
    expect(phone.when.holds('a'), isFalse); // Before Android has answered too.
    await phone.when.follow();
    expect(phone.when.holds('a'), isFalse);
    expect(phone.when.summary, 'All the time');
    expect(phone.kept, isNull);
  });

  test('only when I ask: waits on roaming, runs on Wi-Fi', () async {
    final phone = _Phone(const {'roaming': 'asked', 'mobile': 'asked'});
    expect(phone.when.holds('a'), isTrue, reason: 'the network is not known');
    await phone.when.follow();
    expect(phone.when.holds('a'), isFalse);

    var told = 0;
    phone.when.addListener(() => told++);
    await phone.goTo('roaming');
    expect(phone.when.holds('a'), isTrue);
    expect(phone.when.waits, 'Waits: this phone is roaming');
    expect(told, greaterThan(0));
    await phone.goTo('mobile');
    expect(phone.when.waits, 'Waits for Wi-Fi');
    // Bluetooth still works without a network, and costs nothing.
    await phone.goTo('none');
    expect(phone.when.holds('a'), isFalse);
    await phone.goTo('wifi');
    expect(phone.when.waits, isNull);
  });

  test('Sync now opens one box, until what runs has ended', () async {
    final phone = _Phone(const {'roaming': 'asked'}, net: 'roaming');
    await phone.when.follow();
    phone.when.allow('a');
    expect(phone.when.holds('a'), isFalse);
    expect(phone.when.holds('b'), isTrue);
    phone.busy = true;
    phone.at(14, 30);
    expect(phone.when.holds('a'), isFalse);
    phone.busy = false;
    phone.at(14, 31);
    expect(phone.when.holds('a'), isTrue);
  });

  test('every 30 minutes: on the half hour, for five minutes', () async {
    final phone = _Phone(const {'roaming': 'halfHour'}, net: 'wifi');
    await phone.when.follow();
    phone.synced = phone.now;
    await phone.goTo('roaming');
    expect(phone.when.waits, 'Next sync at 14:30');
    phone.at(14, 29);
    expect(phone.when.holds('a'), isTrue);
    phone.at(14, 30);
    expect(phone.when.holds('a'), isFalse);
    expect(phone.kept, phone.now);
    phone.at(14, 36);
    expect(phone.when.holds('a'), isTrue);
    expect(phone.when.waits, 'Next sync at 15:00');
  });

  test('once a day: the next day, or the next half hour when nothing '
      'synced', () async {
    final phone = _Phone(const {
      'wifi': 'day',
    }, lastAt: DateTime(2026, 12, 31, 20));
    await phone.when.follow();
    expect(phone.when.holds('a'), isFalse, reason: 'due since midnight');
    phone.at(14, 16);
    expect(phone.when.waits, 'Next sync at 14:30');
    phone.at(14, 30);
    phone.synced = DateTime(2027, 1, 1, 14, 31);
    phone.at(14, 36);
    expect(phone.when.waits, 'Next sync tomorrow');
    phone.at(23, 59);
    expect(phone.when.holds('a'), isTrue);
    phone.at(0, 1, 2);
    expect(phone.when.holds('a'), isFalse);
  });

  test('leaving Wi-Fi ends the window there', () async {
    final phone = _Phone(const {'wifi': 'halfHour', 'roaming': 'asked'});
    await phone.when.follow();
    expect(phone.when.holds('a'), isFalse);
    await phone.goTo('roaming');
    expect(phone.when.holds('a'), isTrue);
  });

  test('a computer has one choice', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final when = SyncWhen()..start(paces: const {'wifi': 'asked'});
    when.stop();
    expect(when.holds('a'), isTrue);
    expect(when.waits, 'Syncs when you ask');
    expect(when.summary, 'Only when I ask');
  });
}
