// Jobs of a person who has read nothing, each from start to end on the
// made-up phone, by visible words only (NU.6). What still fails is named in
// the job's own list, which may only get shorter.
import 'dart:async';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/app_mobile.dart' show HomeScreen;
import 'package:anthorum/group_spaces.dart';
import 'package:anthorum/nextcloud_sync.dart' show loadSyncConflicts;
import 'package:anthorum/p2p/p2p_node.dart';
import 'package:anthorum/p2p/pairing_code.dart';
import 'package:anthorum/p2p/partial_files.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/vault_registry.dart';
import 'package:anthorum/widgets/start_page.dart';
import 'package:anthorum/widgets/outside_reader.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show GroupRole, endGroupSpace, readGroupMe, readGroupSpace, setGroupRole;

import '../support/newcomer_app.dart';
import '../support/newcomer_data.dart';
import '../support/newcomer_job.dart';
import '../support/newcomer_network.dart';
import '../support/newcomer_phone.dart';
import '../support/notifications.dart';
import '../support/temp_dir.dart';

/// How a job's phone begins.
/// The messy vault, written once; each job gets its own copy.
late final Directory _messy;

/// The phones of the jobs, deleted when all have run.
final _boxes = <Directory>[];

/// The invitation a friend sent to their shared trip.
late final File _invitation;

void _copy(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final entry in from.listSync(recursive: true)) {
    final path = '${to.path}${entry.path.substring(from.path.length)}';
    if (entry is Directory) {
      Directory(path).createSync(recursive: true);
    } else if (entry is File) {
      File(path).parent.createSync(recursive: true);
      entry.copySync(path);
    }
  }
}

enum Start {
  /// Just installed: the start page.
  fresh,

  /// Their own pages only.
  empty,

  /// The trip with a friend, its book and 300 pages, open.
  messy,
}

class _Phone extends PhoneApp {
  _Phone(super.box, this.begin, this.place, this.write);
  final Start begin;

  /// What the job needs in the person's own pages.
  final Future<void> Function(Directory folder)? write;
  final PhonePlace place;

  @override
  PhonePlace placeFor(String job) => place;

  @override
  Future<void> data(String job) async {
    notes.createSync(recursive: true);
    if (begin == Start.fresh) return;
    final messy = begin == Start.messy;
    if (messy) _copy(_messy, trip);
    // Only their own pages, as after the first start.
    final mine = Vault(notes);
    await mine.ensureCreated();
    await write?.call(notes);
    await VaultRegistry(
      File('${own.path}/vaults.json'),
      [
        VaultEntry(
          id: 'mine',
          name: 'My notes',
          path: notes.path,
          storageKind: 'app-local',
        ),
        if (messy)
          VaultEntry(
            id: 'trip',
            name: tripName,
            path: trip.path,
            storageKind: 'app-local',
          ),
      ],
      messy ? 'trip' : 'mine',
      autoUpdate: false,
      keepSyncingAsked: true,
    ).save();
  }
}

/// The trip of [friend] on this phone too, by the code that [friend] shows.
Future<void> _joinByCode(Job job, SecondPhone friend) async {
  late String code;
  await job.tester.runAsync(() async {
    await writeTrip(friend.folder, book: false);
    await Vault(job.app.notes).saveNote('notes/Secret.typ', 'Only mine.');
    code = PairingCode(
      await friend.showCode(),
      vaultName: tripName,
      space: 'bergen',
    ).encode();
  });
  await job.tap('More');
  await job.tap('Boxes');
  await job.tap('Scan a code');
  await job.tap('Type a code');
  await job.type(code);
  await job.tap('Connect');
  await job.expectWords('Join $tripName');
  await job.type('Rosa');
  await job.tap('Join');
  await job.expectWords('Share $tripName');
  await job.expectWords('Galaxy of Oskar');
  await job.tester.runAsync(friend.sync);
}

