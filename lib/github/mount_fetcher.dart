import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:anthorum_core/anthorum_core.dart' show Mount;
import 'package:anthorum_core/storage.dart' show writeFileAtomic;

import 'package:anthorum_ui/github_client.dart';
import 'github_outbox.dart';

String mountCacheName(Mount mount) =>
    '${mount.id}-${sha1.convert(utf8.encode('${mount.source.repo}@${mount.source.ref}')).toString().substring(0, 10)}';

class MountFetcher {
  MountFetcher({
    required this.cache,
    this.client,
    this.clientProvider,
    required this.reload,
    this.outbox,
  });
  final Directory cache;
  final GitHubClient? client;
  final Future<GitHubClient> Function()? clientProvider;
  final Future<void> Function() reload;
  final GitHubOutbox? outbox;
  final Map<String, Future<void>> _flights = {};
  final Map<String, DateTime> _attempts = {};

  Future<Map<String, dynamic>?> metadata(Mount mount) async {
    try {
      return jsonDecode(
            await File(
              '${cache.path}/${mountCacheName(mount)}/.tylog-mount.json',
            ).readAsString(),
          )
          as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> refresh(Mount mount, {bool automatic = false}) {
    return _flights.putIfAbsent(mountCacheName(mount), () {
      final future = _refresh(mount, automatic);
      future
          .whenComplete(() => _flights.remove(mountCacheName(mount)))
          .ignore();
      return future;
    });
  }

  Future<void> _refresh(Mount mount, bool automatic) async {
    if (mount.source.kind != 'github') return;
    final target = Directory('${cache.path}/${mountCacheName(mount)}');
    final backup = Directory('${cache.path}/${mountCacheName(mount)}.old');
    if (!await target.exists() && await backup.exists()) {
      await backup.rename(target.path);
    }
    final meta = await metadata(mount);
    final fetched =
        _attempts[mountCacheName(mount)] ??
        DateTime.tryParse(meta?['fetchedAt']?.toString() ?? '');
    if (automatic &&
        fetched != null &&
        DateTime.now().difference(fetched) < const Duration(hours: 6)) {
      return;
    }
    _attempts[mountCacheName(mount)] = DateTime.now();
    final repo = mount.source.repo!;
    final ref = mount.source.ref!;
    final currentClient = clientProvider == null
        ? client!
        : await clientProvider!();
    final sha = await currentClient.commitSha(repo, ref);
    if (sha == meta?['sha'] && meta?['blobs'] is Map) {
      await writeFileAtomic(
        File('${cache.path}/${mountCacheName(mount)}/.tylog-mount.json'),
        utf8.encode(
          jsonEncode({
            ...?meta,
            'sha': sha,
            'fetchedAt': DateTime.now().toUtc().toIso8601String(),
          }),
        ),
      );
      return;
    }
    final zip = await currentClient.downloadZipball(repo, sha);
    final tmp = Directory('${cache.path}/${mountCacheName(mount)}.tmp');
    await cache.create(recursive: true);
    if (await tmp.exists()) await tmp.delete(recursive: true);
    try {
      await tmp.create();
      final (blobs, tooLarge) = await Isolate.run(
        () => _extract(zip, tmp.path, mount.source.subdir),
      );
      final drafts = <String>[];
      for (final entry
          in await outbox?.entriesFor(mount.id) ?? <GitHubOutboxEntry>[]) {
        final local = File('${target.path}/${entry.path}');
        if (await local.exists()) {
          final preserved = File('${tmp.path}/${entry.path}');
          await preserved.parent.create(recursive: true);
          await local.copy(preserved.path);
          drafts.add(entry.path);
        }
        final oldBlobs = meta?['blobs'];
        if (oldBlobs is Map && oldBlobs[entry.path] is String) {
          blobs[entry.path] = oldBlobs[entry.path] as String;
        } else {
          blobs.remove(entry.path);
        }
        final dot = entry.path.lastIndexOf('.');
        final slash = entry.path.lastIndexOf('/');
        final remotePath = dot > slash + 1
            ? '${entry.path.substring(0, dot)}.remote${entry.path.substring(dot)}'
            : '${entry.path}.remote';
        final remote = File('${target.path}/$remotePath');
        if (entry.state == 'conflict' && await remote.exists()) {
          final preserved = File('${tmp.path}/$remotePath');
          await preserved.parent.create(recursive: true);
          await remote.copy(preserved.path);
        }
      }
      // Keep the replaced pin: facts derived from it stay datable.
      final pins = [
        ...?(meta?['pins'] as List?),
        if (meta?['sha'] case final String old)
          {'sha': old, 'fetchedAt': ?meta?['fetchedAt']},
      ];
      await writeFileAtomic(
        File('${tmp.path}/.tylog-mount.json'),
        utf8.encode(
          jsonEncode({
            'sha': sha,
            'fetchedAt': DateTime.now().toUtc().toIso8601String(),
            'blobs': blobs,
            if (tooLarge.isNotEmpty) 'tooLarge': tooLarge,
            // Local edits kept over the snapshot: their bytes are in no commit.
            if (drafts.isNotEmpty) 'drafts': drafts..sort(),
            if (pins.isNotEmpty)
              'pins': pins.sublist(pins.length > 50 ? pins.length - 50 : 0),
          }),
        ),
      );
      if (await backup.exists()) await backup.delete(recursive: true);
      final hadOld = await target.exists();
      if (hadOld) await target.rename(backup.path);
      try {
        await tmp.rename(target.path);
      } catch (_) {
        if (hadOld) await backup.rename(target.path);
        rethrow;
      }
      if (hadOld) await backup.delete(recursive: true);
      await reload();
    } finally {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    }
  }
}

/// The hash of each file written, and the files left out for their size.
(Map<String, String>, List<String>) _extract(
  Uint8List bytes,
  String destination,
  String? subdir,
) {
  final blobs = <String, String>{};
  final tooLarge = <String>[];
  final prefix = (subdir ?? '').split('/').where((s) => s.isNotEmpty).toList();
  if (prefix.any((s) => s == '.' || s == '..' || s.contains('\\'))) {
    throw const FormatException('Invalid subdirectory');
  }
  var total = 0;
  for (final entry in ZipDecoder().decodeBytes(bytes, verify: true)) {
    final name = entry.name;
    final parts = name.split('/');
    if (name.startsWith('/') ||
        name.contains('\\') ||
        parts.any((s) => s == '..' || s == '.') ||
        RegExp(r'^[A-Za-z]:').hasMatch(name) ||
        entry.isSymbolicLink) {
      throw const FormatException('Unsafe zip entry');
    }
    if (!entry.isFile || parts.length < 2) continue;
    final relative = parts.sublist(1);
    if (relative.length <= prefix.length ||
        !List.generate(
          prefix.length,
          (i) => relative[i] == prefix[i],
        ).every((v) => v)) {
      continue;
    }
    final path = relative.skip(prefix.length).join('/');
    if (entry.size > 20 * 1024 * 1024) {
      tooLarge.add(path);
      continue;
    }
    total += entry.size;
    if (total > 500 * 1024 * 1024) {
      throw const FormatException('Archive exceeds size limit');
    }
    final file = File('$destination/$path');
    file.parent.createSync(recursive: true);
    final content = entry.content;
    if (content.length != entry.size) {
      throw const FormatException('Invalid archive entry size');
    }
    file.writeAsBytesSync(content);
    blobs[path] = sha1.convert([
      ...utf8.encode('blob ${content.length}\u0000'),
      ...content,
    ]).toString();
  }
  return (blobs, tooLarge);
}
