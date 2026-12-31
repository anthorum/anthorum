import 'package:flutter/widgets.dart';

import 'package:anthorum_core/models.dart';
import 'package:anthorum_ui/ds/snack.dart' show showSnack;
import '../nextcloud_sync/conflict_choice.dart' show conflictRemoteName;
import '../p2p/peer_entry.dart';
import '../vault.dart';
import '../vault_registry.dart';
import '../workspace_controller.dart';

/// What every flow gets from the home screen. A flow that needs more names it
/// in an interface of its own, next to its class.
abstract interface class HomeHost {
  /// The home screen's own; `context.mounted` may be asked after it is gone.
  BuildContext get context;

  bool get mounted;

  WorkspaceController get workspace;

  /// The app a person runs, not a test of it.
  bool get onDevice;

  VaultRegistry? get vaultRegistry;

  /// The open note has text that is not on disk yet.
  bool get dirty;

  /// Runs [fn] and draws the home screen again.
  void rebuild(VoidCallback fn);

  /// Writes the open note; false when that failed.
  Future<bool> save({bool syncAfter});

  Future<void> openPath(String path);

  /// The text in the open editor.
  String currentSource();

  void queueCloudSync();

  /// Logs [error] and says on screen what could not be done.
  void failed(String doing, Object error, StackTrace stack);
}

/// Tells a person who may only read the open vault so. True when that is so:
/// then nothing is to be asked or written.
bool toldReader(BuildContext context, WorkspaceController workspace) {
  if (!workspace.groupReadOnly) return false;
  if (context.mounted) showSnack(context, WorkspaceController.readsOnlyLine);
  return true;
}

/// One job of the home screen (record audio, import, share) with the state
/// that only this job has. It sees the screen through [home] alone.
abstract class HomeFlow<H extends HomeHost> {
  HomeFlow(this.home);

  @protected
  final H home;

  @protected
  BuildContext get context => home.context;

  @protected
  bool get mounted => home.mounted;

  @protected
  WorkspaceController get workspace => home.workspace;

  @protected
  Vault? get vault => workspace.vault;

  @protected
  VaultIndex? get index => workspace.index;

  /// The path of the open note.
  @protected
  String? get note => workspace.note;

  @protected
  VaultRegistry? get vaultRegistry => home.vaultRegistry;

  @protected
  bool get dirty => home.dirty;

  @protected
  void rebuild(VoidCallback fn) => home.rebuild(fn);

  @protected
  Future<bool> save({bool syncAfter = true}) => home.save(syncAfter: syncAfter);

  /// What the other side of a sync is called: a paired device's name, or the
  /// server.
  @protected
  String remoteName(String? peerId) => conflictRemoteName(
    peerId: peerId,
    cloudReady: workspace.cloud?.isReady ?? false,
    webDav: workspace.cloud?.isWebDav ?? false,
    peers: {
      for (final peer in vaultRegistry?.active.peers ?? const <PeerEntry>[])
        peer.nodeId: peer.name,
    },
  );

  /// Saves the open page before another vault opens. A folder that does not
  /// answer is not waited for: the text is kept in the app's own folder then.
  Future<bool> saveToLeave() async =>
      !dirty ||
      await save(syncAfter: false) ||
      workspace.saveUnanswered && workspace.keepUnsaved();

  @protected
  Future<void> openPath(String path) => home.openPath(path);

  @protected
  String currentSource() => home.currentSource();

  @protected
  void queueCloudSync() => home.queueCloudSync();

  @protected
  void failed(String doing, Object error, StackTrace stack) =>
      home.failed(doing, error, stack);
}
