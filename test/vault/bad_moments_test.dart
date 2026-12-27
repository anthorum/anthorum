import 'dart:convert';
import 'dart:io';

import 'package:anthorum/audio_note_writes.dart';
import 'package:anthorum/audio/audio_note_doc.dart';
import 'package:anthorum/table/csv_table_source.dart';
import 'package:anthorum/table/entity_table_source.dart';
import 'package:anthorum/task_scheduler.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/workspace_controller.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_digitisation/src/scan_keep.dart';
import 'package:anthorum_scan/anthorum_scan.dart' show Quad;
import 'package:anthorum_ui/table/database_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/bad_moments.dart';

class _Workspace extends WorkspaceController {
  _Workspace(VaultStorage storage)
    : super(taskScheduler: TaskScheduler(), reconcileTasks: (_) async {}) {
    vault = Vault.withStorage(storage);
    entry = const VaultEntry(id: 'v', name: 'V', path: '');
  }

  Future<void> scan() async {
    index = await scanVaultStorage(vault!.storage);
    linkResolver = LinkResolver(index!.notes);
  }

  @override
  Future<void> refreshIndex({
    bool updateStatus = true,
    bool always = false,
  }) async {}
}

String _page(String id, String title, String body, {String kind = 'note'}) =>
    replaceNoteHeader(
      body,
      NoteMetadataDraft(id: id, title: title, kind: kind),
    );

