import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:anthorum/nextcloud_sync.dart';
import 'package:anthorum/workspace_controller.dart';

void main() {
  test('sync stage ids read as plain text', () {
    expect(syncStageLabel('push-local'), 'Uploading changes');
    expect(
      syncStageLabel('sync-file 3/9 · notes/a.typ'),
      'Syncing 3/9 · notes/a.typ',
    );
    expect(
      syncStageLabel('verify-remote-writes 40/165'),
      'Verifying uploads 40/165',
    );
    expect(syncStageLabel('Uploading…'), 'Uploading…');
  });

  test('every stage the engine reports has a label', () {
    final ids = RegExp(r"progress\('([a-z-]+)[ ']");
    for (final file in [
      'lib/nextcloud_sync.dart',
      'lib/nextcloud_sync/path_sync.dart',
    ]) {
      for (final m in ids.allMatches(File(file).readAsStringSync())) {
        // These carry a counter.
        if (const {
          'sync-file',
          'sync-failed-files',
          'verify-remote-writes',
        }.contains(m[1])) {
          continue;
        }
        expect(syncStageLabel(m[1]!), isNot(m[1]), reason: m[1]);
      }
    }
  });

  test('proxy outages read as an unreachable server', () {
    for (final code in [502, 503, 504, 520, 530]) {
      expect(
        friendlySyncError(WebDavStatusException('MKCOL $code', code)),
        'Nextcloud server is unreachable ($code). '
        'Your pages are saved on this device; sync will retry.',
      );
    }
    // No error of the program: what it said goes to the log.
    expect(
      friendlySyncError(WebDavStatusException('MKCOL 409', 409)),
      allOf(
        startsWith('Sync stopped before completion: '),
        isNot(contains('409')),
      ),
    );
  });

  test('a file that changed or arrived damaged is not the server\'s fault', () {
    expect(
      friendlySyncError(
        const HttpException('Local file changed before upload: notes/a.typ'),
      ),
      'A file changed while it was being sent. The next sync sends it.',
    );
    for (final said in [
      'GET notes/a.typ checksum mismatch',
      'PUT notes/a.typ checksum mismatch',
      'GET notes/a.typ truncated body',
      'GET archive truncated body',
      'Archive notes/a.typ size mismatch',
      'Chunked upload checksum mismatch',
    ]) {
      expect(
        friendlySyncError(HttpException(said)),
        'A file did not arrive whole and was not used. The next sync tries '
        'again.',
        reason: said,
      );
    }
  });
}
