// Moving a project (or trip) out of the main vault into a vault of its own,
// and putting it back (docs/project-vaults.md).
//
// The order is what keeps it safe: every file is copied aside and into the new
// vault, every copy is read again and compared, and only then does the first
// one leave the main vault. A small page with the project's id stays there, so
// that links to the project keep working on every device.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';

import '../sync_paths.dart' show isSyncableVaultPath;
import 'annotations.dart' show reviewNotePaths;
import 'attention.dart' show decisionsDir;
import 'board.dart';
import 'corrections.dart' show readDeletionReceipts;
import 'daily_note.dart';
import 'enrich_feedback.dart' show enrichFeedbackDir;
import 'flashcards.dart' show flashcardsDir;
import 'group_space.dart' show groupSpacePath, readGroupMe, readGroupSpace;
import 'models.dart';
import 'mounts.dart';
import 'ontology.dart' show ontologyDir;
import 'passages.dart' show passageSha, readNotesById;
import 'pictures.dart';
import 'removed_by_hand.dart';
import 'scanner.dart';
import 'settings_file.dart';
import 'storage.dart';
import 'table/table_settings.dart' show TableSettings;
import 'unnamed_files.dart';
import 'values.dart' show escapeMarkup, slugify;
import 'write_turns.dart';

/// In the main vault: one record for each project that was moved out.
const movedProjectsDir = '_system/moved-projects';

/// In the project's own vault: which record of the main vault is about it.
const projectVaultMarkerPath = '_system/settings/moved-project.json';

/// On the page that stays in the main vault: the id of the record.
const ownVaultField = 'own_vault';

const _undoRoot = '.anthorum/undo';
const _undoPrefix = 'moved-';
const _bibliographyPath = '_system/bibliography.yml';

/// How long the copies of a finished move are kept.
const _undoKept = Duration(days: 30);

final _tableSettings = TableSettings.sidecarPath('');

String _recordPath(String id) => '$movedProjectsDir/$id.json';
String _undoDir(String id) => '$_undoRoot/$_undoPrefix$id';
String _hash(List<int> bytes) => sha256.convert(bytes).toString();

/// The record id on the page that a moved project left behind; null for any
/// other page.
String? ownVaultOf(NoteRef note) {
  final id = note.properties[ownVaultField];
  return id is String && id.isNotEmpty && !note.path.startsWith(mountPrefix)
      ? id
      : null;
}

/// Pages with a place of their own, which never leave with a project.
bool mayLeaveWithProject(String path) =>
    path.endsWith('.typ') &&
    !path.startsWith('daily/') &&
    !path.startsWith('_system/') &&
    !path.startsWith(mountPrefix) &&
    !path.startsWith('projects/thesis/');

/// A page or board that could go.
class ProjectPart {
  const ProjectPart(
    this.path,
    this.title, {
    required this.goes,
    this.why = '',
    this.files = const {},
  });

  final String path, title;

  /// Goes unless the person says otherwise.
  final bool goes;

  /// Why it is listed though it does not go by itself.
  final String why;

  /// The pictures and other files it uses.
  final Set<String> files;
}

/// What the owner sees before a move. Nothing was changed to make it.
class ProjectChoice {
  const ProjectChoice(this.project, this.pages, this.boards, this.stayingTasks);

  final NoteRef project;

  /// The project's own page first.
  final List<ProjectPart> pages;
  final List<ProjectPart> boards;

  /// Tasks that name the project on pages that stay, such as the journal.
  final int stayingTasks;

  Iterable<ProjectPart> get parts => pages.followedBy(boards);

  Set<String> get chosen => {
    for (final part in parts)
      if (part.goes) part.path,
  };

  /// The files that [paths] use.
  Set<String> filesOf(Set<String> paths) => {
    for (final part in parts)
      if (paths.contains(part.path)) ...part.files,
  };
}

final _assetText = RegExp(r'"(?:\.\./|/)*(assets/[^"\n]+)"');

Set<String> _filesNamed(String text, [NoteRef? note, List<TaskRef>? tasks]) => {
  for (final match in _assetText.allMatches(text))
    if (isSafeVaultPath(match[1]!)) match[1]!,
  if (note != null) ...{
    for (final attachment in note.attachments)
      if (attachment.path.replaceFirst(RegExp('^/+'), '') case final path
          when isSafeVaultPath(path) &&
              isSyncableVaultPath(path) &&
              !path.startsWith('_system/') &&
              !path.endsWith('.typ'))
        path,
    ...picturePaths(note.properties[picturesField]),
  },
  for (final task in tasks ?? const <TaskRef>[]) ...taskPictures(task),
};

