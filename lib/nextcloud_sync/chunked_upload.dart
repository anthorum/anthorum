import 'dart:async';
import 'dart:io';

import 'package:anthorum_ui/http_limits.dart';

class ChunkUploadException implements Exception {
  final int chunkNumber;
  final int statusCode;

  ChunkUploadException(this.chunkNumber, this.statusCode);

  @override
  String toString() {
    return 'ChunkUploadException(chunkNumber: $chunkNumber, statusCode: $statusCode)';
  }
}

Future<String?> chunkedUpload({
  required HttpClient client,
  required Uri davBase,
  required String user,
  required String authHeader,
  required String destinationPath,
  required Stream<List<int>> Function(int start, int end) openRange,
  required int length,
  required String uploadId,
  int chunkSize = 5 * 1024 * 1024,
  String? ifMatch,
  bool ifNoneMatch = false,
  String? localHash,
  Set<int> alreadyUploaded = const {},
  void Function(int)? onChunkUploaded,
}) async {
  final destination =
      '$davBase/files/${Uri.encodeComponent(user)}/'
      '${destinationPath.split('/').map(Uri.encodeComponent).join('/')}';
  final uploadDir = '$davBase/uploads/${Uri.encodeComponent(user)}/$uploadId';

  Future<HttpClientResponse> send(
    String method,
    String url, {
    Stream<List<int>>? body,
    int? bodyLength,
    bool total = true,
  }) async {
    final request = await client.openUrl(method, Uri.parse(url));
    request.headers.set('Authorization', authHeader);
    request.headers.set('Destination', destination);
    if (total) request.headers.set('OC-Total-Length', '$length');
    if (method == 'MOVE') {
      // If-Match/If-None-Match on a MOVE test the upload source, not the
      // destination (verified against Nextcloud: a correct destination ETag
      // answers 412). Condition the destination explicitly instead.
      if (ifMatch != null) {
        request.headers.set('If', '<$destination> ([$ifMatch])');
      }
      if (ifNoneMatch) request.headers.set('Overwrite', 'F');
      if (localHash != null) {
        request.headers.set('OC-Checksum', 'SHA256:$localHash');
      }
    }
    if (body != null) {
      request.contentLength = bodyLength!;
      await sendBody(request, body);
    }
    final response = await request.close().timeout(const Duration(seconds: 60));
    // Read, so the connection can be used again. An error's page nobody waits
    // for: a proxy can hold it back for as long as it likes.
    final rest = response.drain<void>();
    if (response.statusCode < 400 || response.statusCode == 405) {
      await rest.timeout(const Duration(seconds: 60));
    } else {
      unawaited(rest.then<void>((_) {}, onError: (Object _) {}));
    }
    return response;
  }

  // 405 = the upload directory already exists: a resumed upload.
  final mkcol = await send('MKCOL', uploadDir, total: false);
  if (mkcol.statusCode != 201 && mkcol.statusCode != 405) {
    throw ChunkUploadException(0, mkcol.statusCode);
  }

  final chunks = (length / chunkSize).ceil();
  for (var n = 1; n <= chunks; n++) {
    if (alreadyUploaded.contains(n)) continue;
    final start = (n - 1) * chunkSize;
    final end = start + chunkSize < length ? start + chunkSize : length;
    final put = await send(
      'PUT',
      '$uploadDir/${n.toString().padLeft(5, '0')}',
      body: openRange(start, end),
      bodyLength: end - start,
    );
    if (put.statusCode != 201 && put.statusCode != 204) {
      throw ChunkUploadException(n, put.statusCode);
    }
    onChunkUploaded?.call(n);
  }

  final move = await send('MOVE', '$uploadDir/.file');
  if (move.statusCode != 201 && move.statusCode != 204) {
    throw ChunkUploadException(0, move.statusCode);
  }
  final remoteHash = move.headers.value('x-hash-sha256');
  if (remoteHash != null &&
      localHash != null &&
      remoteHash.toLowerCase() != localHash) {
    throw const HttpException('Chunked upload checksum mismatch');
  }
  return move.headers.value('oc-etag') ?? move.headers.value('etag');
}
