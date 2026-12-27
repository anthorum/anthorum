import 'dart:async';

import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/error_text.dart' show OtherVaultOpen;
import 'package:material_ui/material_ui.dart';

import '../database/anthorum_database.dart';
import '../nextcloud_sync/page_check.dart';
import '../page_versions.dart';
import '../rich_editor.dart';
import '../vault.dart' show Vault, pageStem;
import '../widgets/page_versions_page.dart';
import 'home_flow.dart';

/// The page is no longer what the older version was compared with.
class _ChangedSince implements Exception {
  const _ChangedSince();
}

/// Older versions of the open page: see, compare, bring back, undo.
class VersionsFlow extends HomeFlow<HomeHost> {
  VersionsFlow(super.home);

  Future<AnthorumDatabase?> _database() async {
    final entry = workspace.entry;
    final forVault = workspace.databaseForVault;
    return forVault != null && entry != null
        ? await forVault(entry)
        : await workspace.database;
  }

  /// [title] is the open page's.
  Future<void> show(String? title) async {
    final v = vault, path = note;
    if (v == null || path == null) return;
    if (dirty && !await save(syncAfter: false)) {
      if (context.mounted) showSnack(context, 'Could not save the open page.');
      return;
    }
    if (!context.mounted || note != path) return;
    final source = currentSource();
    final database = _database();
    final choice = await Navigator.of(context).push<PageVersionChoice>(
      MaterialPageRoute(
        builder: (_) => PageVersionsPage(
          title: title ?? pageStem(path),
          now: pageBody(source),
          load: () async {
            final db = await database;
            if (db == null) return const [];
            var unread = false;
            final versions = await listPageVersions(
              database: db,
              storage: v.storage,
              path: path,
              now: source,
              onUnread: () => unread = true,
            );
            if (unread && context.mounted) {
              showSnack(context, 'Some versions could not be read');
            }
            return versions;
          },
          reader: (body) => AnthorumReadView(
            source: body,
            imageResolver: (path) async {
              try {
                return await v.storage.readBytes(
                  path.replaceFirst(RegExp(r'^/+'), ''),
                );
              } catch (error, stack) {
                unawaited(AppLog.instance?.record('picture', error, stack));
                return null; // The view shows that the picture is missing.
              }
            },
          ),
        ),
      ),
    );
    if (choice == null || !mounted || !identical(vault, v)) return;
    await _bringBack(path, source, choice, await database);
  }

  /// Gives the page at [path] of the vault [opened] the text [to] if it still
  /// has the text [from].
  Future<void> _write(Vault opened, String path, String from, String to) async {
    if (!identical(vault, opened)) throw const OtherVaultOpen();
    final done = await workspace.mutateNote(path, (current) {
      if (pageBody(current) != from) throw const _ChangedSince();
      return withPageBody(current, to);
    });
    if (!done) throw StateError('The page was not saved');
    queueCloudSync();
  }

  Future<void> _bringBack(
    String path,
    String source,
    PageVersionChoice choice,
    AnthorumDatabase? database,
  ) async {
    final opened = vault!;
    final storage = opened.storage;
    final before = pageBody(source);
    try {
      // Lines out of their place can leave a page that Typst can't read.
      if (choice.lines != null &&
          !await typstReadsPage(
            storage,
            path,
            withPageBody(source, choice.body),
          ) &&
          await typstReadsPage(storage, path, source)) {
        if (context.mounted) {
          showSnack(
            context,
            "These lines don't work on their own. Nothing was changed. "
            'Bring back the whole version, or tick more lines.',
          );
        }
        return;
      }
      if (database != null) {
        await keepPageVersion(database: database, path: path, source: source);
      }
      await _write(opened, path, before, choice.body);
    } on _ChangedSince {
      if (context.mounted) {
        showSnack(
          context,
          'The page changed meanwhile. Open the version again.',
        );
      }
      return;
    } catch (error, stack) {
      home.failed('bring back the version', error, stack);
      return;
    }
    if (!context.mounted) return;
    final lines = choice.lines;
    showUndoSnack(context, switch (lines) {
      null => 'Brought back ${shortStamp(choice.version.at.toIso8601String())}',
      1 => 'Brought back 1 line',
      _ => 'Brought back $lines lines',
    }, () => unawaited(_undo(opened, path, choice.body, before)));
  }

  Future<void> _undo(
    Vault opened,
    String path,
    String written,
    String before,
  ) async {
    try {
      await _write(opened, path, written, before);
    } on _ChangedSince {
      if (context.mounted) {
        showSnack(context, 'The page changed since, so it was left as it is.');
      }
    } catch (error, stack) {
      home.failed('undo it', error, stack);
    }
  }
}
