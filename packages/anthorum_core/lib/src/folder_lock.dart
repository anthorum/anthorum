import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive_io.dart';

import 'age.dart';
import 'storage.dart' show writeFileAtomic;

/// Level 1 of the Anthorum folder lock (docs/app-folders.md → Passwords):
/// saved passwords (sync, GitHub, AI keys, lab sign-in) travel inside the
/// Anthorum folder, locked with one Anthorum password.
///
/// Three files in `System/`:
/// - `lock.recipient`: the folder's public age key (`age1…`). Anything can
///   be locked to it without the password.
/// - `lock.key.age`: the matching secret key, locked with the Anthorum
///   password (age scrypt). Changing the password rewrites only this file.
/// - `passwords.age`: `{name: secret}` as JSON, locked to the folder key.
///
/// The app keeps the unlocked folder key in the computer's own keychain, so
/// the password is asked once per computer: after copying the folder to a new
/// one, or after [FolderLock.turnOff] elsewhere. Forgetting the password
/// loses only the saved passwords, never notes.
class FolderLock {
  const FolderLock(this.system);

  /// The Anthorum folder's `System` directory.
  final String system;

  /// Reading, changing and writing the passwords is one step per folder: two
  /// saves at once must both land.
  static final _queues = <String, Future<void>>{};

