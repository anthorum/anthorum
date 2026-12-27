import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'chunked_list.dart';

final _tempRandom = Random();
var _tempSequence = 0;

/// Digits for a temp-file name. The clock alone is not unique: on Windows
/// `DateTime.now()` repeats for thousands of calls, so parallel writers were
/// handed the same file. The counter separates callers in this isolate, the
/// random tail other isolates. Digits only: `isOrphanedTempPath` relies on it.
String tempFileStamp() =>
    '${DateTime.now().microsecondsSinceEpoch}'
    '${(_tempSequence++ % 1000).toString().padLeft(3, '0')}'
    '${_tempRandom.nextInt(1000).toString().padLeft(3, '0')}';

/// Writes [file] whole or not at all: a crash, a killed app or a full disk
/// leaves the old file as it was. The one way to write a file outside
/// [VaultStorage]. A folder that is not there is made.
///
/// With [ownerOnly] only this user can read the file, from before the first
/// byte is in it; when that can't be set, nothing is written.
Future<void> writeFileAtomic(
  File file,
  List<int> bytes, {
  bool ownerOnly = false,
  Future<ProcessResult> Function(String, List<String>) runProcess = Process.run,
}) async {
  await file.parent.create(recursive: true);
  final temporary = _temporaryFor(file);
  Future<void> fill() async {
    // Windows has no chmod; a file there has the rights of its folder.
    if (ownerOnly && !Platform.isWindows) {
      await temporary.create();
      final args = ['600', temporary.path];
      final chmod = await runProcess('chmod', args);
      if (chmod.exitCode != 0) {
        throw ProcessException(
          'chmod',
          args,
          '${chmod.stderr}',
          chmod.exitCode,
        );
      }
    }
    await temporary.writeAsBytes(bytes, flush: true);
  }

  try {
    await fill();
    for (var attempt = 0; ; attempt++) {
      try {
        await temporary.rename(file.path);
        return;
      } on PathNotFoundException {
        // Something outside this write took the temporary file (seen once in
        // CI, the cause is unknown): write it again, unless the folder went
        // with it.
        if (attempt == 2 || !await file.parent.exists()) rethrow;
        await fill();
      } on FileSystemException {
        // Windows refuses to replace a file that another handle still has open
        // (a reader mid-read, a scanner); that clears within milliseconds.
        if (!Platform.isWindows || attempt == 8) rethrow;
        await Future<void>.delayed(
          Duration(milliseconds: 4 << min(attempt, 5)),
        );
      }
    }
  } on Object catch (_) {
    // A half file on a full disk would keep the space it could not use.
    try {
      await temporary.delete();
    } on FileSystemException catch (_) {
      // Already gone.
    }
    rethrow;
  }
}

/// [writeFileAtomic] without a wait in between, for a moment after which the
/// app may be gone.
void writeFileAtomicSync(File file, List<int> bytes) {
  file.parent.createSync(recursive: true);
  final temporary = _temporaryFor(file);
  try {
    temporary.writeAsBytesSync(bytes, flush: true);
    for (var attempt = 0; ; attempt++) {
      try {
        temporary.renameSync(file.path);
        return;
      } on FileSystemException {
        if (!Platform.isWindows || attempt == 4) rethrow;
        sleep(Duration(milliseconds: 4 << attempt));
      }
    }
  } on Object catch (_) {
    try {
      temporary.deleteSync();
    } on FileSystemException catch (_) {
      // Already gone.
    }
    rethrow;
  }
}

/// Short sibling name: `<name>.<micros>.tmp` overflowed the 255-byte name
/// limit for long Cyrillic article titles (errno 36).
File _temporaryFor(File file) =>
    File('${file.parent.path}/.tylog-${tempFileStamp()}.tmp');

