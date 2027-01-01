import 'dart:convert';
import 'dart:io';

import 'package:anthorum/diagnostics/mac_crash.dart';
import 'package:flutter_test/flutter_test.dart';

const _folder = 'Invented Folder';
const _secret = 'made-up-secret-text';
const _private = '/Users/nobody/$_folder/$_secret';
const _uuid = '00000000-1111-2222-3333-444444444444';

String _report({String build = '7', String queue = 'com.apple.main-thread'}) {
  final header = {
    'app_name': 'Anthorum',
    'app_version': '1.2.3',
    'build_version': build,
    'timestamp': '2026-01-02 03:04:05.00 +0100',
    'name': _secret,
  };
  final body = {
    'captureTime': '2026-01-02 03:04:05.0000 +0100',
    'procPath': _private,
    'userID': _secret,
    'crashReporterKey': _secret,
    'deviceName': _secret,
    'asi': {
      'libsystem_c.dylib': [_private],
    },
    'exception': {
      'type': 'EXC_CRASH',
      'signal': 'SIGABRT',
      'message': _private,
    },
    'termination': {
      'namespace': 'SIGNAL',
      'code': 6,
      'indicator': _secret,
      'byProc': _secret,
    },
    'faultingThread': 1,
    'threads': [
      {
        'name': _secret,
        'frames': [
          {'imageIndex': 0, 'imageOffset': 1, 'symbol': _secret},
        ],
      },
      {
        'name': _secret,
        'queue': queue,
        'threadState': {'x': _secret},
        'frames': [
          {
            'imageIndex': 0,
            'imageOffset': 255,
            'symbol': 'abort',
            'sourceFile': _private,
          },
          {'imageIndex': 0, 'imageOffset': 16, 'symbol': _private},
          for (final image in const [1, 2, 3])
            {'imageIndex': image, 'imageOffset': 1, 'symbol': 'save'},
          for (var i = 0; i < 70; i++) {'imageIndex': 9, 'imageOffset': i},
        ],
      },
    ],
    'usedImages': [
      {
        'name': 'Anthorum',
        'path': '$_private/Anthorum.app/Contents/MacOS/Anthorum',
        'uuid': _uuid,
      },
      {
        'name': 'libsystem_c.dylib',
        'path': '/usr/lib/system/libsystem_c.dylib',
        'uuid': _uuid,
      },
      for (final folder in const ['', '/System/Volumes/Data'])
        {
          'name': 'InventedPlugin.dylib',
          'path': '$folder/Library/Invented/InventedPlugin.dylib',
          'uuid': _uuid,
        },
    ],
  };
  const pretty = JsonEncoder.withIndent('  ');
  return '${jsonEncode(header)}\n${pretty.convert(body)}';
}

void main() {
  test('keeps the crash and nothing private', () {
    final crash = readMacCrash(_report())!;
    final frames = crash['frames'] as List;
    expect(crash, {
      'at': '2026-01-02T02:04:05.000Z',
      'version': '1.2.3',
      'build': '7',
      'exception': 'EXC_CRASH',
      'signal': 'SIGABRT',
      'namespace': 'SIGNAL',
      'code': 6,
      'queue': 'com.apple.main-thread',
      'frames': frames,
      'images': {'Anthorum': _uuid, 'libsystem_c.dylib': _uuid},
    });
    expect(frames, hasLength(60));
    expect(frames.take(6), [
      'Anthorum +0xff abort',
      'Anthorum +0x10',
      'libsystem_c.dylib +0x1 save',
      '? +0x1',
      '? +0x1',
      '? +0x0',
    ]);
    final text = jsonEncode(crash);
    for (final private in [_folder, _secret, 'nobody']) {
      expect(text, isNot(contains(private)));
    }
    expect(readMacCrash(_report(queue: _secret))!['queue'], isNull);
    expect(readMacCrash('not a report'), isNull);
    expect(readMacCrash('{}\n{}'), isNull);
  });

  test('reads the 3 newest files after a time, newest last', () async {
    final folder = Directory.systemTemp.createTempSync('crash');
    addTearDown(() => folder.deleteSync(recursive: true));
    void write(String name, int day, [String? text]) {
      File('${folder.path}/$name')
        ..writeAsStringSync(text ?? _report(build: '$day'))
        ..setLastModifiedSync(DateTime(2026, 1, day));
    }

    for (final day in [9, 11, 12, 13, 14]) {
      write('Anthorum-$day.ips', day);
    }
    write('Anthorum-half.ips', 15, '{');
    write('Other-16.ips', 16);

    final since = DateTime(2026, 1, 10);
    final crashes = await macCrashesSince(since, folder: folder);
    expect([for (final c in crashes) c['build']], ['12', '13', '14']);
    final none = Directory('${folder.path}/none');
    expect(await macCrashesSince(since, folder: none), isEmpty);
  });
}
