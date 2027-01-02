part of '../nextcloud_sync.dart';

extension _WebDavClient on NextcloudSync {
  // Chunked upload is a Nextcloud API; plain WebDAV servers get one PUT.
  bool get _supportsChunking => !config.isWebDav;

  Future<
    ({
      Map<String, _RemoteFile> files,
      String? rootEtag,
      Map<String, String?> folders,
    })?
  >
  _remoteFiles({
    bool allowMissing = false,
    bool includeNonSyncable = false,
    String folder = '',
    String depth = 'infinity',
  }) async {
    final timer = Stopwatch()..start();
    void lap(String stage) {
      _propfindMillis[stage] =
          (_propfindMillis[stage] ?? 0) + timer.elapsedMilliseconds;
      timer.reset();
    }

    final response = await _propfind(
      folder.isEmpty ? config.rootUri : _remoteUri(folder),
      depth,
      const [
        'd:resourcetype',
        'd:getlastmodified',
        'd:getetag',
        'd:getcontentlength',
        'oc:checksums',
      ],
      onOpen: () => lap('open'),
      known: _knownListing(folder, depth),
    );
    lap('wait');
    if (allowMissing && response.statusCode == HttpStatus.notFound) {
      _discard(response);
      return null;
    }
    final body = await _listingBody(response, folder, depth);
    lap('body');
    // Parsing a Depth:infinity response for ~2000 entries blocks the calling
    // isolate for ~250-300 ms on a phone — the last blocking sync stage — so
    // the parse runs in a compute() isolate. Everything crossing the boundary
    // is plain data.
    final parsed = await compute(_parsePropfindText, (
      body: body,
      rootPath: _rootPath,
      includeNonSyncable: includeNonSyncable,
    ));
    final entries = parsed.entries;
    final listed = await _readPropfindText(parsed);
    if (config.isPeer && !includeNonSyncable) {
      listed.files.removeWhere((path, _) => isGroupMemberPath(path));
    }
    lap('parse');
    _listedFolders += depth == '1' ? 1 : listed.folders.length;
    _listedEntries += entries;
    return listed;
  }

  Future<
    ({
      Map<String, _RemoteFile> files,
      String? rootEtag,
      Map<String, String?> folders,
    })
  >
  _changedRemoteFiles(
    Map<String, SyncCursor> cursors,
    Map<String, String?> previousFolders,
    Map<String, SyncConflict> pendingConflicts,
  ) async {
    // Plain WebDAV servers don't propagate a child change into the parent
    // folder's ETag (Nextcloud does), so only Nextcloud may prune by ETag.
    if (config.isWebDav || previousFolders[''] == null) {
      return (await _remoteFiles())!;
    }
    final files = <String, _RemoteFile>{};
    final folders = <String, String?>{};
    String? rootEtag;
    Future<void> visit(String folder) async {
      final listed = (await _remoteFiles(folder: folder, depth: '1'))!;
      if (listed.folders[folder] == null) {
        throw const HttpException('PROPFIND missing folder etag');
      }
      if (listed.files.keys.any(
            (path) =>
                !path.startsWith(folder) ||
                path.substring(folder.length).contains('/'),
          ) ||
          listed.folders.keys.any(
            (path) =>
                path != folder &&
                (!path.startsWith(folder) ||
                    path.substring(folder.length).split('/').length != 2),
          )) {
        throw const HttpException('PROPFIND ignored Depth:1');
      }
      if (folder.isEmpty) rootEtag = listed.rootEtag;
      folders.addAll(listed.folders);
      files.addAll(listed.files);
      // Sibling subtrees touch disjoint keys, so their requests can overlap;
      // serially, eight changed folders cost ~7 s on a phone.
      final children = <Future<void>>[];
      for (final child in listed.folders.keys) {
        if (child == folder || !isSyncableVaultPath('${child}file')) continue;
        final etag = listed.folders[child];
        if (etag != null &&
            etag == previousFolders[child] &&
            !cursors.entries.any(
              (entry) =>
                  entry.key.startsWith(child) && !entry.value.remoteConfirmed,
            )) {
          // Absence is only evidence inside a collection we actually listed.
          // Retain every cursor in a skipped subtree, including deletions.
          // ponytail: scan cursors per skipped subtree; index by folder if
          // profiling shows this costs significant CPU.
          for (final entry in cursors.entries) {
            if (!entry.key.startsWith(child)) continue;
            final cursor = entry.value;
            files[entry.key] = _RemoteFile(
              modified: DateTime.fromMillisecondsSinceEpoch(
                cursor.remoteMillis ?? 0,
                isUtc: true,
              ),
              etag: cursor.remoteEtag == null ? null : '"${cursor.remoteEtag}"',
              length: cursor.localSize,
            );
          }
          // A local MOVE/DELETE can certify a newer folder etag while a
          // conflict still describes an older remote. Probe those paths;
          // reconstructing them from the record resurrects deleted files.
          for (final entry in pendingConflicts.entries) {
            if (!entry.key.startsWith(child)) continue;
            final current = await _probeRemoteFile(entry.key);
            if (current != null) {
              files[entry.key] = current;
            } else {
              files.remove(entry.key);
            }
          }
          folders.addAll({
            for (final entry in previousFolders.entries)
              if (entry.key.startsWith(child)) entry.key: entry.value,
          });
        } else {
          // A probe above can fail while this listing runs: then nobody
          // waits for it, and its own error must not count as unhandled.
          children.add(visit(child)..ignore());
        }
      }
      await Future.wait(children);
    }

    try {
      await visit('');
      return (files: files, rootEtag: rootEtag, folders: folders);
    } on IOException {
      return (await _remoteFiles())!;
    } on TimeoutException {
      return (await _remoteFiles())!;
    }
  }