/// Reject invalid UTF-8 and revision envelopes before they replace note text.
void guardNoteWrite(String path, List<int> bytes) {
  if (!path.endsWith('.typ') ||
      path.startsWith('_system/') ||
      path.startsWith('_index/') ||
      path.startsWith('.anthorum/') ||
      path.startsWith('.tylog/')) {
    return;
  }
  String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    stderr.writeln('Refusing invalid UTF-8 at note path: $path');
    rethrow;
  }
  if (!text.trimLeft().startsWith('{')) return;
  Object? value;
  try {
    value = jsonDecode(text);
  } on FormatException {
    return;
  }
  if (value is Map && value['revision'] is Map) {
    final revision = value['revision'] as Map;
    final hasMetadata =
        revision['entityKind'] == 'node' &&
        revision['entityId'] is String &&
        revision['payloadJson'] is String &&
        revision['createdAtMs'] is int;
    final hasContent =
        value['node'] is Map && value['node']['content'] is String;
    final id = revision['id'];
    final hasGeneratedNodeId =
        id is String &&
        RegExp(r'^note-[0-9a-f]{64}$').hasMatch(id) &&
        revision['entityKind'] == 'node' &&
        revision['entityId'] is String;
    if (hasGeneratedNodeId ||
        (id is String &&
            (hasContent ||
                (id.startsWith('note-') && value['history'] is List))) ||
        hasMetadata) {
      stderr.writeln('Refusing revision envelope at note path: $path');
      throw FormatException('Refusing revision envelope at note path: $path');
    }
  }
}

class VaultStorageEntry {
  const VaultStorageEntry({
    required this.path,
    required this.isDirectory,
    this.size,
    this.modified,
  });

  final String path;
  final bool isDirectory;
  final int? size;
  final DateTime? modified;
}

const indexDirtyPath = '.anthorum/index_dirty';
final _writeMarkerRandom = Random.secure();

/// Vault-relative file access (list, read, write, delete, hash). Paths use `/`;
/// see [validateVaultPath] for what counts as safe.
/// The newest vault format this version can work with. 1 is the first; 2 is
/// notes that call the helper `anthorum`. Every conversion of a vault raises
/// the number, here and in [vaultFormatPath] (docs/vault-format.md, Format
/// number).
const vaultFormat = 2;

/// Holds the vault's format, `{"format": 2}`. It syncs, so one converted
/// device tells the others. Missing means that every version can use the vault.
const vaultFormatPath = '_system/settings/format.json';

/// A newer version has converted the vault: this one would damage it.
class NewerVaultFormat extends StateError {
  NewerVaultFormat(int found)
    : super(
        '$said (format $found, this '
        'version knows $vaultFormat). Update Anthorum on this device to open '
        'it. Nothing in it was changed.',
      );

  /// How the text begins, for a place that has the text only.
  static const said = 'A newer version of Anthorum changed this vault';

  /// Without "Bad state": the text is for the person.
  @override
  String toString() => message;
}

/// The format number in [vaultFormatPath], or null when there is none. A file
/// that is no JSON (cut by a power loss) counts as none: refusing it would lock
/// a whole vault with no way out in the app.
Future<int?> readVaultFormat(VaultStorage storage) async {
  if (!await storage.existsNow(vaultFormatPath)) return null;
  try {
    final data = jsonDecode(
      utf8.decode(await storage.readBytesNow(vaultFormatPath)),
    );
    if (data case {'format': final int format}) return format;
  } on FormatException {
    // Counts as none.
  }
  return null;
}

/// Says in the vault that it now has [format]; it never goes down. A
/// conversion calls this before it changes the first note, so that no other
/// device writes into a half converted vault.
Future<void> raiseVaultFormat(VaultStorage storage, int format) async {
  if ((await readVaultFormat(storage) ?? 0) >= format) return;
  await storage.writeText(
    vaultFormatPath,
    '${jsonEncode({'format': format})}\n',
  );
}

abstract class VaultStorage {
  Object get syncIdentity => this;

  /// When each vault's format was read last. Another device or program can
  /// convert a vault while it is open here.
  static final _formatRead = <Object, (DateTime, int?)>{};
  static const _formatLasts = Duration(seconds: 30);

