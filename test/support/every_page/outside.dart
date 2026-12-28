// A book that another app sent, and a deleted vault that can be put back.
import 'dart:convert';
import 'dart:io';

import 'package:anthorum/import/outside_file.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/vault_bin.dart';
import 'package:anthorum/widgets/outside_reader.dart';
import 'package:anthorum/widgets/recently_deleted_page.dart';

import 'every_page.dart';

final Map<String, OpenPage> outsidePages = {
  'OutsideReaderScreen': (context) => openPage(
    context,
    OutsideReaderScreen(
      file: OutsideFile('harbour.fb2', utf8.encode(_book)),
      places: const [
        (id: 'mine', name: 'My notes'),
        (id: 'trip', name: 'Trip together'),
      ],
      place: 'mine',
      onKeep: (_) async => true,
      onTurnIntoPages: (_, _) async => true,
    ),
  ),
  'RecentlyDeletedPage': (context) async {
    final root = Directory.systemTemp.createTempSync('deleted');
    final trip = VaultEntry(
      id: 'trip',
      name: 'Trip together',
      path: (Directory('${root.path}/trip')..createSync()).path,
    );
    final registry = VaultRegistry(File('${root.path}/vaults.json'), [
      trip,
    ], 'trip');
    await VaultBin.of(registry).remove(registry, trip);
    if (context.mounted) {
      await openPage(context, RecentlyDeletedPage(registry: registry));
    }
  },
};

const _book = '''
<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">
<description><title-info><book-title>The harbour</book-title></title-info></description>
<body>
<section><title><p>Morning</p></title><p>The boats came in early.</p></section>
<section><title><p>Evening</p></title><p>The lamps were lit.</p></section>
</body>
</FictionBook>
''';
