// Each platform's own file names the kinds the import reads (NU.3).
import 'dart:io';

import 'package:anthorum/import/readable_files.dart';
import 'package:anthorum/open_requests.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String read(String path) => File(path).readAsStringSync();

  test('Android offers Anthorum for a tap on every type', () {
    final filters = read('android/app/src/main/AndroidManifest.xml')
        .split('<intent-filter>')
        .where((filter) => filter.contains('android.intent.action.VIEW"'));
    final types = {
      for (final filter in filters)
        for (final match in RegExp(
          r'<data android:mimeType="([^"]+)"',
        ).allMatches(filter))
          match[1]!,
    };
    expect(types, containsAll(readableMimeTypes.keys));
    // Every ending has a type; .prc has the Mobipocket one, as .mobi does.
    expect({
      ...readableMimeTypes.values,
      'prc',
    }, containsAll(readableExtensions));
  });

  for (final platform in ['macos', 'ios']) {
    test('$platform names every file ending', () {
      final plist = read('$platform/Runner/Info.plist');
      // The system's own names for the two it knows.
      const known = {'pdf': 'com.adobe.pdf', 'epub': 'org.idpf.epub-container'};
      final documents = plist.substring(
        plist.indexOf('<key>CFBundleDocumentTypes</key>'),
      );
      for (final ending in readableExtensions) {
        final type = known[ending];
        if (type != null) {
          expect(documents, contains('<string>$type</string>'));
          continue;
        }
        // Declared here, and the declared type is one the app opens.
        final declared = plist
            .split('<key>UTTypeIdentifier</key>')
            .skip(1)
            .singleWhere((part) => part.contains('<string>$ending</string>'));
        final id = RegExp('<string>([^<]+)</string>').firstMatch(declared)![1];
        expect('<string>$id</string>'.allMatches(plist).length, 2);
      }
    });
  }

  test('the Linux desktop entry and runner name every kind', () {
    final entry = RegExp(
      r'MimeType=([^\\]+)\\n',
    ).firstMatch(read('.github/workflows/linux.yml'))![1]!;
    expect(entry.split(';'), containsAll(readableMimeTypes.keys));
    final runner = read('linux/runner/my_application.cc');
    for (final ending in [...readableExtensions, 'fb2.zip']) {
      expect(runner, contains('".$ending"'));
    }
  });

  test('Windows puts Anthorum in Open with, the default stays', () {
    final reg = windowsShareTypeRegistry(r'C:\Tools\Anthorum.exe');
    for (final ending in readableExtensions) {
      expect(
        reg,
        contains('Classes\\.$ending\\OpenWithProgids]\r\n"Anthorum.Reading"'),
      );
      expect(reg, isNot(contains('Classes\\.$ending]\r\n@="Anthorum')));
    }
  });

  test('a tapped invitation opens Anthorum on every computer', () {
    expect(
      windowsShareTypeRegistry(r'C:\Tools\Anthorum.exe'),
      contains('Classes\\.anthorumsync]\r\n@="Anthorum"'),
    );
    expect(
      read('macos/Runner/Info.plist'),
      contains('<string>anthorumsync</string>'),
    );
    expect(read('linux/runner/my_application.cc'), contains('".anthorumsync"'));
    expect(
      read('.github/workflows/linux.yml'),
      contains('pattern="*.anthorumsync"'),
    );
  });

  test('a book or PDF named at start is taken, a flag is not', () async {
    final requests = OpenRequests.instance..take();
    requests.add(
      [
        '/a/Manual.PDF',
        '--hidden',
        '/a/notes.txt',
      ].where((path) => readableExtension(path) != null),
    );
    expect(requests.take(), ['/a/Manual.PDF']);
  });
}