  /// Runs [change] while no other program is in one on this vault. Calls
  /// within one program are not kept apart, and must not be nested.
  Future<T> alone<T>(Future<T> Function() change) => change();

  /// Throws [NewerVaultFormat] when a newer version converted this vault. A
  /// storage calls it before every change it makes, so that nothing can write
  /// past it: the app, sync, a paired device, the command line or an agent.
  /// [fresh] reads the number again now.
  Future<void> checkVaultFormat({bool fresh = false}) async {
    var (at, format) = _formatRead[syncIdentity] ?? (DateTime(0), null);
    final age = DateTime.now().difference(at);
    if (fresh || age.isNegative || age > _formatLasts) {
      format = await readVaultFormat(this);
      _formatRead[syncIdentity] = (DateTime.now(), format);
    }
    if (format != null && format > vaultFormat) throw NewerVaultFormat(format);
  }

  /// For a storage that wrote or deleted [path]: a new number counts at once.
  void forgetVaultFormat(String path) {
    if (vaultFormatPath.startsWith(path)) _formatRead.remove(syncIdentity);
  }

  /// Persist before writing: unique markers survive crashes and a scanner
  /// only removes writes committed before its scan started.
  Future<String?> markIndexDirty(String path) async {
    if (!path.endsWith('.typ') ||
        path.startsWith('.anthorum/') ||
        path.startsWith('.tylog/') ||
        path.startsWith('_index/') ||
        path.startsWith('_system/')) {
      return null;
    }
    final token =
        '${DateTime.now().microsecondsSinceEpoch}-${_writeMarkerRandom.nextInt(1 << 32)}';
    final marker = '$indexDirtyPath/$token.json';
    await writeText(marker, jsonEncode({'path': path}));
    return marker;
  }

  Future<void> commitIndexWrite(String? marker, String path) async {
    if (marker == null) return;
    await writeText(
      marker,
      jsonEncode({
        'path': path,
        'committedAt': DateTime.now().microsecondsSinceEpoch,
      }),
    );
  }

  Future<bool> exists(String path);
  Future<void> createDirectory(String path);
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  });
  Future<VaultStorageEntry?> stat(String path);
  Future<Uint8List> readBytes(String path);

  /// A user-waiting read (audio playback or small settings files). Providers
  /// with a shared read queue override this to skip it; others just read.
  Future<Uint8List> readBytesNow(String path) => readBytes(path);

  /// The bytes of many files, in the order of [paths]; fails when one can't be
  /// read, as [readBytes] does. A few reads run side by side.
  Future<List<Uint8List>> readMany(List<String> paths) async {
    final out = List<Uint8List?>.filled(paths.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < paths.length) {
        final i = next++;
        out[i] = await readBytes(paths[i]);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) worker()]);
    return [for (final bytes in out) bytes!];
  }

  /// [exists] for a user-waiting check; see [readBytesNow].
  Future<bool> existsNow(String path) => exists(path);

  /// [list] for a user-waiting check; see [readBytesNow].
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) => list(path: path, recursive: recursive);

  /// Null when this provider only supports whole-file reads.
  Stream<List<int>>? openRead(String path, [int? start, int? end]) => null;
  Future<void> writeBytes(String path, List<int> bytes);
  Future<void> appendBytes(String path, List<int> bytes) async {
    final existing = await exists(path) ? await readBytes(path) : <int>[];
    await writeBytes(path, [...existing, ...bytes]);
  }

  Future<void> delete(String path);

  /// Gives the file [from] the name [to], which differs only in capitals: on
  /// most disks the two are one file, so writing [to] and deleting [from]
  /// would delete it. Throws when both are there as files of their own.
  Future<void> respell(String from, String to) async {
    final slash = from.lastIndexOf('/');
    final folder = slash < 0 ? '' : from.substring(0, slash);
    final prefix = slash < 0 ? '' : '$folder/';
    if (!to.startsWith(prefix) || to.toLowerCase() != from.toLowerCase()) {
      throw ArgumentError.value(to, 'to', 'must differ from $from in capitals');
    }
    Future<bool> spelled(String path) async =>
        (await list(path: folder)).any((entry) => entry.path == path);
    if (await spelled(to)) {
      if (from == to || !await spelled(from)) return;
      throw StateError('Both $from and $to exist');
    }
    if (await renameFile(from, to) && await spelled(to)) return;
    // The copy has the name that [recoverStrandedWrites] looks for, so a kill
    // in between loses nothing.
    final bytes = await readBytes(from);
    final copy =
        '$prefix.${to.substring(prefix.length)}.tylog-${tempFileStamp()}.tmp';
    await writeBytes(copy, bytes);
    // A scan running beside this takes the copy for one that is not needed,
    // because [to] is there under its old spelling.
    if (!await exists(copy)) await writeBytes(copy, bytes);
    await delete(from);
    await writeBytes(to, bytes);
    if (await exists(copy)) await delete(copy);
  }

  /// Renames a file in place; false when this storage or the disk can't.
  Future<bool> renameFile(String from, String to) async => false;

  /// Removes an empty directory, leaving files and non-empty directories alone.
  Future<void> deleteEmptyDirectory(String path) async {
    if ((await stat(path))?.isDirectory == true &&
        (await list(path: path)).isEmpty) {
      await delete(path);
    }
  }

  Future<String> hash(String path);

  Future<String> readText(String path) async =>
      utf8.decode(await readBytes(path));
  Future<void> writeText(String path, String value) =>
      writeBytes(path, utf8.encode(value));
}

