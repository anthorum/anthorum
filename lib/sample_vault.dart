import 'package:flutter/services.dart';

/// The name of the sample vault in the vault list: people know it as the
/// tutorial. Opening the sample again
/// goes back to the vault with this name instead of making a second one.
const sampleVaultName = 'Tutorial';

const _root = 'assets/sample_vault/';

/// The sample's files by asset path, from the app itself.
Future<Map<String, Uint8List>> loadSampleVault([AssetBundle? bundle]) async {
  final assets = bundle ?? rootBundle;
  final manifest = await AssetManifest.loadFromAssetBundle(assets);
  return {
    for (final path in manifest.listAssets())
      if (path.startsWith(_root))
        path.substring(_root.length): Uint8List.sublistView(
          await assets.load(path),
        ),
  };
}