  /// Lists every folder this run wrote to and confirms what it sent. Only
  /// adopts a folder if every immediate child still describes our cursors: a
  /// peer edit during PUT must stay visible to the next root probe.
  ///
  /// A file whose etag moved after the PUT, on a server that names no checksum,
  /// is read back only while there are few ([readBackLimit]). After a big upload
  /// that took hours, one file after another. The rest keep their unconfirmed
  /// cursor: the next run compares them, eight at a time, with its progress on
  /// screen. Returns how many were left to it.
  Future<int> _refreshWrittenFolders(
    Map<String, SyncCursor> cursors,
    Map<String, String?> folders,
    void Function(int done, int total) onFolder,
  ) async {
    final affected = <String>{''};
    for (final path in _remoteWrites) {
      var folder = '';
      for (final part in path.split('/')..removeLast()) {
        folder += '$part/';
        affected.add(folder);
      }
    }
    final inFolder = <String, Set<String>>{};
    for (final path in cursors.keys) {
      inFolder
          .putIfAbsent(path.substring(0, path.lastIndexOf('/') + 1), () => {})
          .add(path);
    }
    final ordered = affected.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    var readBack = 0;
    var left = 0;
    for (var start = 0; start < ordered.length; start += 8) {
      onFolder(start, ordered.length);
      final batch = ordered.sublist(start, math.min(start + 8, ordered.length));
      final listings = await Future.wait([
        for (final folder in batch) _remoteFiles(folder: folder, depth: '1'),
      ]);
      // Deepest first: a folder is judged by the etags of the ones in it.
      for (final (i, folder) in batch.indexed) {
        final listed = listings[i]!;
        var verified = listed.folders[folder] != null;
        final expected = inFolder[folder] ?? const <String>{};
        if (expected.length != listed.files.length ||
            !expected.containsAll(listed.files.keys)) {
          verified = false;
        }
        for (final entry in listed.files.entries) {
          final cursor = cursors[entry.key];
          if (cursor == null || cursor.localSha256 == null) {
            verified = false;
            continue;
          }
          if (_remoteWrites.contains(entry.key)) {
            final etagMatches =
                cursor.remoteEtag != null &&
                entry.value.etag != null &&
                NextcloudSync._normEtag(entry.value.etag) ==
                    NextcloudSync._normEtag(cursor.remoteEtag);
            if (!etagMatches) {
              var hash = entry.value.sha256;
              if (hash == null) {
                if (readBack >= NextcloudSync.readBackLimit) {
                  left++;
                  verified = false;
                  continue;
                }
                readBack++;
                hash = await _remoteContentHash(entry.key, entry.value);
              }
              if (hash != cursor.localSha256) {
                verified = false;
                continue;
              }
            }
            cursors[entry.key] = SyncCursor(
              recordedAt: cursor.recordedAt,
              localMillis: cursor.localMillis,
              localSize: cursor.localSize,
              localSha256: cursor.localSha256,
              uploadedSha256: cursor.uploadedSha256,
              remoteMillis: entry.value.modified.millisecondsSinceEpoch,
              remoteEtag: NextcloudSync._normEtag(entry.value.etag),
            );
          } else if (NextcloudSync._normEtag(entry.value.etag) !=
              cursor.remoteEtag) {
            verified = false;
          }
        }
        for (final child in listed.folders.keys) {
          if (child == folder || !isSyncableVaultPath('${child}file')) continue;
          if (listed.folders[child] == null ||
              listed.folders[child] != folders[child]) {
            verified = false;
          }
        }
        final expectedChildren = folders.keys.where(
          (p) =>
              p != folder &&
              p.startsWith(folder) &&
              p.substring(folder.length).split('/').length == 2 &&
              isSyncableVaultPath('${p}file'),
        );
        if (expectedChildren.any((p) => !listed.folders.containsKey(p))) {
          verified = false;
        }
        if (verified) folders[folder] = listed.folders[folder];
      }
    }
    return left;
  }

  Future<String> _remoteContentHash(String path, _RemoteFile remote) async {
    final captured = await _captureRemote(path, remoteFile: remote);
    try {
      return await _sha256(captured.file);
    } finally {
      await captured.file.delete();
    }
  }

