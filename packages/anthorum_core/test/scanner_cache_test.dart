import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/maintenance.dart';
import 'package:anthorum_core/index_donor.dart';
import 'package:anthorum_core/scanner.dart';
import 'package:anthorum_core/storage.dart';
import 'package:anthorum_core/vault.dart';

/// Counts reads so a test can assert the scan cache actually skipped a file
/// rather than re-reading and happening to produce the same result.
class _CountingStorage extends VaultStorage {
  _CountingStorage(this.inner);

  final VaultStorage inner;
  final reads = <String>[];

  @override
  Future<Uint8List> readBytes(String path) {
    reads.add(path);
    return inner.readBytes(path);
  }

  @override
  Future<bool> exists(String path) => inner.exists(path);
  @override
  Future<void> createDirectory(String path) => inner.createDirectory(path);
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => inner.list(path: path, recursive: recursive);
  @override
  Future<VaultStorageEntry?> stat(String path) => inner.stat(path);
  @override
  Future<void> writeBytes(String path, List<int> bytes) =>
      inner.writeBytes(path, bytes);
  @override
  Future<void> delete(String path) => inner.delete(path);
  @override
  Future<String> hash(String path) {
    hashes.add(path);
    return inner.hash(path);
  }

  final hashes = <String>[];
}

/// Counts Typst queries. Skipping *those* is what the content-hash gate buys —
/// a re-read is milliseconds, an inspection is a Typst compile.
class _CountingInspector implements TypstInspector {
  final inspected = <String>[];

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    inspected.add(input.path);
    final title = RegExp(
      r'title: "([^"]*)"',
    ).firstMatch(input.source)?.group(1);
    return [
      TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': input.path.split('/').last.replaceFirst('.typ', ''),
          'title': title ?? 'Untitled',
          'kind': 'note',
        },
      ),
    ];
  }
}

String _note(String title) =>
    '#show: tylog.note.with(\n'
    '  id: "a",\n'
    '  title: "$title",\n'
    '  kind: "note",\n'
    ')\n';

