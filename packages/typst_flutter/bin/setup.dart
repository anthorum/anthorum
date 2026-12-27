// Print statements are intentional in this CLI setup script.
// ignore_for_file: lines_longer_than_80_chars, avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// How long the server may stay silent before the setup gives up.
const _silence = Duration(seconds: 60);

/// How long one file may take in all, on a line that never falls silent.
const _whole = Duration(minutes: 20);

/// Minimal GET over `dart:io`. ponytail: a setup script does not need a
/// package for two requests; HttpClient already follows redirects.
class _Response {
  _Response(this.statusCode, this.bodyBytes);
  final int statusCode;
  final List<int> bodyBytes;
  String get body => utf8.decode(bodyBytes);
}

Future<_Response> _httpGet(String url, Duration whole) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final request = await client.getUrl(Uri.parse(url)).timeout(_silence);
    final response = await request.close().timeout(_silence);
    // A timeout between two chunks, not for the whole file: a slow line may
    // take minutes for a library.
    final bytes = BytesBuilder(copy: false);
    await response
        .timeout(_silence)
        .forEach(bytes.add)
        .timeout(
          whole,
          onTimeout: () => throw TimeoutException('$url is too slow', whole),
        );
    return _Response(response.statusCode, bytes.takeBytes());
  } finally {
    client.close(force: true);
  }
}

// ── Entry point ──────────────────────────────────────────────────────────────

void main(List<String> args) async {
  final done = await TypstSetup(SetupOptions.parse(args)).run();
  if (!done) exitCode = 1;
}

// ── Configuration ────────────────────────────────────────────────────────────

const _repoOwner = 'ajmalbuv';
const _repoName = 'typst_flutter';
const _prebuiltDir = '.typst_flutter_prebuilt';
const _versionFile = '$_prebuiltDir/.version';

class SetupOptions {
  SetupOptions({this.version, this.noVerify = false, this.force = false});

  factory SetupOptions.parse(List<String> args) {
    String? version;
    var noVerify = false;
    var force = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--no-verify') {
        noVerify = true;
      } else if (arg == '--force') {
        force = true;
      } else if (arg == '--version' && i + 1 < args.length) {
        version = args[++i];
      } else if (arg.startsWith('--version=')) {
        version = arg.substring('--version='.length);
      } else if (arg == '--help' || arg == '-h') {
        _printHelp();
        exit(0);
      }
    }

    return SetupOptions(version: version, noVerify: noVerify, force: force);
  }

  final String? version;
  final bool noVerify;
  final bool force;
}

void _printHelp() {
  print('''
dart run typst_flutter:setup [options]

Downloads pre-built native Typst compiler libraries from GitHub Releases
and places them where Flutter's build system can find them.
Run this once after `flutter pub get`.

Only libraries required by the current macOS or Linux host are downloaded.

Options:
  --version <v>     Specific version to download (e.g. 1.0.0). Defaults to
                    the version declared in pubspec.yaml.
  --force           Re-download even if the correct version is already present.
  --no-verify       Skip SHA-256 checksum verification.
  --help            Show this help.
''');
}

// ── Artifact definitions ─────────────────────────────────────────────────────

class _Artifact {
  const _Artifact({required this.filename, required this.destination});

  /// Filename as published on GitHub Releases.
  final String filename;

  /// Path relative to [_prebuiltDir] where the file should be placed.
  final String destination;
}

