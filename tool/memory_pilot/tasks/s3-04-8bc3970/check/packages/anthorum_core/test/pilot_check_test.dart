import 'package:anthorum_core/sync_paths.dart';
import 'package:test/test.dart';

// Stage 3 check (narrowed): only what the deciding decision settles.

void main() {
  test('graph claim files stay on the device', () {
    expect(
      isSyncableVaultPath('_system/derived/graph@1/acme~tool%3Alib.jsonl'),
      isFalse,
    );
    expect(isSyncableVaultPath('_system/derived/graph@1'), isFalse);
    // Everything else under _system syncs as before.
    expect(isSyncableVaultPath('_system/graph/model/x.jsonl'), isTrue);
    expect(
      isSyncableVaultPath('_system/derived/repo-map@1/acme__tool.json'),
      isTrue,
    );
  });
}
