// Real-note check of typed header edits (Wave 55). Skipped unless
// TYPED_EDIT_DIR names a folder with `orig/` and `work/`: two copies of the
// same notes plus `_system/tylog.typ`. Never point it at a live vault: it
// rewrites the notes under `work/`.
//
//   TYPED_EDIT_DIR=<app folder>/backups/w55-typed-edit-check \
//     flutter test test/w55/typed_edit_vault_copy_test.dart
//
// For every property of every note it applies one edit through
// `applyTypedProperty` (the writer the entity header and, call for call, the
// database screen use) and checks the stored type, that no other property
// changed, that the changed text is one small span, and that a note which
// compiled before still compiles with all its edits applied.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/table/typed_property.dart';
import 'package:anthorum_core/table.dart';
import 'package:anthorum_core/anthorum_core.dart' show scanNote;

bool _same(Object? a, Object? b) => equals(a).matches(b, {});

/// The column and the edited text for [value], or null when it is not edited.
(TableColumn, String, Object?)? _edit(String key, Object? value) {
  if (value is bool) {
    return (TableColumn(key, ColumnType.checkbox), '${!value}', !value);
  }
  if (value is int) {
    return (TableColumn(key, ColumnType.number), '${value + 1}', value + 1);
  }
  if (value is List &&
      value.isNotEmpty &&
      value.every(
        (item) => item is String && !item.contains(',') && !item.contains('[['),
      )) {
    final next = [...value.cast<String>(), 'zz-test'];
    return (
      TableColumn(key, ColumnType.multiSelect, multiple: true),
      next.join(', '),
      next,
    );
  }
  if (value is String && value.isNotEmpty && !value.contains('[[')) {
    return (TableColumn(key, ColumnType.text), '$value x', '$value x');
  }
  return null;
}

Future<bool> _compiles(String root, String relative) async {
  final result = await Process.run('typst', [
    'compile',
    '--root',
    root,
    '$root/$relative',
    '$root/_out.pdf',
  ]);
  return result.exitCode == 0;
}