/// Lists what belongs to [project]: the pages in it and those whose `project`
/// it is go by themselves; a page that is also in something else, or is only
/// linked with it, is offered.
Future<ProjectChoice> chooseProject(
  VaultStorage storage,
  VaultIndex index,
  NoteRef project,
) async {
  final notes = [
    for (final note in index.notes)
      if (!note.path.startsWith(mountPrefix)) note,
  ];
  final byId = {for (final note in notes) note.id: note};
  final byPath = {for (final note in notes) note.path: note};
  final children = childrenByParent(notes);
  final parents = <String, Set<String>>{};
  for (final MapEntry(key: parent, value: list) in children.entries) {
    for (final child in list) {
      (parents[child.id] ??= {}).add(parent);
    }
  }
  final names = {
    project.id,
    project.title.toLowerCase(),
    for (final alias in project.aliases) alias.toLowerCase(),
  };
  bool named(String? value) =>
      value != null &&
      (value == project.id || names.contains(value.toLowerCase()));

  // Everything in the project, and in what is in it.
  final inside = <String>{project.id};
  final next = [
    project.id,
    for (final note in notes)
      if (named(note.project) && inside.add(note.id)) note.id,
  ];
  while (next.isNotEmpty) {
    for (final child in children[next.removeLast()] ?? const <NoteRef>[]) {
      if (inside.add(child.id)) next.add(child.id);
    }
  }
  inside.removeWhere((id) => !mayLeaveWithProject(byId[id]!.path));
  // A page that is also in something that stays, stays with all below it.
  final goes = {...inside};
  for (var before = -1; before != goes.length;) {
    before = goes.length;
    goes.removeWhere(
      (id) =>
          id != project.id &&
          !goes.containsAll(parents[id] ?? const <String>{}),
    );
  }

  final why = <String, String>{};
  for (final id in inside.difference(goes)) {
    final other = (parents[id] ?? const <String>{})
        .where((parent) => !goes.contains(parent))
        .map((parent) => byId[parent]?.title)
        .nonNulls
        .firstOrNull;
    why[id] = other == null ? 'also somewhere else' : 'also in $other';
  }
  void offer(NoteRef? note, String reason) {
    if (note == null ||
        inside.contains(note.id) ||
        !mayLeaveWithProject(note.path) ||
        note.path.startsWith('notes/reviews/') ||
        const {'person', 'place', 'organization'}.contains(note.kind)) {
      return;
    }
    why.putIfAbsent(note.id, () => reason);
  }

  for (final path in index.backlinksByTarget[project.path] ?? const []) {
    offer(byPath[path], 'links to it');
  }
  for (final link in project.outgoingLinks) {
    offer(byId[link] ?? byPath[link], 'linked from its page');
  }
  var stayingTasks = 0;
  final tasksOn = <String, List<TaskRef>>{};
  for (final task in index.tasks) {
    (tasksOn[task.notePath] ??= []).add(task);
    if (!named(task.project)) continue;
    final page = byPath[task.notePath];
    if (page != null && goes.contains(page.id)) continue;
    if (!task.notePath.startsWith(mountPrefix)) stayingTasks++;
    offer(page, 'has a task of it');
  }

  Future<ProjectPart> page(String id) async {
    final note = byId[id]!;
    return ProjectPart(
      note.path,
      note.title,
      goes: goes.contains(id),
      why: why[id] ?? '',
      files: _filesNamed(
        await storage.readText(note.path),
        note,
        tasksOn[note.path],
      ),
    );
  }

  int byTitle(ProjectPart a, ProjectPart b) =>
      a.title.toLowerCase().compareTo(b.title.toLowerCase());
  final own = await page(project.id);
  final going = [
    for (final id in goes)
      if (id != project.id) await page(id),
  ]..sort(byTitle);
  final offered = [
    for (final id in why.keys)
      if (!goes.contains(id)) await page(id),
  ]..sort(byTitle);

  final boards = <ProjectPart>[];
  final going_ = {
    for (final id in goes) ...[id, byId[id]!.path],
  };
  for (final entry in await storage.list(path: 'boards')) {
    if (entry.isDirectory || !entry.path.endsWith('.board.json')) continue;
    final String text;
    final Board board;
    try {
      text = await storage.readText(entry.path);
      board = parseBoard(text);
    } on FormatException {
      continue; // A damaged board stays where it can be repaired.
    }
    final scoped = board.scopeEntity == project.id;
    final cards = [
      for (final card in board.cards) ?byId[card.ref] ?? byPath[card.ref],
    ];
    final here = cards.where((note) => going_.contains(note.id)).length;
    if (!scoped && here == 0) continue;
    final all = scoped || here == cards.length;
    boards.add(
      ProjectPart(
        entry.path,
        board.title,
        goes: all,
        why: all ? '' : 'also shows other pages',
        files: _filesNamed(text),
      ),
    );
  }
  boards.sort(byTitle);
  return ProjectChoice(
    project,
    [own, ...going, ...offered],
    boards,
    stayingTasks,
  );
}

/// What a move did.
class MovedProject {
  const MovedProject({
    required this.id,
    required this.moved,
    required this.shared,
  });

  /// Null when the project was only copied.
  final String? id;

  /// The files that left, by path with their hash.
  final Map<String, String> moved;

  /// Files that are in both vaults, because pages that stay use them too.
  final Map<String, String> shared;
}

/// A move or a way back that did not happen. The main vault is as it was,
/// unless [lost] names files that could not be written back; the next start
/// tries those again.
class ProjectNotMoved implements Exception {
  const ProjectNotMoved(this.cause, [this.lost = const []]);

  final Object cause;

  /// Each with the reason.
  final List<String> lost;

  @override
  String toString() => lost.isEmpty
      ? '$cause'
      : '$cause. Not back yet: ${lost.join(', ')}. The next start tries again';
}

