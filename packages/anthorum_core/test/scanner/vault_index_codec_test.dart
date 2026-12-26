import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/src/json_pieces.dart';

void main() {
  VaultIndex sample() => VaultIndex(
    notesByPath: {
      'notes/a.typ': const NoteRef(
        id: 'a',
        path: 'notes/a.typ',
        title: 'Alpha',
        outgoingLinks: [],
      ),
    },
    backlinksByTarget: const {},
    tasks: const [],
  );

  test('gzip round trip preserves the index', () {
    final bytes = sample().let(encodeVaultIndexBytes);
    expect(
      bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b,
      isTrue,
      reason: 'index cache must be gzip on disk',
    );
    final decoded = decodeVaultIndexBytes(bytes);
    expect(decoded.notes.single.title, 'Alpha');
  });

  test('plain JSON written by older builds still decodes', () {
    final plain = utf8.encode(jsonEncode(sample().toJson()));
    final decoded = decodeVaultIndexBytes(plain);
    expect(decoded.notes.single.path, 'notes/a.typ');
  });

  test('packing in pieces writes the same index and gives turns', () async {
    final index = VaultIndex(
      notesByPath: {
        for (var i = 0; i < 6000; i++)
          'notes/$i.typ': NoteRef(
            id: '$i',
            path: 'notes/$i.typ',
            title: 'Página "$i" 📎\n',
            tags: ['tag ${i % 7}', 'ação'],
            outgoingLinks: ['${i + 1}'],
          ),
      },
      backlinksByTarget: {
        'notes/2.typ': ['notes/1.typ'],
      },
      issueLines: const {
        'notes/1.typ': ['a', 'b'],
        'notes/2.typ': [],
      },
      tasks: const [
        TaskRef(id: 't', notePath: 'notes/1.typ', text: 'Do', status: 'todo'),
      ],
      synonymsStamp: 'x',
    );
    var turns = 0;
    var packing = true;
    Future<void> others() async {
      while (packing) {
        await Future<void>.delayed(Duration.zero);
        turns++;
      }
    }

    final waiting = others();
    final packed = await packVaultIndex(index);
    packing = false;
    await waiting;

    expect(utf8.decode(gzip.decode(packed.bytes)), jsonEncode(index.toJson()));
    expect(packed.digest, sha256.convert(packed.bytes).toString());
    expect(turns, greaterThan(1), reason: 'a search must not wait for it all');
    expect((await packVaultIndex(index)).digest, packed.digest);
  });

  test('pieces are the text jsonEncode gives', () {
    for (final parts in <Map<String, Object?>>[
      {},
      {'a': 1, 'b': null, 'c': 'x"y'},
      {'list': <Object?>[], 'map': <String, Object?>{}, 'end': true},
      {
        'list': [
          1,
          {
            'b': [2],
          },
          null,
        ],
        'map': {
          'k"': [1],
          'l': {},
        },
      },
    ]) {
      expect(jsonPieces(parts).join(), jsonEncode(parts));
    }
  });
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