void main() {
  final dir = Platform.environment['TYPED_EDIT_DIR'];

  test(
    'typed header edits on real notes change only the edited property',
    () async {
      final orig = Directory('$dir/orig');
      final work = '$dir/work';
      final failures = <String>[];
      final failedNotes = <String, Set<String>>{};
      final edits = <String, int>{};
      var skipped = 0, notes = 0, compiledBefore = 0, compiledAfter = 0;
      var restored = 0, takenOut = 0;
      var residueNotes = 0;

      final files =
          orig
              .listSync(recursive: true)
              .whereType<File>()
              .where(
                (f) => f.path.endsWith('.typ') && !f.path.contains('/_system/'),
              )
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      for (final file in files) {
        final relative = file.path.substring(orig.path.length + 1);
        final source = file.readAsStringSync();
        final before = scanNote(relative, source).properties;
        notes++;
        var cumulative = source;
        var removed = false;

        for (final entry in before.entries) {
          final key = entry.key;
          if (looksSecretKey(key)) continue;
          final edit = _edit(key, entry.value);
          if (edit == null) {
            skipped++;
            continue;
          }
          final (column, text, expected) = edit;
          final kind = column.type.name;
          edits[kind] = (edits[kind] ?? 0) + 1;
          final edited = applyTypedProperty(source, relative, column, text);
          final after = scanNote(relative, edited).properties;
          final where = '$relative [$key, $kind]';

          if (!_same(after[key], expected) ||
              after[key].runtimeType != expected.runtimeType &&
                  !(after[key] is List && expected is List)) {
            failures.add(
              '$where: stored ${after[key]} (${after[key].runtimeType}), '
              'expected $expected',
            );
          }
          for (final other in {...before.keys, ...after.keys}) {
            if (other == key) continue;
            if (!_same(before[other], after[other])) {
              failures.add('$where: also changed "$other"');
            }
          }
          // One span changed, and it is no bigger than the value needs.
          var prefix = 0;
          while (prefix < source.length &&
              prefix < edited.length &&
              source[prefix] == edited[prefix]) {
            prefix++;
          }
          var suffix = 0;
          while (suffix < source.length - prefix &&
              suffix < edited.length - prefix &&
              source[source.length - 1 - suffix] ==
                  edited[edited.length - 1 - suffix]) {
            suffix++;
          }
          final changed = source.length - prefix - suffix;
          final allowed = '${entry.value}'.length * 2 + key.length + 24;
          if (changed > allowed) {
            failures.add(
              '$where: $changed characters of the note changed '
              '(value needs at most $allowed)',
            );
          }
          if (entry.value is! List &&
              source.substring(prefix, source.length - suffix).contains('\n')) {
            failures.add('$where: the change crosses a line break');
          }

          // A cleared text property is removed, once per note.
          if (!removed && entry.value is String) {
            removed = true;
            final cleared = applyTypedProperty(source, relative, column, '');
            final left = scanNote(relative, cleared).properties;
            if (left.containsKey(key)) {
              failures.add('$where: cleared value was not removed');
            }
            for (final other in before.keys) {
              if (other != key && !_same(before[other], left[other])) {
                failures.add('$where: clearing also changed "$other"');
              }
            }
          }

          cumulative = applyTypedProperty(cumulative, relative, column, text);
        }

        // Entity links are exercised separately because their cell syntax
        // contains commas and the stored value is a list of links.
        const linkKey = 'zz_link_test';
        const linkColumn = TableColumn(
          linkKey,
          ColumnType.entity,
          multiple: true,
        );
        const linkText =
            '[[zz-id-1|Smith, John | "quoted" \\ back]], [[zz-id-2|Acme]]';
        const linkValues = [
          '[[zz-id-1|Smith, John | "quoted" \\ back]]',
          '[[zz-id-2|Acme]]',
        ];
        const oneLinkText = '[[zz-id-2|Acme]]';
        const oneLinkValue = ['[[zz-id-2|Acme]]'];
        final where = '$relative [$linkKey, link]';
        void checkLinkSpan(String original, String edited, String text) {
          var prefix = 0;
          while (prefix < original.length &&
              prefix < edited.length &&
              original[prefix] == edited[prefix]) {
            prefix++;
          }
          var suffix = 0;
          while (suffix < original.length - prefix &&
              suffix < edited.length - prefix &&
              original[original.length - 1 - suffix] ==
                  edited[edited.length - 1 - suffix]) {
            suffix++;
          }
          final changed = original.length - prefix - suffix;
          final allowed = text.length * 2 + linkKey.length + 24;
          if (changed > allowed) {
            failures.add('$where: link edit changed too much text');
            failedNotes
                .putIfAbsent('changed span too large', () => {})
                .add(relative);
          }
          if (original
              .substring(prefix, original.length - suffix)
              .contains('\n')) {
            failures.add('$where: link edit crosses a line break');
            failedNotes
                .putIfAbsent('span crosses line break', () => {})
                .add(relative);
          }
        }

        edits['link'] = (edits['link'] ?? 0) + 1;
        final linked = applyTypedProperty(
          source,
          relative,
          linkColumn,
          linkText,
        );
        checkLinkSpan(source, linked, linkText);
        final linkedProperties = scanNote(relative, linked).properties;
        final linkedScan = scanNote(relative, linked);
        if (!_same(linkedProperties[linkKey], linkValues)) {
          failures.add('$where: multiple links stored incorrectly');
          failedNotes.putIfAbsent('stored link list', () => {}).add(relative);
        }
        if (!linkedScan.outgoingLinks.toSet().containsAll([
          'zz-id-1',
          'zz-id-2',
        ])) {
          failures.add('$where: outgoing links missing');
          failedNotes.putIfAbsent('outgoing links', () => {}).add(relative);
        }
        for (final other in before.keys) {
          if (!_same(before[other], linkedProperties[other])) {
            failures.add('$where: also changed an original property');
            failedNotes
                .putIfAbsent('other properties changed', () => {})
                .add(relative);
            break;
          }
        }
        final single = applyTypedProperty(
          linked,
          relative,
          linkColumn,
          oneLinkText,
        );
        // Shrinking a value removes the longer old text: allow for that one.
        checkLinkSpan(linked, single, linkText);
        final singleProperties = scanNote(relative, single).properties;
        edits['link'] = edits['link']! + 1;
        if (!_same(singleProperties[linkKey], oneLinkValue)) {
          failures.add('$where: single link stored incorrectly');
          failedNotes.putIfAbsent('stored single link', () => {}).add(relative);
        }
        for (final other in before.keys) {
          if (!_same(before[other], singleProperties[other])) {
            failures.add('$where: also changed an original property');
            failedNotes
                .putIfAbsent('other properties changed', () => {})
                .add(relative);
            break;
          }
        }
        final emptied = applyTypedProperty(single, relative, linkColumn, '');
        checkLinkSpan(single, emptied, oneLinkText);
        final emptiedProperties = scanNote(relative, emptied).properties;
        edits['link'] = edits['link']! + 1;
        if (emptiedProperties.containsKey(linkKey)) {
          failures.add('$where: empty link property was not removed');
          failedNotes
              .putIfAbsent('empty property removal', () => {})
              .add(relative);
        }
        for (final other in before.keys) {
          if (!_same(before[other], emptiedProperties[other])) {
            failures.add('$where: also changed an original property');
            failedNotes
                .putIfAbsent('other properties changed', () => {})
                .add(relative);
            break;
          }
        }
        cumulative = applyTypedProperty(
          cumulative,
          relative,
          linkColumn,
          linkText,
        );
        cumulative = applyTypedProperty(
          cumulative,
          relative,
          linkColumn,
          oneLinkText,
        );
        cumulative = applyTypedProperty(cumulative, relative, linkColumn, '');

        // The vault holds almost no numbers and no booleans, so add one of
        // each to every real header, change it, and take it out again.
        for (final (column, first, second) in [
          (const TableColumn('zz_num', ColumnType.number), 7, 8),
          (const TableColumn('zz_flag', ColumnType.checkbox), true, false),
        ]) {
          final key = column.name;
          final kind = column.type.name;
          final where = '$relative [$key, $kind]';
          edits[kind] = (edits[kind] ?? 0) + 1;
          final added = applyTypedProperty(source, relative, column, '$first');
          final changed = applyTypedProperty(
            added,
            relative,
            column,
            '$second',
          );
          final cleared = applyTypedProperty(changed, relative, column, '');
          final steps = {'added': (added, first), 'changed': (changed, second)};
          for (final step in steps.entries) {
            final after = scanNote(relative, step.value.$1).properties;
            if (after[key] != step.value.$2 ||
                after[key].runtimeType != step.value.$2.runtimeType) {
              failures.add(
                '$where: ${step.key} stored ${after[key]} '
                '(${after[key].runtimeType}), expected ${step.value.$2}',
              );
            }
            for (final other in before.keys) {
              if (!_same(before[other], after[other])) {
                failures.add('$where: ${step.key} also changed "$other"');
              }
            }
          }
          final left = scanNote(relative, cleared).properties;
          if (left.containsKey(key) || !_same(left, before)) {
            failures.add(
              '$where: taking it out did not restore the properties',
            );
          }
          if (cleared == source) {
            restored++;
          } else {
            residueNotes++;
          }
          takenOut++;
          cumulative = applyTypedProperty(
            cumulative,
            relative,
            column,
            '$first',
          );
        }

        File('$work/$relative').writeAsStringSync(cumulative);
        final ok = await _compiles(orig.path, relative);
        if (ok) {
          compiledBefore++;
          if (await _compiles(work, relative)) {
            compiledAfter++;
          } else {
            failures.add('$relative: compiled before the edits, not after');
          }
        }
      }

      final existingRuleFailures = <String>{};
      for (final failure in failures) {
        final propertyStart = failure.indexOf(' [');
        final separator = propertyStart >= 0
            ? propertyStart
            : failure.indexOf(':');
        if (separator > 0)
          existingRuleFailures.add(failure.substring(0, separator));
      }
      final report = [
        'notes: $notes',
        'edits by type: $edits',
        'properties not edited (links, empty, other types): $skipped',
        'notes that compile before: $compiledBefore, still after: $compiledAfter',
        'add, change, take out: $takenOut; note text identical afterwards: $restored',
        'notes with text residue after taking out: $residueNotes',
        'failures: ${failures.length}',
        if (failures.isNotEmpty)
          'typed edit and compile rules: ${existingRuleFailures.length} notes',
        ...failedNotes.entries.map(
          (entry) => '${entry.key}: ${entry.value.length} notes',
        ),
      ].join('\n');
      File('$dir/report.txt').writeAsStringSync('$report\n');
      // ignore: avoid_print
      print(report);
      expect(failures, isEmpty);
      expect(notes, greaterThan(0));
    },
    skip: dir == null
        ? 'set TYPED_EDIT_DIR to a folder with orig/ and work/'
        : false,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
