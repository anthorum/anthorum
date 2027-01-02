part of 'workspace_controller.dart';

enum RenameNoteFailure { invalidTitle, collision, unavailable, writeFailed }

class RenameNoteResult {
  const RenameNoteResult.success(this.path)
    : failure = null,
      message = 'Renamed';
  const RenameNoteResult.failure(this.failure, this.message) : path = null;

  final String? path;
  final RenameNoteFailure? failure;
  final String message;
  bool get succeeded => failure == null;
}

/// What a rename still has to do when the app is closed in the middle of it.
/// The file is there from before the first change until the last link is
/// written, and [_NoteRename._finishRenamedFiles] reads it at the next start.
typedef _RenameRecord = ({
  String path,
  String newPath,
  String id,
  String oldTitle,
  String title,

  /// Every name that meant the page, and those that no longer do.
  List<String> targets,
  List<String> followed,
  List<String> referrers,
});

const _renameRecords = '.anthorum/renames';

String _encodeRename(_RenameRecord record) => jsonEncode({
  'path': record.path,
  'newPath': record.newPath,
  'id': record.id,
  'oldTitle': record.oldTitle,
  'title': record.title,
  'targets': record.targets,
  'followed': record.followed,
  'referrers': record.referrers,
});

/// Null for a damaged file.
_RenameRecord? _decodeRename(String text) {
  try {
    final json = jsonDecode(text) as Map;
    List<String> names(String key) => (json[key] as List).cast<String>();
    return (
      path: json['path'] as String,
      newPath: json['newPath'] as String,
      id: json['id'] as String,
      oldTitle: json['oldTitle'] as String,
      title: json['title'] as String,
      targets: [...names('targets')],
      followed: [...names('followed')],
      referrers: [...names('referrers')],
    );
  } on Object catch (_) {
    return null;
  }
}

String _withTitle(String path, String text, String title) {
  final metadata = scanNote(path, text);
  return replaceNoteHeader(
    text,
    NoteMetadataDraft(
      id: metadata.id,
      title: title,
      kind: metadata.kind,
      project: metadata.project,
      date: metadata.date,
      tags: metadata.tags,
      aliases: metadata.aliases,
      properties: metadata.properties,
    ),
  );
}