const _sep = '\u0000';

const _readChunk = 256;

/// Top level, so the closure carries nothing but [files].
Future<(Uint32List, TransferableTypedData)> _readTogether(List<String> files) =>
    Isolate.run(() {
      final parts = [for (final file in files) File(file).readAsBytesSync()];
      return (
        Uint32List.fromList([for (final part in parts) part.length]),
        TransferableTypedData.fromList(parts),
      );
    });

/// Everything below [dir] as one string: path relative to [root], directory
/// flag, size, modified (microseconds), each ended by NUL, which no file name
/// contains. Walks folder by folder: one recursive `listSync` makes one array
/// of the whole vault (see [ChunkedList]).
String _encodeListing(String dir, String root) {
  final out = StringBuffer();
  final separator = Platform.pathSeparator;
  final folders = [Directory(dir)];
  while (folders.isNotEmpty) {
    for (final entity in folders.removeLast().listSync(followLinks: false)) {
      final info = entity.statSync();
      if (entity is Directory) folders.add(entity);
      if (info.type == FileSystemEntityType.notFound) continue;
      out
        ..write(
          entity.absolute.path
              .substring(
                root.endsWith(separator) ? root.length : root.length + 1,
              )
              .replaceAll(separator, '/'),
        )
        ..write(_sep)
        ..write(entity is Directory ? '1' : '0')
        ..write(_sep)
        ..write(entity is File ? info.size : '')
        ..write(_sep)
        ..write(info.modified.microsecondsSinceEpoch)
        ..write(_sep);
    }
  }
  return out.toString();
}

List<VaultStorageEntry> _decodeListing(String encoded) {
  final entries = ChunkedList<VaultStorageEntry>();
  var at = 0;
  String next() {
    final end = encoded.indexOf(_sep, at);
    final part = encoded.substring(at, end);
    at = end + 1;
    return part;
  }

  while (at < encoded.length) {
    final path = next();
    final isDirectory = next() == '1';
    final size = int.tryParse(next());
    entries.add(
      VaultStorageEntry(
        path: path,
        isDirectory: isDirectory,
        size: size,
        modified: DateTime.fromMicrosecondsSinceEpoch(int.parse(next())),
      ),
    );
  }
  return entries;
}

