import 'dart:convert';
import 'dart:io';

import 'helper_name.dart';
import 'scanner.dart';
import 'storage.dart';

class RenameVaultResult {
  int notes = 0;
  int changed = 0;

  /// Notes whose helper calls in code or comments keep the other name.
  final left = <String>[];

  /// Notes left as they are, with why.
  final skipped = <String, String>{};
}

const _skippedFolders = {'_index', '_system', 'node_modules', 'build'};

/// Renames the Typst helper in every note of the vault at [root], see
/// [renameHelperCalls]. Without [backup] it only counts.
///
/// Each original is copied to [backup] before its note is replaced. The
/// setting that makes devices write the new name goes in last, so a run cut
/// short can start again: notes read the same under both names.
Future<RenameVaultResult> renameVaultHelper(
  Directory root, {
  String to = newHelperName,
  Directory? backup,
  List<int>? helper,
}) async {
  root = withoutEndSlash(root);
  final result = RenameVaultResult();
  final storage = LocalVaultStorage(root);
  if (backup != null &&
      !await storage.exists(helperPathFor(to)) &&
      helper == null) {
    throw StateError('${helperPathFor(to)} is missing');
  }
  if (backup != null && helper != null) {
    await storage.writeBytes(helperPathFor(to), helper);
  }
  // First: a device that knows less stops before the first converted note.
  if (backup != null && to == newHelperName) {
    await raiseVaultFormat(storage, 2);
  }
  await for (final file in _notes(root)) {
    result.notes++;
    final path = file.path
        .substring(root.path.length + 1)
        .replaceAll(Platform.pathSeparator, '/');
    final bytes = await file.readAsBytes();
    final String source;
    try {
      source = utf8.decode(bytes);
    } on FormatException {
      result.skipped[path] = 'not UTF-8';
      continue;
    }
    final renamed = renameHelperCalls(source, to: to);
    if (renamed.left > 0) result.left.add(path);
    if (renamed.text == source) continue;
    if (withOldHelperName(renamed.text) != withOldHelperName(source)) {
      result.skipped[path] = 'more than the name would change';
      continue;
    }
    result.changed++;
    if (backup == null) continue;
    final copy = File('${backup.path}/$path');
    // The first copy is the original; a second run must not replace it.
    if (!await copy.exists()) {
      // Whole or not there: a second run takes what it finds as the original.
      await writeFileAtomic(copy, bytes);
    }
    final now = await file.readAsBytes();
    if (!_same(now, bytes)) {
      result.changed--;
      result.skipped[path] = 'edited during the run';
      continue;
    }
    await storage.writeText(path, renamed.text);
  }
  if (backup != null) {
    await storage.writeText(helperNamePath, helperNameSetting(to));
    helperName = to;
  }
  return result;
}

Stream<File> _notes(Directory root) async* {
  await for (final top in root.list(followLinks: false)) {
    final name = top.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
    if (top is! Directory ||
        name.startsWith('.') ||
        _skippedFolders.contains(name)) {
      continue;
    }
    await for (final entry in top.list(recursive: true, followLinks: false)) {
      if (entry is File && entry.path.endsWith('.typ')) yield entry;
    }
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
