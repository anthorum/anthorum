import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:anthorum_core/anthorum_core.dart';

import '../module_pack_io.dart';
import 'package:anthorum_ui/github_client.dart';

Version _moduleVersion(String value) {
  var text = value.startsWith('v') ? value.substring(1) : value;
  if (RegExp(r'^\d+$').hasMatch(text)) text = '$text.0.0';
  return Version.parse(text);
}

int compareModuleVersions(String a, String b) =>
    _moduleVersion(a).compareTo(_moduleVersion(b));

/// The market keeps every pack in one repository, a release each, so its
/// latest release says nothing about one pack: the list does.
Future<RegistryEntry?> _marketEntry(GitHubClient client, String id) async {
  final file = await client.getContent(
    extensionMarketRepo,
    extensionMarketPath,
    'main',
  );
  for (final entry in parseExtensionRegistry(utf8.decode(file.bytes))) {
    if (entry.id == id && entry.repo == extensionMarketRepo) return entry;
  }
  return null;
}

Future<ModulePack?> checkModuleUpdate(
  GitHubClient client,
  InstalledModule module,
) async {
  if (module.github == null) return null;
  if (module.github == extensionMarketRepo) {
    final entry = await _marketEntry(client, module.id);
    final version = entry?.version;
    if (version == null ||
        compareModuleVersions(version, module.version) <= 0) {
      return null;
    }
    return downloadRegistryPack(client, entry!);
  }
  final release = await client.latestRelease(module.github!);
  if (compareModuleVersions(release.tag, module.version) <= 0) return null;
  final assets = release.assets.where((a) => isPackFileName(a.name));
  if (assets.isEmpty) return null;
  final pack = await readModulePackBytes(
    await client.downloadAsset(assets.first.url),
  );
  if (pack.id != module.id ||
      compareModuleVersions(pack.version, module.version) <= 0) {
    return null;
  }
  return pack;
}

Future<ModulePack> downloadGitHubModule(
  GitHubClient client,
  String repo,
) async {
  if (!RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(repo)) {
    throw const FormatException('Enter owner/repo');
  }
  final release = await client.latestRelease(repo);
  final assets = release.assets.where((a) => isPackFileName(a.name));
  if (assets.isEmpty) {
    throw const FormatException('No .anthorumpack release asset');
  }
  return await readModulePackBytes(
    await client.downloadAsset(assets.first.url),
  );
}

/// The `.anthorumpack` a registry entry names, checked against the entry.
Future<ModulePack> downloadRegistryPack(
  GitHubClient client,
  RegistryEntry entry,
) async {
  final repo = entry.repo;
  if (repo == null) throw const FormatException('This entry has no pack');
  final release = entry.tag == null
      ? await client.latestRelease(repo)
      : await client.releaseByTag(repo, entry.tag!);
  final assets = release.assets.where((a) => isPackFileName(a.name));
  if (assets.isEmpty) {
    throw const FormatException('No .anthorumpack release asset');
  }
  final bytes = await client.downloadAsset(assets.first.url);
  if (entry.sha256 != null &&
      sha256.convert(bytes).toString() != entry.sha256) {
    throw const FormatException('Download does not match its checksum');
  }
  final pack = await readModulePackBytes(bytes);
  if (pack.id != entry.id) {
    throw const FormatException('Pack id does not match the list');
  }
  if (pack.isVault != entry.isVault) {
    throw const FormatException('Pack kind does not match the list');
  }
  return pack;
}

Future<ModulePack> downloadGitHubModuleUpdate(
  GitHubClient client,
  InstalledModule module,
) async {
  final ModulePack pack;
  if (module.github == extensionMarketRepo) {
    final entry = await _marketEntry(client, module.id);
    if (entry == null) {
      throw const FormatException('The market no longer lists this pack');
    }
    pack = await downloadRegistryPack(client, entry);
  } else {
    pack = await downloadGitHubModule(client, module.github!);
  }
  if (pack.id != module.id ||
      compareModuleVersions(pack.version, module.version) <= 0) {
    throw const FormatException(
      'Downloaded module is not a newer version of the installed module',
    );
  }
  return pack;
}
