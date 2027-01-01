// Deleting a trip, a project or a book whole, and putting it back exactly.
//
// What goes: the thing, the pages that belong to it and to nothing else, and
// the files only those pages use. Every file is copied aside before the first
// one is deleted (thing_bin.dart); when one deletion is refused, or the app is
// closed halfway, all that went before comes back.

import 'dart:convert';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_core/project_vault.dart' show ownVaultOf;
import 'package:anthorum_core/unnamed_files.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/vault_storage.dart' show VaultStorage;

import 'nextcloud_sync.dart' show NextcloudSync;
import 'nextcloud_sync/conflict_merge.dart';
import 'removed_by_hand.dart';
import 'thing_bin.dart';
import 'things.dart';
import 'vault.dart';
import 'write_turns.dart';

class ThingPlan {
  const ThingPlan(this.thing, this.pages, this.files, this.stay);

  final NoteRef thing;

  /// The pages that go, the thing's own page last.
  final List<String> pages;

  /// Pictures and other files that no remaining page names.
  final List<String> files;

  /// Pages that stay because they belong to something else too, or are of a
  /// project in its own vault.
  final int stay;

  int get pictures => files.where(_picture).length;
}

bool _picture(String path) => RegExp(
  r'\.(png|jpe?g|gif|svg|webp|bmp|heic)$',
  caseSensitive: false,
).hasMatch(path);

/// Pages with a place of their own, never deleted with a thing.
bool _kept(String path) =>
    !path.endsWith('.typ') ||
    path.startsWith('daily/') ||
    path.startsWith('_system/') ||
    path.startsWith('ext/') ||
    path.startsWith('projects/thesis/');

/// Whether [thing] may be deleted whole. Not the page of a project that has its
/// own vault: that vault would stay, and only this page can put it back.
bool canDeleteThing(NoteRef thing) =>
    !_kept(thing.path) && ownVaultOf(thing) == null;

/// The assets a page names, as vault paths.
Set<String> _named(NoteRef note, String source) => {
  for (final match in RegExp(
    r'"(?:\.\./|/)*(assets/[^"\n]+)"',
  ).allMatches(source))
    match.group(1)!,
  for (final attachment in note.attachments)
    if (attachment.path.replaceFirst(RegExp('^/'), '') case final path
        when path.startsWith('assets/'))
      path,
};

Future<ThingPlan> planThingDelete(
  Vault vault,
  Iterable<NoteRef> notes,
  NoteRef thing,
) async {
  final things = Things(notes);
  final doomed = {thing.id, ...things.members(thing)}
    ..removeWhere((id) => id != thing.id && _kept(things.byId[id]!.path));
  final all = doomed.length;
  // A page that also belongs to something that stays, stays with all of it. So
  // does the page of a project in its own vault: only that can put it back.
  final parents = <String, Set<String>>{};
  for (final MapEntry(key: parent, value: children)
      in things.children.entries) {
    for (final child in children) {
      (parents[child.id] ??= {}).add(parent);
    }
  }
  var before = -1;
  while (before != doomed.length) {
    before = doomed.length;
    doomed.removeWhere(
      (id) =>
          id != thing.id &&
          (ownVaultOf(things.byId[id]!) != null ||
              !doomed.containsAll(parents[id] ?? const {})),
    );
  }
  final pages = [
    for (final id in doomed)
      if (id != thing.id) things.byId[id]!,
    thing,
  ];
  final paths = {for (final page in pages) page.path};
  final named = <String>{};
  for (final page in pages) {
    // A page that can't be read stops here, before anything is deleted.
    named.addAll(_named(page, await vault.storage.readText(page.path)));
  }
  final files = [
    for (final path in await unnamedFiles(vault.storage, named, except: paths))
      if (await vault.storage.exists(path)) path,
  ]..sort();
  return ThingPlan(
    thing,
    [for (final page in pages) page.path],
    files,
    all - doomed.length,
  );
}

/// A deletion was refused. Nothing is gone, unless [lost] names files that
/// could not be written back.
class ThingNotDeleted implements Exception {
  const ThingNotDeleted(this.cause, this.removed, this.lost);

  final Object cause;
  final RemovedThing removed;
  final List<String> lost;

  @override
  String toString() => '$cause';
}

/// What was deleted, and the copies it can be put back from.
class RemovedThing {
  const RemovedThing(this.vault, this.kept);

  final Vault vault;
  final KeptThing kept;

  Iterable<String> get paths => kept.files.keys;

