import 'dart:async';
import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import 'package:anthorum_ui/vault_storage.dart';

Future<void> importPlatformFile(
  VaultStorage storage,
  String path,
  File source,
) async {
  if (storage is CompositeVaultStorage && !path.startsWith('ext/')) {
    storage = storage.main;
  }
  if (storage is AndroidTreeVaultStorage && !path.endsWith('.typ')) {
    await AndroidTreeVaultStorage.invoke(
      AndroidTreeVaultStorage.channel.invokeMethod<void>(
        'import',
        storage.args({'path': path, 'source': source.path}),
      ),
      'import',
    );
    return;
  }
  await storage.writeBytes(path, await source.readAsBytes());
}

/// Opens a `mailto:`/`http(s)` URL in the OS handler; ignores one that cannot.
void openExternalUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return;
  unawaited(launchExternalUri(uri));
}

/// Hands [uri] to the OS (browser, mail app) and reports whether it opened.
///
/// It does not ask `canLaunchUrl` first: on Android 11+ that answers false
/// for `https` unless the manifest declares a matching `<queries>` intent,
/// which made every web link fail with "Couldn't open" (phone bug 2026-12-15).
/// `launchUrl` itself needs no package visibility, so try it and catch.
Future<bool> launchExternalUri(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

Future<void> openPlatformFile(
  VaultStorage storage,
  String path, {
  Directory? localRoot,
}) async {
  if (storage is CompositeVaultStorage && !path.startsWith('ext/')) {
    storage = storage.main;
  }
  if (storage is AndroidTreeVaultStorage) {
    await AndroidTreeVaultStorage.invoke(
      AndroidTreeVaultStorage.channel.invokeMethod<void>(
        'open',
        storage.args({'path': path}),
      ),
      'open',
    );
    return;
  }
  if (localRoot == null) {
    throw StateError('A local vault path is required to open this file');
  }
  final uri = Uri.file('${localRoot.path}/$path');
  if (!await launchUrl(uri)) {
    throw StateError('Could not open $path');
  }
}
