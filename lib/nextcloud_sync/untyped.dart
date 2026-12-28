// Feature: sync_versions
part of '../nextcloud_sync.dart';

/// Which of two copies to keep when nobody has to choose, and why, for the trace.
typedef _UntypedChoice = ({SyncConflictResolution keep, String why});

/// Two copies of a page differ, and at least one of them holds nothing that a
/// person typed. That one can go to Older versions without a question.
extension _UntypedPages on NextcloudSync {
  /// The copy to keep, or null when a person has to choose.
  ///
  /// [previous] knows the last text both sides had. A copy counts as untyped only
  /// when programs wrote down every step from that text to it
  /// ([loadProgramTexts]); anything else counts as typed. A typed copy is kept
  /// over an untyped one whatever their times. Of two untyped ones the one
  /// written later is kept, and both devices find the same one.
  Future<_UntypedChoice?> _untypedChoice(
    Vault vault,
    String path, {
    required String? localHash,
    required String remoteHash,
    required SyncCursor? previous,
  }) async {
    final base = previous?.localSha256;
    if (base == null ||
        localHash == null ||
        localHash == base ||
        remoteHash == base ||
        !path.endsWith('.typ') ||
        path.startsWith('_system/')) {
      return null;
    }
    // Rows from before the common text say nothing about what came after it: a
    // program that once wrote A over B does not make a person's A its own.
    final times = [?previous!.localMillis, ?previous.remoteMillis];
    if (times.isEmpty) return null;
    final since = DateTime.fromMillisecondsSinceEpoch(
      times.reduce(math.min),
      isUtc: true,
    );
    final programs = await loadProgramTexts(
      vault.storage,
      path,
      base: base,
      since: since,
    );
    var here = programs.writtenAt(localHash);
    final there = programs.writtenAt(remoteHash);
    // Something else stood here in between: somebody typed and put the
    // program's text back, which is a choice.
    if (here != null &&
        (await vault.localRevisionsSince(
          path,
          since,
        )).any((hash) => hash != base && programs.writtenAt(hash) == null)) {
      here = null;
    }
    if (here != null && there != null) {
      final byTime = here.compareTo(there);
      final local = byTime != 0
          ? byTime > 0
          : localHash.compareTo(remoteHash) > 0;
      return (
        keep: local
            ? SyncConflictResolution.keepLocal
            : SyncConflictResolution.keepRemote,
        why: 'program-wrote-both',
      );
    }
    if (there != null) {
      return (
        keep: SyncConflictResolution.keepLocal,
        why: 'program-wrote-theirs',
      );
    }
    // Only when the other side is known to have had the common text: else its
    // copy may lack something typed before it.
    if (here != null && previous.remoteConfirmed) {
      return (
        keep: SyncConflictResolution.keepRemote,
        why: 'program-wrote-ours',
      );
    }
    return null;
  }

  /// Keeps [bytes] in Older versions; null when that failed. Then the page must
  /// stay as it is and the question is asked.
  Future<String?> _keepUntaken(
    Vault vault,
    String path,
    List<int> bytes,
  ) async {
    try {
      final copy = await keepSyncVersion(vault.storage, path, bytes);
      return listEquals(await vault.storage.readBytes(copy), bytes)
          ? copy
          : null;
    } on Object catch (error, stack) {
      AppLog.instance?.record('keep a copy before sync', error, stack);
      return null;
    }
  }

  /// Writes down for the person what was settled, with the copy that Undo
  /// brings back. The copy is in Older versions also when this fails.
  Future<void> _noteSettled(
    Vault vault,
    String path, {
    required String copy,
    required String keptHash,
    required bool keptHere,
  }) async {
    final settled = SettledPage(
      path: path,
      at: DateTime.now().toUtc(),
      copyPath: copy,
      keptSha256: keptHash,
      keptHere: keptHere,
      peerId: config.pendingKey,
    );
    _settled.add(settled);
    try {
      await addSettledPage(vault.storage, settled);
    } on Object catch (error, stack) {
      AppLog.instance?.record('list what sync settled', error, stack);
    }
  }
}