/// Whether other people are in the vault [storage]: not once sharing has ended
/// or this person has left, though the list still names them. A list that is
/// there and cannot be read counts as shared.
Future<bool> othersInVault(VaultStorage storage) async {
  final space = await readGroupSpace(storage);
  if (space == null) return storage.exists(groupSpacePath);
  if (space.ended || space.people.length < 2) return false;
  final me = await readGroupMe(storage);
  return me == null || !(space.member(me)?.left ?? false);
}

/// Moves the pages and boards [paths] of [index], with the files they use, from
/// [main] into [target], an empty vault. [folder] is where [target] is on this
/// device; the main vault shows its pages from there, read-only.
///
/// With [keep] they are only copied and [main] is not changed at all.
/// Whoever made [target] removes it when this throws [ProjectNotMoved], as for
/// a project that would leave a vault that other people are in.
Future<MovedProject> moveProject({
  required VaultStorage main,
  required VaultStorage target,
  required VaultIndex index,
  required NoteRef project,
  required Set<String> paths,
  required String name,
  required String device,
  String? folder,
  bool keep = false,
  DateTime? now,
  void Function(int done, int total)? onProgress,
}) async {
  if (ownVaultOf(project) != null) {
    throw StateError('${project.title} is in its own box already');
  }
  if (!keep && await othersInVault(main)) {
    throw const ProjectNotMoved(
      'Other people are in this box. A project cannot move out of a shared '
      'box',
    );
  }
  final leaving = {...paths, project.path};
  for (final path in leaving) {
    if (!mayLeaveWithProject(path) && !path.startsWith('boards/')) {
      throw ArgumentError.value(path, 'paths', 'cannot leave the box');
    }
  }
  // The marks a reader made on a page go with it.
  for (final path in [...leaving]) {
    if (!path.endsWith('.typ')) continue;
    for (final id in {path, index.notesByPath[path]?.id ?? path}) {
      for (final marks in reviewNotePaths(id)) {
        if (await main.exists(marks)) leaving.add(marks);
      }
    }
  }
  final tasksOn = <String, List<TaskRef>>{};
  for (final task in index.tasks) {
    (tasksOn[task.notePath] ??= []).add(task);
  }
  final files = <String>{};
  final cited = <String>{};
  for (final path in leaving) {
    final note = index.notesByPath[path];
    files.addAll(_filesNamed(await main.readText(path), note, tasksOn[path]));
    cited.addAll(note?.citations ?? const []);
  }
  files.removeAll(leaving);
  final named = <String>[
    for (final file in files.toList()..sort())
      if (await main.exists(file)) file,
  ];
  final alone = keep
      ? <String>{}
      : (await unnamedFiles(main, named.toSet(), except: leaving)).toSet();
  // No page names the settings of a table: they go where the table goes.
  final here = [...named];
  for (final file in named) {
    if (!file.toLowerCase().endsWith('.csv')) continue;
    final settings = TableSettings.sidecarPath(file);
    if (here.contains(settings) || !await main.exists(settings)) continue;
    here.add(settings);
    if (alone.contains(file)) alone.add(settings);
  }

  final moved = <String, String>{};
  final shared = <String, String>{};
  final all = [...leaving, ...here];
  final id = keep ? null : await _freeId(main, project);
  final undo = id == null ? null : _undoDir(id);
  final Map<String, Object?> settings;
  try {
    for (final (at, path) in all.indexed) {
      onProgress?.call(at, all.length);
      final bytes = await main.readBytes(path);
      final hash = _hash(bytes);
      final goes = leaving.contains(path) || alone.contains(path);
      if (await target.exists(path)) {
        throw StateError('$path is in the new box already');
      }
      await target.writeBytes(path, bytes);
      if (goes && undo != null) {
        await main.writeBytes('$undo/files/$path', bytes);
      }
      (goes ? moved : shared)[path] = hash;
    }
    await _copySettings(main, target, cited);
    settings = await _settingsOf(target);
    // Read again from both sides, after everything was written.
    for (final MapEntry(key: path, value: hash) in {
      ...moved,
      ...shared,
    }.entries) {
      if (_hash(await target.readBytes(path)) != hash) {
        throw StateError('The copy of $path is not the same');
      }
      if (undo != null &&
          moved.containsKey(path) &&
          _hash(await main.readBytes('$undo/files/$path')) != hash) {
        throw StateError('The kept copy of $path is not the same');
      }
    }
    // A copy has no id: nothing here knows of it.
    await target.writeText(
      projectVaultMarkerPath,
      jsonEncode({
        'schema': 1,
        'id': ?id,
        'title': project.title,
        'page': project.path,
      }),
    );
  } catch (error) {
    if (undo != null) await _dropFolder(main, undo);
    throw ProjectNotMoved(error);
  }
  if (id == null) {
    return MovedProject(
      id: null,
      moved: const {},
      shared: {...moved, ...shared},
    );
  }

  // From here the main vault changes.
  final stub = _stubSource(project, name, id);
  final mountsBefore = await main.exists(mountsSettingsPath)
      ? await main.readText(mountsSettingsPath)
      : null;
  final record = <String, Object?>{
    'schema': 1,
    'id': id,
    'title': project.title,
    'vault': name,
    'page': project.path,
    'stub': _bodyHash(stub),
    'movedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
    'files': moved,
    'shared': shared,
    'settings': settings,
    'mounts': ?mountsBefore,
  };
  final first = removingIn.add(main.syncIdentity);
  try {
    await main.writeText('$undo/record.json', jsonEncode(record));
    // There until the move is over: a stop in between is undone.
    await main.writeText('$undo/working', '');
    await recordRemoved(main, device, _withoutPage(moved, project.path));
    await main.writeText(
      _recordPath(id),
      const JsonEncoder.withIndent('  ').convert(record),
    );
    await _mount(main, id, name, folder);
    for (final MapEntry(key: path, value: hash) in moved.entries) {
      await inWriteTurn(main, path, () async {
        if (_hash(await main.readBytes(path)) != hash) {
          throw StateError('$path changed meanwhile');
        }
        if (path == project.path) {
          await main.writeText(path, stub);
        } else {
          await main.delete(path);
        }
      });
    }
    await main.delete('$undo/working');
  } catch (error) {
    throw ProjectNotMoved(error, await _undoMove(main, record, device));
  } finally {
    if (first) removingIn.remove(main.syncIdentity);
  }
  return MovedProject(id: id, moved: moved, shared: shared);
}