void main() {
  group('single read', _singleReadTests);

  late Directory root;
  late _CountingStorage storage;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tylog-scan-cache');
    storage = _CountingStorage(LocalVaultStorage(root));
    await storage.writeText('notes/a.typ', _note('Alpha'));
    await storage.writeText('notes/b.typ', _note('Bravo'));
  });

  tearDown(() => root.delete(recursive: true));

  test('recovery keeps shared-listing metadata inspection working', () async {
    await storage.writeText('notes/.lost.typ.tylog-1.backup', _note('Lost'));
    final entries = await storage.list(recursive: true);
    final inspector = _CountingInspector();
    final index = await scanVaultStorage(
      storage,
      entries: entries,
      inspector: inspector,
    );
    expect(index.notesByPath['notes/lost.typ']?.metadataSource, 'typst-query');
    expect(
      inspector.inspected,
      containsAll(['notes/a.typ', 'notes/b.typ', 'notes/lost.typ']),
    );
  });

  test(
    'an unchanged note is served from cache without being re-read',
    () async {
      final first = await scanVaultStorage(storage);
      expect(first.notes, hasLength(2));

      storage.reads.clear();
      final second = await scanVaultStorage(storage, previous: first);

      expect(
        storage.reads,
        isEmpty,
        reason: 'cache hit must not read the file',
      );
      expect(second.notes.map((n) => n.path), first.notes.map((n) => n.path));
    },
  );

  for (final donorVersion in [11, kVaultIndexVersion]) {
    test(
      'current local cache beats donor v$donorVersion across restart',
      () async {
        const count = 32;
        for (var i = 2; i < count; i++) {
          await storage.writeText('notes/n$i.typ', _note('Note $i'));
        }
        final inspector = _CountingInspector();
        final first = await scanVaultStorage(storage, inspector: inspector);
        expect(first.notes, hasLength(count));
        expect(inspector.inspected, hasLength(count));
        final donor = VaultIndex(
          version: donorVersion,
          notesByPath: first.notesByPath,
          backlinksByTarget: first.backlinksByTarget,
          tasks: first.tasks,
        );
        var previous = first;
        for (var run = 2; run <= 3; run++) {
          storage.reads.clear();
          storage.hashes.clear();
          inspector.inspected.clear();
          var parsed = 0;
          final next = await scanVaultStorage(
            storage,
            inspector: inspector,
            previous: previous,
            donor: donor,
            onParsed: () => parsed++,
          );
          expect(
            storage.reads.where((p) => p.startsWith('notes/')),
            isEmpty,
            reason: 'run $run must not read or re-derive unchanged notes',
          );
          expect(
            storage.hashes,
            isEmpty,
            reason: 'run $run must not hash bodies',
          );
          expect(inspector.inspected, isEmpty);
          expect(parsed, 0);
          for (final path in previous.notesByPath.keys) {
            expect(
              identical(next.notesByPath[path], previous.notesByPath[path]),
              isTrue,
              reason: 'run $run must reuse the derived entry',
            );
          }
          await storage.writeBytes(
            AnthorumVaultPaths.index,
            encodeVaultIndexBytes(next),
          );
          previous = decodeVaultIndexBytes(
            await storage.readBytes(AnthorumVaultPaths.index),
          );
        }
      },
    );
  }

  test(
    'old donor is re-derived once and maintenance persists the upgrade',
    () async {
      final inspector = _CountingInspector();
      final queried = await scanVaultStorage(storage, inspector: inspector);
      await IndexDonorStore(storage).publish(
        'desktop',
        VaultIndex(
          version: 11,
          notesByPath: queried.notesByPath,
          backlinksByTarget: queried.backlinksByTarget,
          tasks: queried.tasks,
        ),
      );
      var maintenance = VaultMaintenance(storage, publishDonor: false);
      storage.reads.clear();
      inspector.inspected.clear();
      final upgraded = await maintenance.buildIndex(
        inspector: inspector,
        deviceId: 'phone',
      );
      expect(upgraded.version, kVaultIndexVersion);
      expect(storage.reads.where((p) => p.startsWith('notes/')), hasLength(2));
      expect(inspector.inspected, isEmpty);
      for (var run = 2; run <= 3; run++) {
        if (run == 3) {
          maintenance = VaultMaintenance(storage, publishDonor: false);
        }
        storage.reads.clear();
        storage.hashes.clear();
        await maintenance.buildIndex(inspector: inspector, deviceId: 'phone');
        expect(storage.reads.where((p) => p.startsWith('notes/')), isEmpty);
        expect(storage.hashes, isEmpty);
        expect(inspector.inspected, isEmpty);
        expect(maintenance.parsedNotes, 0);
      }
    },
  );

  test('force re-reads everything', () async {
    final first = await scanVaultStorage(storage);

    storage.reads.clear();
    await scanVaultStorage(storage, previous: first, force: true);

    expect(storage.reads, containsAll(['notes/a.typ', 'notes/b.typ']));
  });

  test(
    'a stale path is re-read even when its fingerprint is unchanged',
    () async {
      final first = await scanVaultStorage(storage);
      expect(first.notesByPath['notes/a.typ']?.title, 'Alpha');

      // Same byte length, so mtime+size can collide with the previous scan when
      // both land inside one second — exactly the hole `stale` exists to close.
      await storage.writeText('notes/a.typ', _note('Alpry'));

      final second = await scanVaultStorage(
        storage,
        previous: first,
        stale: {'notes/a.typ'},
      );

      expect(second.notesByPath['notes/a.typ']?.title, 'Alpry');
      expect(second.notesByPath['notes/b.typ']?.title, 'Bravo');
    },
  );

  test('stale does not force a rescan of other notes', () async {
    final first = await scanVaultStorage(storage);

    storage.reads.clear();
    await scanVaultStorage(storage, previous: first, stale: {'notes/a.typ'});

    expect(storage.reads, ['notes/a.typ']);
  });

  group('content hash', () {
    /// Restamps every fingerprint the way another device would: same bytes,
    /// different mtime. This is what a laptop-built index looks like to the
    /// phone, where SAF reports its own mtimes.
    VaultIndex asIfBuiltElsewhere(VaultIndex index) => VaultIndex(
      version: index.version,
      notesByPath: {
        for (final entry in index.notesByPath.entries)
          entry.key: entry.value.copyWith(fingerprint: 'foreign-mtime:0'),
      },
      backlinksByTarget: index.backlinksByTarget,
      issueLines: index.issueLines,
      tasks: index.tasks,
    );

    test('a foreign index is reused without re-querying Typst', () async {
      final inspector = _CountingInspector();
      final first = await scanVaultStorage(storage, inspector: inspector);
      expect(inspector.inspected, hasLength(2), reason: 'cold build inspects');

      inspector.inspected.clear();
      storage.reads.clear();
      final second = await scanVaultStorage(
        storage,
        inspector: inspector,
        previous: asIfBuiltElsewhere(first),
      );

      expect(
        inspector.inspected,
        isEmpty,
        reason: 'the bytes are unchanged, so no note needs a Typst query',
      );
      expect(
        storage.reads,
        isEmpty,
        reason: 'hashing does not read via readBytes',
      );
      expect(storage.hashes, containsAll(['notes/a.typ', 'notes/b.typ']));
      expect(second.notesByPath['notes/a.typ']?.title, 'Alpha');
    });

    test(
      'the reused entry re-stamps the cheap gate, so the next scan is free',
      () async {
        final inspector = _CountingInspector();
        final first = await scanVaultStorage(storage, inspector: inspector);
        final second = await scanVaultStorage(
          storage,
          inspector: inspector,
          previous: asIfBuiltElsewhere(first),
        );

        storage.hashes.clear();
        storage.reads.clear();
        await scanVaultStorage(storage, inspector: inspector, previous: second);

        expect(storage.hashes, isEmpty, reason: 'mtime+size gate hits first');
        expect(storage.reads, isEmpty);
      },
    );

    test('changed bytes still fall through to a full re-parse', () async {
      final inspector = _CountingInspector();
      final first = await scanVaultStorage(storage, inspector: inspector);
      final beforeHash = first.notesByPath['notes/a.typ']!.contentHash;
      expect(beforeHash, isNotNull);

      await storage.writeText('notes/a.typ', _note('Alpry'));

      inspector.inspected.clear();
      final second = await scanVaultStorage(
        storage,
        inspector: inspector,
        previous: asIfBuiltElsewhere(first),
      );

      expect(inspector.inspected, ['notes/a.typ']);
      expect(second.notesByPath['notes/a.typ']?.title, 'Alpry');
      expect(
        second.notesByPath['notes/a.typ']?.contentHash,
        isNot(beforeHash),
        reason: 'the stored hash must follow the new bytes',
      );
      expect(second.notesByPath['notes/b.typ']?.contentHash, isNotNull);
    });

    test('a derive-only bump re-derives instead of recompiling', () async {
      // Every index bump this vault has ever had (6, 7, 8, 9) changed
      // derivation and left the query untouched, yet each one made every
      // device recompile the whole vault - 14.2 minutes for 5,086 notes on the
      // P30 - to recover metadata it was already holding.
      final inspector = _CountingInspector();
      final first = await scanVaultStorage(storage, inspector: inspector);
      final olderDerivation = VaultIndex(
        version: kVaultIndexVersion - 1,
        notesByPath: first.notesByPath,
        backlinksByTarget: first.backlinksByTarget,
      );

      inspector.inspected.clear();
      final second = await scanVaultStorage(
        storage,
        inspector: inspector,
        previous: olderDerivation,
      );

      expect(
        inspector.inspected,
        isEmpty,
        reason: 'the queried half is current, so nothing needs compiling',
      );
      expect(second.version, kVaultIndexVersion);
      // And the result is the real thing, not a downgraded entry.
      expect(second.notesByPath['notes/a.typ']?.metadataSource, 'typst-query');
      expect(
        second.notesByPath['notes/a.typ']?.title,
        first.notesByPath['notes/a.typ']?.title,
      );
    });

    test('a derive-only bump normalizes part_of without recompiling', () async {
      final inspector = _PartOfInspector();
      final first = await scanVaultStorage(storage, inspector: inspector);
      final olderDerivation = VaultIndex(
        version: kVaultIndexVersion - 1,
        notesByPath: first.notesByPath,
        backlinksByTarget: first.backlinksByTarget,
      );

      inspector.inspected.clear();
      final second = await scanVaultStorage(
        storage,
        inspector: inspector,
        previous: olderDerivation,
      );

      expect(inspector.inspected, isEmpty);
      expect(second.notesByPath['notes/a.typ']?.partOf, ['par-1']);
      expect(second.version, kVaultIndexVersion);
    });

    test('an entry with no query facts is still a total miss', () async {
      // Pre-version-10 entries have nothing to re-derive from.
      final inspector = _CountingInspector();
      final first = await scanVaultStorage(storage, inspector: inspector);
      final legacy = VaultIndex(
        version: kVaultIndexVersion - 1,
        notesByPath: {
          for (final entry in first.notesByPath.entries)
            entry.key: NoteRef.fromJson(
              entry.value.toJson()..remove('queryFacts'),
            ),
        },
        backlinksByTarget: first.backlinksByTarget,
      );

      inspector.inspected.clear();
      final second = await scanVaultStorage(
        storage,
        inspector: inspector,
        previous: legacy,
      );

      expect(inspector.inspected, hasLength(2));
      expect(second.version, kVaultIndexVersion);
    });

    test('a stale query version is a total miss', () async {
      final inspector = _CountingInspector();
      final first = await scanVaultStorage(storage, inspector: inspector);
      final oldQuery = VaultIndex(
        version: kVaultIndexVersion - 1,
        queryVersion: kVaultQueryVersion - 1,
        notesByPath: first.notesByPath,
        backlinksByTarget: first.backlinksByTarget,
      );

      inspector.inspected.clear();
      await scanVaultStorage(storage, inspector: inspector, previous: oldQuery);

      expect(inspector.inspected, hasLength(2));
    });
  });
}