  /// The last whole listing of a paired device, so that an unchanged one does
  /// not go over a slow line again. By device and password: one more vault of
  /// the same device has its own password.
  static final _listings = <String, ({String version, String body})>{};
  String get _listingKey => '${config.peerId} ${config.password}';

  /// The version of the whole listing this device still has; empty without one,
  /// null where the other side is not to be asked in this way.
  String? _knownListing(String folder, String depth) {
    if (!config.isPeer || !config.slowLine) return null;
    if (folder.isNotEmpty || depth != 'infinity') return '';
    return _listings[_listingKey]?.version ?? '';
  }

  Future<String> _listingBody(
    HttpClientResponse response,
    String folder,
    String depth,
  ) async {
    final whole = config.isPeer && folder.isEmpty && depth == 'infinity';
    if (whole && response.statusCode == HttpStatus.notModified) {
      _discard(response);
      final known = _listings[_listingKey];
      if (known != null) return known.body;
      throw const HttpException('PROPFIND unchanged, but nothing is known');
    }
    final version = response.headers.value(VaultDavServer.listingHeader);
    final body = await _multistatus(response);
    if (whole && config.slowLine) {
      if (version == null) {
        _listings.remove(_listingKey);
      } else {
        _listings[_listingKey] = (version: version, body: body);
      }
    }
    return body;
  }

  /// Asks for [properties] of [uri] and, by [depth], of what is in it. [known]
  /// (see [_knownListing]) lets a paired device answer short.
  Future<HttpClientResponse> _propfind(
    Uri uri,
    String depth,
    List<String> properties, {
    void Function()? onOpen,
    String? known,
  }) async {
    final request = await _open('PROPFIND', uri);
    onOpen?.call();
    if (known != null) {
      request.headers.set(VaultDavServer.listingHeader, known);
    }
    request.headers.set('Depth', depth);
    request.write(propfindBody(properties));
    return request.close().timeout(_wait);
  }

  /// The first entry of a multistatus [body] whose decoded href [fits].
  static DavEntry? _firstEntry(String body, bool Function(String href) fits) {
    DavEntry? found;
    readDavEntries(body, (entry) {
      final href = entry.href;
      if (found != null || href == null) return;
      if (fits(Uri.decodeComponent(href))) found = entry;
    });
    return found;
  }

  /// The body of a PROPFIND answer, whole: an error status, a redirect or a cut
  /// answer throws instead of reading as an empty folder.
  Future<String> _multistatus(HttpClientResponse response) async {
    await _requireStatus(
      response,
      'PROPFIND unexpected status',
      (status) => status == 207,
    );
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(config.slowLine ? _wait : NextcloudSync.propfindBodyTimeout);
    if (!isWholeMultistatus(body)) {
      throw const HttpException('PROPFIND invalid multistatus response');
    }
    return body;
  }

  static bool _done(int status) => status >= 200 && status < 300;

  /// Throws unless [accepts] the answer's status. A redirect is not a success:
  /// a login page in front of the server answers a PUT with 302 and stores
  /// nothing.
  Future<void> _requireStatus(
    HttpClientResponse response,
    String what, [
    bool Function(int status) accepts = _done,
  ]) async {
    final status = response.statusCode;
    if (accepts(status)) return;
    _discard(response);
    throw WebDavStatusException('$what $status', status);
  }

  /// Reads the rest of an answer nobody needs, so its connection is free for
  /// the next request. Nobody waits for it: a proxy can hold back an error page
  /// for as long as it likes.
  static void _discard(HttpClientResponse response) => unawaited(
    response.drain<void>().then<void>((_) {}, onError: (Object _) {}),
  );

  /// The vault's folder as hrefs name it once decoded: "My Vault", where the
  /// address itself has "My%20Vault".
  String get _rootPath => Uri.decodeComponent(config.rootUri.path);

  bool _isRootHref(String href) => _isRootHrefFor(href, _rootPath);

  /// Depth:0 probe of just the root collection's etag — the cheap
  /// "has anything at all changed" check used by the no-change shortcut in
  /// sync(), instead of a full Depth:infinity crawl. Only trusts a response
  /// whose href actually resolves to the root — a server that ignores Depth
  /// and always answers with some other resource must not produce a
  /// misleading match.
  Future<String?> _rootEtag() async {
    final response = await _propfind(config.rootUri, '0', const ['d:getetag']);
    final body = await _multistatus(response);
    return _firstEntry(body, _isRootHref)?.etag;
  }

