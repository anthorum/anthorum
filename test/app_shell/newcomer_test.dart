// The newcomer role on the real app, without a phone: started by
// `dart run button_walk newcomer <job> <out-dir>`; a plain `flutter test` skips it.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:anthorum/app_mobile.dart';
import 'package:anthorum/month_calendar.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/settings/devices_page.dart';
import 'package:button_walk/button_walk.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../support/newcomer_data.dart';
import '../support/newcomer_phone.dart';

void main() {
  final folder = walkFolder();
  if (folder == null) {
    test('newcomer', () {}, skip: 'dart run button_walk newcomer <job> <out>');
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('newcomer', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    HttpOverrides.global = OfflineHttp();
    final app = _Anthorum(folder);
    final outcome = await newcomerIn(folder, tester, app);
    app.system.release();
    await tester.pumpWidget(const SizedBox());
    // The outcome is a finding about the app, not a failed test.
    debugPrint('$outcome');
  }, timeout: Timeout.none);
}

class _Anthorum extends NewcomerApp {
  _Anthorum(this.box);

  final Directory box;
  late final Directory own = Directory('${box.path}/app');
  late final Directory notes = Directory('${own.path}/my-notes');
  late final Directory trip = Directory('${own.path}/trip');
  late final WidgetTester tester;
  late final SystemAnswers system;
  late final NewcomerPhone phone;
  Map<String, String>? _share;

  static const _channel = 'org.anthorum.app/share';

  @override
  Future<void> start(WidgetTester tester, String job) async {
    this.tester = tester;
    own.createSync(recursive: true);
    // The PDF reader of `tool/prefetch_pdfium.sh linux x64`, when it is there.
    final kept = Directory('.dart_tool/hooks_runner/shared/pdfium_dart/build');
    if (kept.existsSync()) {
      Pdfrx.pdfiumModulePath = kept
          .listSync(recursive: true)
          .where((f) => f.path.endsWith('/libpdfium.so'))
          .firstOrNull
          ?.absolute
          .path;
    }
    PathProviderPlatform.instance = _OwnFolders(own.path);
    system = SystemAnswers(
      tester.binding.defaultBinaryMessenger,
      outside: RegExp('anthorum.app/updater'),
      answers: {
        _channel: (call) {
          if (call.method != 'getPendingShare') return null;
          final share = _share;
          _share = null;
          return share;
        },
      },
      outsideCalls: const {
        'org.anthorum.app/': {'open', 'pickTree', 'requestAccess'},
      },
    );
    final files = Directory('${own.path}/phone')..createSync();
    final manual = File('${files.path}/Boiler manual.pdf')
      ..writeAsBytesSync(boilerManual());
    final book = File('${files.path}/The Lighthouse Cat.epub')
      ..writeAsBytesSync(lighthouseCat());
    phone = NewcomerPhone(
      manifest: File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync(),
      sent: PhoneFile(manual, 'application/pdf'),
      downloads: [PhoneFile(book, 'application/epub+zip')],
      give: _give,
    )..place = job == 'pdf' ? PhonePlace.chat : PhonePlace.app;
    FilePickerPlatform.instance = PhoneFilePicker(phone, files);

    final withTrip = const {'trip', 'share', 'delete'}.contains(job);
    if (withTrip) {
      await tester.runAsync(() => writeTrip(trip, book: job == 'trip'));
    }
    await VaultRegistry(
      File('${own.path}/vaults.json'),
      [
        VaultEntry(
          id: 'mine',
          name: 'My notes',
          path: notes.path,
          storageKind: 'app-local',
        ),
        if (withTrip)
          VaultEntry(
            id: 'trip',
            name: tripName,
            path: trip.path,
            storageKind: 'app-local',
          ),
      ],
      withTrip ? 'trip' : 'mine',
      autoUpdate: false,
      keepSyncingAsked: true,
    ).save();
    notes.createSync();
    await tester.pumpWidget(
      NewcomerPhoneView(phone: phone, app: const AnthorumApp()),
    );
    final clock = Stopwatch()..start();
    while (_home?.workspace.index == null) {
      if (clock.elapsed > const Duration(seconds: 60)) {
        throw StateError('The app did not open: ${_home?.workspace.status}');
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  dynamic get _home {
    final home = find.byType(HomeScreen, skipOffstage: false);
    return home.evaluate().isEmpty ? null : tester.state(home);
  }

  Future<void> _give(PhoneFile file) async {
    _share = {'path': file.file.path, 'name': file.name, 'mime': file.mime};
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('shareAvailable'),
      ),
      (_) {},
    );
  }

  @override
  Future<void> back() async {
    if (phone.back()) return;
    final pages = tester.state<NavigatorState>(
      find
          .descendant(
            of: find.byType(AnthorumApp),
            matching: find.byType(Navigator),
          )
          .first,
    );
    if (!await pages.maybePop()) await home();
  }

  @override
  Future<void> home() async => phone.go(PhonePlace.home);

  Iterable<File> _in(Directory vault) => vault.existsSync()
      ? vault
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => !f.path.contains('/.anthorum/'))
      : const [];

  bool _shown(Type page) => find.byType(page).evaluate().isNotEmpty;

  var _devices = false;

  @override
  Future<bool> reached(String job, Iterable<String> seen) async {
    bool says(String text) => seen.any((words) => words.contains(text));
    _devices |= _shown(DevicesPage);
    switch (job) {
      case 'pdf':
        return _in(notes).any((f) => f.path.endsWith('Boiler manual.pdf'));
      case 'book':
        return says(bookBegins);
      case 'trip':
        return tripSays.any(says);
      case 'share':
        // One page as a PDF is not the trip.
        return phone.handedOut.any(
              (sent) => sent.$2 == 'Oskar' && !sent.$1.endsWith('.pdf'),
            ) ||
            _devices;
      case 'delete':
        return !trip.existsSync();
      case 'note':
        return _in(notes).any(
          (f) =>
              f.path.endsWith('.typ') &&
              f.readAsStringSync().toLowerCase().contains('tomato'),
        );
      case 'task':
        return [
          ...?(_home?.workspace.index?.tasks as List?),
        ].any((task) => '${task.text}'.toLowerCase().contains('dentist'));
      case 'calendar':
        return _shown(MonthCalendar);
      case 'help':
        return '${_home?.workspace.entry?.name}'.contains('utorial');
    }
    throw ArgumentError.value(job, 'job');
  }

  @override
  String? get way => [
    if (_devices) 'found Add device (two real phones not tried)',
    for (final (name, who) in phone.handedOut) 'sent $name to $who',
  ].join(', ');
}

class _OwnFolders extends PathProviderPlatform {
  _OwnFolders(this.root);

  final String root;

  Future<String> _folder(String name) async =>
      (await Directory('$root$name').create(recursive: true)).path;

  @override
  Future<String?> getApplicationSupportPath() => _folder('');
  @override
  Future<String?> getApplicationDocumentsPath() => _folder('');
  @override
  Future<String?> getTemporaryPath() => _folder('/tmp');
  @override
  Future<String?> getApplicationCachePath() => _folder('/cache');
  @override
  Future<String?> getExternalStoragePath() => _folder('/external');
  @override
  Future<String?> getDownloadsPath() => _folder('/downloads');
}
