import 'dart:async';

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/values.dart';
import 'package:flutter/foundation.dart' show listEquals;

import 'package:anthorum_ui/diagnostics/app_log.dart';

/// Larger files stay in the old vault.
const kVaultImportFileLimit = 50 * 1024 * 1024;

/// How the converter writes [reference] below `assets/obsidian/`: the same
/// rule as `asset_key` in `packages/anthorum_import_core`.
String importAssetKey(String reference) => [
  for (final part in reference.split(RegExp(r'[/\\]')))
    if (part.isNotEmpty && part != '.') part == '..' ? '_up' : part,
].join('/');

/// [text] with its `%20`s read, or as it is when they cannot be.
String decodedReference(String text) {
  try {
    return Uri.decodeComponent(text);
  } on ArgumentError {
    return text;
  } on FormatException {
    return text;
  }
}

/// The files a note kept from the vault it came from: old place to new place.
/// An import that an older version of the app began kept only the old places.
Map<String, String> importedAssetCopies(
  Map<String, dynamic> attributes,
  String dialect,
) {
  if (attributes['asset_copies'] case final Map copies) {
    return copies.cast<String, String>();
  }
  return {
    if (attributes['referenced_assets'] case final Iterable paths)
      for (final path in paths.whereType<String>())
        path: dialect == 'logseq'
            ? path.replaceFirst('assets/', 'assets/logseq/')
            : 'assets/obsidian/${path.split('/').last}',
  };
}

/// Finds the pictures and files the notes of another vault show, and gives
/// each its own place in this one: the folder it had, below
/// `assets/obsidian/` or `assets/logseq/`.
class VaultImportAssets {
  VaultImportAssets({
    required this.source,
    required this.target,
    required this.dialect,
    required Iterable<String> files,
  }) {
    for (final path in files) {
      if (path.split('/').any((part) => part.startsWith('.'))) continue;
      final lower = path.toLowerCase();
      (_byName[lower.split('/').last] ??= []).add(path);
    }
    for (final same in _byName.values) {
      same.sort((a, b) {
        final depth = a.split('/').length.compareTo(b.split('/').length);
        return depth != 0 ? depth : a.compareTo(b);
      });
    }
  }

  final VaultStorage source, target;
  final String dialect;

  /// Lower-case file name to the paths with it, the one nearest to the
  /// vault's own folder first.
  final _byName = <String, List<String>>{};
  final _placed = <String, String>{};

  String get _root => 'assets/$dialect/';