/// Runs one job on its own phone and takes it down afterwards.
void _job(
  String name,
  Future<void> Function(Job job) play, {
  required int taps,
  Start begin = Start.messy,
  PhonePlace place = PhonePlace.app,
  Set<String> known = const {},
  Future<void> Function(Directory folder)? write,
}) => testWidgets(name, (tester) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final box = Directory.systemTemp.createTempSync('newcomer');
  final app = _Phone(box, begin, place, write);
  final node = StandInNode('b' * 64, 'Galaxy A24');
  P2pNode.instance = node;
  final partial = PartialFiles.folder;
  PartialFiles.folder = () async => Directory('${box.path}/partial');
  // The PDF engine draws nothing that these jobs read.
  final check = outsidePdfCheck, view = outsidePdfView;
  outsidePdfCheck = (_) async => true;
  outsidePdfView = (_, name, bar) => Scaffold(
    appBar: AppBar(title: Text(name)),
    body: const Center(child: Text('Boiler manual, page 1')),
    bottomNavigationBar: bar,
  );
  try {
    await app.start(tester, name);
    final job = Job(tester, app, taps);
    await job.settle();
    await play(job);
    job.done(known);
    // ignore: avoid_print
    print(
      '$name: ${job.taps} taps, ${job.vaultSaid.length} texts with "vault"'
      '${[for (final text in job.vaultSaid) '\n  $text'].join()}',
    );
  } finally {
    outsidePdfCheck = check;
    outsidePdfView = view;
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(node.close);
    PartialFiles.folder = partial;
    app.system.release();
    // Not deleted here: the phone may still note that it served a sync, and
    // that write would fail in a folder that is gone.
    _boxes.add(box);
  }
}, timeout: const Timeout(Duration(seconds: 90)));

