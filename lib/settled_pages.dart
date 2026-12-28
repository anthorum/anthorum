// Feature: sync_versions
import 'dart:convert';

import 'package:anthorum_ui/vault_storage.dart';

import 'sync_versions.dart';
import 'write_turns.dart';

/// Pages where sync kept one of two copies without a question, because nobody
/// had typed the other one. Only on this device, like the copies.
const settledPagesPath = '.anthorum/settled.json';

const _most = 200;

class SettledPage {
  const SettledPage({
    required this.path,
    required this.at,
    required this.copyPath,
    required this.keptSha256,
    required this.keptHere,
    this.peerId,
    this.undone = false,
  });

  final String path;
  final DateTime at;

  /// The other copy, in Older versions.
  final String copyPath;
  final String keptSha256;

  /// Whether this device's copy was kept, not the other side's.
  final bool keptHere;

  /// The paired device on the other side; null for the server.
  final String? peerId;

  /// Whether the person put the other copy back.
  final bool undone;

  Map<String, Object?> toJson() => {
    'path': path,
    'at': at.toIso8601String(),
    'copy': copyPath,
    'kept': keptSha256,
    'keptHere': keptHere,
    'peerId': ?peerId,
    if (undone) 'undone': true,
  };

  static SettledPage? tryParse(Object? json) => switch (json) {
    {
      'path': final String path,
      'at': final String at,
      'copy': final String copy,
      'kept': final String kept,
      'keptHere': final bool keptHere,
    } =>
      switch (DateTime.tryParse(at)) {
        final time? => SettledPage(
          path: path,
          at: time,
          copyPath: copy,
          keptSha256: kept,
          keptHere: keptHere,
          peerId: json['peerId'] as String?,
          undone: json['undone'] == true,
        ),
        null => null,
      },
    _ => null,
  };
}

/// Newest first; those whose copy is gone (after 30 days) are left out.
Future<List<SettledPage>> listSettledPages(VaultStorage storage) async {
  final rows = await _read(storage);
  if (rows.isEmpty) return const [];
  final copies = {
    for (final version in await listSyncVersions(storage)) version.copyPath,
  };
  return [
    for (final row in rows)
      if (copies.contains(row.copyPath)) row,
  ]..sort((a, b) => b.at.compareTo(a.at));
}

Future<List<SettledPage>> _read(VaultStorage storage) async {
  if (!await storage.exists(settledPagesPath)) return const [];
  try {
    final json = jsonDecode(await storage.readText(settledPagesPath));
    return [
      if (json is List)
        for (final row in json) ?SettledPage.tryParse(row),
    ];
  } on FormatException {
    return const []; // The copies themselves are still in Older versions.
  }
}

Future<void> addSettledPage(VaultStorage storage, SettledPage page) =>
    _change(storage, (rows) => [...rows, page]);

/// Notes that the copy sync did not take is back in [page].
Future<void> markSettledUndone(VaultStorage storage, SettledPage page) =>
    _change(
      storage,
      (rows) => [
        for (final row in rows)
          row.copyPath == page.copyPath
              ? SettledPage(
                  path: row.path,
                  at: row.at,
                  copyPath: row.copyPath,
                  keptSha256: row.keptSha256,
                  keptHere: row.keptHere,
                  peerId: row.peerId,
                  undone: true,
                )
              : row,
      ],
    );

Future<void> _change(
  VaultStorage storage,
  List<SettledPage> Function(List<SettledPage> rows) change,
) => inWriteTurn(storage, settledPagesPath, () async {
  final rows = change(await _read(storage));
  await storage.writeText(
    settledPagesPath,
    jsonEncode([
      for (final row in rows.skip(
        rows.length > _most ? rows.length - _most : 0,
      ))
        row.toJson(),
    ]),
  );
});
