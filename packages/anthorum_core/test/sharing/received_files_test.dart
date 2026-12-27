import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

/// Files that come from other people: they install whole or not at all, and
/// they can't ask for more than a phone has.
class _FailsOn extends LocalVaultStorage {
  _FailsOn(super.root);
  bool Function(String path) fails = (_) => false;

  @override
  Future<void> writeBytes(String path, List<int> bytes) {
    if (fails(path)) throw FileSystemException('disk full', path);
    return super.writeBytes(path, bytes);
  }
}

/// Calls [after] when a file was read.
class _ChangesOn extends LocalVaultStorage {
  _ChangesOn(super.root, this.after);

  final Future<void> Function(String path) after;

  @override
  Future<Uint8List> readBytes(String path) async {
    final bytes = await super.readBytes(path);
    await after(path);
    return bytes;
  }
}

Future<Directory> _dir(String name) async {
  final dir = await Directory.systemTemp.createTemp(name);
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

ReviewPackageContents _review(
  Map<String, String> notes, {
  String share = 'thesis',
  String builtAt = '2026-12-16T00:00:00.000Z',
}) => ReviewPackageContents(
  share: share,
  ownerId: 'owner1',
  reviewer: 'P',
  reviewerId: 'p',
  builtAt: builtAt,
  files: {
    for (final e in notes.entries)
      'mine/reviews/${e.key}.typ': utf8.encode(e.value),
  },
);

String _note(String target, String comment) => renderReviewNote(
  target: target,
  targetTitle: target,
  annotations: [
    Annotation(
      id: 'a-1',
      target: target,
      kind: AnnotationKind.comment,
      quote: 'archive',
      comment: comment,
    ),
  ],
);

/// [package] with [change] made to its manifest.
Uint8List _withManifest(
  Uint8List package,
  void Function(Map<String, Object?> manifest) change,
) {
  final archive = Archive();
  for (final file in ZipDecoder().decodeBytes(package).files) {
    List<int> bytes = file.content;
    if (file.name == 'manifest.json') {
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
      change(json);
      bytes = utf8.encode(jsonEncode(json));
    }
    archive.addFile(ArchiveFile(file.name, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// The person settles the remark right after its note was read.
class _Settles extends LocalVaultStorage {
  _Settles(super.root, this.path);
  final String path;
  var armed = false;

  @override
  Future<Uint8List> readBytes(String path) async {
    final bytes = await super.readBytes(path);
    if (armed && path == this.path) {
      armed = false;
      await writeText(
        path,
        setAnnotationResolved(utf8.decode(bytes), 'a-1', true),
      );
    }
    return bytes;
  }
}

void main() {
  const folder = 'notes/reviews/from-p-thesis';

  test('a remark settled while a newer review is read stays settled', () async {
    final vault = _Settles(await _dir('review-settled-'), '$folder/a.typ');
    await installReview(
      vault,
      _review({'a': _note('a', 'old')}),
      ownerId: 'owner1',
    );
    vault.armed = true;
    await expectLater(
      installReview(
        vault,
        _review({'a': _note('a', 'old')}, builtAt: '2026-12-17T00:00:00.000Z'),
        ownerId: 'owner1',
      ),
      throwsStateError,
    );
    final mark = parseAnnotations(await vault.readText('$folder/a.typ')).single;
    expect(mark.resolved, isTrue);
  });

  group('a review that cannot be written whole', () {
    for (final (what, blocked) in [
      ('a note', '$folder/b.typ'),
      ('the record', '_system/reviews/from-p-thesis.json'),
    ]) {
      test('leaves the earlier one: $what', () async {
        final vault = _FailsOn(await _dir('review-owner-'));
        await installReview(
          vault,
          _review({'a': _note('a', 'old'), 'dropped': _note('d', 'old')}),
          ownerId: 'owner1',
        );
        final next = _review({
          'a': _note('a', 'new'),
          'b': _note('b', 'new'),
        }, builtAt: '2026-12-17T00:00:00.000Z');

        vault.fails = (path) => path == blocked;
        await expectLater(
          installReview(vault, next, ownerId: 'owner1'),
          throwsA(isA<FileSystemException>()),
        );
        expect(await vault.readText('$folder/a.typ'), contains('old'));
        expect(await vault.exists('$folder/dropped.typ'), isTrue);
        expect(await vault.exists('$folder/b.typ'), isFalse);

        vault.fails = (_) => false;
        await installReview(vault, next, ownerId: 'owner1');
        expect(await vault.readText('$folder/a.typ'), contains('new'));
        expect(await vault.exists('$folder/dropped.typ'), isFalse);
      });
    }
  });

  group('a review note changed while the next one is installed', () {
    test('stays when the next one leaves the note out', () async {
      final dir = await _dir('review-owner-');
      const dropped = '$folder/dropped.typ';
      final vault = LocalVaultStorage(dir);
      await installReview(
        vault,
        _review({'a': _note('a', 'old'), 'dropped': _note('d', 'old')}),
        ownerId: 'owner1',
      );
      // Read once, for its marks and for what to put back.
      var reads = 0;
      final busy = _ChangesOn(dir, (path) async {
        if (path == dropped && ++reads == 1) {
          await vault.writeText(dropped, _note('d', 'an answer'));
        }
      });
      await expectLater(
        installReview(
          busy,
          _review({
            'a': _note('a', 'new'),
          }, builtAt: '2026-12-17T00:00:00.000Z'),
          ownerId: 'owner1',
        ),
        throwsStateError,
      );
      expect(await vault.readText(dropped), contains('an answer'));
      expect(await vault.readText('$folder/a.typ'), contains('old'));
    });

    test('a damaged record is not taken for a first review', () async {
      final vault = LocalVaultStorage(await _dir('review-owner-'));
      final review = _review({'a': _note('a', 'new')});
      await installReview(vault, review, ownerId: 'owner1');
      await vault.writeText('_system/reviews/from-p-thesis.json', '{"built');
      await expectLater(
        installReview(vault, review, ownerId: 'owner1'),
        throwsStateError,
      );
    });
  });

  group('review times', () {
    Future<LocalVaultStorage> installed(String builtAt) async {
      final vault = LocalVaultStorage(await _dir('review-owner-'));
      await installReview(
        vault,
        _review({'a': _note('a', 'old')}, builtAt: builtAt),
        ownerId: 'owner1',
      );
      return vault;
    }

    test('are compared as times, not as text', () async {
      final vault = await installed('2026-12-16T10:00:00.000Z');
      await installReview(
        vault,
        _review({
          'a': _note('a', 'new'),
        }, builtAt: '2026-12-16T10:00:00.000001Z'),
        ownerId: 'owner1',
      );
      expect(await vault.readText('$folder/a.typ'), contains('new'));
    });

    test('one that cannot be read does not block the next', () async {
      final vault = await installed('2026-12-16T10:00:00.000Z');
      const record = '_system/reviews/from-p-thesis.json';
      await vault.writeText(
        record,
        (await vault.readText(record)).replaceFirst('2026-12-16T', 'zzz'),
      );
      await installReview(
        vault,
        _review({'a': _note('a', 'new')}, builtAt: '2026-12-17T00:00:00.000Z'),
        ownerId: 'owner1',
      );
      expect(await vault.readText('$folder/a.typ'), contains('new'));
    });
  });

  test(
    'a review with a bad time or a note that is not text is refused',
    () async {
      final root = await _dir('review-space-');
      final space = LocalVaultStorage(root);
      await space.writeText(
        '_system/share.json',
        jsonEncode(
          const ShareSpaceRecord(
            id: 'thesis',
            name: 'Thesis',
            owner: 'Ana',
            ownerId: 'owner1',
            version: 1,
            builtAt: '2026-12-15T00:00:00.000Z',
            files: {},
          ).toJson(),
        ),
      );
      await space.writeText('mine/reviews/a.typ', _note('a', 'x'));
      Future<Uint8List> build() async => (await buildReviewPackage(
        space,
        reviewer: 'P',
        reviewerId: 'p',
        builtAt: DateTime.utc(2026, 12, 16),
      )).zip;
      final good = await build();
      expect(parseReviewPackage(good).files, hasLength(1));
      expect(
        () => parseReviewPackage(
          _withManifest(good, (m) => m['builtAt'] = 'zzzz'),
        ),
        throwsFormatException,
      );
      await File(
        '${root.path}/mine/reviews/a.typ',
      ).writeAsBytes([0xff, 0xfe, 0x41]);
      final bad = await build();
      expect(() => parseReviewPackage(bad), throwsFormatException);
    },
  );

  test('one reviewer, one note, two shares: two note ids', () async {
    final vault = LocalVaultStorage(await _dir('review-owner-'));
    final ids = <String>{};
    for (final share in ['thesis', 'draft']) {
      final result = await installReview(
        vault,
        _review({'a': _note('a', 'x')}, share: share),
        ownerId: 'owner1',
      );
      ids.add(
        RegExp(
          r'^  id: "([^"]*)"',
          multiLine: true,
        ).firstMatch(await vault.readText(result.written.single))![1]!,
      );
    }
    expect(ids, {'review-a-from-p-thesis', 'review-a-from-p-draft'});
  });

  test('a mark the owner has settled stays settled', () async {
    final vault = LocalVaultStorage(await _dir('review-settled-'));
    Annotation mark(String id, String comment) => Annotation(
      id: id,
      target: 'a',
      kind: AnnotationKind.comment,
      quote: 'some words',
      comment: comment,
    );
    Future<List<Annotation>> install(String day, List<Annotation> marks) async {
      final result = await installReview(
        vault,
        _review({
          'a': renderReviewNote(
            target: 'a',
            targetTitle: 'A',
            annotations: marks,
          ),
        }, builtAt: '2026-12-${day}T00:00:00Z'),
        ownerId: 'owner1',
      );
      return parseAnnotations(await vault.readText(result.written.single));
    }

    await install('01', [mark('m1', 'x'), mark('m2', 'x')]);
    final path = (await vault.list(
      path: 'notes/reviews',
      recursive: true,
    )).singleWhere((e) => e.path.endsWith('.typ')).path;
    var text = await vault.readText(path);
    for (final id in ['m1', 'm2']) {
      text = setAnnotationResolved(text, id, true);
    }
    await vault.writeText(path, text);
    final next = await install('02', [mark('m1', 'x'), mark('m2', 'changed')]);
    expect({for (final m in next) m.id: m.resolved}, {'m1': true, 'm2': false});
  });

  test(
    'settled marks stay settled when their file gets another name',
    () async {
      final vault = LocalVaultStorage(await _dir('review-renamed-'));
      final note = _note('a(1)', 'x');
      final first = await installReview(
        vault,
        _review({'a-1': note}),
        ownerId: 'owner1',
      );
      await vault.writeText(
        first.written.single,
        setAnnotationResolved(note, 'a-1', true),
      );
      // The reviewer's app writes the mark to the new name, the old file stays.
      final next = await installReview(
        vault,
        _review({
          'a-1': note,
          'a-1-0123456789': note,
        }, builtAt: '2026-12-17T00:00:00.000Z'),
        ownerId: 'owner1',
      );
      for (final path in next.written) {
        final mark = parseAnnotations(await vault.readText(path)).single;
        expect(mark.resolved, isTrue, reason: path);
      }
    },
  );

  test('files sent at the same moment stay under the limit', () async {
    final vault = LocalVaultStorage(await _dir('drops-'));
    var refused = 0;
    await Future.wait([
      for (var i = 0; i < dropMaxWaiting + 5; i++)
        saveDrop(
          vault,
          share: 'family',
          recipient: 'r1',
          name: 'photo$i.jpg',
          bytes: Uint8List.fromList([1]),
        ).then<void>((_) {}, onError: (_) => refused++),
    ]);
    expect(refused, 5);
    expect(
      await pendingDrops(vault, share: 'family', recipient: 'r1'),
      dropMaxWaiting,
    );
  });

  test('a share may not ask for a gigabyte of memory', () async {
    final locked = await ageEncrypt(
      utf8.encode('x'),
      passphrase: 'p',
      scryptLogN: 10,
    );
    // Same length, so only the number changes.
    final greedy = Uint8List.fromList(
      latin1.encode(latin1.decode(locked).replaceFirst(' 10\n', ' 19\n')),
    );
    await expectLater(
      readShareFile(greedy, passphrase: 'p'),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('memory'),
        ),
      ),
    );
  });
}
