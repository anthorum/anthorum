part of 'workspace_controller.dart';

/// Import bookkeeping, not user data: on a merge the kept page's values win.
/// shortcut: the removed page's source name is dropped, so re-importing that
/// exact source creates a new page; record it if re-imports become common.
const _importBookkeepingKeys = {
  'import_format',
  'import_source_name',
  'import_source_path',
  'import_sha256',
};

/// Length of [text]'s header when it is exactly what the app writes for
/// [draft]: today without the derived kind tag, or with it as headers written
/// before W45.12 carry it (`kind: "person"`, `tags: ("person",)`). Null otherwise.
int? _appHeaderLength(NoteMetadataDraft draft, String text) {
  final canonical = replaceNoteHeader('', draft);
  final legacy = canonical.replaceFirst(
    serializeNoteHeader(draft),
    serializeNoteHeader(draft, keepKindTag: true),
  );
  for (final header in {canonical, legacy}) {
    if (text.startsWith(header)) return header.length;
  }
  return null;
}

String? _withCanonicalHeader(String path, String text) {
  // The empty lines below the import and the header are the app's own; a page
  // made by a program or by hand may go without them.
  text = text.replaceFirstMapped(
    RegExp(r'^(#import [^\n]*\n)\n*(?=#show: )'),
    (m) => '${m[1]}\n',
  );
  final draft = NoteMetadataDraft.fromNote(scanNote(path, text));
  final canonical = replaceNoteHeader('', draft);
  final rewritten = rewriteNoteHeader(text, draft);
  final top = canonical.trimRight();
  if (!rewritten.startsWith(top)) return null;
  final below = rewritten.substring(top.length);
  final rest = below.replaceFirst(RegExp(r'^\n+'), '');
  if (rest.isNotEmpty && rest == below || !text.endsWith(rest)) return null;
  final header = text.substring(0, text.length - rest.length);
  final keys = RegExp(
    r'^\s*([a-z_]+)\s*:',
    multiLine: true,
  ).allMatches(header).map((m) => m[1]).toSet();
  if (!const {'id', 'title', 'kind', 'tags', 'properties'}.containsAll(keys) ||
      (keys.contains('tags') && !RegExp(r'tags:\s*\(\s*\)').hasMatch(header)) ||
      (keys.contains('properties') &&
          !RegExp(r'properties:\s*\(\s*:?\s*\)').hasMatch(header))) {
    return null;
  }
  return '$canonical$rest';
}

/// The line at the top of [text] that keeps [_withCanonicalHeader] from
/// reading it, with its number; null when no single line can be named.
String? _lineInTheWay(String path, String text) {
  final lines = text.split('\n');
  final start = lines.indexWhere((line) => line.startsWith('#show: '));
  if (start < 0) return null;
  String named(int at) =>
      'Line ${at + 1} of ${pageStem(path)}, “${lines[at].trim()}”';
  var imported = false;
  for (var i = 0; i < start; i++) {
    if (lines[i].trim().isEmpty) continue;
    if (imported || !lines[i].startsWith('#import ')) return named(i);
    imported = true;
  }
  for (var i = start + 1; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.startsWith(')')) return line == ')' ? null : named(i);
    final key = RegExp(r'^([a-z_]+)\s*:').firstMatch(line)?[1];
    if (key == null) continue;
    final empty = switch (key) {
      'id' || 'title' || 'kind' => true,
      'tags' => RegExp(r'^tags:\s*\(\s*\),?$').hasMatch(line),
      'properties' => RegExp(r'^properties:\s*\(\s*:?\s*\),?$').hasMatch(line),
      _ => false,
    };
    if (!empty) return named(i);
  }
  return null;
}

String _saveKeptFirst(String path, String text) {
  final line = _lineInTheWay(path, text);
  return line == null
      ? 'Open the page you keep and save its details once, then merge again.'
      : '$line, is in the way. Change or remove it, then merge again.';
}

String _unmovedLink(String path) =>
    'A link in ${pageStem(path)} to the page being removed is written in a '
    'way that can\'t be changed automatically. Change it there first.';

class DuplicateMergePreview {
  DuplicateMergePreview._(this.survivor, this.loser, this.before, this.after);
  final String survivor;
  final String loser;
  final Map<String, String> before;
  final Map<String, String> after;
  List<String> get files => before.keys.toList()..sort();
}