Map<String, String> _withoutPage(Map<String, String> files, String page) =>
    {...files}..remove(page);

/// An id that no other main vault gives either: the project's vault is found by
/// it among all vaults of a device. At most 41 characters, as a mount's id.
Future<String> _freeId(VaultStorage main, NoteRef project) async {
  final slug = slugify(
    project.title,
  ).replaceAll(RegExp('[^a-z0-9-]'), '').replaceAll(RegExp('^-+'), '');
  final base = slug.isEmpty
      ? 'project'
      : slug.substring(0, slug.length > 32 ? 32 : slug.length);
  final taken = {for (final mount in await _readMounts(main)) mount.id};
  final random = Random.secure();
  while (true) {
    final end = [for (var i = 0; i < 8; i++) random.nextInt(36)];
    final id = '$base-${end.map((n) => n.toRadixString(36)).join()}';
    if (!taken.contains(id) &&
        !await main.exists(_recordPath(id)) &&
        !await main.exists(_undoDir(id))) {
      return id;
    }
  }
}

Future<List<Mount>> _readMounts(VaultStorage main) async =>
    await main.exists(mountsSettingsPath) ? await readMounts(main) : const [];

/// The main vault reads the project's vault from [folder], as any connected
/// folder: it finds its pages and never writes to them.
Future<void> _mount(
  VaultStorage main,
  String id,
  String name,
  String? folder,
) => inWriteTurn(main, mountsSettingsPath, () async {
  final mounts = await readMounts(main);
  await main.writeText(
    mountsSettingsPath,
    encodeMounts([
      ...mounts,
      Mount(
        id: id,
        name: name,
        source: MountSource(
          kind: 'folder',
          path: folder,
          extra: const {'projectVault': true},
        ),
        push: false,
      ),
    ]),
  );
});

/// Takes the connection out again. [before] is the file as it was before the
/// move, used when nothing else was connected since.
Future<void> _unmount(VaultStorage main, String id, String? before) =>
    inWriteTurn(main, mountsSettingsPath, () async {
      if (!await main.exists(mountsSettingsPath)) return;
      final mounts = await readMounts(main);
      final left = [
        for (final mount in mounts)
          if (mount.id != id) mount,
      ];
      if (left.length == mounts.length) return;
      if (before == null && left.isEmpty) {
        await main.delete(mountsSettingsPath);
      } else {
        final text = encodeMounts(left);
        await main.writeText(
          mountsSettingsPath,
          before != null && encodeMounts(parseMounts(before)) == text
              ? before
              : text,
        );
      }
    });

String _stubSource(
  NoteRef project,
  String name,
  String id,
) => replaceNoteHeader(
  '${starterNoteSource(id: project.id, title: project.title, kind: project.kind).trimRight()}\n\n'
  'This ${project.kind == 'trip' ? 'trip' : 'project'} is in its own '
  'box, *${escapeMarkup(name)}*. Open that box to read and change it.\n',
  NoteMetadataDraft(
    id: project.id,
    title: project.title,
    kind: project.kind,
    aliases: project.aliases,
    properties: {ownVaultField: id},
  ),
);

/// The definitions the pages need to look the same: kinds and their fields, the
/// helper's name, the theme, and the references they cite and no others.
Future<void> _copySettings(
  VaultStorage from,
  VaultStorage to,
  Set<String> cited,
) async {
  for (final path in [
    vaultFormatPath,
    '_system/settings/helper.json',
    '_system/settings/kinds.json',
    '_system/theme.typ',
    for (final entry in await from.list(path: ontologyDir))
      if (!entry.isDirectory && entry.path.endsWith('.json')) entry.path,
  ]) {
    if (await from.exists(path)) {
      await to.writeBytes(path, await from.readBytes(path));
    }
  }
  await _addReferences(from, to, only: cited);
}

const _kindsPath = '_system/settings/kinds.json';
const _ownOntologyPath = '$ontologyDir/user.json';

/// The kinds and fields a new project's vault begins with, by file: the content
/// of those that [_bringSettings] joins, the hash of any other.
Future<Map<String, Object?>> _settingsOf(VaultStorage target) async => {
  for (final path in [
    _kindsPath,
    for (final entry in await target.list(path: ontologyDir))
      if (!entry.isDirectory && entry.path.endsWith('.json')) entry.path,
  ])
    if (await target.exists(path))
      path: path == _kindsPath || path == _ownOntologyPath
          ? _jsonOrNull(await target.readText(path))
          : await target.hash(path),
};