  /// Single-resource Depth:0 probe used by resolveConflict — one request
  /// instead of a whole-tree PROPFIND to check one file's current etag.
  /// Whether the paired device had the text here ([hash]) after the last text
  /// both agreed on ([before]). Then the text here is one of its own, not an edit
  /// made on this device, and its copy with [etag] came later. Never true for a
  /// server, or for a device with an older version.
  Future<bool> _deviceHadText(
    String path, {
    required String? hash,
    required String? before,
    required String? etag,
  }) async {
    if (!config.isPeer ||
        !path.endsWith('.typ') ||
        hash == null ||
        before == null ||
        etag == null) {
      return false;
    }
    final request = await _open('HEAD', _remoteUri(path));
    request.headers.set(VaultDavServer.hadHeader, '$hash $before');
    final response = await request.close().timeout(_wait);
    _discard(response);
    return response.statusCode == HttpStatus.ok &&
        response.headers.value(VaultDavServer.hadHeader) == '1' &&
        NextcloudSync._normEtag(
              response.headers.value(HttpHeaders.etagHeader),
            ) ==
            NextcloudSync._normEtag(etag);
  }

  /// Asks the paired device about the server versions of [path]
  /// ([VaultDavServer.serverStepHeader]); [mine] is where this device stands.
  /// Null when it has another file than [listed], or an older app.
  Future<({bool replacedMine, bool deletedMine, String? theirs, String? hash})?>
  _askServerStep(
    String path, {
    required String? mine,
    required _RemoteFile? listed,
  }) async {
    final request = await _open('HEAD', _remoteUri(path));
    request.headers.set(VaultDavServer.serverStepHeader, mine ?? '-');
    request.headers.set('X-Hash', 'sha256');
    final response = await request.close().timeout(_wait);
    _discard(response);
    final answer = response.headers
        .value(VaultDavServer.serverStepHeader)
        ?.split(' ');
    final asListed = listed == null
        ? response.statusCode == HttpStatus.notFound
        : response.statusCode == HttpStatus.ok &&
              NextcloudSync._normEtag(
                    response.headers.value(HttpHeaders.etagHeader),
                  ) ==
                  NextcloudSync._normEtag(listed.etag);
    if (!asListed || answer == null || answer.length != 2) return null;
    return (
      replacedMine: answer[0] == '1',
      deletedMine: answer[0] == '2',
      theirs: answer[1] == '-' ? null : answer[1],
      hash: response.headers.value('X-Hash-SHA256')?.toLowerCase(),
    );
  }

  Future<_RemoteFile?> _probeRemoteFile(String path) async {
    final response = await _propfind(_remoteUri(path), '0', const [
      'd:getlastmodified',
      'd:getetag',
    ]);
    if (response.statusCode == HttpStatus.notFound) {
      _discard(response);
      return null;
    }
    final body = await _multistatus(response);
    final wanted = nfcPath(path);
    final entry = _firstEntry(
      body,
      (href) => _relativeRemotePath(href) == wanted,
    );
    if (entry == null) return null;
    final modifiedValue = entry.modified;
    if (modifiedValue == null) {
      throw const HttpException(
        'PROPFIND invalid file metadata: missing getlastmodified',
      );
    }
    return _RemoteFile(
      modified: HttpDate.parse(modifiedValue),
      etag: entry.etag,
    );
  }

  String? _relativeRemotePath(String href) =>
      _relativeRemotePathFor(href, _rootPath);

  // Nextcloud quotes the etag in PROPFIND (getetag) but not in the PUT `oc-etag`
  // header, so a stored upload etag never string-matches the next PROPFIND and
  // every upload looks like a remote change → spurious download (ping-pong).
  // Canonicalize (drop surrounding quotes and a weak `W/` prefix) for compares
  // and cursor storage; the raw etag is still sent verbatim in If-Match.

  /// [etag] as the server compares it. A compressed GET answers "…-gzip", and
  /// If-Match with that is refused every time.
  static String _ifMatch(String etag) =>
      etag.endsWith('-gzip"') ? '"${NextcloudSync._normEtag(etag)}"' : etag;

  Future<String?> _upload(
    String path,
    List<int> bytes, {
    required String localHash,
    required _RemoteFile? remote,
    bool sentAhead = false,
  }) async {
    if (bytes.length > 10 * 1024 * 1024 && _supportsChunking) {
      return _uploadChunks(
        path,
        bytes.length,
        (start, end) => Stream.value(bytes.sublist(start, end)),
        localHash: localHash,
        remote: remote,
      );
    }
    await _ensureParents(path);
    final request = await _open('PUT', _remoteUri(path));
    request.contentLength = bytes.length;
    request.headers.set('X-Hash', 'sha256');
    // Nextcloud Desktop's checksum types are case-sensitive (SHA256, not
    // sha256); a lowercase type makes it reject the file with "unknown
    // checksum type" and refuse to sync it at all.
    request.headers.set('OC-Checksum', 'SHA256:$localHash');
    if (sentAhead) {
      request.headers.set(VaultDavServer.uploadHeader, localHash);
    }
    if (remote?.etag != null) {
      request.headers.set(HttpHeaders.ifMatchHeader, _ifMatch(remote!.etag!));
    } else if (remote == null) {
      request.headers.set(HttpHeaders.ifNoneMatchHeader, '*');
    }
    await sendBody(request, Stream.value(bytes));
    final response = await request.close().timeout(_wait);
    if (response.statusCode == HttpStatus.preconditionFailed) {
      _discard(response);
      throw const _RemoteChanged();
    }
    await _requireStatus(response, 'PUT $path');
    _discard(response);
    final remoteHash = response.headers.value('x-hash-sha256');
    if (remoteHash != null && remoteHash.toLowerCase() != localHash) {
      throw HttpException('PUT $path checksum mismatch');
    }
    _remoteWrites.add(nfcPath(path));
    return response.headers.value('oc-etag') ??
        response.headers.value(HttpHeaders.etagHeader);
  }