extension _DuplicateMerge on WorkspaceController {
  Future<DuplicateMergePreview> _previewDuplicateMerge(
    String survivor,
    String loser,
  ) async {
    final opened = vault;
    final currentIndex = index;
    if (opened == null ||
        currentIndex == null ||
        survivor == loser ||
        note == loser ||
        survivor.startsWith('ext/') ||
        loser.startsWith('ext/')) {
      throw StateError(
        'These pages cannot be merged. Close the page being removed first.',
      );
    }
    final keep = currentIndex.notes
        .where((n) => n.path == survivor)
        .firstOrNull;
    final remove = currentIndex.notes.where((n) => n.path == loser).firstOrNull;
    if (keep == null || remove == null) {
      throw StateError('Page no longer exists.');
    }
    final loserSource = await readNote(loser);
    // The two pages can use the helper's two names: both are read, and the
    // kept one is written, under the vault's own.
    final loserText = renameHelperCalls(loserSource, to: helperName).text;
    final draft = NoteMetadataDraft.fromNote(scanNote(loser, loserText));
    final canonical = replaceNoteHeader('', draft);
    final headerLength = _appHeaderLength(draft, loserText);
    var body = headerLength == null ? null : loserText.substring(headerLength);
    if (body == null) {
      final rewritten = _withCanonicalHeader(loser, loserText);
      if (rewritten != null) body = rewritten.substring(canonical.length);
    }
    final crossFolder =
        survivor.substring(0, survivor.lastIndexOf('/')) !=
        loser.substring(0, loser.lastIndexOf('/'));
    if (body == null && loserText.trim() != canonical.trim()) {
      final line = _lineInTheWay(loser, loserText);
      throw StateError(
        line == null
            ? 'The details at the top of the page being removed could not be '
                  'read. Open it and save its details once, then merge again.'
            : '$line, is in the way. Change or remove it, then merge again.',
      );
    }
    if (crossFolder && body != null && body.trim().isNotEmpty) {
      try {
        await typstBodyCheck(body);
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('merge-body', error, stack));
        throw StateError(
          'The text of the page being removed has a mistake in its '
          'formatting. Open that page and mend it first.',
        );
      }
    }
    final resolver = LinkResolver(currentIndex.notes);
    final targets = <String>{};
    for (final value in {
      remove.id,
      remove.title,
      ...remove.aliases,
      pageStem(loser),
    }) {
      if (value.isNotEmpty && resolver.resolve(value).path == loser) {
        targets.add(value);
      }
    }
    if (!targets.contains(remove.id)) {
      throw StateError(
        'Another page has the same ID as the page being removed, so its '
        'links can\'t be told apart.',
      );
    }
    // The removed page no longer exists after the merge: any target that
    // resolved to it answers as the kept page.
    final byPath = {for (final n in currentIndex.notes) n.path: n};
    ({String id, String title})? resolveParent(String target) {
      if (targets.contains(target)) return (id: keep.id, title: keep.title);
      final path = resolver.resolve(target).path;
      if (path == loser) return (id: keep.id, title: keep.title);
      final found = path == null ? null : byPath[path];
      return found == null ? null : (id: found.id, title: found.title);
    }