extension _NoteRename on WorkspaceController {
  Future<RenameNoteResult> _renameNote(String path, String newTitle) async {
    final title = newTitle.trim();
    if (title.isEmpty ||
        title.contains(RegExp(r'[\\/]')) ||
        title.codeUnits.any((c) => c < 32 || c == 127)) {
      return const RenameNoteResult.failure(
        RenameNoteFailure.invalidTitle,
        'Use a non-empty title without / or \\.',
      );
    }
    // Its old file could not be deleted: two pages with one id would stay.
    if (path.startsWith('ext/')) {
      return const RenameNoteResult.failure(
        RenameNoteFailure.unavailable,
        'This page belongs to an extension and keeps its name.',
      );
    }
    final opened = vault;
    final generation = _vaultGeneration;
    final currentIndex = index;
    if (opened == null || currentIndex == null) {
      return const RenameNoteResult.failure(
        RenameNoteFailure.unavailable,
        'The page index is not ready.',
      );
    }
    final safe = safeNoteFileName(title);
    var newPath = '${path.substring(0, path.lastIndexOf('/') + 1)}$safe.typ';
    // Most disks hold `idea.typ` and `Idea.typ` as one file. Only the title
    // changes then, so the page has one file name on every device.
    if (newPath.toLowerCase() == path.toLowerCase()) newPath = path;
    final resolver = linkResolver ?? LinkResolver(currentIndex.notes);
    final referrers = <String>{
      ...currentIndex.backlinksByTarget[path] ?? const <String>[],
    };
    final targets = <String>{};
    final oldNote = currentIndex.notes.where((n) => n.path == path).firstOrNull;
    if (oldNote == null) {
      return const RenameNoteResult.failure(
        RenameNoteFailure.unavailable,
        'The page is no longer available.',
      );
    }
    for (final target in {oldNote.title, pageStem(path), ...oldNote.aliases}) {
      if (resolver.resolve(target).path == path) {
        targets.add(target);
      }
    }
    // A parent given as a plain title is not a backlink.
    final lowered = targets.map((t) => t.toLowerCase()).toSet();
    for (final n in currentIndex.notes) {
      if (n.partOf.any((p) => lowered.contains(p.toLowerCase()))) {
        referrers.add(n.path);
      }
    }
    // The editor buffer can contain references absent from the disk index.
    if (note case final openPath?) referrers.add(openPath);
    referrers
      ..remove(path)
      ..removeWhere(_isReadOnlyPage);
    final _RenameRecord record = (
      path: path,
      newPath: newPath,
      id: oldNote.id,
      oldTitle: oldNote.title,
      title: title,
      targets: [...targets],
      // An alias still resolves after the rename: links written with it stay.
      followed: [...targets.difference(oldNote.aliases.toSet())],
      referrers: [...referrers],
    );
    final recordPath =
        '$_renameRecords/${DateTime.now().microsecondsSinceEpoch}.json';
    var result = const RenameNoteResult.failure(
      RenameNoteFailure.unavailable,
      'The box changed.',
    );
    try {
      await _queueNoteMutation(path, () async {
        if (!_owns(opened, generation)) return false;
        if (currentIndex.notes.any((n) => n.path != path && n.title == title) ||
            (newPath != path && await opened.storage.exists(newPath))) {
          result = const RenameNoteResult.failure(
            RenameNoteFailure.collision,
            'A page with that title or file already exists.',
          );
          return false;
        }
        if (!_owns(opened, generation)) return false;
        await opened.storage.writeText(recordPath, _encodeRename(record));
        // The old file goes only while it still holds what was read: another
        // program or a sync can write to it at any moment of the rename.
        String current;
        String updated = '';
        final written = <String>{};
        String? marker;
        var changed = 0;
        var keptOutside = false;
        while (true) {
          if (note == path) flushEditor?.call();
          final onDisk = await opened.readText(path);
          current = note == path ? source : onDisk;
          if (!_owns(opened, generation)) return false;
          // The editor's text wins the open page; what it never held is kept.
          final outside =
              note == path &&
              onDisk != current &&
              onDisk != updated &&
              onDisk.trim().isNotEmpty &&
              !(_knownOnDisk[path]?.contains(onDisk) ?? false) &&
              !_liveOwns(path, onDisk);
          updated = _withTitle(path, current, title);
          Future<void> keepOutside() => createSyncConflict(
            opened,
            newPath,
            localBytes: utf8.encode(updated),
            remoteBytes: utf8.encode(onDisk),
            local: true,
          );
          try {
            // In the same file the write replaces that text: the copy goes
            // first. In a new one the old file still has it.
            if (outside && newPath == path) await keepOutside();
            // Preserve edits typed while the durable write was in flight.
            await _persistNote(
              opened,
              newPath,
              updated,
              over: newPath == path ? onDisk : null,
              moves: newPath == path ? null : written,
            );
            written.add(updated);
            if (!_owns(opened, generation)) return false;
            if (outside) {
              if (newPath != path) await keepOutside();
              keptOutside = newPath != path;
              syncConflicts = await _conflictsWith(
                opened,
                newPath,
                onDisk,
                keepOutside,
              );
              if (!_owns(opened, generation)) return false;
            }
            if (note == path) flushEditor?.call();
            if (note == path && source != current) continue;
            if (newPath != path) {
              final gone = Completer<void>();
              _leavingFile = (path: path, gone: gone.future);
              try {
                marker ??= await opened.storage.markIndexDirty(path);
                await _persistNote(opened, path, null, over: onDisk);
                await opened.storage.commitIndexWrite(marker, path);
                opened.restoreWriteMarkers(
                  path,
                  stale: true,
                  pendingSync: true,
                );
              } finally {
                _leavingFile = null;
                gone.complete();
              }
            }
            break;
          } on _WrittenMeanwhile {
            if (++changed < 20) continue;
            if (newPath != path) {
              await _persistNote(opened, newPath, null, moves: written);
            }
            if (keptOutside) await endSyncConflict(opened, newPath);
            result = const RenameNoteResult.failure(
              RenameNoteFailure.writeFailed,
              'Rename could not finish: the page keeps changing. Try again.',
            );
            return false;
          } on _NameTaken {
            // Both pages stay: what is there now is not this rename's.
            result = const RenameNoteResult.failure(
              RenameNoteFailure.collision,
              'A page with that title or file already exists.',
            );
            return false;
          }
        }
        if (note == path) flushEditor?.call();
        if (note == path) {
          // Typed while the old file went: that is saved in the new one.
          final typed = source == current
              ? null
              : _withTitle(newPath, source, title);
          note = newPath;
          source = updated;
          _setDirty(false);
          savedRevision = editRevision;
          _lastSavedPath = newPath;
          _lastSavedSource = updated;
          // Kept under the old name, the next start would write that page again.
          _dropUnsaved(path, editRevision);
          if (typed != null) {
            edit(typed);
            keepUnsaved();
          }
        }
        _noteMutationVersions[path] = (_noteMutationVersions[path] ?? 0) + 1;
        _noteMutationVersions[newPath] =
            (_noteMutationVersions[newPath] ?? 0) + 1;
        result = RenameNoteResult.success(newPath);
        notifyListeners();
        return true;
      });
      if (!result.succeeded) {
        if (_owns(opened, generation)) await opened.storage.delete(recordPath);
        return result;
      }
      // Before the links: if rewriting them stops, the old ones still open.
      await _redirectOldNames(opened, record, title, const {});
      // Its computer has not read the request yet: it looks for the new file.
      if (newPath != path &&
          await opened.storage.exists(_fillRequestPath(oldNote.id))) {
        await _writeFillRequest(opened, oldNote.id, newPath);
      }
      for (final other in referrers) {
        if (!_owns(opened, generation)) {
          return const RenameNoteResult.failure(
            RenameNoteFailure.unavailable,
            'The box changed.',
          );
        }
        if (!await _followRename(other, record, title)) {
          throw StateError('Could not update references in $other');
        }
      }
      await opened.storage.delete(recordPath);
      return result;
    } catch (error, stack) {
      // The raw error holds the page's path, which is its title: the app log
      // goes into the diagnostics a person sends.
      unawaited(
        AppLog.instance?.record(
          'Rename could not finish',
          error is FileSystemException
              ? FileSystemException(error.message, null, error.osError)
              : error.runtimeType,
          stack,
        ),
      );
      final cause = switch (error) {
        StateError(message: final said) => said,
        FormatException(message: final said) => said,
        _ => errorCause(error),
      };
      return RenameNoteResult.failure(
        RenameNoteFailure.writeFailed,
        'Rename could not finish: ${cause ?? 'Try again.'}',
      );
    } finally {
      if (_owns(opened, generation) && result.succeeded) {
        unawaited(refreshIndex(always: true));
      }
    }
  }