  Future<String?> _uploadStorage(
    String path,
    VaultStorage storage, {
    required String localHash,
    required _RemoteFile? remote,
    List<int>? bytes,
  }) async {
    if (path.endsWith('.typ')) {
      // The uploaded text becomes the common base of the next merge.
      final size = bytes?.length ?? (await storage.stat(path))?.size ?? 0;
      await Vault.withStorage(storage).rememberLocalRevision(
        path,
        localHash,
        bytes: size <= Vault.receiptTextLimit
            ? bytes ?? await storage.readBytes(path)
            : null,
      );
      if (size > Vault.receiptTextLimit && size <= Vault.syncedTextLimit) {
        final text = bytes ?? await storage.readBytes(path);
        final etag = await _uploadBody(
          path,
          storage,
          localHash: localHash,
          remote: remote,
          bytes: text,
        );
        await Vault.withStorage(storage).rememberSyncedText(path, text);
        return etag;
      }
    }
    return _uploadBody(
      path,
      storage,
      localHash: localHash,
      remote: remote,
      bytes: bytes,
    );
  }

  Future<String?> _uploadBody(
    String path,
    VaultStorage storage, {
    required String localHash,
    required _RemoteFile? remote,
    List<int>? bytes,
  }) async {
    final length = bytes?.length ?? (await storage.stat(path))?.size ?? 0;
    final inParts =
        bytes == null &&
        (config.isPeer
            ? length >= PartialFiles.minBytes
            : length > 10 * 1024 * 1024 && _supportsChunking);
    if (inParts) {
      // Android's folder access reads whole files only. A paired device still
      // gets the file in parts, so that a break costs little.
      final source =
          storage.openRead(path) ??
          (config.isPeer
              ? Stream<List<int>>.value(await storage.readBytes(path))
              : null);
      if (source != null) {
        // Stream to a stable snapshot: edits during chunking cannot mix versions.
        final directory = await Directory.systemTemp.createTemp(
          'anthorum-upload-',
        );
        final snapshot = File('${directory.path}/snapshot');
        try {
          await source.pipe(snapshot.openWrite());
          if (await _sha256(snapshot) != localHash) {
            throw HttpException('Local file changed before upload: $path');
          }
          if (config.isPeer) {
            final ahead = await _sendAhead(snapshot, localHash);
            return await _upload(
              path,
              ahead ? const [] : await snapshot.readAsBytes(),
              localHash: localHash,
              remote: remote,
              sentAhead: ahead,
            );
          }
          return await _uploadChunks(
            path,
            await snapshot.length(),
            (start, end) => snapshot.openRead(start, end),
            localHash: localHash,
            remote: remote,
          );
        } finally {
          await directory.delete(recursive: true);
        }
      }
    }
    final body = bytes ?? await storage.readBytes(path);
    if (bytes == null && sha256.convert(body).toString() != localHash) {
      throw HttpException('Local file changed before upload: $path');
    }
    return _upload(path, body, localHash: localHash, remote: remote);
  }

  /// Sends a paired device what it still lacks of [snapshot]; what arrived
  /// before a break stays there. False when the device runs a version that
  /// takes a file only whole.
  Future<bool> _sendAhead(File snapshot, String localHash) async {
    final uri = config.rootUri.resolve(
      '${VaultDavServer.uploadPath}$localHash',
    );
    const lengthHeader = VaultDavServer.uploadLengthHeader;
    final answer = await (await _open(
      'HEAD',
      uri,
    )).close().timeout(const Duration(seconds: 20));
    _discard(answer);
    final there = int.tryParse(answer.headers.value(lengthHeader) ?? '');
    if (!_done(answer.statusCode) || there == null) return false;
    final length = await snapshot.length();
    if (there >= length) return true;
    final request = await _open('PUT', uri);
    request.contentLength = length - there;
    request.headers.set(lengthHeader, '$there');
    await sendBody(request, snapshot.openRead(there));
    final response = await request.close().timeout(_wait);
    await _requireStatus(response, 'PUT part');
    _discard(response);
    return true;
  }

