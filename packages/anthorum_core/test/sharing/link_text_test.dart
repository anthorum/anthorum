import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  test('a cut link leaves its title as plain text, not as markup', () async {
    final root = await Directory.systemTemp.createTemp('share-links-');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    Future<void> note(String id, String title, String tag, String body) =>
        storage.writeText(
          'notes/$id.typ',
          '''#import "/_system/tylog.typ" as tylog

#show: tylog.note.with(
  id: "$id",
  title: "$title",
  kind: "note",
  date: none,
  tags: ("$tag", ),
  aliases: (),
  project: none,
  properties: (:),
)
$body
''',
        );
    await note('sent', 'Sent', 'class', 'See #tylog.ref-note("home").');
    await note('home', 'C# [draft] @home', 'private', '');
    final package = await buildSharePackage(
      storage,
      await scanVaultStorage(storage),
      const ShareRecord(
        id: 'class',
        name: 'Class',
        select: ShareSelect(tags: ['class']),
      ),
      ownerId: '0' * 32,
      ownerName: 'Owner',
      builtAt: DateTime.utc(2026),
    );
    expect(package.cutLinks, hasLength(1));
    final sent = parseSharePackage(package.zip).files['notes/sent.typ']!;
    expect(utf8.decode(sent), contains(r'See C\# \[draft\] \@home.'));
  });
}
