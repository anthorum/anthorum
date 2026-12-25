import 'dart:convert';

import 'package:anthorum_core/src/graph_repo_claims.dart';
import 'package:anthorum_core/src/native_edges.dart';
import 'package:anthorum_core/src/repo_map.dart';
import 'package:test/test.dart';

const _sources = {
  'lib/bridge.dart': '''
const _name = 'example.org/files';
const _channel = MethodChannel(_name);

Future<void> save() async {
  await _channel.invokeMethod<void>('save');
  await _channel.invokeListMethod('list');
  // _channel.invokeMethod('commented');
  await _channel.invokeMethod('missing');
  _channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'progress':
        break;
    }
  });
}
''',
  'android/app/src/Main.kt': '''
class Main {
  fun setUp(messenger: Any) {
    val channel = MethodChannel(messenger, "example.org/files")
    channel.setMethodCallHandler { call, result ->
      when (call.method) {
        "save" -> Store().save()
        "unused" -> result.success(when (1) { else -> "not a method" })
      }
    }
    channel.invokeMethod("progress", null)
  }
}
''',
  'android/app/src/Store.kt': '''
// Ghost is only named here.
class Store {
  enum class Mode { A }
  fun save() = "Ghost"
}
''',
  'android/app/src/Ghost.kt': 'class Ghost\n',
  'android/app/src/Screen.kt': '''
/* Ghost */
class Screen(val mode: Store.Mode) {
  val store = Store()
}
''',
  'ios/Runner/App.swift': '''
class App {
  let channel = FlutterMethodChannel(name: "example.org/files", binaryMessenger: m)
  func setUp() {
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "list": Shelf.all()
      default: result(nil)
      }
    }
  }
}
''',
  'ios/Runner/Shelf.swift': '''
struct Shelf {
  static func all() {}
}
''',
  'windows/runner/window.cpp': '''
void Handle(const Call& call) {
  const auto& method = call.method_name();
  if (method == "save") {}
  if (call.method_name().compare("print") == 0) {}
  // if (method == "commented") {}
}
''',
};

void main() {
  test('channel methods, with the used and the unused handler', () {
    final edges = channelEdges(_sources);
    expect(
      {for (final s in edges.sends) (s.method, s.channel, s.direction)},
      {
        ('save', 'example.org/files', 'toPlatform'),
        ('list', 'example.org/files', 'toPlatform'),
        ('missing', 'example.org/files', 'toPlatform'),
        ('progress', 'example.org/files', 'toDart'),
      },
    );
    expect(
      [for (final h in edges.unsentHandlers) '${h.path}:${h.line} ${h.method}'],
      ['android/app/src/Main.kt:7 unused', 'windows/runner/window.cpp:4 print'],
    );
    expect([for (final s in edges.unhandledSends) s.method], ['missing']);
    expect(
      unsentChannelText(_sources, under: ['windows']),
      'Channel methods nobody sends\nwindows/runner/window.cpp:4 print',
    );
  });

  test(
    'a send through a helper, or on another channel of the file, counts',
    () {
      final edges = channelEdges({
        'lib/a.dart': '''
const files = MethodChannel('example.org/files');
const power = MethodChannel('example.org/power');
Future<void> walk() => _send('walk');
Future<void> _send(String name) => files.invokeMethod(name);
Future<void> level() => power.invokeMethod('level');
''',
        'android/Main.kt': '''
class Main {
  fun start() {
    MethodChannel(messenger, "example.org/power").setMethodCallHandler(::other)
    MethodChannel(messenger, "example.org/files").setMethodCallHandler { call, result ->
      when (call.method) {
        "walk" -> {}
        "level" -> {}
        "never" -> {}
      }
    }
  }
}
''',
      });
      expect([for (final h in edges.unsentHandlers) h.method], ['never']);
    },
  );

  test('the map and its claims link native files', () {
    final map = buildRepoMap({
      for (final e in _sources.entries) e.key: utf8.encode(e.value),
    }, repo: 'example/app');
    final claims = repoMapClaims(
      RepoMap.decode(map.encode()),
      at: '2026-01-01',
    );
    final links = {
      for (final c in claims)
        if (c.r == 'calls' || c.r == 'uses_type')
          '${c.s} ${c.r} ${c.o}'.replaceAll('example/app:', ''),
    };
    expect(
      links,
      containsAll([
        'android/app/src/Main.kt#Main calls android/app/src/Store.kt#Store',
        'android/app/src/Screen.kt#Screen calls android/app/src/Store.kt#Store',
        'android/app/src/Screen.kt#Screen uses_type '
            'android/app/src/Store.kt#Store.Mode',
        'ios/Runner/App.swift#App calls ios/Runner/Shelf.swift#Shelf',
        'lib/bridge.dart calls android/app/src/Main.kt',
        'lib/bridge.dart calls ios/Runner/App.swift',
        'lib/bridge.dart calls windows/runner/window.cpp',
        'android/app/src/Main.kt calls lib/bridge.dart',
      ]),
    );
    expect(links.where((l) => l.contains('Ghost')), isEmpty);
    final send = claims.firstWhere(
      (c) => c.o == 'example/app:ios/Runner/App.swift' && c.r == 'calls',
    );
    expect(send.sure, 'inferred');
    expect(send.why, 'platform channel example.org/files, method list');
    expect(send.src.line, 6);
  });
}