/// Every place that saves, with each of its writes refused, the app stopped
/// there, or another program writing to the page in between: no text is lost,
/// and what did not work is not called done.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<bool> inWorkspace(
    VaultStorage storage,
    Future<bool> Function(_Workspace workspace) act,
  ) async {
    final workspace = _Workspace(storage);
    try {
      await workspace.scan();
      return await act(workspace);
    } finally {
      workspace.dispose();
    }
  }

  /// All [lines] are in the files, each in one page at least.
  Future<Map<String, String>> has(BadTry result, List<String> lines) async {
    final files = await readableFiles(result.disk);
    final all = files.values.join('\n');
    for (final line in lines) {
      expect(all, contains(line), reason: 'files: ${files.keys}');
    }
    return files;
  }

  test('typing in an open page', () async {
    await everyBadMoment(
      outsideAt: 'notes/a.typ',
      prepare: (disk) =>
          disk.writeText('notes/a.typ', _page('a', 'A', 'Old text\n')),
      act: (storage) => inWorkspace(storage, (workspace) async {
        workspace.replaceNote(
          'notes/a.typ',
          await storage.readText('notes/a.typ'),
        );
        workspace.edit('${workspace.source}Typed text\n');
        return workspace.save(syncAfter: false);
      }),
      check: (result) async {
        await has(result, [
          'Old text',
          if (result.worked) 'Typed text',
          ...result.outside,
        ]);
      },
    );
  });

  test('renaming a page', () async {
    await everyBadMoment(
      outsideAt: 'notes/old.typ',
      prepare: (disk) async {
        await disk.writeText('notes/old.typ', _page('a', 'Old', 'Body\n'));
        await disk.writeText('notes/b.typ', _page('b', 'B', 'See [[Old]].\n'));
      },
      act: (storage) => inWorkspace(
        storage,
        (workspace) async =>
            (await workspace.renameNote('notes/old.typ', 'New')).succeeded,
      ),
      check: (result) async {
        final files = await has(result, ['Body', 'See [[', ...result.outside]);
        if (result.worked) expect(files, contains('notes/New.typ'));
      },
    );
  });

  test('joining two pages', () async {
    await everyBadMoment(
      prepare: (disk) async {
        await disk.writeText('notes/keep.typ', _page('k', 'Keep', 'Kept\n'));
        await disk.writeText('notes/gone.typ', _page('g', 'Gone', 'Joined\n'));
        await disk.writeText('notes/b.typ', _page('b', 'B', 'See [[Gone]].\n'));
      },
      act: (storage) => inWorkspace(storage, (workspace) async {
        await workspace.mergeDuplicate(
          await workspace.previewDuplicateMerge(
            'notes/keep.typ',
            'notes/gone.typ',
          ),
        );
        return true;
      }),
      check: (result) async {
        final files = await has(result, ['Kept', 'Joined']);
        if (result.worked) {
          expect(files['notes/keep.typ'], contains('Joined'));
          expect(files, isNot(contains('notes/gone.typ')));
        }
      },
    );
  });

  test('a cell of a CSV table', () async {
    await everyBadMoment(
      outsideAt: 'data/t.csv',
      prepare: (disk) =>
          disk.writeText('data/t.csv', 'Name,Qty\nAna,1\nBo,2\n'),
      act: (storage) async {
        final table = DatabaseController(
          CsvTableSource(storage: storage, path: 'data/t.csv'),
        );
        await table.load();
        final result = await table.commitRow(0, ['Ana', '10']);
        table.dispose();
        return result == SaveResult.saved;
      },
      check: (result) async {
        final files = await has(result, ['Bo,2', ...result.outside]);
        expect(
          files['data/t.csv'],
          anyOf(contains('Ana,10'), result.worked ? isNull : contains('Ana,1')),
        );
      },
    );
  });

  test('a cell of a table of people', () async {
    await everyBadMoment(
      outsideAt: 'notes/ana.typ',
      prepare: (disk) => disk.writeText(
        'notes/ana.typ',
        _page('ana', 'Ana', 'About Ana\n', kind: 'person'),
      ),
      act: (storage) => inWorkspace(storage, (workspace) async {
        final table = DatabaseController(
          EntityTableSource(
            kind: 'person',
            notes: () => workspace.index!.notes,
            mutateNote: workspace.mutateNote,
            createEntity: (_, _) async => null,
          ),
        );
        await table.load();
        final row = List.of(table.data!.rows.first)..[1] = 'ana@example.org';
        final result = await table.commitRow(0, row);
        table.dispose();
        return result == SaveResult.saved;
      }),
      check: (result) async {
        await has(result, [
          'About Ana',
          if (result.worked) 'ana@example.org',
          ...result.outside,
        ]);
      },
    );
  });

  test('a recording', () async {
    final sound = utf8.encode('sound');
    final place = audioNotePlace(DateTime(2026, 12, 26, 10), 'wav');
    Future<bool> save(VaultStorage storage) => inWorkspace(storage, (w) async {
      await writeAudioNote(w, w.vault!, place, bytes: sound, durationMs: 1000);
      return true;
    });
    await everyBadMoment(
      prepare: (disk) => disk.writeText('notes/a.typ', _page('a', 'A', 'x\n')),
      act: save,
      check: (result) async {
        // The recording is still in its spare file until this says it worked.
        if (!result.worked) await save(result.disk);
        expect(await result.disk.readBytes(place.asset), sound);
        final pages = [
          for (final text in (await readableFiles(result.disk)).values)
            if (audioPathOf(text) == place.asset) text,
        ];
        expect(pages, hasLength(1));
      },
    );
  });

  test('the text of a recording', () async {
    const lines = ['First sentence', 'Last sentence'];
    Future<bool> save(VaultStorage storage) => inWorkspace(storage, (w) async {
      final audio = w.index!.notes.singleWhere((note) => note.id == 'sound');
      await createAudioTextPage(w, audio, 'en', lines);
      return true;
    });
    await everyBadMoment(
      prepare: (disk) => disk.writeText(
        'notes/sound.typ',
        _page('sound', 'Sound', '', kind: 'audio'),
      ),
      act: save,
      check: (result) async {
        if (!result.worked) await save(result.disk);
        final files = await has(result, lines);
        expect(
          files.values.where((text) => text.contains(lines.first)),
          hasLength(1),
        );
      },
    );
  });

  test('a scanned page', () async {
    final photo = utf8.encode('photo'), flat = utf8.encode('flat');
    late ScanCollection forms;
    await everyBadMoment(
      prepare: (disk) async {
        ScanKeep.newRun();
        forms = await ScanArchive(disk).createCollection('Forms');
      },
      act: (storage) async {
        final keep = ScanKeep(storage);
        final page = await keep.page(forms.id, photo, Quad.frame(64, 64));
        await ScanArchive(
          storage,
        ).addScan(forms, original: photo, page: flat, id: page.id);
        await keep.drop(page);
        return true;
      },
      check: (result) async {
        // The next start stores what is left.
        ScanKeep.newRun();
        final keep = ScanKeep(result.disk), archive = ScanArchive(result.disk);
        final left = await keep.left(forms.id);
        for (final page in left) {
          await archive.addScan(
            forms,
            original: page.original,
            page: flat,
            id: page.id,
          );
          await keep.drop(page);
        }
        final scans = await archive.scans(forms.id);
        await archive.summariesSaved;
        // Stopped before the photo was on the disk: there was no page yet.
        final none =
            !result.worked &&
            left.isEmpty &&
            RegExp('stopped at write [01] ').hasMatch(result.when);
        expect(scans, hasLength(none ? 0 : 1));
        for (final scan in scans) {
          expect(
            await result.disk.readBytes(scanOriginalPath(forms.id, scan.id)),
            photo,
          );
        }
      },
    );
  });

  test('the checked fields of a scan', () async {
    final photo = utf8.encode('photo');
    late ScanRecord scan;
    await everyBadMoment(
      prepare: (disk) async {
        final archive = ScanArchive(disk);
        final forms = await archive.createCollection('Forms');
        scan = await archive.addScan(forms, original: photo, page: photo);
        await archive.review(scan, fields: {'name': 'First answer'});
      },
      act: (storage) async {
        await ScanArchive(
          storage,
        ).review(scan, fields: {'name': 'Second answer'});
        return true;
      },
      check: (result) async {
        final now = await ScanArchive(
          result.disk,
        ).scan(scan.collection, scan.id);
        expect(
          now?.fields['name'],
          result.worked
              ? 'Second answer'
              : anyOf('First answer', 'Second answer'),
        );
      },
    );
  });

  test('deleting a scan', () async {
    final photo = utf8.encode('photo');
    late ScanRecord scan;
    await everyBadMoment(
      prepare: (disk) async {
        final archive = ScanArchive(disk);
        final forms = await archive.createCollection('Forms');
        scan = await archive.addScan(forms, original: photo, page: photo);
      },
      act: (storage) async {
        await ScanArchive(storage).deleteScan(scan);
        return true;
      },
      check: (result) async {
        if (result.worked) return;
        expect(
          await result.disk.readBytes(
            scanOriginalPath(scan.collection, scan.id),
          ),
          photo,
        );
      },
    );
  });

  test('changes of a group', () async {
    final now = DateTime.utc(2026, 12, 26);
    const space = GroupSpace(
      id: 'group',
      name: 'Group',
      members: [
        GroupMember(id: 'teo', name: 'Teo', transports: ['file']),
        GroupMember(id: 'ana', name: 'Ana', transports: ['file']),
      ],
    );
    Future<void> start(VaultStorage disk) async {
      await disk.writeText('notes/both.typ', '= Both\n');
      await disk.writeText('notes/one.typ', '= One\n');
      await createGroupSpace(disk, space);
    }

    final folder = await Directory.systemTemp.createTemp('bad-moment-teo-');
    addTearDown(() => folder.delete(recursive: true));
    final teo = LocalVaultStorage(folder);
    await start(teo);
    await teo.writeText('notes/both.typ', '= Both\n\nBy Teo\n');
    await teo.writeText('notes/one.typ', '= One\n\nOnly Teo\n');
    await teo.writeText('notes/new.typ', '= New\n');
    final bundle = await buildGroupBundle(teo, memberId: 'teo', now: now);

    await everyBadMoment(
      outsideAt: 'notes/one.typ',
      prepare: (disk) async {
        await start(disk);
        await disk.writeText('notes/both.typ', '= Both\n\nBy Ana\n');
      },
      act: (storage) async {
        await applyGroupBundle(storage, bundle.zip, now: now);
        return true;
      },
      check: (result) async {
        // Opening the file again finishes what was cut short.
        if (!result.worked) {
          await applyGroupBundle(result.disk, bundle.zip, now: now);
        }
        final files = await has(result, [
          'By Ana',
          'By Teo',
          'Only Teo',
          '= New',
          ...result.outside,
        ]);
        expect(
          files.entries.where(
            (file) =>
                file.key.startsWith('notes/') && file.value.contains('By Teo'),
          ),
          hasLength(1),
          reason: 'one copy of his text: ${files.keys}',
        );
        final copies = await groupCopies(result.disk);
        expect(copies.map((copy) => copy.of), contains('notes/both.typ'));
      },
    );
  });

  test('a newer version of a share', () async {
    SharePackageContents version(int number, Map<String, String> files) =>
        SharePackageContents(
          id: 'x',
          name: 'X',
          version: number,
          owner: 'Teo',
          ownerId: '0' * 32,
          builtAt: '2026-12-26T10:00:00.000Z',
          files: {
            for (final file in files.entries) file.key: utf8.encode(file.value),
          },
        );
    final second = version(2, {
      'notes/a.typ': 'A two',
      'notes/b.typ': 'B two',
      'notes/c.typ': 'C two',
    });
    await everyBadMoment(
      outsideAt: 'notes/c.typ',
      prepare: (disk) async {
        await installShare(
          disk,
          version(1, {
            'notes/a.typ': 'A one',
            'notes/b.typ': 'B one',
            'notes/gone.typ': 'Gone',
          }),
        );
        await disk.writeText('notes/b.typ', 'B with my note');
        await disk.writeText('mine/own.typ', 'My own page');
      },
      act: (storage) async {
        await installShare(storage, second);
        return true;
      },
      check: (result) async {
        // Refused at the very end, the version is there already.
        if ((await readShareSpace(result.disk))?.version != 2) {
          await installShare(result.disk, second);
        }
        final files = await has(result, ['B with my note', 'My own page']);
        expect(files['notes/a.typ'], 'A two');
        expect(files['notes/c.typ'], startsWith('C two'));
        expect(files, isNot(contains('notes/gone.typ')));
        expect((await readShareSpace(result.disk))?.version, 2);
      },
    );
  });
}
