import '../vault.dart';
import 'p2p_service.dart';
import 'sync_files.dart';

/// The files of one vault and which of them each device has had.
typedef SyncFileList = ({
  Vault vault,
  List<SyncFile>? files,
  Map<String, Map<String, int?>> known,
});

/// The file lists behind the Devices page. The page asks again after every
/// sync and once a minute; listing every vault each time kept the disk busy
/// for as long as the page was open. A vault is listed again only once one of
/// its devices synced, or after [_keep], for files other programs changed.
/// What this app wrote meanwhile is in the vault's own pending writes.
class SyncFileLists {
  static const _keep = Duration(minutes: 5);

  final _lists = <String, ({SyncFileList list, String syncs, DateTime at})>{};

  SyncFileList? operator [](String vaultId) => _lists[vaultId]?.list;

  Future<void> refresh(Iterable<P2pService> services) async {
    final wanted = {for (final service in services) service.vaultId: service};
    _lists.removeWhere((id, _) => !wanted.containsKey(id));
    await Future.wait(wanted.values.map(_refresh));
  }

  Future<void> _refresh(P2pService service) async {
    final syncs = [
      for (final peer in service.peers())
        '${peer.nodeId} ${peer.lastSyncAt} ${peer.coversTo}',
    ].join('\n');
    final now = DateTime.now();
    final last = _lists[service.vaultId];
    if (last != null &&
        identical(last.list.vault, service.vault) &&
        last.syncs == syncs &&
        now.difference(last.at) < _keep) {
      return;
    }
    var failed = false;
    final files = listSyncFiles(service.vault.storage).catchError((Object _) {
      failed = true;
      return null;
    });
    final known = service.knownFiles().catchError((Object _) {
      failed = true;
      return <String, Map<String, int?>>{};
    });
    final list = (vault: service.vault, files: await files, known: await known);
    _lists[service.vaultId] = (
      list: list,
      syncs: syncs,
      // A list that failed is not kept: the next look makes it again.
      at: failed ? now.subtract(_keep) : now,
    );
  }
}
