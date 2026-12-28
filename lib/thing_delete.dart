// Deleting a trip, a project or a book whole, and putting it back exactly.
//
// What goes: the thing, the pages that belong to it and to nothing else, and
// the files only those pages use. Every file is read before the first one is
// deleted; when one deletion is refused, all that went before comes back.

import 'dart:convert';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:crypto/crypto.dart';

import 'removed_by_hand.dart';
import 'things.dart';
import 'unused_pictures.dart';
import 'vault.dart';
import 'write_turns.dart';

class ThingPlan {
  const ThingPlan(this.thing, this.pages, this.files, this.stay);

  final NoteRef thing;

  /// The pages that go, the thing's own page last.
  final List<String> pages;

  /// Pictures and other files that no remaining page names.
  final List<String> files;

  /// Pages that stay because they belong to something else too.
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

/// Whether [thing] may be deleted whole.
bool canDeleteThing(NoteRef thing) => !_kept(thing.path);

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
  // A page that also belongs to something that stays, stays with all of it.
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
      (id) => id != thing.id && !doomed.containsAll(parents[id] ?? const {}),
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

/// What was deleted, held until Undo is no longer offered.
class RemovedThing {
  RemovedThing._(this.vault, this.device, this._files);

  final Vault vault;
  final String device;
  final Map<String, List<int>> _files;

  Iterable<String> get paths => _files.keys;

  /// Writes every file back, byte for byte, and returns those that could not
  /// be. A file that is there again with other content is left as it is and
  /// is among them.
  Future<List<String>> restore([Iterable<String>? only]) async {
    final failed = <String>[];
    final back = <String, List<int>>{};
    for (final path in only ?? _files.keys) {
      final bytes = _files[path]!;
      try {
        await inWriteTurn(vault.storage, path, () async {
          if (await vault.storage.exists(path)) {
            final there = await vault.storage.readBytes(path);
            if (base64.encode(there) != base64.encode(bytes)) {
              throw StateError('$path was written again meanwhile');
            }
            return;
          }
          await vault.writeRestored(path, bytes);
        });
        back[path] = bytes;
      } catch (error, stack) {
        AppLog.instance?.record('put a deleted file back', error, stack);
        failed.add(path);
      }
    }
    try {
      await forgetRemoved(vault.storage, device, _hashes(back));
    } catch (error, stack) {
      // A file that is here again is not deleted by any list.
      AppLog.instance?.record('forget a removed file', error, stack);
    }
    return failed;
  }
}

Map<String, String> _hashes(Map<String, List<int>> files) => {
  for (final MapEntry(key: path, value: bytes) in files.entries)
    path: '${sha256.convert(bytes)}',
};

/// Deletes what [plan] says. [deletePage] deletes one page that still reads
/// [seen]; false or a throw means it did not.
Future<RemovedThing> deleteThingFiles(
  Vault vault,
  ThingPlan plan, {
  required String device,
  required Future<bool> Function(String path, String seen) deletePage,
}) async {
  final files = <String, List<int>>{
    for (final path in [...plan.pages, ...plan.files])
      path: await vault.storage.readBytes(path),
  };
  final removed = RemovedThing._(vault, device, files);
  final gone = <String>[];
  var at = '';
  final busy = removingIn.add(vault.storage.syncIdentity);
  try {
    await recordRemoved(vault.storage, device, _hashes(files));
    for (final path in plan.pages) {
      at = path;
      if (!await deletePage(path, utf8.decode(files[path]!))) {
        throw StateError('$path changed or could not be deleted');
      }
      gone.add(path);
    }
    for (final path in plan.files) {
      at = path;
      await inWriteTurn(vault.storage, path, () => vault.deleteNote(path));
      gone.add(path);
    }
  } catch (error) {
    // The refused one too: it may be half gone.
    var there = true;
    try {
      there = at.isEmpty || await vault.storage.exists(at);
    } catch (error, stack) {
      AppLog.instance?.record('look for a file not deleted', error, stack);
    }
    final lost = await removed.restore([...gone, if (!there) at]);
    // Nothing was deleted in the end: no line may excuse a loss later.
    try {
      await forgetRemoved(vault.storage, device, _hashes(files));
    } catch (error, stack) {
      AppLog.instance?.record('forget a removed file', error, stack);
    }
    throw ThingNotDeleted(error, removed, lost);
  } finally {
    if (busy) removingIn.remove(vault.storage.syncIdentity);
  }
  return removed;
}