/// `/vault/` is the folder `/vault`. A disk itself (`/`, `C:\`) keeps its slash.
Directory withoutEndSlash(Directory folder) {
  final path = folder.path.replaceFirst(
    RegExp(Platform.isWindows ? r'(?<![:\\/])[\\/]+$' : r'(?<!^)/+$'),
    '',
  );
  return path == folder.path ? folder : Directory(path);
}

class LocalVaultStorage extends VaultStorage {
  LocalVaultStorage(Directory root) : _root = withoutEndSlash(root.absolute);

  final Directory _root;
  static final _appends = <String, Future<void>>{};

  @override
  String get syncIdentity => _root.path;

  String _path(String path) {
    final relative = validateVaultPath(path, allowEmpty: true);
    return relative.isEmpty
        ? _root.path
        : '${_root.path}${Platform.pathSeparator}${relative.replaceAll('/', Platform.pathSeparator)}';
  }

  @override
  Future<bool> exists(String path) => FileSystemEntity.type(
    _path(path),
  ).then((type) => type != FileSystemEntityType.notFound);

  @override
  Future<void> createDirectory(String path) async {
    await checkVaultFormat();
    await Directory(_path(path)).create(recursive: true);
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final directory = Directory(_path(path));
    if (!await directory.exists()) return [];
    if (recursive) {
      // One awaited stat per entry cost 14 s for a 19.5k-file vault on a
      // phone; a sync walk off the calling isolate takes well under a second.
      final dir = directory.path;
      final root = _root.path;
      // Crosses the isolate boundary as one string, not ~40k entry objects:
      // handing that object graph over (Isolate.exit) corrupted the heap of
      // the vault worker on a 33k-file vault (2026-12-18, three Mac crashes
      // in the GC marker and a null in a non-null listing).
      return _decodeListing(await Isolate.run(() => _encodeListing(dir, root)));
    }
    final out = <VaultStorageEntry>[];
    final base = _root.path.endsWith(Platform.pathSeparator)
        ? _root.path.length
        : _root.path.length + 1;
    await for (final entity in directory.list(
      recursive: recursive,
      followLinks: false,
    )) {
      final relative = entity.absolute.path
          .substring(base)
          .replaceAll(Platform.pathSeparator, '/');
      final info = await entity.stat();
      out.add(
        VaultStorageEntry(
          path: relative,
          isDirectory: entity is Directory,
          size: entity is File ? info.size : null,
          modified: info.modified,
        ),
      );
    }
    return out;
  }

  @override
  Future<VaultStorageEntry?> stat(String path) async {
    final type = await FileSystemEntity.type(_path(path));
    if (type == FileSystemEntityType.notFound) return null;
    final info = await FileStat.stat(_path(path));
    return VaultStorageEntry(
      path: path,
      isDirectory: type == FileSystemEntityType.directory,
      size: type == FileSystemEntityType.file ? info.size : null,
      modified: info.modified,
    );
  }

  @override
  Stream<List<int>> openRead(String path, [int? start, int? end]) =>
      File(_path(path)).openRead(start, end);

  @override
  Future<Uint8List> readBytes(String path) => File(_path(path)).readAsBytes();

  /// One awaited read per file cost 50 s for 15,000 small files on a phone;
  /// plain reads on another isolate skip the event loop.
  @override
  Future<List<Uint8List>> readMany(List<String> paths) async {
    if (paths.length <= _readChunk ~/ 8) return super.readMany(paths);
    final out = <Uint8List>[];
    for (var start = 0; start < paths.length; start += _readChunk) {
      final files = [
        for (final path in paths.skip(start).take(_readChunk)) _path(path),
      ];
      // Crosses the isolate boundary as two buffers, not one object per file
      // (see [list]).
      final (lengths, data) = await _readTogether(files);
      final all = data.materialize().asUint8List();
      var offset = 0;
      for (final length in lengths) {
        out.add(all.sublist(offset, offset += length));
      }
    }
    return out;
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    guardNoteWrite(path, bytes);
    await checkVaultFormat();
    final marker = await markIndexDirty(path);
    await writeFileAtomic(File(_path(path)), bytes);
    forgetVaultFormat(path);
    await commitIndexWrite(marker, path);
  }