class _PartOfInspector implements TypstInspector {
  final inspected = <String>[];

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    inspected.add(input.path);
    return [
      const TypstMetadataRecord(
        label: '<tylog-note>',
        value: {
          'schema': 1,
          'entity': 'note',
          'id': 'a',
          'title': 'Alpha',
          'kind': 'note',
          'properties': {
            'part_of': ['[[par-1|Parent One]]'],
          },
        },
      ),
    ];
  }
}

/// The scan reads each note once and hashes those same bytes. If that hash
/// ever disagreed with `storage.hash`, every cached entry would miss and the
/// whole vault would silently re-parse on the next scan.
void _singleReadTests() {
  test('the scanned content hash matches storage.hash exactly', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_hash_');
    addTearDown(() => root.delete(recursive: true));
    final storage = LocalVaultStorage(root);
    await storage.writeText('notes/a.typ', _note('Alpha'));
    // Non-ASCII: the bytes hashed must be the file's bytes, not a re-encoding.
    await storage.writeText('notes/b.typ', _note('Приве́т — ünïcode'));

    final index = await scanVaultStorage(storage);

    for (final note in index.notes) {
      expect(
        note.contentHash,
        await storage.hash(note.path),
        reason: '${note.path} would miss its cache on the next scan',
      );
    }
  });

  test('a note is read once per scan, not twice', () async {
    final root = await Directory.systemTemp.createTemp('anthorum_reads_');
    addTearDown(() => root.delete(recursive: true));
    final storage = _CountingStorage(LocalVaultStorage(root));
    await storage.writeText('notes/a.typ', _note('Alpha'));

    storage.reads.clear();
    storage.hashes.clear();
    await scanVaultStorage(storage);

    expect(
      storage.reads.where((p) => p == 'notes/a.typ'),
      hasLength(1),
      reason: 'readText + storage.hash was two full reads per note',
    );
    expect(storage.hashes, isEmpty, reason: 'the bytes in hand are hashed');
  });
}