Object? _jsonOrNull(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

/// Adds to [main] what the person set and answered in [from]. An entry that is
/// in [main] stays as it is, and one of [atMove] ([_settingsOf]) that is not
/// there any more was deleted there: it stays away. docs/project-vaults.md
/// names what is not brought.
Future<void> _bringSettings(
  VaultStorage from,
  VaultStorage main,
  Map<String, Object?> atMove,
) async {
  for (final entry in await from.list(path: '_system', recursive: true)) {
    final path = entry.path;
    if (entry.isDirectory || !isSyncableVaultPath(path)) continue;
    if (path.endsWith('.jsonl') &&
        const [
          decisionsDir,
          flashcardsDir,
          enrichFeedbackDir,
        ].any((dir) => path.startsWith('$dir/'))) {
      await _addRows(from, main, path);
      continue;
    }
    final known = switch (atMove[path]) {
      final Map<String, Object?> known => known,
      _ => const <String, Object?>{},
    };
    final void Function(Map<String, Object?> here, Map<String, Object?> there)?
    add = switch (path) {
      _kindsPath => (here, there) => _addKinds(here, there, known),
      _ownOntologyPath => (here, there) {
        _addKinds(
          _part(here, 'classes'),
          _part(there, 'classes'),
          _part({...known}, 'classes'),
        );
        _addNew(
          _part(here, 'slots'),
          _part(there, 'slots'),
          _part({...known}, 'slots'),
        );
      },
      '_system/favorites.json' => (here, there) => _addItems(
        here,
        there,
        'ids',
        (id) => id,
      ),
      '_system/saved-searches.json' => (here, there) => _addItems(
        here,
        there,
        'searches',
        (search) => search is Map ? search['name'] : search,
      ),
      _
          when path.startsWith('_system/databases/') &&
              path.endsWith('.views.json') =>
        (here, there) => _addItems(
          here,
          there,
          'views',
          (view) => view is Map ? view['id'] : view,
        ),
      // What was imported once and deleted must not come again.
      _ when path.startsWith('_system/highlights/') && path.endsWith('.json') =>
        (here, there) => _addItems(here, there, 'seen', (key) => key),
      _ => null,
    };
    final whole =
        add != null ||
        path.startsWith('$ontologyDir/') && path.endsWith('.json');
    if (!whole) continue;
    await inWriteTurn(main, path, () async {
      final gone = !await main.exists(path);
      if (gone && known.isEmpty) {
        if (atMove[path] == await from.hash(path)) return;
        await main.writeBytes(path, await from.readBytes(path));
        return;
      }
      if (add == null) return;
      final there = await readSettingsMap(from, path);
      final here = gone
          ? <String, Object?>{'schema': ?there?['schema'], 'id': ?there?['id']}
          : await readSettingsMap(main, path);
      if (there == null || here == null) return;
      if (here['schema'] != there['schema']) {
        throw UnreadableSettings(from, path, newer: true);
      }
      final before = jsonEncode(here);
      add(here, there);
      if (jsonEncode(here) == before) return;
      await main.writeText(
        path,
        '${const JsonEncoder.withIndent('  ').convert(here)}\n',
      );
    });
  }
}

/// The object [key] of [document], made when there is none.
Map<String, Object?> _part(Map<String, Object?> document, String key) =>
    switch (document[key]) {
      final Map<String, Object?> part => part,
      _ => document[key] = <String, Object?>{},
    };

/// Entries of [there] that are neither [here] nor [known].
void _addNew(Map here, Map there, Map known) => there.forEach((key, value) {
  if (!known.containsKey(key)) here.putIfAbsent(key, () => value);
});

/// Kinds that are not [here]; to one that is, what it does not say yet and its
/// missing fields. What is [known] is left out.
void _addKinds(
  Map<String, Object?> here,
  Map<String, Object?> there,
  Map<String, Object?> known,
) {
  _addNew(here, there, known);
  there.forEach((kind, entry) {
    final mine = here[kind];
    if (mine is! Map || entry is! Map || identical(mine, entry)) return;
    final old = switch (known[kind]) {
      final Map old => old,
      _ => const <String, Object?>{},
    };
    final fields = mine['fields'], more = entry['fields'];
    final oldFields = old['fields'];
    _addNew(mine, entry, old);
    if (fields is List && more is List) {
      mine['fields'] = {
        ...fields,
        for (final field in more)
          if (oldFields is! List || !oldFields.contains(field)) field,
      }.toList();
    }
  });
}

/// Items of the list [key] that are not [here], told apart by [name].
void _addItems(
  Map<String, Object?> here,
  Map<String, Object?> there,
  String key,
  Object? Function(Object? item) name,
) {
  final mine = here[key], more = there[key];
  if (mine is! List || more is! List) return;
  final names = {for (final item in mine) name(item)};
  here[key] = [
    ...mine,
    for (final item in more)
      if (names.add(name(item))) item,
  ];
}

/// Adds the rows of the log [path] that are not in [to], at its end: other
/// programs append to it meanwhile. Who reads a log goes by the time in it.
Future<void> _addRows(VaultStorage from, VaultStorage to, String path) =>
    inWriteTurn(to, path, () async {
      Future<String> text(VaultStorage storage) async =>
          utf8.decode(await storage.readBytes(path), allowMalformed: true);
      final here = await to.exists(path) ? await text(to) : '';
      final known = const LineSplitter().convert(here).toSet();
      final add = [
        for (final row in const LineSplitter().convert(await text(from)))
          if (row.trim().isNotEmpty && known.add(row)) '$row\n',
      ];
      if (add.isEmpty) return;
      // Not behind a row that was cut off.
      if (here.isNotEmpty && !here.endsWith('\n')) add.insert(0, '\n');
      await to.createDirectory(path.substring(0, path.lastIndexOf('/')));
      await to.appendBytes(path, utf8.encode(add.join()));
    });

/// The entries of a bibliography, each as a block of its own, by key.
Map<String, String> _references(String source) {
  final YamlNode root;
  try {
    root = loadYamlNode(source);
  } on YamlException {
    return _referenceLines(source);
  }
  if (root is! YamlMap || root.style != CollectionStyle.FLOW) {
    return _referenceLines(source);
  }
  // `{key: {type: Book, …}, …}`: an entry can't be added behind it as a line.
  return {
    for (final MapEntry(:key, :value) in root.nodes.entries)
      '${(key as YamlNode).value}':
          '${key.span.text}: ${value.span.text.trim().replaceAll('\n', '\n  ')}\n',
  };
}

Map<String, String> _referenceLines(String yaml) {
  final entries = <String, StringBuffer>{};
  StringBuffer? open;
  for (final line in const LineSplitter().convert(yaml)) {
    final key = RegExp(r'^([^\s#{}\-][^:]*):(?:\s.*)?$').firstMatch(line)?[1];
    if (key != null) {
      open = entries[key.replaceAll(RegExp('^["\']|["\']\$'), '')] =
          StringBuffer();
    }
    open?.writeln(line);
  }
  return {for (final e in entries.entries) e.key: '${e.value}'};
}

/// Adds to the bibliography of [to] what is missing there, or [only] some of it.
Future<void> _addReferences(
  VaultStorage from,
  VaultStorage to, {
  Set<String>? only,
}) async {
  if (!await from.exists(_bibliographyPath)) return;
  await inWriteTurn(to, _bibliographyPath, () async {
    final there = await to.exists(_bibliographyPath)
        ? await to.readText(_bibliographyPath)
        : '';
    final known = _references(there);
    final add = [
      for (final MapEntry(:key, :value) in _references(
        await from.readText(_bibliographyPath),
      ).entries)
        if (!known.containsKey(key) && (only == null || only.contains(key)))
          value,
    ];
    if (add.isEmpty) return;
    final head = known.isEmpty
        ? ''
        : there.trimLeft().startsWith('{')
        ? known.values.join()
        : '${there.trimRight()}\n';
    await to.writeText(_bibliographyPath, '$head${add.join()}');
  });
}

Future<void> _dropFolder(VaultStorage storage, String folder) async {
  if (await storage.exists(folder)) await storage.delete(folder);
}

/// Everything of an unfinished move back to where it was. Returns what could
/// not be written.
Future<List<String>> _undoMove(
  VaultStorage main,
  Map<String, Object?> record,
  String device,
) async {
  final id = record['id'] as String;
  final page = record['page'] as String;
  final files = (record['files'] as Map).cast<String, String>();
  final undo = _undoDir(id);
  final lost = <String>[];
  for (final path in files.keys) {
    try {
      await inWriteTurn(main, path, () async {
        // A page that was written again meanwhile is newer: it stays.
        if (await main.exists(path) &&
            (path != page || !_isStub(await main.readText(path), record))) {
          return;
        }
        await main.writeBytes(path, await main.readBytes('$undo/files/$path'));
      });
    } catch (error) {
      lost.add('$path ($error)');
    }
  }
  if (lost.isNotEmpty) return lost;
  try {
    await _forgetMove(main, record, device);
    await _dropFolder(main, undo);
  } on Exception catch (_) {
    // `working` is still there: the next start does this again.
  }
  return lost;
}

Future<void> _forgetMove(
  VaultStorage main,
  Map<String, Object?> record,
  String device,
) async {
  final id = record['id'] as String;
  await _unmount(main, id, record['mounts'] as String?);
  await forgetRemoved(
    main,
    device,
    (record['files'] as Map).cast<String, String>(),
  );
  if (await main.exists(_recordPath(id))) await main.delete(_recordPath(id));
  if (await main.exists(movedProjectsDir)) {
    await main.deleteEmptyDirectory(movedProjectsDir);
  }
}

/// When a vault opens: undoes the moves that a stop cut off, and gives the ids
/// and titles of those; drops the copies of moves older than 30 days.
Future<Map<String, String>> settleProjectMoves(
  VaultStorage main, {
  required String device,
  DateTime? now,
}) async {
  final undone = <String, String>{};
  // While a move runs, its folder is not an unfinished one.
  if (removingIn.contains(main.syncIdentity)) return undone;
  for (final entry in await main.listNow(path: _undoRoot)) {
    final name = entry.path.split('/').last;
    if (!entry.isDirectory || !name.startsWith(_undoPrefix)) continue;
    final path = '${entry.path}/record.json';
    // Closed while it was still copying: nothing had left.
    final record = await main.exists(path)
        ? await readSettingsMap(main, path)
        : null;
    if (record == null) {
      await _dropFolder(main, entry.path);
      continue;
    }
    if (await main.exists('${entry.path}/working')) {
      if ((await _undoMove(main, record, device)).isEmpty) {
        undone[record['id'] as String] = '${record['title']}';
      }
      continue;
    }
    final at = DateTime.tryParse('${record['movedAt']}');
    if (at == null || (now ?? DateTime.now()).difference(at) > _undoKept) {
      await _dropFolder(main, entry.path);
    }
  }
  return undone;
}

/// The id in the marker of a project's own vault, or null for another vault.
Future<String?> projectVaultId(VaultStorage storage) => _marked(storage, 'id');

/// The project's page in its own vault, or null for another vault. A project's
/// vault opens there: its journal starts empty.
Future<String?> projectVaultPage(VaultStorage storage) =>
    _marked(storage, 'page');

Future<String?> _marked(VaultStorage storage, String key) async {
  try {
    if (!await storage.existsNow(projectVaultMarkerPath)) return null;
    final json = jsonDecode(
      utf8.decode(await storage.readBytesNow(projectVaultMarkerPath)),
    );
    return json is Map && json[key] is String ? json[key] as String : null;
  } on FormatException {
    return null;
  }
}

/// The records of the projects that were moved out of [main], by id.
Future<Map<String, Map<String, Object?>>> movedProjects(
  VaultStorage main,
) async {
  final found = <String, Map<String, Object?>>{};
  for (final entry in await main.list(path: movedProjectsDir)) {
    if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
    final record = await readSettingsMap(main, entry.path, schema: 1);
    if (record case {'id': final String id}) found[id] = record;
  }
  return found;
}

/// Files that were changed in both vaults since the move. Nothing was written.
class ProjectClash implements Exception {
  const ProjectClash(this.paths);

  final List<String> paths;

  @override
  String toString() =>
      'Changed in both boxes since the move: ${paths.join(', ')}. Make them '
      'the same, or remove one of the two, then put it back again.';
}

/// Files of the project are not in its vault and nothing says that they were
/// deleted there, as on a device that has not received them all yet. Nothing
/// was written.
class ProjectNotAllHere implements Exception {
  const ProjectNotAllHere(this.title, this.missing);

  final String title;
  final List<String> missing;

  @override
  String toString() =>
      'Not all of $title is in its box on this device: '
      '${missing.take(3).join(', ')}'
      '${missing.length > 3 ? ' and ${missing.length - 3} more' : ''}. Let the '
      'box sync first, or put it back on the device that has them. For a '
      'file you deleted there yourself, put any file with that name in its '
      'place, and delete it here afterwards.';
}

/// Those of the moved [files] that may not have reached [from] yet. Left out is
/// what was taken away there: a page deleted, renamed or joined with another,
/// what went with a deleted trip or book, and a picture or file that nothing
/// there names any more, and a board that has a kept copy there.
Future<List<String>> _notArrived(
  VaultStorage from,
  Iterable<String> files,
) async {
  final gone = [
    for (final path in files)
      if (!await from.exists(path)) path,
  ];
  if (gone.isEmpty) return gone;
  // A board is deleted with a kept copy, `.anthorum/undo/sync-<time>/<path>`,
  // and no other trace. With a copy here, it did arrive.
  for (final entry in await from.list(path: _undoRoot, recursive: true)) {
    final parts = entry.path.split('/');
    if (entry.isDirectory || parts.length < 4) continue;
    if (!parts[2].startsWith('sync-')) continue;
    final path = parts.sublist(3).join('/');
    if (path.endsWith('.board.json')) gone.remove(path);
  }
  final removed = await readRemoved(from);
  final deleted = {
    for (final receipt in (await readDeletionReceipts(from)).values)
      receipt.path,
  };
  gone.removeWhere(
    (path) =>
        deleted.contains(passageSha(path)) ||
        removed.any((key) => key.startsWith(removedKey(path, ''))),
  );
  // A renamed page is found by its old name, when no other page had it.
  String stem(String path) =>
      path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');
  final names = <String, int>{};
  for (final path in files) {
    names.update(stem(path), (n) => n + 1, ifAbsent: () => 1);
  }
  final renamed = await readNotesById(from, {
    for (final path in gone)
      if (path.endsWith('.typ') && names[stem(path)] == 1) stem(path),
  });
  gone.removeWhere(
    (path) => path.endsWith('.typ') && renamed.containsKey(stem(path)),
  );
  // The settings of a table are named by no page: they went with the table.
  String named(String path) => path.endsWith(_tableSettings)
      ? path.substring(0, path.length - _tableSettings.length)
      : path;
  final unnamed = await unnamedFiles(from, {
    for (final path in gone)
      if (!path.endsWith('.typ') && !path.endsWith('.board.json')) named(path),
  });
  final kept = <String>[];
  for (final path in gone) {
    if (!unnamed.contains(named(path)) ||
        named(path) != path && await from.exists(named(path))) {
      kept.add(path);
    }
  }
  return kept;
}

/// What a journal page holds below its header and its date.
String _dayText(String source) => source
    .substring(noteHeaderEnd(source) ?? 0)
    .replaceFirst(RegExp(r'^\s*=\s+\d{4}-\d{2}-\d{2}[ \t]*(?:\n|$)'), '')
    .trim();

/// Puts the project [id] back from its own vault [from], with all that was
/// changed and written there since. [from] itself is only read: whoever calls
/// this removes that vault afterwards, or keeps it.
///
/// A journal page of [from] is added below the one of the same day. Throws
/// [ProjectClash], before anything is written, for a file changed in both, and
/// [ProjectNotAllHere] when [from] has not received all of it yet. A [from]
/// that other people are in is refused: they would go on writing there.
Future<void> putProjectBack({
  required VaultStorage main,
  required VaultStorage from,
  required String id,
  required String device,
  void Function(int done, int total)? onProgress,
}) async {
  final record = await readSettingsMap(main, _recordPath(id), schema: 1);
  if (record == null) throw StateError('No project $id was moved from here');
  if (await projectVaultId(from) != id) {
    throw StateError('That box is not the one of ${record['title']}');
  }
  if (await othersInVault(from)) {
    throw StateError(
      'Other people are in the box of ${record['title']}. Leave it or '
      'delete it for everyone, bring it back from Recently deleted, then try '
      'again',
    );
  }
  final page = record['page'] as String;
  final shared = (record['shared'] as Map).cast<String, String>();
  final missing = await _notArrived(
    from,
    (record['files'] as Map).cast<String, String>().keys,
  );
  if (missing.isNotEmpty) {
    throw ProjectNotAllHere('${record['title']}', missing);
  }
  // What to write, with the hash expected here now; null for a file that must
  // not be there.
  final writes = <(String, String?)>[];
  final days = <String, String>{};
  final clashes = <String>[];
  final entries = [
    for (final entry in await from.list(recursive: true))
      if (!entry.isDirectory &&
          isSyncableVaultPath(entry.path) &&
          !entry.path.startsWith('_system/'))
        entry.path,
  ]..sort();
  for (final path in entries) {
    final there = _hash(await from.readBytes(path));
    if (path.startsWith('daily/') && path.endsWith('.typ')) {
      final text = await from.readText(path);
      if (isPristineStarterNote(path, text) || _dayText(text).isEmpty) continue;
      if (await main.exists(path)) {
        if (!(await main.readText(path)).contains(_dayText(text))) {
          days[path] = _dayText(text);
        }
        continue;
      }
    }
    if (!await main.exists(path)) {
      writes.add((path, null));
      continue;
    }
    final here = _hash(await main.readBytes(path));
    if (here == there) continue;
    if (path == page && _isStub(await main.readText(path), record)) {
      writes.add((path, here));
    } else if (path.endsWith(_tableSettings) &&
        !await main.exists(
          path.substring(0, path.length - _tableSettings.length),
        )) {
      // Left here without their table by a move of 0.54.0 or older.
      writes.add((path, here));
    } else if (!shared.containsKey(path)) {
      // Made anew in the main vault, or in both.
      clashes.add(path);
    } else if (here == shared[path]) {
      writes.add((path, here));
    } else if (there != shared[path]) {
      clashes.add(path);
    }
  }
  if (clashes.isNotEmpty) throw ProjectClash(clashes);

  // Before the pages: a settings file that can't be read stops it here.
  await _bringSettings(from, main, {
    // Not in the record of a move made by 0.54.0 or older.
    ...?record['settings'] as Map<String, Object?>?,
  });

  for (final (at, (path, expected)) in writes.indexed) {
    onProgress?.call(at, writes.length);
    var bytes = await from.readBytes(path);
    // A device that has the short page knows this text as the one before it,
    // and would send its short page over it as the newer one.
    if (path == page && _hash(bytes) == (record['files'] as Map)[page]) {
      bytes = utf8.encode('${utf8.decode(bytes)}\n');
    }
    await inWriteTurn(main, path, () async {
      final now = await main.exists(path)
          ? _hash(await main.readBytes(path))
          : null;
      if (now != expected) throw StateError('$path changed meanwhile');
      await main.writeBytes(path, bytes);
      if (_hash(await main.readBytes(path)) != _hash(bytes)) {
        throw StateError('The copy of $path is not the same');
      }
    });
  }
  for (final MapEntry(key: path, value: text) in days.entries) {
    await inWriteTurn(main, path, () async {
      final here = await main.readText(path);
      await main.writeText(
        path,
        '${here.trimRight()}\n\n== ${escapeMarkup('${record['title']}')}\n\n'
        '$text\n',
      );
    });
  }
  // The project's own page was removed in its vault: the page here has nothing
  // to point at any more.
  if (!entries.contains(page) &&
      await main.exists(page) &&
      _isStub(await main.readText(page), record)) {
    await main.delete(page);
  }
  await _addReferences(from, main);
  // Last: until here a second try finds everything it needs.
  await _forgetMove(main, record, device);
  await _dropFolder(main, _undoDir(id));
}

/// The page's text without its header, which background work may change.
String _bodyHash(String source) =>
    _hash(utf8.encode(source.substring(noteHeaderEnd(source) ?? 0).trim()));

/// Whether [source] is the page the move left and nobody wrote on it.
bool _isStub(String source, Map<String, Object?> record) =>
    scanNote('notes/x.typ', source).properties[ownVaultField] == record['id'] &&
    _bodyHash(source) == record['stub'];