  /// Writes every file back, byte for byte, and returns those that could not
  /// be. A page that was written again meanwhile keeps both texts; another file
  /// with other content is left as it is and is among them. With [newerIsFine]
  /// both are left as they are. The copy of a file that is there goes, so
  /// another try does not bring back what was deleted in between.
  Future<List<String>> restore({
    Iterable<String>? only,
    bool newerIsFine = false,
  }) async {
    final storage = vault.storage;
    final failed = <String>[];
    final missing = <String>[];
    for (final path in only ?? paths) {
      try {
        if (await storage.exists(path)) continue;
      } catch (error, stack) {
        // Perhaps missing. Whether it comes back is settled below, by file.
        AppLog.instance?.record('look for a deleted file', error, stack);
      }
      missing.add(path);
    }
    await NextcloudSync.expectBack(vault, missing);
    for (final path in only ?? paths) {
      try {
        await inWriteTurn(storage, path, () async {
          if (!await storage.exists(path)) {
            final copy = kept.copyOf(path);
            // Put back by an earlier try, and deleted on purpose since.
            if (!await storage.exists(copy)) return;
            await vault.writeRestored(path, await storage.readBytes(copy));
          } else if (!newerIsFine &&
              await storage.hash(path) != kept.files[path]) {
            final copy = kept.copyOf(path);
            // Joined by an earlier try.
            if (!await storage.exists(copy)) return;
            if (!path.endsWith('.typ')) {
              throw StateError('$path was written again meanwhile');
            }
            final both = mergeConflictBlocks(
              conflictBlocks(
                await storage.readText(copy),
                await storage.readText(path),
              ),
              remoteName: 'written after it was deleted',
            );
            await vault.writeRestored(path, utf8.encode(both));
          }
        });
      } catch (error, stack) {
        AppLog.instance?.record('put a deleted file back', error, stack);
        failed.add(path);
      }
    }
    try {
      // Also those that failed: nobody wants them deleted any more.
      await forgetRemoved(storage, kept.device, kept.files);
      if (failed.isEmpty) {
        await dropThing(storage, kept.folder);
      } else {
        // The next try is for the rest. This also makes room for it.
        for (final path in only ?? paths) {
          if (failed.contains(path)) continue;
          final copy = kept.copyOf(path);
          if (await storage.exists(copy)) await storage.delete(copy);
        }
      }
    } catch (error, stack) {
      AppLog.instance?.record('forget a removed file', error, stack);
    }
    if (failed.isEmpty && only == null) _release(this);
    return failed;
  }
}

/// Deletes what [plan] says. [deletePage] deletes one page that still reads
/// [seen]; false or a throw means it did not.
Future<RemovedThing> deleteThingFiles(
  Vault vault,
  ThingPlan plan, {
  required String device,
  required Future<bool> Function(String path, String seen) deletePage,
}) async {
  final storage = vault.storage;
  final kept = await keepThing(
    storage,
    title: plan.thing.title,
    device: device,
    paths: [...plan.pages, ...plan.files],
  );
  final removed = RemovedThing(vault, kept);
  final first = removingIn.add(storage.syncIdentity);
  try {
    await recordRemoved(storage, device, kept.files);
    for (final path in plan.pages) {
      final seen = await storage.readText(kept.copyOf(path));
      if (!await deletePage(path, seen)) {
        throw StateError('$path changed or could not be deleted');
      }
    }
    for (final path in plan.files) {
      await inWriteTurn(storage, path, () async {
        if (await storage.hash(path) != kept.files[path]) {
          throw StateError('$path changed');
        }
        await vault.deleteNote(path);
      });
    }
  } catch (error) {
    // The refused one too: it may be half gone.
    final lost = await removed.restore(newerIsFine: true);
    await _ended(removed, done: lost.isEmpty);
    throw ThingNotDeleted(error, removed, lost);
  } finally {
    if (first) removingIn.remove(storage.syncIdentity);
  }
  await _ended(removed);
  return removed;
}

/// The half done deletions with files still gone, by vault.
final _held = <Object, Set<String>>{};

/// No sync runs in the vault while a deletion is half done: it would send the
/// missing files to the other devices as deleted there.
void _hold(RemovedThing removed) {
  final storage = removed.vault.storage;
  (_held[storage.syncIdentity] ??= {}).add(removed.kept.folder);
  NextcloudSync.stopFor(storage);
}

/// Whether a deletion here is half done, so no other device may be told yet.
bool deletionHalfDone(VaultStorage storage) =>
    _held.containsKey(storage.syncIdentity);

void _release(RemovedThing removed) {
  final storage = removed.vault.storage;
  final held = _held[storage.syncIdentity];
  if (held == null || !held.remove(removed.kept.folder) || held.isNotEmpty) {
    return;
  }
  _held.remove(storage.syncIdentity);
  NextcloudSync.allowAgain(storage);
}

Future<void> _ended(RemovedThing removed, {bool done = true}) async {
  if (!done) _hold(removed);
  try {
    await thingDeleted(removed.vault.storage, removed.kept, done: done);
  } catch (error, stack) {
    // At the next start it counts as half deleted and comes back: nothing is
    // lost.
    AppLog.instance?.record('end a deletion', error, stack);
  }
}

/// When a vault opens: puts back what a stop left half deleted, and removes
/// what was kept for 30 days. Gives the titles of what is back.
Future<List<String>> settleThings(Vault vault) async {
  final back = <String>[];
  for (final kept in await keptThings(vault.storage)) {
    if (!kept.half) continue;
    final removed = RemovedThing(vault, kept);
    // Held before a file is looked at: a failure on the way leaves it held.
    _hold(removed);
    // One that could not be written is tried again at the next start.
    if ((await removed.restore(newerIsFine: true)).isEmpty) {
      back.add(kept.title);
    }
  }
  await pruneThings(vault.storage);
  return back;
}
