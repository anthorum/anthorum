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
        'The note index is not ready.',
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
        'The note is no longer available.',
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
    referrers.remove(path);
    var result = const RenameNoteResult.failure(
      RenameNoteFailure.unavailable,
      'The vault changed.',
    );
    try {
      await _queueNoteMutation(path, () async {
        if (!_owns(opened, generation)) return false;
        if (currentIndex.notes.any((n) => n.path != path && n.title == title) ||
            (newPath != path && await opened.storage.exists(newPath))) {
          result = const RenameNoteResult.failure(
            RenameNoteFailure.collision,
            'A note with that title or file already exists.',
          );
          return false;
        }
        if (!_owns(opened, generation)) return false;
        // The old file goes only while it still holds what was read: another
        // program or a sync can write to it at any moment of the rename.
        String current;
        String updated = '';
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
          final metadata = scanNote(path, current);
          updated = replaceNoteHeader(
            current,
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
          try {
            // Preserve edits typed while the durable write was in flight.
            await _persistNote(
              opened,
              newPath,
              updated,
              over: newPath == path ? onDisk : null,
            );
            if (!_owns(opened, generation)) return false;
            if (outside) {
              await createSyncConflict(
                opened,
                newPath,
                localBytes: utf8.encode(updated),
                remoteBytes: utf8.encode(onDisk),
                local: true,
              );
              keptOutside = true;
              syncConflicts = await loadSyncConflicts(opened);
              if (!_owns(opened, generation)) return false;
            }
            if (note == path) flushEditor?.call();
            if (note == path && source != current) continue;
            if (newPath != path) {
              marker ??= await opened.storage.markIndexDirty(path);
              await _persistNote(opened, path, null, over: onDisk);
              await opened.storage.commitIndexWrite(marker, path);
              opened.restoreWriteMarkers(path, stale: true, pendingSync: true);
            }
            break;
          } on _WrittenMeanwhile {
            if (++changed < 20) continue;
            if (newPath != path) await _persistNote(opened, newPath, null);
            if (keptOutside) await endSyncConflict(opened, newPath);
            result = const RenameNoteResult.failure(
              RenameNoteFailure.writeFailed,
              'Rename could not finish: the page keeps changing. Try again.',
            );
            return false;
          }
        }
        if (note == path) {
          note = newPath;
          source = updated;
          _setDirty(false);
          savedRevision = editRevision;
          _lastSavedPath = newPath;
          _lastSavedSource = updated;
        }
        _noteMutationVersions[path] = (_noteMutationVersions[path] ?? 0) + 1;
        _noteMutationVersions[newPath] =
            (_noteMutationVersions[newPath] ?? 0) + 1;
        result = RenameNoteResult.success(newPath);
        notifyListeners();
        return true;
      });
      if (!result.succeeded) return result;
      // Before the links: if rewriting them stops, the old ones still open.
      final oldStem = pageStem(path);
      final newStem = pageStem(newPath);
      final rows = <Decision>[];
      final now = DateTime.now().toIso8601String();
      for (final (oldTarget, newTarget) in {
        (oldNote.title, title),
        (oldStem, newStem),
      }) {
        if (oldTarget.isEmpty || oldTarget == newTarget) continue;
        rows.add(
          Decision(
            at: now,
            device: deviceId ?? 'unknown',
            item: oldTarget,
            source: redirectDecisionSource,
            action: 'accepted',
            target: oldNote.id,
            context: 'rename',
          ),
        );
      }
      await _appendDecisions(opened, rows);
      // An alias still resolves after the rename: links written with it stay.
      final followed = targets.difference(oldNote.aliases.toSet());
      for (final other in referrers) {
        if (!_owns(opened, generation)) {
          return const RenameNoteResult.failure(
            RenameNoteFailure.unavailable,
            'The vault changed.',
          );
        }
        if (!await mutateNote(
          other,
          (text) => retargetLinks(
            _renameReferences(text, targets, oldNote.title, title),
            links: {for (final t in followed) t: title},
            plain: oldNote.id.isEmpty
                ? const {}
                : {for (final t in followed) t: oldNote.id},
            plainKeys: const {'part_of'},
          ),
        )) {
          throw StateError('Could not update references in $other');
        }
      }
      return result;
    } catch (error) {
      return RenameNoteResult.failure(
        RenameNoteFailure.writeFailed,
        failedLine('Rename could not finish', error),
      );
    } finally {
      if (_owns(opened, generation) && result.succeeded) {
        unawaited(refreshIndex(always: true));
      }
    }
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
