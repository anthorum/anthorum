import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:anthorum_ui/ds/snack.dart';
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

/// Opens a `mailto:`/`http(s)` URL in the OS handler, also one typed without
/// its scheme, and says when nothing opened.
Future<void> openExternalUrl(BuildContext context, String url) async {
  final uri = externalUri(url);
  if ((uri == null || !await launchExternalUri(uri)) && context.mounted) {
    showSnack(context, 'Could not open $url');
  }
}

/// Whether [url] starts with a scheme: `mailto:…` and `tel:112` do,
/// `localhost:8080` starts with a computer and its port.
bool hasScheme(String url) => RegExp(
  r'^(?:(?:tel|sms|fax|geo):|[a-z][a-z0-9+.-]*:(?!\d{1,5}(?:[/?#]|$)))',
  caseSensitive: false,
).hasMatch(url);

/// [url] as something the OS can open: `example.org` is a web page and
/// `ana@example.org` a mail address.
@visibleForTesting
Uri? externalUri(String url) {
  final typed = url.trim();
  if (typed.isEmpty) return null;
  if (hasScheme(typed)) {
    return Uri.tryParse(typed);
  }
  return Uri.tryParse(
    typed.contains('@') && !typed.contains('/')
        ? 'mailto:$typed'
        : 'https://$typed',
  );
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