  Future<String?> _uploadChunks(
    String path,
    int length,
    Stream<List<int>> Function(int, int) openRange, {
    required String localHash,
    required _RemoteFile? remote,
  }) async {
    await _ensureParents(path);
    final destination = _remoteUri(path);
    final segments = destination.pathSegments;
    final filesIndex = segments.indexOf('files');
    final davBase = destination.replace(
      pathSegments: segments.take(filesIndex).toList(),
    );
    final completed = <int>{};
    for (var attempt = 0; ; attempt++) {
      try {
        final etag = await chunkedUpload(
          client: _client,
          davBase: davBase,
          user: segments[filesIndex + 1],
          authHeader: basicAuth(config.username, config.password),
          destinationPath: segments.skip(filesIndex + 2).join('/'),
          length: length,
          openRange: openRange,
          uploadId: sha256.convert(utf8.encode(path + localHash)).toString(),
          ifMatch: remote?.etag == null ? null : _ifMatch(remote!.etag!),
          ifNoneMatch: remote == null,
          localHash: localHash,
          alreadyUploaded: completed,
          onChunkUploaded: completed.add,
        );
        _remoteWrites.add(nfcPath(path));
        return etag;
      } catch (error) {
        if (error is ChunkUploadException) {
          if (error.statusCode == HttpStatus.preconditionFailed) {
            throw const _RemoteChanged();
          }
          if (const {502, 503, 504}.contains(error.statusCode) ||
              error.statusCode >= 520 && error.statusCode <= 530) {
            throw WebDavStatusException(error.toString(), error.statusCode);
          }
        } else if (error is! IOException && error is! TimeoutException) {
          rethrow;
        }
        if (attempt == 1) rethrow;
      }
    }
  }

  Future<_DownloadResult> _download(
    String path,
    File file, {
    bool protectNonEmpty = false,
    String? resumeEtag,
  }) async {
    // Short sibling name; see writeFileAtomic (255-byte name limit).
    final tmp = resumeEtag != null
        ? file
        : File('${file.parent.path}/.tylog-${tempFileStamp()}.tmp');
    final start = resumeEtag == null ? 0 : await PartialFiles.lengthOf(tmp);
    final uri = _remoteUri(path);
    final request = await _open('GET', uri);
    request.headers.set('X-Hash', 'sha256');
    if (start > 0) {
      request.headers
        ..set(HttpHeaders.rangeHeader, 'bytes=$start-')
        ..set(HttpHeaders.ifRangeHeader, resumeEtag!);
    }
    final response = await request.close().timeout(_wait);
    await _requireStatus(response, 'GET $path');
    final goesOn =
        start > 0 && response.statusCode == HttpStatus.partialContent;
    var complete = false;
    final etag =
        response.headers.value(HttpHeaders.etagHeader) ??
        response.headers.value('oc-etag');
    try {
      // As long as it takes while bytes keep coming: a big recording on a slow
      // line is no fault.
      await saveBody(response, uri, tmp, append: goesOn);
      // A truncated body (dropped connection, chunked short read) must never
      // be committed as the local note. A body the client decompressed (gzip
      // from Cloudflare) has a Content-Length of the compressed bytes, not of
      // what reached disk, so it can't be checked this way.
      final declaredLength =
          response.compressionState ==
              HttpClientResponseCompressionState.decompressed
          ? -1
          : response.contentLength;
      if (declaredLength >= 0 &&
          await tmp.length() != declaredLength + (goesOn ? start : 0)) {
        throw HttpException('GET $path truncated body');
      }
      complete = true;
      final remoteHash = response.headers.value('x-hash-sha256');
      if (remoteHash != null &&
          remoteHash.toLowerCase() != await _sha256(tmp)) {
        throw HttpException('GET $path checksum mismatch');
      }
      if (protectNonEmpty &&
          _protectFromEmpty(path) &&
          await file.exists() &&
          await file.length() > 0 &&
          await tmp.length() == 0) {
        await tmp.delete();
        return _DownloadResult(protected: true, etag: etag);
      }
      if (resumeEtag == null) await tmp.rename(file.path);
      return _DownloadResult(protected: false, etag: etag);
    } catch (_) {
      // A cut-off big file waits for the next try; a complete one that is
      // wrong starts anew.
      if ((resumeEtag == null || complete) && await tmp.exists()) {
        await tmp.delete();
      }
      rethrow;
    }
  }

  /// Where a big file from a paired device collects over several tries, or
  /// null for one that is fetched in one go.
  Future<File?> _resumable(String path, _RemoteFile? remote) async {
    final etag = remote?.etag;
    if (!config.isPeer ||
        etag == null ||
        (remote!.length ?? 0) < PartialFiles.minBytes) {
      return null;
    }
    final part = await PartialFiles.of(config.peerId!, '$path\n$etag');
    // A full length here was never checked: the app stopped just then.
    if (await PartialFiles.lengthOf(part) >= remote.length!) {
      await PartialFiles.remove(part);
    }
    return part;
  }