  Future<T> _serial<T>(Future<T> Function() body) {
    final result = (_queues[system] ?? Future.value()).then((_) => body());
    _queues[system] = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  File get _recipient => File('$system${Platform.pathSeparator}lock.recipient');
  File get _key => File('$system${Platform.pathSeparator}lock.key.age');
  File get _passwords => File('$system${Platform.pathSeparator}passwords.age');

  /// True when an Anthorum password was set for this folder.
  bool get isOn => _recipient.existsSync() && _key.existsSync();

  /// Sets the Anthorum password: makes a new folder key, locks it with
  /// [password] and saves [secrets] in the folder. Returns the folder key
  /// (`AGE-SECRET-KEY-1…`) for the keychain.
  Future<String> turnOn(
    String password,
    Map<String, String> secrets, {
    Random? random,
  }) async {
    if (password.isEmpty) throw ArgumentError('Empty password');
    final identity = await AgeIdentity.generate(random: random);
    await Directory(system).create(recursive: true);
    await writeFileAtomic(
      _key,
      await ageEncrypt(
        utf8.encode(identity.encoded),
        passphrase: password,
        random: random,
      ),
    );
    await writeFileAtomic(_recipient, utf8.encode('${identity.recipient}\n'));
    await _save(identity.recipient, secrets, random: random);
    return identity.encoded;
  }

  /// The folder key for [password]. Throws [AgeNoMatch] when the password is
  /// wrong.
  Future<String> unlock(String password) async {
    final bytes = await _key.readAsBytes();
    final key = utf8.decode(await ageDecrypt(bytes, passphrase: password));
    final identity = await AgeIdentity.parse(key);
    if (identity.recipient != await _readRecipient()) {
      throw const FormatException('The folder key does not match the folder');
    }
    return identity.encoded;
  }

  /// True when [folderKey] (from the keychain) opens this folder; false
  /// after the folder was copied from a computer with another lock.
  Future<bool> opens(String? folderKey) async {
    if (folderKey == null || !isOn) return false;
    try {
      final identity = await AgeIdentity.parse(folderKey);
      return identity.recipient == await _readRecipient();
    } on FormatException {
      return false;
    }
  }

  /// Locks the folder key with [newPassword] instead.
  Future<void> changePassword(
    String folderKey,
    String newPassword, {
    Random? random,
  }) async {
    if (newPassword.isEmpty) throw ArgumentError('Empty password');
    if (!await opens(folderKey)) {
      throw const FormatException('The folder key does not match the folder');
    }
    await writeFileAtomic(
      _key,
      await ageEncrypt(
        utf8.encode(folderKey),
        passphrase: newPassword,
        random: random,
      ),
    );
  }

  /// Every saved password in the folder.
  Future<Map<String, String>> readAll(String folderKey) async {
    if (!await _passwords.exists()) return {};
    final identity = await AgeIdentity.parse(folderKey);
    final plain = await ageDecrypt(
      await _passwords.readAsBytes(),
      identities: [identity],
    );
    final decoded = jsonDecode(utf8.decode(plain));
    if (decoded is! Map) throw const FormatException('Bad passwords file');
    return {
      for (final e in decoded.entries)
        if (e.value is String) '${e.key}': e.value as String,
    };
  }

  /// Saves (or with a null [value], removes) one password.
  Future<void> put(
    String folderKey,
    String name,
    String? value, {
    Random? random,
  }) => _serial(() async {
    final all = await readAll(folderKey);
    if (value == null || value.isEmpty) {
      if (all.remove(name) == null) return;
    } else {
      if (all[name] == value) return;
      all[name] = value;
    }
    await _save(await _readRecipient(), all, random: random);
  });

  /// Hands every saved password to [keep], then removes the lock and the
  /// saved-passwords file. When [keep] throws, both stay: this file can be the
  /// only copy.
  Future<void> turnOff(
    String folderKey, {
    required Future<void> Function(Map<String, String> passwords) keep,
  }) => _serial(() async {
    await keep(await readAll(folderKey));
    for (final file in [_passwords, _key, _recipient]) {
      if (await file.exists()) await file.delete();
    }
  });

  Future<String> _readRecipient() async =>
      (await _recipient.readAsString()).trim();

  Future<void> _save(
    String recipient,
    Map<String, String> secrets, {
    Random? random,
  }) async {
    final keys = secrets.keys.toList()..sort();
    final json = jsonEncode({for (final k in keys) k: secrets[k]});
    await writeFileAtomic(
      _passwords,
      await ageEncrypt(
        utf8.encode(json),
        recipients: [recipient],
        random: random,
      ),
    );
  }
}

/// Level 2 (docs/app-folders.md → Encrypted backup): the whole Anthorum
/// folder as one age file locked with a password. Notes stay plain files
/// while working; only the backup file is encrypted. It opens with the
/// official `age` tool too (`age -d backup.age > backup.tar`).
///
/// Left out: `System/cache` (rebuilt on start) and half-written `*.part` /
/// `*.tmp` files.
Future<int> writeEncryptedBackup(
  String folder,
  String output,
  String password, {
  Random? random,
}) async {
  if (password.isEmpty) throw ArgumentError('Empty password');
  final root = Directory(folder);
  if (!await root.exists()) throw FileSystemException('No folder', folder);
  final out = File(output).absolute;
  final temp = await Directory.systemTemp.createTemp('anthorum-backup');
  final tar = File('${temp.path}${Platform.pathSeparator}backup.tar');
  var count = 0;
  try {
    final encoder = TarFileEncoder()..create(tar.path);
    final rootPath = root.absolute.path;
    await for (final entry in root.list(recursive: true, followLinks: false)) {
      if (entry is! File) continue;
      final path = entry.absolute.path;
      if (path == out.path || path.startsWith('${out.path}.')) continue;
      final relative = path
          .substring(rootPath.length)
          .replaceAll(r'\', '/')
          .replaceFirst(RegExp('^/+'), '');
      if (_skipInBackup(relative)) continue;
      await encoder.addFile(entry, relative);
      count++;
    }
    await encoder.close();
    await out.parent.create(recursive: true);
    await ageEncryptFile(tar, out, passphrase: password, random: random);
  } finally {
    await temp.delete(recursive: true);
  }
  return count;
}

bool _skipInBackup(String relative) {
  final lower = relative.toLowerCase();
  return lower.startsWith('system/cache/') ||
      lower.endsWith('.part') ||
      lower.endsWith('.tmp');
}

/// Unpacks an encrypted backup into [target], which must be missing or
/// empty. Throws [AgeNoMatch] for a wrong password and [FormatException]
/// for a damaged file or an entry that would land outside [target]. A backup
/// with a damaged part (up to 0.50.1 a long name in another alphabet broke
/// it) is unpacked as far as it can be read, and then throws [DamagedBackup].
Future<int> restoreEncryptedBackup(
  String backup,
  String target,
  String password,
) async {
  final dir = Directory(target);
  if (await dir.exists() && !await dir.list().isEmpty) {
    throw FileSystemException('Restore needs an empty folder', target);
  }
  final temp = await Directory.systemTemp.createTemp('anthorum-restore');
  final tar = File('${temp.path}${Platform.pathSeparator}backup.tar');
  var count = 0;
  try {
    await ageDecryptFile(File(backup), tar, passphrase: password);
    final whole = await _isWholeTar(tar.path);
    final input = InputFileStream(tar.path);
    try {
      // Not from the archive it returns: that one holds a name only once.
      final files = <ArchiveFile>[];
      TarDecoder().decodeStream(input, callback: files.add, keepEntries: false);
      await dir.create(recursive: true);
      final base = dir.absolute.path;
      for (final file in files) {
        if (!file.isFile) continue;
        final parts = file.name.split('/');
        if (file.name.startsWith('/') ||
            parts.any(
              (p) => p == '..' || p.contains(r'\') || p.contains(':'),
            )) {
          throw FormatException('Unsafe path in backup: ${file.name}');
        }
        final name = [
          base,
          ...parts.where((p) => p.isNotEmpty && p != '.'),
        ].join(Platform.pathSeparator);
        var path = name;
        // Up to 0.50.1 a long name could be cut, so two files can share one.
        for (var n = 2; await File(path).exists(); n++) {
          path = '$name $n';
        }
        await File(path).parent.create(recursive: true);
        final output = OutputFileStream(path);
        file.writeContent(output);
        await output.close();
        count++;
      }
    } finally {
      await input.close();
    }
    if (!whole) {
      throw DamagedBackup(count, target);
    }
  } finally {
    await temp.delete(recursive: true);
  }
  return count;
}

/// Only a part of a backup could be unpacked.
class DamagedBackup implements Exception {
  const DamagedBackup(this.count, this.target);

  /// The files that could be read, and the folder they are in.
  final int count;
  final String target;

  /// Written for the reader.
  @override
  String toString() =>
      'The backup is damaged and some files are missing. '
      'The files that could be read ($count) are in $target.';
}

/// Without this check the reader stops at a damaged entry as if the file
/// ended there, and the entries after it are missing without a word.
Future<bool> _isWholeTar(String path) async {
  final input = InputFileStream(path);
  try {
    TarDecoder().decodeStream(input, verify: true, storeData: false);
    return true;
  } on ArchiveException {
    return false;
  } finally {
    await input.close();
  }
}
