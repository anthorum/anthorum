// Real-vault check of the one link form for Part of (Wave 61, W61.13). Opt-in:
// set W61_VAULT to a vault COPY under <app folder>/backups/. The copy is only read;
// the switch-on rewrite happens in memory. The vault holds private notes: this
// test prints counts only, never titles, paths or note text.
//
//   cd packages/anthorum_core
//   W61_VAULT=<app folder>/backups/w55-mac-check/vault \
//     dart test test/part_of_vault_copy_test.dart
import 'dart:io';

import 'package:test/test.dart';
import 'package:anthorum_core/anthorum_core.dart';

void main() {
  final root = Platform.environment['W61_VAULT'];

  test('old and new rules resolve the same parents', () {
    final dir = Directory(root!);
    expect(dir.path, isNot(contains('Nextcloud/TyLogVault')));
    final sources = <String, String>{};
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.typ')) continue;
      final rel = entity.path.substring(dir.path.length + 1);
      if (rel.startsWith('projects/thesis/') ||
          rel
              .split('/')
              .any((part) => part.startsWith('_') || part == 'assets')) {
        continue;
      }
      sources[rel] = entity.readAsStringSync();
    }
    final notes = {
      for (final e in sources.entries) e.key: scanNote(e.key, e.value),
    };
    final byId = {for (final n in notes.values) n.id: n};
    final byName = <String, NoteRef>{};
    for (final n in notes.values) {
      for (final name in [n.title, ...n.aliases]) {
        byName.putIfAbsent(name.toLowerCase(), () => n);
      }
    }
    NoteRef? find(String target) =>
        byId[target] ?? byName[target.toLowerCase()];
    List<String> items(Object? raw) => [
      if (raw is String) raw,
      if (raw is List) ...raw.whereType<String>(),
    ];
    Set<String> parents(Iterable<String> targets) => {
      for (final t in targets) ?find(t)?.id,
    };

    final withHeader = notes.entries
        .where((e) => items(e.value.properties['part_of']).isNotEmpty)
        .toList();
    final forms = <String, int>{
      'bare id resolves': 0,
      'plain title resolves': 0,
      '[[Title]]': 0,
      '[[id|Title]]': 0,
      'unresolved': 0,
    };
    var changedOff = 0, missingFromScan = 0, unresolvedTargets = 0;
    for (final e in withHeader) {
      final raw = items(e.value.properties['part_of']);
      for (final item in raw) {
        if (item.contains('[[')) {
          forms[item.contains('|') ? '[[id|Title]]' : '[[Title]]'] =
              forms[item.contains('|') ? '[[id|Title]]' : '[[Title]]']! + 1;
        } else if (byId.containsKey(item.trim())) {
          forms['bare id resolves'] = forms['bare id resolves']! + 1;
        } else if (find(item.trim()) != null) {
          forms['plain title resolves'] = forms['plain title resolves']! + 1;
        } else {
          forms['unresolved'] = forms['unresolved']! + 1;
        }
      }
      final targets = partOfTargets(e.value.properties['part_of']);
      unresolvedTargets += targets.where((t) => find(t) == null).length;
      // 0.30.0 rule on the raw strings against today's targets.
      if (parents(raw).length != parents(targets).length ||
          !parents(raw).containsAll(parents(targets))) {
        changedOff++;
      }
      if (!targets.every(e.value.partOf.contains)) missingFromScan++;
    }

    // Switch on: rewrite every header part_of in memory and scan it back.
    var changedOn = 0, newBroken = 0;
    final before = partOfWritesLinks;
    partOfWritesLinks = true;
    try {
      for (final e in withHeader) {
        final targets = partOfTargets(e.value.properties['part_of']);
        final value = partOfValue(targets, (t) {
          final n = find(t);
          return n == null ? null : (id: n.id, title: n.title);
        });
        final rewritten = scanNote(
          e.key,
          replaceNoteProperty(sources[e.key]!, 'part_of', value),
        );
        final a = parents(targets), b = parents(rewritten.partOf);
        if (a.length != b.length || !a.containsAll(b)) changedOn++;
        int broken(NoteRef n) =>
            n.outgoingLinks.where((l) => find(l) == null).length;
        newBroken += broken(rewritten) - broken(e.value);
      }
    } finally {
      partOfWritesLinks = before;
    }

    print(
      'notes ${notes.length}; header part_of ${withHeader.length}; '
      'forms ${forms.entries.map((f) => '${f.key} ${f.value}').join(', ')}; '
      'parent sets changed off $changedOff on $changedOn; '
      'targets missing from scan $missingFromScan; '
      'unresolved header targets $unresolvedTargets; new broken links $newBroken',
    );
    expect(changedOff, 0);
    expect(changedOn, 0);
    expect(missingFromScan, 0);
    expect(newBroken, unresolvedTargets);
  }, skip: root == null ? 'set W61_VAULT to a vault copy' : false);
}
