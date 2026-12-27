part of 'anthorum_database.dart';

const _vaultOwnerMetadataKey = 'database_owner_vault_id';

/// Set while the file still has to give back the room of the removed copy.
const _pageCopySpaceKey = 'page-copy-space';

Future<AnthorumDatabase> openDatabase() async {
  final dir = await getApplicationSupportDirectory();
  final file = File('${dir.path}/tylog.db');
  return openDatabaseWithFile(file);
}

Future<AnthorumDatabase> openDatabaseForVault(String stableVaultId) async {
  if (stableVaultId.isEmpty) {
    throw ArgumentError.value(stableVaultId, 'stableVaultId');
  }
  final dir = await getApplicationSupportDirectory();
  final legacy = await openDatabaseWithFile(File('${dir.path}/tylog.db'));
  try {
    if (await legacy.claimVault(stableVaultId)) return legacy;
  } catch (_) {
    // No caller owns this connection when claiming fails. Let Drift finalize
    // its statements and close its background isolate before propagating.
    await legacy.close();
    rethrow;
  }
  await legacy.close();
  return openDatabaseWithFile(
    File('${dir.path}/${_vaultDatabaseName(stableVaultId)}'),
  );
}

/// Deletes the separate index database of [stableVaultId], if it has one
/// (the first vault lives in the shared `tylog.db`; see
/// [AnthorumDatabase.eraseForNewOwner]). The connection must be closed first.
Future<void> deleteVaultDatabaseFile(String stableVaultId) async {
  if (stableVaultId.isEmpty) return;
  final dir = await getApplicationSupportDirectory();
  final base = '${dir.path}/${_vaultDatabaseName(stableVaultId)}';
  for (final suffix in const ['', '-wal', '-shm', '-journal', _damagedMark]) {
    final file = File('$base$suffix');
    if (await file.exists()) await file.delete();
  }
}

String _vaultDatabaseName(String stableVaultId) =>
    'tylog-${sha256.convert(utf8.encode(stableVaultId))}.db';

/// Opens the index database in [file]. A file that is damaged, or is not a
/// database, is kept beside it as a copy (a few rows, such as marks not yet
/// moved to their page, are only in there) and a new one is opened, which the index fills as on a first start. Any other failure
/// (busy, full disk, no permission, a newer version) leaves the file alone.
///
/// Damage in the middle of a file shows only when a query reads that part. The
/// query fails, and the file is set aside at the next open.
Future<AnthorumDatabase> openDatabaseWithFile(File file) async {
  final mark = File('${file.path}$_damagedMark');
  if (await mark.exists()) {
    if (await file.exists() && !await _isFromNewerVersion(file)) {
      await _setAside(file);
    } else {
      await mark.delete();
    }
  }
  try {
    return await _openChecked(file);
  } catch (error) {
    if (!_isDamage(error) || await _isFromNewerVersion(file)) rethrow;
    await _setAside(file);
    return _openChecked(file);
  }
}

Future<AnthorumDatabase> _openChecked(File file) async {
  // Drift owns the statements and the worker isolate. Always await db.close()
  // when releasing ownership; don't dispose raw handles or kill the isolate.
  final db = AnthorumDatabase(
    NativeDatabase.createInBackground(
      file,
      setup: (database) {
        database.execute('PRAGMA journal_mode = WAL');
        database.execute('PRAGMA foreign_keys = ON');
        database.execute('PRAGMA busy_timeout = 5000');
      },
    ).interceptWith(_DamageWatch(file)),
    file: file,
  );
  try {
    await db.customSelect('SELECT 1').getSingle();
    return db;
  } catch (_) {
    await db.close();
    rethrow;
  }
}

/// Beside a database in which a query found damage.
const _damagedMark = '-damaged';

/// Leaves a mark beside [file] when a query says that it is damaged.
class _DamageWatch extends QueryInterceptor {
  _DamageWatch(this.file);

  final File file;

  Future<T> _watch<T>(Future<T> Function() query) async {
    try {
      return await query();
    } catch (error) {
      if (_isDamage(error)) {
        try {
          File('${file.path}$_damagedMark').createSync();
        } on FileSystemException catch (_) {
          // No room or no permission: the next damaged query tries again.
        }
      }
      rethrow;
    }
  }

  @override
  Future<void> runBatched(QueryExecutor executor, BatchedStatements all) =>
      _watch(() => executor.runBatched(all));

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) => _watch(() => executor.runCustom(sql, args));

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) => _watch(() => executor.runInsert(sql, args));

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) => _watch(() => executor.runDelete(sql, args));

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) => _watch(() => executor.runUpdate(sql, args));

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String sql,
    List<Object?> args,
  ) => _watch(() => executor.runSelect(sql, args));
}

bool _isDamage(Object error) {
  if (error is DriftRemoteException) return _isDamage(error.remoteCause);
  // SQLITE_CORRUPT and SQLITE_NOTADB.
  return error is SqliteException &&
      (error.resultCode == 11 || error.resultCode == 26);
}

/// Whether the header of [file] names a schema this version does not know.
Future<bool> _isFromNewerVersion(File file) async {
  final header = await file
      .openRead(0, 64)
      .fold<List<int>>([], (bytes, part) => bytes..addAll(part));
  if (header.length < 64 ||
      !String.fromCharCodes(header.take(15)).startsWith('SQLite format 3')) {
    return false;
  }
  final version = header
      .sublist(60, 64)
      .fold<int>(0, (value, byte) => (value << 8) | byte);
  return version > _schemaVersion;
}

Future<void> _setAside(File file) async {
  // The mark holds the copy's name, so that a stop between two files does not
  // part a database from its journal.
  final mark = File('${file.path}$_damagedMark');
  final folder = file.parent.path;
  final started = await mark.exists() ? await mark.readAsString() : '';
  final String copy;
  if (started.startsWith('${file.uri.pathSegments.last}.corrupt-')) {
    copy = '$folder/$started';
  } else {
    copy = corruptCopyOf(file).path;
    await writeFileAtomic(mark, utf8.encode(File(copy).uri.pathSegments.last));
  }
  // The side files go first: a new database must never meet an old journal.
  for (final suffix in const ['-wal', '-shm', '-journal', '']) {
    final part = File('${file.path}$suffix');
    if (await part.exists()) await part.rename('$copy$suffix');
  }
  if (await mark.exists()) await mark.delete();
}