/// Returns only the artifacts required for [platform].
///
/// [platform] should be `Platform.operatingSystem` (`'macos'` or `'linux'`).
///
/// Mobile build machines (iOS builds on macOS, Android builds on any OS)
/// include the host-OS library plus the relevant mobile artifacts so that
/// a single CI runner can cover both the host app and the mobile target.
List<_Artifact> _artifactsForPlatform(String platform) {
  // Android — all 4 ABIs are always included regardless of host OS because
  // Gradle can cross-compile from any host.
  const androidArtifacts = [
    _Artifact(
      filename: 'libtypst_flutter_android_arm64.so',
      destination: 'android/arm64-v8a/libtypst_flutter.so',
    ),
    _Artifact(
      filename: 'libtypst_flutter_android_armv7.so',
      destination: 'android/armeabi-v7a/libtypst_flutter.so',
    ),
    _Artifact(
      filename: 'libtypst_flutter_android_x64.so',
      destination: 'android/x86_64/libtypst_flutter.so',
    ),
    _Artifact(
      filename: 'libtypst_flutter_android_x86.so',
      destination: 'android/x86/libtypst_flutter.so',
    ),
  ];

  switch (platform) {
    case 'macos':
      // macOS runner can also build iOS and Android.
      return [
        const _Artifact(
          filename: 'libtypst_flutter_macos.a',
          destination: 'macos/libtypst_flutter.a',
        ),
        const _Artifact(
          filename: 'libtypst_flutter_ios.xcframework.zip',
          destination: 'ios/',
        ),
        ...androidArtifacts,
      ];

    case 'linux':
      // Linux runner builds Linux desktop and Android.
      return [
        const _Artifact(
          filename: 'libtypst_flutter_linux_x64.so',
          destination: 'linux/libtypst_flutter.so',
        ),
        ...androidArtifacts,
      ];

    default:
      throw UnsupportedError(
        'typst_flutter setup supports macOS and Linux hosts, not $platform',
      );
  }
}

// ── Setup orchestrator ───────────────────────────────────────────────────────

class TypstSetup {
  /// The tests give a server, a folder and a platform of their own.
  TypstSetup(
    this._opts, {
    String baseUrl =
        'https://github.com/$_repoOwner/$_repoName/releases/download',
    String? packageRoot,
    String? platform,
    Duration whole = _whole,
  }) : _baseUrl = baseUrl,
       _limit = whole,
       _givenRoot = packageRoot,
       _platform = platform ?? Platform.operatingSystem;
  final SetupOptions _opts;
  final String _baseUrl;
  final String? _givenRoot;
  final String _platform;
  final Duration _limit;

  late final String _packageRoot;
  late final String _version;
  late final Map<String, String> _sha256sums;