    // As a link holds it, and as it is written inside a Typst string.
    final names = {
      for (final target in targets) ...[
        target.toLowerCase(),
        typstString(target).replaceAll(RegExp(r'^"|"$'), '').toLowerCase(),
      ],
    };
    final before = <String, String>{loser: loserSource};
    final after = <String, String>{};
    final candidates = currentIndex.notes
        .where((n) => n.path != loser)
        .toList();
    for (var start = 0; start < candidates.length; start += 4) {
      final batch = candidates.skip(start).take(4).toList();
      final texts = await Future.wait<String>(
        batch.map<Future<String>>(
          (n) async => n.path == note ? source : readNote(n.path),
        ),
      );
      for (var i = 0; i < batch.length; i++) {
        final n = batch[i];
        final text = texts[i];
        // Parsing every page of a large vault held the screen up; only the
        // kept page and those that name the removed one can change.
        final written = text.toLowerCase();
        if (n.path != survivor && !names.any(written.contains)) continue;
        final named = n.path == survivor
            ? renameHelperCalls(text, to: helperName).text
            : text;
        var updated = _renameReferences(
          named,
          targets,
          remove.title,
          keep.id,
          // A merge repoints the link; the words the user wrote stay. The
          // removed title becomes an alias of the page that is kept.
          labelTitle: remove.title,
        );
        final lower = updated.toLowerCase();
        // Only the kept page and notes that mention the removed page need the
        // full header scan; the vault has thousands of others.
        if (n.path == survivor ||
            targets.any((t) => lower.contains(t.toLowerCase()))) {
          updated = retargetLinks(
            updated,
            links: {for (final t in targets) t: keep.id},
            keepWords: true,
            plain: {for (final t in targets) t: keep.id},
            plainKeys: const {'part_of'},
          );
          final raw = scanNote(n.path, updated).properties['part_of'];
          final parents = partOfTargets(raw);
          if (parents.isNotEmpty) {
            final unique = {
              for (final p in parents)
                if (!(n.path == survivor && resolveParent(p)?.id == keep.id)) p,
            }.toList();
            final value = partOfValue(unique, resolveParent);
            // A retargeted link keeps its old words, so compare the written
            // value, not the count.
            if (unique.isEmpty) {
              updated = removeNoteProperty(updated, 'part_of');
            } else if ('$value' != '${raw is List ? raw : [raw]}') {
              updated = replaceNoteProperty(updated, 'part_of', value);
            }
          }
        }
        if (updated.contains(typstString(remove.id)) ||
            updated.contains('[[${remove.id}')) {
          throw StateError(_unmovedLink(n.path));
        }
        if (n.path == survivor) {
          final metadata = scanNote(survivor, updated);
          if ((draft.date != null &&
                  metadata.date != null &&
                  draft.date != metadata.date) ||
              (draft.project != null &&
                  metadata.project != null &&
                  draft.project != metadata.project)) {
            throw StateError('The pages have conflicting dates or projects.');
          }
          final custom = Map.of(draft.properties)..remove('part_of');
          if (draft.kind != metadata.kind) {
            throw StateError('The pages have different kinds.');
          }
          var canonicalSurvivor =
              _appHeaderLength(
                NoteMetadataDraft.fromNote(scanNote(survivor, named)),
                named,
              ) !=
              null;
          if (!canonicalSurvivor) {
            final rewritten = _withCanonicalHeader(survivor, updated);
            if (rewritten != null) {
              updated = rewritten;
              canonicalSurvivor = true;
            }
          }
          if (custom.isNotEmpty) {
            if (!canonicalSurvivor) {
              throw StateError(_saveKeptFirst(survivor, text));
            }
            for (final entry in custom.entries) {
              if (metadata.properties.containsKey(entry.key)) {
                if (_importBookkeepingKeys.contains(entry.key)) continue;
                // Also a list: a merge that stopped before the other page was
                // deleted has put it here already.
                final kept = metadata.properties[entry.key];
                final value = entry.value;
                if (kept == value ||
                    kept is List && value is List && listEquals(kept, value)) {
                  continue;
                }
                throw StateError('Both pages have the property ${entry.key}.');
              }
              updated = replaceNoteProperty(updated, entry.key, entry.value);
            }
          }
          // The index's aliases too: the source parser cannot read every
          // header, and an alias it misses would be overwritten here.
          final aliases = {
            ...keep.aliases,
            ...metadata.aliases,
            remove.title,
            ...remove.aliases,
          }..remove(metadata.title);
          if (draft.tags.isNotEmpty && !canonicalSurvivor) {
            throw StateError(_saveKeptFirst(survivor, text));
          }
          updated = replaceNoteFields(updated, {
            if (draft.date != null && metadata.date == null)
              'date': typstString(draft.date!),
            if (draft.project != null && metadata.project == null)
              'project': typstString(draft.project!),
            if (draft.tags.isNotEmpty)
              'tags':
                  '(${{...metadata.tags, ...draft.tags}.map(typstString).map((s) => '$s,').join(' ')})',
            'aliases':
                '(${aliases.map(typstString).map((s) => '$s,').join(' ')})',
          });
          final parents = {
            ...metadata.partOf,
            ...remove.partOf,
          }.where((p) => resolveParent(p)?.id != keep.id).toList();
          // Neither page has a parent: writing an empty `part_of` is noise.
          if (parents.isNotEmpty) {
            updated = replaceNotePartOf(
              updated,
              NoteMetadataDraft.fromNote(metadata),
              partOfValue(parents, resolveParent),
            );
          }
          // The removed page's own `= Title` heading would repeat inside the
          // merged section, and a page with nothing else left an empty one.
          final content = body?.replaceFirst(
            RegExp(
              '^\\s*=[ \\t]+'
              '(?:${[remove.title, escapeMarkup(remove.title), pageStem(loser)].map(RegExp.escape).join('|')})'
              '[ \\t]*(?:\\n|\$)',
            ),
            '',
          );
          if (content != null && content.trim().isNotEmpty) {
            final mergedBody = _renameReferences(
              content.trimLeft(),
              targets,
              remove.title,
              keep.id,
              labelTitle: remove.title,
            );
            if (mergedBody.contains(typstString(remove.id))) {
              throw StateError(_unmovedLink(loser));
            }
            final section =
                '== Merged from ${escapeMarkup(remove.title)}\n\n$mergedBody';
            // A merge that stopped before the other page was deleted has put
            // it here already.
            if (!updated.contains(section.trimRight())) {
              updated = '${updated.trimRight()}\n\n$section';
            }
          }
        }
        if (updated != text) {
          if (n.path.startsWith('ext/')) {
            throw StateError(
              '${pageStem(n.path)} links to the page being removed, and it is in '
              'a folder that can only be read.',
            );
          }
          before[n.path] = text;
          after[n.path] = updated;
        }
      }
    }
    // The kept page may need no change: it already lists the removed name.
    before[survivor] ??= survivor == note ? source : await readNote(survivor);
    return DuplicateMergePreview._(survivor, loser, before, after);
  }

  Future<void> _mergeDuplicate(DuplicateMergePreview preview) async {
    final opened = vault;
    if (opened == null || note == preview.loser) {
      throw StateError('The box or open page changed.');
    }
    for (final entry in preview.before.entries) {
      final current = entry.key == note ? source : await readNote(entry.key);
      if (current != entry.value) {
        throw StateError('A page changed; preview the merge again.');
      }
    }
    for (final entry in preview.after.entries) {
      if (!await mutateNote(entry.key, (current) {
        if (current != preview.before[entry.key]) {
          throw StateError('A page changed; preview the merge again.');
        }
        return entry.value;
      })) {
        throw StateError('Could not update ${pageStem(entry.key)}.');
      }
    }
    final device = deviceId ?? 'unknown';
    final loserSource = preview.before[preview.loser];
    // After the merge: names the survivor now answers to need no redirect.
    final survivorSource =
        preview.after[preview.survivor] ?? preview.before[preview.survivor];
    final loser = loserSource == null
        ? null
        : scanNote(preview.loser, loserSource);
    final survivor = survivorSource == null
        ? null
        : scanNote(preview.survivor, survivorSource);
    final redirectTargets = <String>{};
    if (loser != null) {
      redirectTargets.addAll([
        loser.id,
        loser.title,
        ...loser.aliases,
        pageStem(preview.loser),
      ]);
    }
    redirectTargets.remove('');
    if (survivor != null) {
      redirectTargets.removeAll({
        survivor.id,
        survivor.title,
        ...survivor.aliases,
      });
    }
    final now = DateTime.now().toIso8601String();
    final decisions = [
      Decision(
        at: now,
        device: device,
        item: preview.loser,
        source: 'duplicate-merge',
        action: 'accepted',
        target: preview.survivor,
      ),
      for (final target in redirectTargets)
        Decision(
          at: now,
          device: device,
          item: target,
          source: redirectDecisionSource,
          action: 'accepted',
          target: survivor?.id ?? '',
          context: 'merge',
        ),
    ];
    final deleted = await _queueNoteMutation(preview.loser, () async {
      if (!identical(vault, opened) ||
          note == preview.loser ||
          await opened.readText(preview.loser) !=
              preview.before[preview.loser]) {
        throw StateError('The page changed; preview the merge again.');
      }
      // Its text must still be on the kept page.
      final kept = survivorSource;
      if (kept != null &&
          (preview.survivor == note
                  ? source
                  : await opened.readText(preview.survivor)) !=
              kept) {
        throw StateError('The kept page changed; preview the merge again.');
      }
      // Before the page goes: stopped in between, its names still lead to the
      // kept page, and a request for this merge is known to be done.
      await _appendDecisions(opened, decisions);
      try {
        await _persistNote(
          opened,
          preview.loser,
          null,
          over: preview.before[preview.loser],
        );
      } on _WrittenMeanwhile {
        throw StateError('The page changed; preview the merge again.');
      }
      opened.markLocallyWritten(preview.loser);
      return true;
    });
    if (!deleted) {
      throw StateError('Could not delete ${pageStem(preview.loser)}.');
    }
    await refreshIndex(always: true);
  }
}