  /// Writes down the text this remote gave for a page that was here before: the
  /// base of the next merge, and from a paired device, that nobody typed it here.
  Future<void> _rememberTaken(
    VaultStorage storage,
    String path,
    List<int> bytes,
  ) async {
    final vault = Vault.withStorage(storage);
    await vault.rememberSyncedText(path, bytes);
    if (config.isPeer && path.endsWith('.typ')) {
      await vault.rememberReceived(path, await sha256Of(bytes), config.peerId!);
    }
  }

  Future<_DownloadResult> _downloadStorage(
    String path,
    VaultStorage storage, {
    required String? replaces,
    bool protectNonEmpty = false,
    RemoteArchiveSnapshot? archive,
    _RemoteFile? remoteFile,
    SyncCursor? previous,
  }) async {
    if (archive != null && archive.contains(path)) {
      final (bytes, digest) = await archive.readHashed(path);
      if (remoteFile?.length != null && bytes.length != remoteFile!.length) {
        throw HttpException('Archive $path size mismatch');
      }
      // Hashed once: the same digest serves the integrity check and the
      // cursor's localSha256 (it was computed twice per file before).
      if (remoteFile?.sha256 != null && digest != remoteFile!.sha256) {
        throw HttpException('Archive $path checksum mismatch');
      }
      if (protectNonEmpty &&
          _protectFromEmpty(path) &&
          await storage.exists(path) &&
          ((await storage.stat(path))?.size ?? 0) > 0 &&
          bytes.isEmpty) {
        return _DownloadResult(protected: true, etag: remoteFile?.etag);
      }
      await _replaceLocal(
        storage,
        path,
        bytes,
        replaces: replaces,
        previous: previous,
      );
      if (replaces != null) {
        await _rememberTaken(storage, path, bytes);
      }
      return _DownloadResult(
        protected: false,
        etag: remoteFile?.etag,
        localSha256: digest,
      );
    }
    final part = await _resumable(path, remoteFile);
    final temporary = part ?? await _privateTempFile();
    var arrived = false;
    try {
      final result = await _download(
        path,
        temporary,
        resumeEtag: part == null ? null : remoteFile!.etag,
      );
      arrived = true;
      String? verifiedSha256;
      if (remoteFile?.sha256 != null) {
        verifiedSha256 = await _sha256(temporary);
        if (verifiedSha256 != remoteFile!.sha256) {
          throw HttpException('GET $path checksum mismatch');
        }
      }
      if (protectNonEmpty &&
          _protectFromEmpty(path) &&
          await storage.exists(path) &&
          (await storage.stat(path))!.size! > 0 &&
          await temporary.length() == 0) {
        return _DownloadResult(protected: true, etag: result.etag);
      }
      final bytes = await temporary.readAsBytes();
      await _replaceLocal(
        storage,
        path,
        bytes,
        replaces: replaces,
        previous: previous,
      );
      if (replaces != null) {
        await _rememberTaken(storage, path, bytes);
      }
      return _DownloadResult(
        protected: result.protected,
        etag: result.etag,
        // The streamed digest already verified these exact bytes.
        localSha256: verifiedSha256 ?? await sha256Of(bytes),
      );
    } finally {
      if ((part == null || arrived) && await temporary.exists()) {
        await temporary.delete();
      }
    }
  }

  /// A file for a copy of a note on its way through this device, in a folder
  /// closed to other accounts that goes away with the call ([_finish]), also
  /// after an error between the two.
  Future<File> _privateTempFile() async {
    final folder = await (_tempFolder ??= Directory.systemTemp.createTemp(
      'anthorum-sync-',
    ));
    return File('${folder.path}/${tempFileStamp()}').create();
  }

  /// Ends the call this object was made for: its connections and its copies.
  Future<void> _finish() async {
    _client.close(force: true);
    final folder = _tempFolder;
    _tempFolder = null;
    try {
      await (await folder)?.delete(recursive: true);
    } on FileSystemException {
      // Never created, gone, or still open on Windows: the system clears it.
    }
  }

  Future<void> _ensureParents(String path) async {
    final parts = nfcPath(path).split('/')..removeLast();
    var uri = config.rootUri;
    for (final part in parts) {
      // As segments, like _remoteUri: resolving the bare name would read the
      // `#`, `?` or `:` in it as part of the address.
      uri = uri.resolveUri(Uri(pathSegments: [part, '']));
      final key = uri.toString();
      try {
        await (_ensuredParents[key] ??= _mkcol(uri));
      } catch (_) {
        _ensuredParents.remove(key);
        rethrow;
      }
    }
  }

  Future<void> _ensureConfiguredFolder() async {
    if (config.usesDirectWebDavUrl) {
      // The server's own root is there. rclone answers "created" and then
      // lists the root inside itself until it crashes.
      // The same happens to an address with a path that is the server's own
      // root (rclone --baseurl), so ask first and make only what is missing.
      // Nextcloud and paired devices answer 405, no question needed.
      final anyServer = config.isWebDav && !config.isPeer;
      if (config.rootUri.path == '/' ||
          anyServer && await _isThere(config.rootUri)) {
        return;
      }
      await _mkcol(config.rootUri);
      return;
    }
    var uri = config.filesUri;
    for (final folder in config._remoteFolders) {
      uri = uri.resolve('${Uri.encodeComponent(folder)}/');
      await _mkcol(uri);
    }
  }