  /// True when every library this host needs is in place.
  Future<bool> run() async {
    _packageRoot = _givenRoot ?? await _findPackageRoot();
    _version = _opts.version ?? _readVersion();
    final platform = _platform;
    final artifacts = _artifactsForPlatform(platform);

    print('╔══════════════════════════════════════════════════╗');
    print('║        typst_flutter native library setup        ║');
    print('╚══════════════════════════════════════════════════╝');
    print('');
    print('  Package root : $_packageRoot');
    print('  Version      : $_version');
    print('  Verify SHA   : ${!_opts.noVerify}');
    print('');

    // Check if already up-to-date
    if (!_opts.force && _isUpToDate()) {
      print('✓ Pre-built libraries for v$_version are already present.');
      print('  (Run with --force to re-download.)');
      return true;
    }

    // Fetch checksums
    if (!_opts.noVerify) {
      print('⟳ Fetching SHA256SUMS …');
      try {
        _sha256sums = await _fetchChecksums();
      } on Exception catch (e) {
        print('✗ No checksums, so nothing was downloaded: $e');
        return false;
      }
      print('  Got ${_sha256sums.length} checksum entries.');
    } else {
      _sha256sums = {};
    }

    // Download platform-appropriate artifacts
    print('  Platform     : $platform');
    print('  Artifacts    : ${artifacts.length}');
    print('');

    // The stamp says that everything is in place: gone until it is again.
    final stamp = File(p.join(_packageRoot, _versionFile));
    if (stamp.existsSync()) stamp.deleteSync();

    var downloaded = 0;

    for (final artifact in artifacts) {
      try {
        await _downloadArtifact(artifact);
        downloaded++;
      } on Exception catch (e) {
        print('  ✗ ${artifact.filename}: $e');
      }
    }

    print('');
    if (downloaded < artifacts.length) {
      print(
        '✗ ${artifacts.length - downloaded} of ${artifacts.length} artifacts '
        'are missing. Run the setup again.',
      );
      return false;
    }
    stamp.writeAsStringSync(_version);
    print('✓ Done! Downloaded $downloaded/${artifacts.length} artifacts.');
    print('  Libraries for $platform are ready.');
    print('  You can now build your Flutter app without Rust installed.');
    return true;
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  bool _isUpToDate() {
    final stampPath = p.join(_packageRoot, _versionFile);
    final stampFile = File(stampPath);
    if (!stampFile.existsSync()) return false;
    return stampFile.readAsStringSync().trim() == _version;
  }

  Future<void> _downloadArtifact(_Artifact artifact) async {
    final url = '$_baseUrl/v$_version/${artifact.filename}';
    final destPath = p.join(
      _packageRoot,
      _prebuiltDir,
      p.joinAll(artifact.destination.split('/')),
    );

    print('⟳ ${artifact.filename}');

    // Ensure destination directory exists
    final destDir = Directory(p.dirname(destPath));
    if (!destDir.existsSync()) destDir.createSync(recursive: true);

    // Download to memory
    final response = await _httpGet(url, _limit);

    if (response.statusCode == 404) {
      throw Exception(
        'Not found on GitHub Releases (HTTP 404). '
        'Check that v$_version has been released.',
      );
    }
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }

    final bytes = response.bodyBytes;

    // Verify SHA-256
    if (!_opts.noVerify) {
      final expected = _sha256sums[artifact.filename];
      if (expected == null) {
        throw Exception('no entry in SHA256SUMS, not installed');
      }
      final actual = sha256.convert(bytes).toString();
      if (actual != expected) {
        throw Exception(
          'SHA-256 mismatch for ${artifact.filename}!\n'
          '  expected: $expected\n'
          '  actual  : $actual',
        );
      }
    }

    // Beside its place first, then renamed: a write that fails (a full disk)
    // leaves no half library for a build to pick up.
    final part = p.join(destDir.path, '.${artifact.filename}.part');
    _remove(part);
    try {
      if (artifact.filename.endsWith('.zip')) {
        await extractArchiveToDisk(ZipDecoder().decodeBytes(bytes), part);
        Directory(destPath).createSync(recursive: true);
        for (final entry in Directory(part).listSync()) {
          final place = p.join(destPath, p.basename(entry.path));
          _remove(place);
          entry.renameSync(place);
        }
      } else {
        File(part)
          ..writeAsBytesSync(bytes, flush: true)
          ..renameSync(destPath);
      }
    } finally {
      _remove(part);
    }

    final kb = (bytes.length / 1024).toStringAsFixed(1);
    print('  ✓ ${artifact.destination} ($kb KB)');
  }

  static void _remove(String path) {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      // Also a file, with [recursive].
      Directory(path).deleteSync(recursive: true);
    }
  }

  Future<Map<String, String>> _fetchChecksums() async {
    final response = await _httpGet('$_baseUrl/v$_version/SHA256SUMS', _limit);

    if (response.statusCode != 200) {
      throw Exception('SHA256SUMS: HTTP ${response.statusCode}');
    }

    // Format: "<sha256>  <filename>\n"
    final result = <String, String>{};
    for (final line in const LineSplitter().convert(response.body)) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length >= 2) {
        result[parts[1]] = parts[0];
      }
    }
    if (result.isEmpty) throw Exception('SHA256SUMS is empty');
    return result;
  }

  /// Finds the typst_flutter package root by resolving its package URI.
  Future<String> _findPackageRoot() async {
    final uri = await Isolate.resolvePackageUri(
      Uri.parse('package:typst_flutter/typst_flutter.dart'),
    );

    if (uri == null) {
      throw StateError(
        'Could not resolve package:typst_flutter. '
        'Make sure the package is in your pubspec.yaml and you have run flutter pub get.',
      );
    }

    // uri is usually file:///path/to/typst_flutter/lib/typst_flutter.dart
    // We want the directory containing pubspec.yaml, which is one level up from lib/
    final libDir = p.dirname(uri.toFilePath());
    return p.dirname(libDir);
  }

  /// Reads the package version from pubspec.yaml.
  String _readVersion() {
    final pubspecPath = p.join(_packageRoot, 'pubspec.yaml');
    final content = File(pubspecPath).readAsStringSync();
    final match = RegExp(
      r'^version:\s*(.+)$',
      multiLine: true,
    ).firstMatch(content);
    if (match == null) {
      throw StateError('Could not read version from pubspec.yaml');
    }
    return match.group(1)!.trim();
  }
}
