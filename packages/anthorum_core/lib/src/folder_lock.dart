import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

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
  final (temp, release) = await _openCopyFolder('anthorum-backup');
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
    await release();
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
  final (temp, release) = await _openCopyFolder('anthorum-restore');
  final tar = File('${temp.path}${Platform.pathSeparator}backup.tar');
  var count = 0;
  try {
    await ageDecryptFile(File(backup), tar, passphrase: password);
    final whole = await _isWholeTar(tar.path);
    await dir.create(recursive: true);
    final base = dir.absolute.path;
    Future<String> place(String entry) async {
      final parts = entry.split('/');
      if (entry.startsWith('/') ||
          parts.any((p) => p == '..' || p.contains(r'\') || p.contains(':'))) {
        throw FormatException('Unsafe path in backup: $entry');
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
      return path;
    }

    if (whole) {
      final input = InputFileStream(tar.path);
      try {
        // Not from the archive it returns: that one holds a name only once.
        final files = <ArchiveFile>[];
        TarDecoder().decodeStream(
          input,
          callback: files.add,
          keepEntries: false,
        );
        for (final file in files) {
          if (!file.isFile) continue;
          final output = OutputFileStream(
            await place(_wholeLetters(file.name)),
          );
          file.writeContent(output);
          await output.close();
          count++;
        }
      } finally {
        await input.close();
      }
    } else {
      final input = await tar.open();
      try {
        for (final file in _readableEntries(input)) {
          final output = await File(
            await place(file.name),
          ).open(mode: FileMode.write);
          try {
            input.setPositionSync(file.at);
            for (var left = file.size; left > 0;) {
              final bytes = input.readSync(min(left, 1 << 20));
              output.writeFromSync(bytes);
              left -= bytes.length;
            }
          } finally {
            await output.close();
          }
          count++;
        }
      } finally {
        await input.close();
      }
      throw DamagedBackup(count, target);
    }
  } finally {
    await release();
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

/// A new folder in the system's temporary folder for an open copy of the
/// notes. Its lock is free once the app is gone, however it ended, and
/// [sweepOpenCopies] then removes the folder.
Future<(Directory, Future<void> Function())> _openCopyFolder(
  String prefix,
) async {
  final folder = await Directory.systemTemp.createTemp(prefix);
  final lock = await File(
    '${folder.path}${Platform.pathSeparator}$_openCopyLock',
  ).open(mode: FileMode.write);
  try {
    await lock.lock();
  } on FileSystemException {
    // No locks here: the age of the folder has to do.
  }
  return (folder, lock.close);
}

const _openCopyLock = 'in-use';

/// Removes the open copies of notes that a stopped app left in the system's
/// temporary folder ([temporary]): those of a backup or a restore, and of a
/// sync. Call it once at the start, before this process makes one itself.
Future<void> sweepOpenCopies({Directory? temporary}) async {
  final all = temporary ?? Directory.systemTemp;
  try {
    await for (final entry in all.list(followLinks: false)) {
      if (entry is! Directory ||
          !RegExp(
            r'[/\\]anthorum-(backup|restore|sync-)[^/\\]*$',
          ).hasMatch(entry.path)) {
        continue;
      }
      try {
        if (await _isAbandoned(entry)) await entry.delete(recursive: true);
      } on FileSystemException {
        // Another account's, or in use on Windows.
      }
    }
  } on FileSystemException {
    // The next start tries again.
  }
}

Future<bool> _isAbandoned(Directory folder) async {
  final lockFile = File(
    '${folder.path}${Platform.pathSeparator}$_openCopyLock',
  );
  if (await lockFile.exists()) {
    final lock = await lockFile.open(mode: FileMode.append);
    try {
      await lock.lock();
      return true;
    } on FileSystemException {
      return false; // Another Anthorum works in it.
    } finally {
      await lock.close();
    }
  }
  // Without a lock (a sync, or a version before it): nobody wrote for an hour.
  final limit = DateTime.now().subtract(const Duration(hours: 1));
  if ((await folder.stat()).modified.isAfter(limit)) return false;
  await for (final entry in folder.list(recursive: true, followLinks: false)) {
    if ((await entry.stat()).modified.isAfter(limit)) return false;
  }
  return true;
}

/// A name that filled its 100 bytes in a backup up to 0.50.1 can end inside a
/// letter, and is then read byte by byte. The whole letters of it.
String _wholeLetters(String name) =>
    name.length == 100 && name.codeUnits.every((c) => c < 256)
    ? _tarText(Uint8List.fromList(name.codeUnits)) ?? name
    : name;

/// [bytes] as text, without a letter that is cut at the end; null when they
/// are no UTF-8.
String? _tarText(Uint8List bytes) {
  for (var cut = 0; cut < 4 && cut <= bytes.length; cut++) {
    try {
      return utf8.decode(Uint8List.sublistView(bytes, 0, bytes.length - cut));
    } on FormatException {
      // One byte less.
    }
  }
  return null;
}

/// The files of a damaged [tar] that can still be read: after a damaged part
/// the reading goes on at the next header. Up to 0.50.1 the long name of a
/// file was written with a size in letters instead of bytes, so what follows
/// it does not start where it should.
Iterable<({String name, int at, int size})> _readableEntries(
  RandomAccessFile tar,
) sync* {
  final length = tar.lengthSync();
  Uint8List read(int at, int count) {
    tar.setPositionSync(at);
    return tar.readSync(count);
  }

  int padded(int size) => (size + 511) ~/ 512 * 512;
  var at = 0;
  String? longName;
  while (at + 512 <= length) {
    final header = read(at, 512);
    final size = _tarSize(header);
    if (size == null || at + 512 + size > length) {
      longName = null;
      final next = _nextHeader(read, at + 1, length);
      if (next == null) return;
      at = next;
      continue;
    }
    final content = at + 512;
    final name = _tarField(header, 0, 100);
    final type = header[156];
    if (name == '././@LongLink' || type == 0x4c /* L */ ) {
      final bytes = read(content, min(8192, length - content));
      final end = bytes.indexOf(0);
      final written = end < 0 ? size : max(end, size);
      longName = _tarText(
        Uint8List.sublistView(bytes, 0, end < 0 ? min(size, 8192) : end),
      );
      at = content + written + padded(size) - size;
      continue;
    }
    if (type == 0 || type == 0x30 /* 0 */ ) {
      yield (name: longName ?? name, at: content, size: size);
    }
    longName = null;
    at = content + padded(size);
  }
}

String _tarField(Uint8List header, int start, int width) {
  final field = Uint8List.sublistView(header, start, start + width);
  final end = field.indexOf(0);
  final bytes = end < 0 ? field : Uint8List.sublistView(field, 0, end);
  return _tarText(bytes) ?? String.fromCharCodes(bytes);
}

/// The size in a tar [header], or null when its checksum says it is none.
int? _tarSize(Uint8List header, [int start = 0]) {
  int? octal(int at, int width) => int.tryParse(
    String.fromCharCodes(
      header.sublist(start + at, start + at + width),
    ).split('\u0000').first.trim(),
    radix: 8,
  );
  final checksum = octal(148, 8);
  if (checksum == null) return null;
  var sum = 0;
  for (var i = 0; i < 512; i++) {
    sum += i >= 148 && i < 156 ? 0x20 : header[start + i];
  }
  final size = octal(124, 12);
  return sum == checksum && size != null && size >= 0 ? size : null;
}

/// Where the next header starts, from [at] on.
int? _nextHeader(Uint8List Function(int at, int count) read, int at, int end) {
  const window = 1 << 20;
  for (; at + 512 <= end; at += window) {
    final bytes = read(at, min(window + 511, end - at));
    for (var i = 0; i + 512 <= bytes.length; i++) {
      // The checksum ends in a zero and a space: that rules out nearly all.
      if (bytes[i + 154] == 0 &&
          bytes[i + 155] == 0x20 &&
          _tarSize(bytes, i) != null) {
        return at + i;
      }
    }
  }
  return null;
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