  /// Old names open the page from now on; [known] are those that do already.
  Future<void> _redirectOldNames(
    Vault opened,
    _RenameRecord record,
    String title,
    Map<String, String> known,
  ) {
    final now = DateTime.now().toIso8601String();
    return _appendDecisions(opened, [
      for (final (oldTarget, newTarget) in {
        (record.oldTitle, title),
        (pageStem(record.path), pageStem(record.newPath)),
      })
        if (oldTarget.isNotEmpty &&
            oldTarget != newTarget &&
            (known[oldTarget] ?? '') != record.id)
          Decision(
            at: now,
            device: deviceId ?? 'unknown',
            item: oldTarget,
            source: redirectDecisionSource,
            action: 'accepted',
            target: record.id,
            context: 'rename',
          ),
    ]);
  }

  /// A page of an extension that takes no changes: its links keep the old name,
  /// which goes on opening the page ([_redirectOldNames]).
  bool _isReadOnlyPage(String path) =>
      path.startsWith('ext/') && _pushMountFor(path) == null;

  /// Gives the links in the page [other] the new [title].
  Future<bool> _followRename(
    String other,
    _RenameRecord record,
    String title, {
    Set<String> except = const {},
  }) {
    final followed = record.followed.where((t) => !except.contains(t));
    return mutateNote(
      other,
      (text) => retargetLinks(
        _renameReferences(
          text,
          record.targets.toSet().difference(except),
          record.oldTitle,
          title,
        ),
        links: {for (final t in followed) t: title},
        plain: record.id.isEmpty
            ? const {}
            : {for (final t in followed) t: record.id},
        plainKeys: const {'part_of'},
      ),
    );
  }

  /// Works through the renames that a closed app left half done: [work] says
  /// whether nothing of one is left to do.
  Future<void> _eachLeftRename(
    Vault opened,
    int generation,
    Future<bool> Function(_RenameRecord record) work,
  ) async {
    final List<VaultStorageEntry> left;
    try {
      left = await opened.storage.list(path: _renameRecords);
    } on Object catch (_) {
      return; // Read again at the next start.
    }
    for (final entry in left..sort((a, b) => a.path.compareTo(b.path))) {
      if (entry.isDirectory || !entry.path.endsWith('.json')) continue;
      if (!_owns(opened, generation)) return;
      try {
        final record = _decodeRename(await opened.storage.readText(entry.path));
        if (record == null || await work(record)) {
          await opened.storage.delete(entry.path);
        }
      } on Object catch (error) {
        debugPrint('Rename in ${entry.path} waits: $error');
      }
    }
  }