/// Waits until the files say that the job with the id [id] is done.
Future<void> _reached(Job job, String id) async {
  final clock = Stopwatch()..start();
  while (!await job.app.reached(id, job.words())) {
    if (clock.elapsed > const Duration(seconds: 20)) {
      fail('"$id" is not done. On the screen: ${job.words().join(' | ')}');
    }
    await job.settle();
  }
}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  FlutterLocalNotificationsPlatform.instance = NoNotifications();
  setUpAll(() async {
    _messy = Directory.systemTemp.createTempSync('newcomer-vault');
    await writeMessyVault(_messy);
    final theirs = Directory('${_messy.path}-theirs');
    await writeTrip(theirs, book: false);
    await sendGroupFile(
      Vault(theirs).storage,
      GroupFile.invite,
      memberId: 'me',
      share: (bytes) async {
        _invitation = File('${theirs.path}/Bergen Invitation.anthorumsync')
          ..writeAsBytesSync(bytes);
        return true;
      },
    );
  });
  tearDownAll(() async {
    for (final folder in [_messy, ..._boxes]) {
      await deleteTempDir(folder);
    }
  });
  setUp(() {
    HttpOverrides.global = ThisComputerOnly();
    FlutterSecureStorage.setMockInitialValues({});
  });

  _job('open a PDF someone sent', taps: 4, place: PhonePlace.chat, (job) async {
    await job.tap('Boiler manual.pdf');
    await job.tap('Anthorum');
    await job.expectWords('Boiler manual, page 1');
    await job.tap(RegExp('^Keep in '));
    await job.expectWords('Kept in $tripName');
  });

  _job('add an e-book and read it', taps: 6, (job) async {
    await job.tap('New');
    await job.tap('Book or PDF');
    await job.tap('The Lighthouse Cat.epub');
    await job.expectWords(bookBegins);
    await job.tap(RegExp('^Keep in '));
    await job.expectWords('Kept in $tripName');
  });

  _job('find the trip after adding a book', taps: 8, (job) async {
    await job.tap('New');
    await job.tap('Book or PDF');
    await job.tap('The Lighthouse Cat.epub');
    await job.tap('Copy text to my pages');
    await job.expectWords('6 pages in “$tripName”');
    await job.tap('Import');
    await job.expectWords('6 inside');
    // The bar's Back leads to the Library the person came from.
    await job.tap('Back');
    // On the first screen, with no search and no scrolling.
    await job.expectWords(tripPage);
    await job.tap(tripPage);
    await job.expectWords('Our trip in April.');
  });

  _job('take the book out again', taps: 4, (job) async {
    await job.hold('Heat pump manual');
    await job.tap('Delete book');
    await job.tap('Delete');
    await job.expectWords('Deleted Heat pump manual');
    expect(job.sees('Book · 40 chapters'), isFalse);
    await job.expectWords(tripPage);
  });

  _job('take out a book that was open, and put it back', taps: 7, (job) async {
    await job.tap('Heat pump manual');
    await job.tap('Library');
    await job.hold('Heat pump manual');
    await job.tap('Delete book');
    await job.tap('Delete');
    await job.expectWords('Deleted Heat pump manual');
    // Still in the Library, where Undo shows the book again.
    await job.expectWords(tripPage);
    await job.tap('Undo');
    await job.expectWords('Book · 40 chapters');
  });

  _job('delete a space and put it back', taps: 6, (job) async {
    await job.tap(tripName);
    await job.tap(RegExp('^Delete'));
    await job.type('delete');
    await job.tap('Delete');
    await job.tap('Undo');
    await job.expectWords('$tripName” is back');
    expect(job.app.trip.existsSync(), isTrue);
  });

  _job('write a task and tick it', taps: 6, (job) async {
    await job.tap('New');
    await job.tap('Task');
    await job.type('Call the dentist');
    await job.tap('Add');
    await job.expectWords('Task added');
    await job.tap('Tasks');
    await job.tick('Call the dentist');
    await job.expectWords('Done · 1');
  });

  _job('find help', taps: 3, (job) async {
    await job.tap('More');
    await job.tap('Help');
    await job.expectWords('Where everything is');
    await job.tap('Share a trip');
    await job.expectWords('Share with someone');
  });

  _job('share the trip and see a change arrive', taps: 8, (job) async {
    await job.tap('More');
    await job.tap('Share with someone');
    final friend = SecondPhone(
      Directory('${job.app.box.path}/second'),
      P2pNode.instance as StandInNode,
    );
    try {
      expect(await job.until(() => friend.seesCode), isTrue);
      await job.tester.runAsync(friend.scan);
      await job.expectWords('Galaxy of Oskar');
      await job.tester.runAsync(() async {
        await friend.sync();
        final days = await friend.vault.readText('notes/Days.typ');
        await friend.vault.saveNote(
          'notes/Days.typ',
          '$days\nWe leave at noon.\n',
        );
        await friend.sync();
      });
      await job.back();
      // Back leads to the Library, where the job began.
      await job.tap('Days', first: true);
      await job.expectWords('We leave at noon');
      // The friend renames the page that is open here: it stays open.
      await job.tester.runAsync(() async {
        await friend.sync();
        final storage = friend.vault.storage;
        final days = await storage.readText('notes/Days.typ');
        await friend.vault.saveNote(
          'notes/All days.typ',
          days.replaceFirst('title: "Days"', 'title: "All days"'),
        );
        await friend.vault.deleteNote('notes/Days.typ');
        await friend.sync();
      });
      await job.expectWords('“Days” is now called “All days”');
      await job.expectWords('We leave at noon');
      // The friend deletes the page that is open here.
      await job.tester.runAsync(() async {
        await friend.sync();
        await friend.vault.deleteNote('notes/All days.typ');
        await friend.sync();
      });
      await job.expectWords('“All days” was deleted or moved somewhere else');
      expect(find.text('Start writing…'), findsNothing);
    } finally {
      await job.tester.runAsync(friend.close);
    }
  });

  _job('put a page in the trip from its list of pages inside', taps: 10, (
    job,
  ) async {
    await job.tap(tripPage, first: true);
    await job.tap(RegExp(r'^\d+ inside$'));
    await job.tap('Add a page');
    await job.expectWords('Filter pages');
    await job.tester.enterText(find.byType(TextField).last, 'Budg');
    await job.tap('Budget');
    await job.expectWords('“Budget” is now in “$tripPage”');
    await job.expectWords('4 inside');
  });

  _job(
    'scan the code of a trip from my own pages',
    taps: 8,
    begin: Start.empty,
    (job) async {
      final folder = Directory('${job.app.box.path}/second');
      final friend = SecondPhone(folder, P2pNode.instance as StandInNode);
      try {
        await _joinByCode(job, friend);
        await job.back();
        await job.expectWords(tripName);
        await job.expectWords('Packing list');
        await job.tester.runAsync(() async {
          await friend.sync();
          final names = [
            for (final file in folder.listSync(recursive: true)) file.path,
          ].join('\n');
          expect(names, isNot(contains('Secret')));
          final trip = await readGroupSpace(friend.vault.storage);
          expect(
            trip!.members.map((m) => m.name),
            unorderedEquals(['Me', 'Rosa']),
          );
          // Its own device goes under its person by itself.
          expect(trip.member('me')!.devices, hasLength(1));
          expect(await readGroupMe(friend.vault.storage), 'me');
          expect(await loadSyncConflicts(friend.vault), isEmpty);
        });
      } finally {
        await job.tester.runAsync(friend.close);
      }
    },
  );

  for (final first in [false, true]) {
    _job(
      'scan the code of a box that nobody shares yet'
      '${first ? ', on the first start page' : ''}',
      taps: 7,
      begin: Start.empty,
      (job) async {
        final folder = Directory('${job.app.box.path}/second');
        final friend = SecondPhone(folder, P2pNode.instance as StandInNode);
        try {
          late String code;
          await job.tester.runAsync(() async {
            await Vault(job.app.notes).saveNote('notes/Secret.typ', 'Mine.');
            code = PairingCode(
              await friend.showCode(),
              vaultName: 'Garden',
            ).encode();
            await friend.vault.saveNote('notes/Tomatoes.typ', 'Water them.');
          });
          final dynamic home = job.tester.state(find.byType(HomeScreen));
          final registry = home.vaultRegistry as VaultRegistry;
          Future<void> scan() async {
            if (first) {
              unawaited(
                home.connectStartForTesting(StartWay.code) as Future<void>,
              );
              await job.settle();
            } else {
              await job.tap('More');
              await job.tap('Boxes');
              await job.tap('Scan a code');
            }
            await job.tap('Type a code');
            await job.type(code);
            await job.tap('Connect');
          }

          await scan();
          await job.expectWords('Galaxy of Oskar');
          await job.tester.runAsync(friend.sync);
          await job.back();
          await job.tap('Library');
          await job.expectWords('Tomatoes');
          expect(registry.active.name, 'Garden');
          expect(registry.entries.map((e) => e.name), ['My notes', 'Garden']);
          expect(
            File('${registry.active.path}/notes/Secret.typ').existsSync(),
            isFalse,
          );
          expect(
            File('${job.app.notes.path}/notes/Tomatoes.typ').existsSync(),
            isFalse,
          );
        } finally {
          await job.tester.runAsync(friend.close);
        }
      },
    );
  }

  _job(
    'a code that no longer works leaves no empty box',
    taps: 6,
    begin: Start.empty,
    (job) async {
      final friend = SecondPhone(
        Directory('${job.app.box.path}/second'),
        P2pNode.instance as StandInNode,
      );
      try {
        await job.tap('More');
        await job.tap('Boxes');
        await job.tap('Scan a code');
        await job.tap('Type a code');
        await job.type(const PairingCode('old', vaultName: 'Garden').encode());
        await job.tap('Connect');
        await job.expectWords('Share Garden');
        await job.back();
        final dynamic home = job.tester.state(find.byType(HomeScreen));
        final registry = home.vaultRegistry as VaultRegistry;
        expect(
          await job.until(
            () => registry.entries.length == 1 && registry.active.id == 'mine',
          ),
          isTrue,
        );
      } finally {
        await job.tester.runAsync(friend.close);
      }
    },
  );

  _job('leave a trip, and take it back', taps: 15, begin: Start.empty, (
    job,
  ) async {
    final friend = SecondPhone(
      Directory('${job.app.box.path}/second'),
      P2pNode.instance as StandInNode,
    );
    Future<bool?> rosaLeft() async => await job.tester.runAsync<bool>(() async {
      final trip = await readGroupSpace(friend.vault.storage);
      return trip!.members.singleWhere((m) => m.name == 'Rosa').left;
    });
    try {
      await _joinByCode(job, friend);
      await job.back();
      await job.tester.runAsync(friend.sync);
      expect(await rosaLeft(), isFalse);
      await job.tap(tripName);
      await job.tap('About this box');
      // The page opens before its people and devices are read.
      await job.expectWords('People');
      // Leaving is the last row of the vault's page: a swipe up.
      await job.tester.drag(find.byType(ListView).last, const Offset(0, -600));
      await job.settle();
      await job.tap('Leave…');
      await job.expectWords('The others see that you left');
      await job.tap('Leave');
      await job.expectWords('Deleted “$tripName”');
      expect(await rosaLeft(), isTrue);
      await job.tap('Undo');
      // The menu shows the vaults of the moment it opened: on a busy machine
      // the trip was not back yet.
      await job.expectWords('“$tripName” is back');
      await job.tap('Library');
      await job.tap('My notes');
      await job.tap(tripName);
      // Nothing asks about a trip that they left: Undo took that back.
      await job.expectWords('Packing list');
    } finally {
      await job.tester.runAsync(friend.close);
    }
  });

  _job(
    'a trip that its owner deleted for everyone',
    taps: 9,
    begin: Start.empty,
    (job) async {
      final friend = SecondPhone(
        Directory('${job.app.box.path}/second'),
        P2pNode.instance as StandInNode,
      );
      try {
        await _joinByCode(job, friend);
        await job.back();
        await job.tester.runAsync(() async {
          await friend.sync();
          await endGroupSpace(friend.vault.storage, now: DateTime.now());
          await friend.sync();
        });
        await job.expectWords('“$tripName” has ended');
        await job.expectWords('Me deleted it for everyone');
        await job.tap('Remove from this device');
        await job.expectWords('Deleted “$tripName”');
        // A phone that syncs later brings nothing back.
        await job.tester.runAsync(friend.sync);
        final trip = await job.tester.runAsync(
          () => readGroupSpace(friend.vault.storage),
        );
        expect(trip!.ended, isTrue);
      } finally {
        await job.tester.runAsync(friend.close);
      }
    },
  );

  _job('a trip that this person may only read', taps: 9, begin: Start.empty, (
    job,
  ) async {
    final friend = SecondPhone(
      Directory('${job.app.box.path}/second'),
      P2pNode.instance as StandInNode,
    );
    try {
      await _joinByCode(job, friend);
      await job.back();
      await job.tester.runAsync(() async {
        await friend.sync();
        final trip = (await readGroupSpace(friend.vault.storage))!;
        await setGroupRole(
          friend.vault.storage,
          trip.people.last.id,
          GroupRole.read,
          now: DateTime.now(),
        );
        await friend.sync();
      });
      await job.tap('Days', first: true);
      await job.expectWords('You can read this box');
    } finally {
      await job.tester.runAsync(friend.close);
    }
  });

  _job('choose what the trip opens on', taps: 9, (job) async {
    await job.tap('Days', first: true);
    await job.tap('Page actions');
    await job.tap('Open this box here');
    await job.expectWords('$tripName now opens on “Days”');
    await job.back();
    await job.tap(tripName);
    await job.tap('My notes');
    await job.expectWords('Write something…');
    await job.tap('Library');
    await job.tap('My notes');
    await job.tap(tripName);
    await job.expectWords('breakfast at eight');
  });

  _job(
    'join from an invitation',
    taps: 6,
    begin: Start.empty,
    place: PhonePlace.home,
    known: {
      // NU.9: the Invitation is a file, and the phone shows its whole name. A
      // new ending needs every platform's own file.
      'says ".anthorumsync"',
    },
    (job) async {
      job.app.phone.downloads.add(
        PhoneFile(_invitation, 'application/octet-stream'),
      );
      await job.tap('Files');
      await job.tap(_invitation.uri.pathSegments.last);
      await job.tap('Anthorum');
      await job.type('Rosa');
      await job.tap('Join');
      await job.expectWords('Joined $tripName');
      await job.expectWords(tripName);
      await job.expectWords('Packing list');
    },
  );

  _job('the first ten minutes', taps: 14, begin: Start.empty, (job) async {
    await job.tap('Write something…');
    await job.type('Buy tomatoes for Sunday');
    await job.tap('Make this a task');
    await job.expectWords('Task added');
    await job.tap('Library');
    await job.tap('Calendar');
    await job.expectWords('Mo');
    await job.tap('More');
    await job.tap('Share with someone');
    await job.expectWords('What do you want to share?');
    await job.back();
    await job.tap('More');
    await job.tap('Help');
    await job.expectWords('Where everything is');
  });

  // Abilities that show because the vault has something for them (SIM.4).
  _job(
    'be quizzed on the words on a page',
    taps: 2,
    begin: Start.empty,
    write: writeQuiz,
    (job) async {
      await job.tap('More');
      await job.tap('Flashcards');
      await _reached(job, 'quiz');
    },
  );

  _job('see a family drawn', taps: 3, begin: Start.empty, write: writeFamily, (
    job,
  ) async {
    await job.tap('More');
    await job.tap('Family tree');
    await _reached(job, 'tree');
    await job.back();
    // Leaving the tree keeps how it was looked at, on this phone.
    final kept = File('${job.app.own.path}/vaults.json');
    expect(
      await job.until(() => kept.readAsStringSync().contains('.look')),
      isTrue,
    );
  });

  // The three jobs of Incoming: what it asks, did and remembers (SIM.1).
  _job(
    'answer what Anthorum asks',
    taps: 2,
    begin: Start.empty,
    write: writeQuestion,
    (job) async {
      await job.tap('2 questions in Incoming');
      await job.expectWords('Make it a table');
      await job.tap('Apply');
      await _reached(job, 'question');
    },
  );

  _job(
    'take back what Anthorum changed',
    taps: 4,
    begin: Start.empty,
    write: writeTakeback,
    (job) async {
      await job.tap('More');
      await job.tap('Incoming');
      await job.tap('Did by itself');
      await job.expectWords('Recently auto-fixed');
      await job.tap('Undo');
      await _reached(job, 'takeback');
    },
  );

  _job(
    'make Anthorum forget a wrong name',
    taps: 4,
    begin: Start.empty,
    write: writeWrongName,
    (job) async {
      await job.tap('More');
      await job.tap('Incoming');
      await job.tap('Remembers');
      await job.expectWords(wrongName);
      await job.tap('Forget');
      await _reached(job, 'wrongname');
    },
  );
}