  Uri _remoteUri(String path) =>
      config.rootUri.resolveUri(Uri(pathSegments: nfcPath(path).split('/')));

  /// False only when the server says 404: any other answer that is not a
  /// listing, such as a wrong password, throws and creates nothing.
  Future<bool> _isThere(Uri folder) async {
    final response = await _propfind(folder, '0', const [
      'resourcetype',
    ]).timeout(const Duration(seconds: 20));
    await _requireStatus(
      response,
      'PROPFIND unexpected status',
      (status) => status == 207 || status == HttpStatus.notFound,
    );
    _discard(response);
    return response.statusCode == 207;
  }

  Future<void> _mkcol(Uri uri) async {
    final response = await (await _open(
      'MKCOL',
      uri,
    )).close().timeout(const Duration(seconds: 20));
    // 405 = the folder is there already.
    await _requireStatus(
      response,
      'MKCOL',
      (status) => _done(status) || status == HttpStatus.methodNotAllowed,
    );
    _discard(response);
  }

  Future<_RemoteFile> _moveRemote(
    String from,
    String to,
    _RemoteFile source,
  ) async {
    await _ensureParents(to);
    final request = await _open('MOVE', _remoteUri(from));
    request.headers.set('Destination', _remoteUri(to).toString());
    request.headers.set('Overwrite', 'F');
    if (source.etag != null) {
      request.headers.set(HttpHeaders.ifMatchHeader, _ifMatch(source.etag!));
    }
    final response = await request.close().timeout(_wait);
    final etag =
        response.headers.value('oc-etag') ??
        response.headers.value(HttpHeaders.etagHeader) ??
        source.etag;
    final status = response.statusCode;
    if (status == HttpStatus.preconditionFailed ||
        status == HttpStatus.conflict) {
      _discard(response);
      throw const _RemoteChanged();
    }
    await _requireStatus(response, 'MOVE $from');
    _discard(response);
    _remoteWrites.addAll([nfcPath(from), nfcPath(to)]);
    return _RemoteFile(
      modified: DateTime.now().toUtc(),
      etag: etag,
      length: source.length,
      sha256: source.sha256,
    );
  }

  Future<void> _deleteRemote(String path, String? etag) async {
    final request = await _open('DELETE', _remoteUri(path));
    if (etag != null) {
      request.headers.set(HttpHeaders.ifMatchHeader, _ifMatch(etag));
    }
    final response = await request.close().timeout(_wait);
    if (response.statusCode == HttpStatus.preconditionFailed) {
      _discard(response);
      throw const _RemoteChanged();
    }
    await _requireStatus(
      response,
      'DELETE $path',
      (status) => _done(status) || status == HttpStatus.notFound,
    );
    _discard(response);
    _remoteWrites.add(nfcPath(path));
  }

  // ponytail: retries a whole path sync on any I/O error; a PUT whose success
  // response was lost re-runs into If-Match 412 and surfaces as a resolvable
  // conflict — per-request idempotency keys if that ever bites.
  Future<T> _retryTransient<T>(Future<T> Function() run) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await run();
      } on WebDavStatusException catch (error) {
        // Proxy failures back off between runs; retrying here holds sync for 50s.
        // This precedes IOException because status errors extend HttpException.
        if (!const {423, 429, 500}.contains(error.statusCode) ||
            attempt >= NextcloudSync.busyRetryDelays.length) {
          rethrow;
        }
        await Future<void>.delayed(NextcloudSync.busyRetryDelays[attempt]);
        continue;
      } on IOException {
        if (attempt >= NextcloudSync.connectionRetryDelays.length) rethrow;
      } on TimeoutException {
        if (attempt >= NextcloudSync.connectionRetryDelays.length) rethrow;
      }
      await Future<void>.delayed(NextcloudSync.connectionRetryDelays[attempt]);
    }
  }

  Future<HttpClientRequest> _open(String method, Uri uri) async {
    for (var attempt = 0; ; attempt++) {
      final waited = Stopwatch()..start();
      // One more try for a refused connection, none after a long silence.
      bool givesUp() =>
          attempt >= NextcloudSync.connectionRetryDelays.length ||
          _personWaits &&
              (attempt > 0 || waited.elapsed > const Duration(seconds: 2));
      try {
        final request = await _client.openUrl(method, uri);
        request.headers.set(
          HttpHeaders.authorizationHeader,
          basicAuth(config.username, config.password),
        );
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'Anthorum WebDAV sync',
        );
        return request;
      } on SocketException {
        if (givesUp()) rethrow;
      } on TimeoutException {
        if (givesUp()) rethrow;
      }
      await Future<void>.delayed(NextcloudSync.connectionRetryDelays[attempt]);
    }
  }
}