  /// The first half, before the pages are read: closed between writing the new
  /// file and deleting the old one, the page is there twice, and the index
  /// pass would give one of them an id of its own.
  Future<void> _finishRenamedFiles(Vault opened, int generation) =>
      _eachLeftRename(opened, generation, (record) async {
        final path = record.path;
        final storage = opened.storage;
        if (record.newPath == path || !await storage.exists(path)) return false;
        final old = await storage.readText(path);
        if (scanNote(path, old).id != record.id) return false;
        // The new file was never written, or the old one was changed since:
        // then both stay, and the person decides.
        if (!await storage.exists(record.newPath) ||
            _withTitle(path, old, record.title) !=
                await storage.readText(record.newPath)) {
          return true;
        }
        await _persistNote(opened, path, null, over: old);
        opened.restoreWriteMarkers(path, stale: true, pendingSync: true);
        return false;
      });

  /// The second half, with the index of this start: the links.
  Future<void> _finishRenamedLinks(Vault opened, int generation) =>
      _eachLeftRename(
        opened,
        generation,
        (record) => _followLeftRename(opened, generation, record),
      );

  Future<bool> _followLeftRename(
    Vault opened,
    int generation,
    _RenameRecord record,
  ) async {
    final (
      :newPath,
      :id,
      path: _,
      :oldTitle,
      title: _,
      targets: _,
      followed: _,
      :referrers,
    ) = record;
    final notes = index?.notes;
    if (notes == null) return false;
    final renamed = await opened.storage.exists(newPath)
        ? scanNote(newPath, await opened.storage.readText(newPath))
        : null;
    // It can have been renamed once more since: the links get today's title.
    final now = renamed?.id == id
        ? renamed
        : id.isEmpty
        ? null
        : notes.where((note) => note.id == id).firstOrNull;
    if (now == null || now.title == oldTitle) return true;
    await _redirectOldNames(
      opened,
      record,
      now.title,
      await loadRedirects(opened.storage),
    );
    // A page made since with one of the old names owns the links to it.
    final names = {
      for (final other in notes)
        if (other.path != newPath && (id.isEmpty || other.id != id))
          for (final name in [
            other.title,
            pageStem(other.path),
            ...other.aliases,
          ])
            name.toLowerCase(),
    };
    final except = {
      for (final target in record.targets)
        if (names.contains(target.toLowerCase())) target,
    };
    var done = true;
    for (final other in referrers) {
      if (!_owns(opened, generation)) return false;
      if (_isReadOnlyPage(other) || !await opened.storage.exists(other)) {
        continue;
      }
      try {
        done &= await _followRename(other, record, now.title, except: except);
      } on Object catch (error) {
        debugPrint('Links to ${now.title} in $other wait: $error');
        done = false;
      }
    }
    return done;
  }
}

String _renameReferences(
  String source,
  Set<String> targets,
  String oldTitle,
  String title, {
  String? labelTitle,
}) {
  final firstArgument = RegExp(
    r'^#(?:tylog|anthorum)\.ref-note\s*\(\s*("((?:\\.|[^"\\])*)")',
  );
  for (final call in locateTypstCalls(
    source,
    names: const {'tylog.ref-note'},
  ).reversed) {
    final match = firstArgument.firstMatch(call.source);
    if (match == null) continue;
    final target = unescapeTypstString(match[2]!);
    if (!targets.contains(target)) continue;
    var replacement = call.source;
    // Only a plain label equal to the old title follows the rename.
    final content = RegExp(r'\)\s*\[([\s\S]*)\]$').firstMatch(replacement);
    // A label that would not change is left byte for byte as written (older
    // imports escape differently from today's writer).
    if (content != null &&
        unescapeMarkup(content[1]!) == oldTitle &&
        (labelTitle ?? title) != oldTitle) {
      replacement = replacement.replaceRange(
        content.end - content[1]!.length - 1,
        content.end - 1,
        escapeMarkup(labelTitle ?? title),
      );
    }
    replacement = replacement.replaceRange(
      match.end - match[1]!.length,
      match.end,
      typstString(title),
    );
    source = source.replaceRange(call.start, call.end, replacement);
  }
  return source;
}
