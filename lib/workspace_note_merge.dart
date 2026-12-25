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

/// Stand-in for `/_system/tylog.typ` when checking that a moved body compiles:
/// every helper a body uses takes any arguments (`ref-note("x")[Label]`, tasks
/// with named fields). The old one-argument `ref-note(id)` rejected every page
/// with an ordinary labelled link.
const _mergeHelperStub =
    '#let _stub(..args) = [Reference]\n'
    '#let ref-note = _stub\n'
    '#let task = _stub\n'
    '#let attachment = _stub\n'
    '#let date-ref = _stub\n'
    '#let tag = _stub\n';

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
  final draft = NoteMetadataDraft.fromNote(scanNote(path, text));
  final canonical = replaceNoteHeader('', draft);
  final rewritten = rewriteNoteHeader(text, draft);
  if (!rewritten.startsWith(canonical)) return null;
  final rest = rewritten.substring(canonical.length);
  if (!text.endsWith(rest)) return null;
  final header = text.substring(0, text.length - rest.length);
  final keys = RegExp(
    r'^\s*([a-z_]+)\s*:',
    multiLine: true,
  ).allMatches(header).map((m) => m[1]).toSet();
  if (!const {'id', 'title', 'kind', 'tags'}.containsAll(keys) ||
      (keys.contains('tags') && !RegExp(r'tags:\s*\(\s*\)').hasMatch(header))) {
    return null;
  }
  return rewritten;
}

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
      throw StateError(
        'The page header could not be separated safely from its body.',
      );
    }
    if (crossFolder && body != null && body.trim().isNotEmpty) {
      TypstCompiler? compiler;
      try {
        compiler = await TypstCompiler.create();
      } catch (error) {
        // Native compilation is absent in the Flutter unit-test host.
        if (!error.toString().contains('Failed to load dynamic library')) {
          rethrow;
        }
        await _validateTypstBodyWithCli(body);
      }
      if (compiler != null) {
        try {
          final document = await compiler.compile(
            source: '#import "/_system/$helperName.typ" as $helperName\n$body',
            files: {
              '/_system/$helperName.typ': Uint8List.fromList(
                utf8.encode(_mergeHelperStub),
              ),
            },
          );
          document.dispose();
        } catch (error) {
          throw StateError('The body is not valid standalone Typst: $error');
        } finally {
          compiler.dispose();
        }
      }
    }
    final resolver = LinkResolver(currentIndex.notes);
    final targets = <String>{};
    for (final value in {
      remove.id,
      remove.title,
      ...remove.aliases,
      loser.split('/').last.replaceFirst(RegExp(r'\.typ$'), ''),
    }) {
      if (value.isNotEmpty && resolver.resolve(value).path == loser) {
        targets.add(value);
      }
    }
    if (!targets.contains(remove.id)) {
      throw StateError('The page ID is ambiguous.');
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
          throw StateError(
            'An unsupported reference to the page ID remains in ${n.path}.',
          );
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
              throw StateError(
                'Custom properties require a canonical survivor header.',
              );
            }
            for (final entry in custom.entries) {
              if (metadata.properties.containsKey(entry.key)) {
                if (_importBookkeepingKeys.contains(entry.key)) continue;
                if ((entry.value == null ||
                        entry.value is String ||
                        entry.value is num ||
                        entry.value is bool) &&
                    metadata.properties[entry.key].runtimeType ==
                        entry.value.runtimeType &&
                    metadata.properties[entry.key] == entry.value) {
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
            throw StateError(
              'Tagged pages require a canonical survivor header.',
            );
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
              '(?:${[remove.title, escapeMarkup(remove.title), loser.split('/').last.replaceFirst(RegExp(r'\.typ$'), '')].map(RegExp.escape).join('|')})'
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
              throw StateError(
                'An unsupported reference to the page ID remains in $loser.',
              );
            }
            updated =
                '${updated.trimRight()}\n\n== Merged from ${escapeMarkup(remove.title)}\n\n$mergedBody';
          }
        }
        if (updated != text) {
          if (n.path.startsWith('ext/')) {
            throw StateError('A reference is in a read-only mount.');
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
      throw StateError('The vault or open page changed.');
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
        throw StateError('Could not update ${entry.key}.');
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
        preview.loser.split('/').last.replaceFirst(RegExp(r'\.typ$'), ''),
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
    final deleted = await _queueNoteMutation(preview.loser, () async {
      if (!identical(vault, opened) ||
          note == preview.loser ||
          await opened.readText(preview.loser) !=
              preview.before[preview.loser]) {
        throw StateError('The page changed; preview the merge again.');
      }
      await _persistNote(opened, preview.loser, null);
      opened.markLocallyWritten(preview.loser);
      return true;
    });
    if (!deleted) throw StateError('Could not delete ${preview.loser}.');
    await _appendDecisions(opened, [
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
    ]);
    await refreshIndex(always: true);
  }
}

Future<void> _validateTypstBodyWithCli(String body) async {
  final root = await Directory.systemTemp.createTemp('anthorum-merge-check-');
  try {
    final helper = Directory('${root.path}/_system');
    await helper.create(recursive: true);
    await File(
      '${helper.path}/$helperName.typ',
    ).writeAsString(_mergeHelperStub);
    final source = File('${root.path}/body.typ');
    await source.writeAsString(
      '#import "/_system/$helperName.typ" as $helperName\n$body',
    );
    final process = await Process.start('typst', [
      'compile',
      '--root',
      root.path,
      source.path,
      '${root.path}/body.pdf',
    ]);
    final stderrText = process.stderr.transform(utf8.decoder).join();
    unawaited(process.stdout.drain<void>());
    final int exitCode;
    try {
      exitCode = await process.exitCode.timeout(const Duration(seconds: 30));
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      throw StateError('Typst validation timed out after 30 s.');
    }
    if (exitCode != 0) {
      throw StateError(
        'The body is not valid standalone Typst: ${await stderrText}',
      );
    }
  } finally {
    await root.delete(recursive: true);
  }
}