  /// The file [reference] means in the note at [notePath]; [unsure] when
  /// several files fit as well as this one. Letter case does not count.
  ({String path, bool unsure})? find(String notePath, String reference) {
    final folder = notePath.split('/')..removeLast();
    for (final text in {reference, decodedReference(reference)}) {
      final parts = text.replaceAll(r'\', '/').split('/');
      // From the note's folder, then from the vault's.
      for (final from in [folder, const <String>[]]) {
        final steps = <String>[...from];
        var outside = false;
        for (final part in parts) {
          if (part.isEmpty || part == '.') continue;
          if (part != '..') {
            steps.add(part);
          } else if (steps.isEmpty) {
            outside = true;
          } else {
            steps.removeLast();
          }
        }
        if (outside || steps.isEmpty) continue;
        final wanted = steps.join('/');
        final same = [
          for (final path in _byName[steps.last.toLowerCase()] ?? const [])
            if (path.toLowerCase() == wanted.toLowerCase()) path,
        ];
        if (same.isNotEmpty) {
          return (
            path: same.contains(wanted) ? wanted : same.first,
            unsure: false,
          );
        }
      }
      if (dialect != 'obsidian') continue;
      // Obsidian writes only as much of the path as it needs.
      final names = [
        for (final part in parts)
          if (part.isNotEmpty && part != '.' && part != '..') part,
      ];
      if (names.isEmpty) continue;
      final end = '/${names.join('/').toLowerCase()}';
      final fits = [
        for (final path in _byName[names.last.toLowerCase()] ?? const [])
          if ('/${path.toLowerCase()}'.endsWith(end)) path,
      ];
      if (fits.isNotEmpty) return (path: fits.first, unsure: fits.length > 1);
    }
    return null;
  }

  /// [typst], the converted note from [notePath], with each of [references]
  /// pointing at the place its file will have. [copies] is old place to new.
  Future<
    ({
      String typst,
      Map<String, String> copies,
      int missing,
      List<String> problems,
    })
  >
  place(String notePath, String typst, List<String> references) async {
    final copies = <String, String>{};
    final problems = <String>[];
    final places = <String, String>{};
    var missing = 0;
    for (final reference in references.toSet()) {
      final found = find(notePath, reference);
      if (found == null) {
        missing++;
        problems.add('$reference: file not found');
        continue;
      }
      if (found.unsure) {
        problems.add(
          '$reference: several files have this name, used ${found.path}',
        );
      }
      final place = _placed[found.path] ??= await _freePlace(found.path);
      copies[found.path] = place;
      for (final text in {reference, decodedReference(reference)}) {
        final key = importAssetKey(text);
        places[dialect == 'logseq' ? key.replaceFirst('assets/', '') : key] =
            place;
      }
    }
    if (places.isNotEmpty) {
      typst = typst.replaceAllMapped(
        RegExp('"(/?)${RegExp.escape(_root)}((?:\\\\.|[^"\\\\])*)"'),
        (match) {
          final key = unescapeTypstString(match[2]!);
          final place = places[key];
          return place == null ? match[0]! : typstString('${match[1]}$place');
        },
      );
    }
    return (typst: typst, copies: copies, missing: missing, problems: problems);
  }

  /// Where [path] goes: a place of its own, or the one that has the same file
  /// already.
  Future<String> _freePlace(String path) async {
    final inside = path.startsWith('assets/') && dialect == 'logseq'
        ? path.substring('assets/'.length)
        : path;
    final dot = inside.lastIndexOf('.');
    final stem = dot > inside.lastIndexOf('/')
        ? inside.substring(0, dot)
        : inside;
    final end = inside.substring(stem.length);
    var place = '$_root$inside';
    for (var number = 2; await target.exists(place); number++) {
      if (await _same(path, place)) break;
      place = '$_root$stem ($number)$end';
    }
    return place;
  }

  Future<bool> _same(String from, String to) async {
    final old = await source.stat(from), kept = await target.stat(to);
    if (old?.size != null && kept?.size != null && old!.size != kept!.size) {
      return false;
    }
    // Too large to be copied, so it can't be the file that is there.
    if ((old?.size ?? 0) > kVaultImportFileLimit) return false;
    return listEquals(await source.readBytes(from), await target.readBytes(to));
  }

  /// Copies each file of [copies] to its place. Nothing is replaced.
  Future<
    ({int copied, int present, int skipped, int missing, List<String> problems})
  >
  copy(Map<String, String> copies) async {
    var copied = 0, present = 0, skipped = 0, missing = 0;
    final problems = <String>[];
    for (final from in copies.keys.toList()..sort()) {
      final to = copies[from]!;
      try {
        validateVaultPath(from);
        validateVaultPath(to);
        final info = await source.stat(from);
        if (info == null || info.isDirectory) {
          missing++;
          problems.add('$from: file not found');
        } else if ((info.size ?? 0) > kVaultImportFileLimit) {
          skipped++;
          problems.add('$from: larger than 50 MB, not copied');
        } else if (await target.exists(to)) {
          if (await _same(from, to)) {
            present++;
          } else {
            skipped++;
            problems.add('$from: another file is at $to, not copied');
          }
        } else {
          await target.writeBytes(to, await source.readBytes(from));
          copied++;
        }
      } catch (error, stack) {
        unawaited(AppLog.instance?.record('vault import file', error, stack));
        missing++;
        problems.add('$from: could not be copied');
      }
    }
    return (
      copied: copied,
      present: present,
      skipped: skipped,
      missing: missing,
      problems: problems,
    );
  }
}