  /// The lock file stays: a page is replaced on every write, and a lock on
  /// the page itself would stay with the old file.
  @override
  Future<T> alone<T>(Future<T> Function() change) async {
    final RandomAccessFile file;
    try {
      file = await File(
        _path('.anthorum/pages.lock'),
      ).open(mode: FileMode.append);
    } on FileSystemException {
      return change(); // A folder that can't be written to: the change says so.
    }
    try {
      try {
        await file.lock(FileLock.blockingExclusive);
      } on FileSystemException {
        // A file system without locks: go on as it is.
      }
      return await change();
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> appendBytes(String path, List<int> bytes) async {
    final target = _path(path);
    final previous = _appends[target];
    final done = Completer<void>();
    _appends[target] = done.future;
    try {
      if (previous != null) await previous;
      await checkVaultFormat();
      final file = File(target);
      if (path.endsWith('.typ')) {
        final existing = await file.exists()
            ? await file.readAsBytes()
            : <int>[];
        guardNoteWrite(path, [...existing, ...bytes]);
      }
      final marker = await markIndexDirty(path);
      await file.parent.create(recursive: true);
      final out = await file.open(mode: FileMode.append);
      try {
        // Other programs append to the same logs: one at a time, at the end
        // the file has by then.
        try {
          await out.lock(FileLock.blockingExclusive);
        } on FileSystemException {
          // A file system without locks: append as it is.
        }
        await out.setPosition(await out.length());
        await out.writeFrom(bytes);
        await out.flush();
      } finally {
        await out.close();
      }
      await commitIndexWrite(marker, path);
    } finally {
      done.complete();
      if (identical(_appends[target], done.future)) _appends.remove(target);
    }
  }

  @override
  Future<void> delete(String path) async {
    await checkVaultFormat();
    final target = _path(path);
    final type = await FileSystemEntity.type(target);
    if (type == FileSystemEntityType.directory) {
      await Directory(target).delete(recursive: true);
    } else if (type != FileSystemEntityType.notFound) {
      await File(target).delete();
    }
    forgetVaultFormat(path);
  }

  @override
  Future<bool> renameFile(String from, String to) async {
    await checkVaultFormat();
    final markers = [await markIndexDirty(from), await markIndexDirty(to)];
    try {
      await File(_path(from)).rename(_path(to));
    } on FileSystemException {
      return false;
    }
    await commitIndexWrite(markers.first, from);
    await commitIndexWrite(markers.last, to);
    return true;
  }

  /// Renames a folder in place; false when the OS refuses (then the caller
  /// copies file by file).
  Future<bool> renameDirectory(String from, String to) async {
    await checkVaultFormat();
    try {
      await Directory(_path(from)).rename(_path(to));
      return true;
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<void> deleteEmptyDirectory(String path) async {
    await checkVaultFormat();
    final directory = Directory(_path(path));
    if (await directory.exists() && (await list(path: path)).isEmpty) {
      await directory.delete();
    }
  }

  @override
  Future<String> hash(String path) async =>
      (await sha256.bind(File(_path(path)).openRead()).first).toString();
}

/// Returns [path] if it is a safe vault-relative path, else throws
/// [ArgumentError]. Rejects absolute paths, drive letters, backslashes,
/// control characters and empty, `.` or `..` segments.
String validateVaultPath(String path, {bool allowEmpty = false}) {
  if (path.isEmpty && allowEmpty) return path;
  if (path.isEmpty ||
      path.startsWith('/') ||
      path.startsWith('\\') ||
      path.contains('\\') ||
      // A drive letter is absolute on Windows, never vault-relative (#48.4).
      RegExp(r'^[A-Za-z]:/').hasMatch(path) ||
      path.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f) ||
      path
          .split('/')
          .any((part) => part.isEmpty || part == '.' || part == '..')) {
    throw ArgumentError.value(
      path,
      'path',
      'must be a safe vault-relative path',
    );
  }
  return path;
}

class ReadOnlyVaultStorage extends VaultStorage {
  ReadOnlyVaultStorage(this.inner);
  final VaultStorage inner;

  @override
  Object get syncIdentity => inner.syncIdentity;
  @override
  Future<bool> exists(String path) => inner.exists(path);
  @override
  Future<bool> existsNow(String path) => inner.existsNow(path);
  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) => inner.list(path: path, recursive: recursive);
  @override
  Future<List<VaultStorageEntry>> listNow({
    String path = '',
    bool recursive = false,
  }) => inner.listNow(path: path, recursive: recursive);
  @override
  Future<VaultStorageEntry?> stat(String path) => inner.stat(path);
  @override
  Future<Uint8List> readBytes(String path) => inner.readBytes(path);
  @override
  Future<Uint8List> readBytesNow(String path) => inner.readBytesNow(path);
  @override
  Future<List<Uint8List>> readMany(List<String> paths) => inner.readMany(paths);
  @override
  Stream<List<int>>? openRead(String path, [int? start, int? end]) =>
      inner.openRead(path, start, end);
  @override
  Future<String> hash(String path) => inner.hash(path);
  @override
  Future<void> createDirectory(String path) async =>
      throw UnsupportedError('Read-only storage');
  @override
  Future<void> writeBytes(String path, List<int> bytes) async =>
      throw UnsupportedError('Read-only storage');
  @override
  Future<void> appendBytes(String path, List<int> bytes) async =>
      throw UnsupportedError('Read-only storage');
  @override
  Future<void> delete(String path) async =>
      throw UnsupportedError('Read-only storage');
  @override
  Future<void> deleteEmptyDirectory(String path) async =>
      throw UnsupportedError('Read-only storage');
}

class CompositeVaultStorage extends VaultStorage {
  CompositeVaultStorage(
    this.main,
    Map<String, VaultStorage> mounts, {
    Set<String> writableMounts = const {},
  }) : mounts = Map.of(mounts),
       writableMounts = Set.of(writableMounts) {
    for (final id in mounts.keys) {
      if (!RegExp(r'^[a-z0-9][a-z0-9-]{0,40}$').hasMatch(id)) {
        throw ArgumentError.value(id, 'mounts', 'Invalid mount id');
      }
    }
  }
  final VaultStorage main;
  final Map<String, VaultStorage> mounts;
  final Set<String> writableMounts;

  void replaceMounts(
    Map<String, VaultStorage> next, {
    Set<String> writableMounts = const {},
  }) {
    mounts
      ..clear()
      ..addAll(CompositeVaultStorage(main, next).mounts);
    this.writableMounts
      ..clear()
      ..addAll(writableMounts);
  }

  @override
  Object get syncIdentity => main.syncIdentity;

  @override
  Future<List<Uint8List>> readMany(List<String> paths) =>
      paths.any((path) => path.startsWith('ext/'))
      ? super.readMany(paths)
      : main.readMany(paths);

  (VaultStorage, String)? _mount(String path) {
    final parts = path.split('/');
    if (parts.length < 2 || parts[0] != 'ext') return null;
    final storage = mounts[parts[1]];
    return storage == null ? null : (storage, parts.skip(2).join('/'));
  }

  VaultStorageEntry _prefix(String id, VaultStorageEntry entry) =>
      VaultStorageEntry(
        path: 'ext/$id/${entry.path}',
        isDirectory: entry.isDirectory,
        size: entry.size,
        modified: entry.modified,
      );
  bool _virtual(String path) =>
      mounts.isNotEmpty &&
      (path == 'ext' || (path.startsWith('ext/') && _mount(path)?.$2 == ''));

  @override
  Future<bool> exists(String path) => _virtual(path)
      ? Future.value(true)
      : (_mount(path)?.$1 ?? main).exists(_mount(path)?.$2 ?? path);
  @override
  Future<bool> existsNow(String path) => _virtual(path)
      ? Future.value(true)
      : (_mount(path)?.$1 ?? main).existsNow(_mount(path)?.$2 ?? path);
  @override
  Future<VaultStorageEntry?> stat(String path) async {
    if (_virtual(path)) return VaultStorageEntry(path: path, isDirectory: true);
    final mount = _mount(path);
    final entry = await (mount?.$1 ?? main).stat(mount?.$2 ?? path);
    return entry == null || mount == null
        ? entry
        : _prefix(path.split('/')[1], entry);
  }

  @override
  Future<List<VaultStorageEntry>> list({
    String path = '',
    bool recursive = false,
  }) async {
    final mount = _mount(path);
    if (mount != null) {
      return [
        for (final entry in await mount.$1.list(
          path: mount.$2,
          recursive: recursive,
        ))
          _prefix(path.split('/')[1], entry),
      ];
    }
    final entries = await main.list(path: path, recursive: recursive);
    if (mounts.isEmpty || (path != '' && path != 'ext')) return entries;
    final result = ChunkedList.of(
      entries.where(
        (entry) => !(entry.path == 'ext' || _mount(entry.path) != null),
      ),
    );
    if (path == '') {
      result.add(const VaultStorageEntry(path: 'ext', isDirectory: true));
    }
    if (path == 'ext' || recursive) {
      for (final id in mounts.keys) {
        result.add(VaultStorageEntry(path: 'ext/$id', isDirectory: true));
        if (recursive) {
          for (final entry in await mounts[id]!.list(recursive: true)) {
            result.add(_prefix(id, entry));
          }
        }
      }
    }
    return result;
  }

  @override
  Future<Uint8List> readBytes(String path) =>
      (_mount(path)?.$1 ?? main).readBytes(_mount(path)?.$2 ?? path);
  @override
  Future<Uint8List> readBytesNow(String path) =>
      (_mount(path)?.$1 ?? main).readBytesNow(_mount(path)?.$2 ?? path);
  @override
  Future<String> readText(String path) =>
      (_mount(path)?.$1 ?? main).readText(_mount(path)?.$2 ?? path);
  @override
  Future<void> writeText(String path, String value) async =>
      _writable(path).$1.writeText(_writable(path).$2, value);
  @override
  Stream<List<int>>? openRead(String path, [int? start, int? end]) =>
      (_mount(path)?.$1 ?? main).openRead(_mount(path)?.$2 ?? path, start, end);
  @override
  Future<String> hash(String path) =>
      (_mount(path)?.$1 ?? main).hash(_mount(path)?.$2 ?? path);
  @override
  Future<void> createDirectory(String path) async =>
      _writable(path).$1.createDirectory(_writable(path).$2);
  @override
  Future<void> writeBytes(String path, List<int> bytes) async =>
      _writable(path).$1.writeBytes(_writable(path).$2, bytes);
  @override
  Future<void> appendBytes(String path, List<int> bytes) async =>
      _writable(path).$1.appendBytes(_writable(path).$2, bytes);
  @override
  Future<void> delete(String path) async =>
      _writable(path).$1.delete(_writable(path).$2);
  @override
  Future<bool> renameFile(String from, String to) async =>
      identical(_writable(from).$1, _writable(to).$1) &&
      await _writable(from).$1.renameFile(_writable(from).$2, _writable(to).$2);
  @override
  Future<void> deleteEmptyDirectory(String path) async =>
      _writable(path).$1.deleteEmptyDirectory(_writable(path).$2);

  (VaultStorage, String) _writable(String path) {
    if (path == 'ext' || path.startsWith('ext/')) {
      final mount = _mount(path);
      if (mount != null &&
          mount.$2.isNotEmpty &&
          writableMounts.contains(path.split('/')[1])) {
        return mount;
      }
      throw UnsupportedError('Read-only extension storage');
    }
    return (main, path);
  }
}

bool isSafeVaultPath(String path) {
  try {
    validateVaultPath(path);
    return true;
  } on ArgumentError {
    return false;
  }
}
