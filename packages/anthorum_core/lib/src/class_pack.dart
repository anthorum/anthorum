import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'models.dart';
import 'pictures.dart' show picturePaths, picturesField;
import 'scanner.dart' show locateTypstCalls, taskField;
import 'shown_typst.dart';
import 'storage.dart';
import 'values.dart' show escapeMarkup, unescapeTypstString;

class ClassPackSpec {
  const ClassPackSpec({
    required this.id,
    required this.name,
    required this.sourceMarkers,
    this.unit = 'notes',
    this.lang,
    this.description,
  });
  final String id, name, unit;
  final String? lang, description;

  /// A note belongs to the pack when its import_source_path (backslashes read as `/`) contains one of these.
  final List<String> sourceMarkers;
}

class ExternalRef {
  const ExternalRef(this.fromPath, this.target);
  final String fromPath, target;
}

class ClassPackPlan {
  const ClassPackPlan({
    required this.notePaths,
    required this.assetPaths,
    required this.externalLinks,
    required this.claimedElsewhere,
  });
  final List<String> notePaths; // vault-relative, index order
  final List<String>
  assetPaths; // attachments of those notes that start with `assets/` and their pictures, sorted, unique
  final List<ExternalRef>
  externalLinks; // outgoing links to a note that is not in the pack, sorted by fromPath then target
  final List<String>
  claimedElsewhere; // matched notes that `claimed` already holds
}

ClassPackPlan planClassPack(
  VaultIndex index,
  ClassPackSpec spec, {
  Set<String> claimed = const {},
}) {
  if (spec.sourceMarkers.isEmpty ||
      spec.sourceMarkers.any((marker) => marker.isEmpty)) {
    throw ArgumentError('Source markers must not be empty');
  }

  final notes = <NoteRef>[];
  final claimedElsewhere = <String>[];
  for (final note in index.notes) {
    final source = note.properties['import_source_path'];
    if (source is! String ||
        !spec.sourceMarkers.any(source.replaceAll(r'\', '/').contains)) {
      continue;
    }
    if (claimed.contains(note.path)) {
      claimedElsewhere.add(note.path);
    } else {
      notes.add(note);
    }
  }

  final notePaths = notes.map((note) => note.path).toList();
  final paths = notePaths.toSet();
  final assetPaths = <String>{
    for (final note in notes)
      for (final attachment in note.attachments)
        if (attachment.path.startsWith('assets/')) attachment.path,
    for (final note in notes) ...picturePaths(note.properties[picturesField]),
  }.toList()..sort();
  final externalLinks =
      <ExternalRef>[
        for (final note in notes)
          for (final target in note.outgoingLinks)
            if (!paths.contains(target)) ExternalRef(note.path, target),
      ]..sort((a, b) {
        final byPath = a.fromPath.compareTo(b.fromPath);
        return byPath != 0 ? byPath : a.target.compareTo(b.target);
      });
  return ClassPackPlan(
    notePaths: notePaths,
    assetPaths: assetPaths,
    externalLinks: externalLinks,
    claimedElsewhere: claimedElsewhere,
  );
}

class ClassPack {
  const ClassPack({
    required this.zip,
    required this.plan,
    required this.rewrittenLinks,
  });
  final Uint8List zip; // the .anthorumpack bytes
  final ClassPackPlan plan;
  final List<String>
  rewrittenLinks; // `<note path> -> <target>` for each external link turned into text
}

/// Reads the planned notes and assets from [storage] (never writes), rewrites them for the pack and zips with manifest.json.
Future<ClassPack> buildClassPack(
  VaultStorage storage,
  VaultIndex index,
  ClassPackSpec spec, {
  String version = '1.0.0',
  Set<String> claimed = const {},
}) async {
  final plan = planClassPack(index, spec, claimed: claimed);
  final destinations = <String, String>{};
  for (final path in plan.notePaths) {
    final rest = path.replaceFirst(RegExp(r'^(notes|projects)/'), '');
    final destination = 'notes/$rest';
    final previous = destinations[destination];
    if (previous != null) {
      throw FormatException('Colliding note paths: $previous and $path');
    }
    destinations[destination] = path;
  }

  final files = <String, List<int>>{};
  final rewrittenLinks = <String>[];
  final firstString = RegExp(r'^#[\w.]+\s*\(\s*"((?:\\.|[^"\\])*)"');
  for (final entry in destinations.entries) {
    final source = await storage.readText(entry.value);
    final shown = shownTypst(source);
    for (final written in shown.images) {
      final path = imageAssetPath(written, entry.value);
      if (path != null && !plan.assetPaths.contains(path)) {
        plan.assetPaths.add(path);
      }
    }
    var text = source;
    final external = plan.externalLinks
        .where((ref) => ref.fromPath == entry.value)
        .map((ref) => ref.target)
        .toSet();
    final links = <String>[];
    for (final call in locateTypstCalls(
      source,
      names: const {'tylog.attachment', 'tylog.link', 'image'},
    ).reversed) {
      final match = firstString.firstMatch(call.source);
      if (match == null) continue;
      final target = unescapeTypstString(match.group(1)!);
      if (call.name == 'tylog.attachment' || call.name == 'image') {
        if (call.name == 'image' &&
            !shown.text.substring(call.start, call.end).contains('image')) {
          continue;
        }
        final path = call.name == 'image'
            ? imageAssetPath(target, entry.value)
            : (target.startsWith('/') ? target.substring(1) : target);
        if (!plan.assetPaths.contains(path)) continue;
        final replacement =
            '${call.name == 'image' ? '/' : ''}'
            'assets/modules/{{id}}/${path!.substring(7)}';
        final start =
            call.start +
            match.start +
            match.group(0)!.lastIndexOf('"') -
            match.group(1)!.length;
        text = text.replaceRange(
          start,
          start + match.group(1)!.length,
          replacement,
        );
      } else if (external.contains(target) &&
          !plan.notePaths.contains(target) &&
          !destinations.containsKey('notes/$target')) {
        final matches = index.notes.where(
          (note) =>
              note.path == target ||
              note.path == 'notes/$target' ||
              note.path == 'projects/$target',
        );
        final label =
            taskField(call.source, 'text') ??
            (matches.isEmpty ? target : matches.first.title);
        text = text.replaceRange(call.start, call.end, escapeMarkup(label));
        links.add('${entry.value} -> $target');
      }
    }
    rewrittenLinks.addAll(links.reversed);
    files[entry.key] = utf8.encode(text);
  }
  plan.assetPaths.sort();
  for (final path in plan.assetPaths) {
    try {
      files[path] = await storage.readBytes(path);
    } catch (error) {
      throw StateError('Unable to read attachment $path: $error');
    }
  }
  final paths = files.keys.toList()..sort();
  final manifest = utf8.encode(
    jsonEncode({
      'schema': 1,
      'id': spec.id,
      'name': spec.name,
      'version': version,
      'unit': spec.unit,
      if (spec.lang != null) 'lang': spec.lang,
      if (spec.description != null) 'description': spec.description,
      'files': [
        for (final path in paths)
          {'path': path, 'sha256': sha256.convert(files[path]!).toString()},
      ],
    }),
  );
  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest));
  for (final path in paths) {
    final bytes = files[path]!;
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }
  return ClassPack(
    zip: Uint8List.fromList(ZipEncoder().encode(archive)),
    plan: plan,
    rewrittenLinks: rewrittenLinks,
  );
}
