import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

/// How long a server may stay silent before a request gives up. A download may
/// take as long as it needs while bytes keep coming.
abstract final class HttpLimits {
  /// Until the server starts to answer.
  static Duration answer = const Duration(seconds: 30);

  /// Between two pieces of the answer.
  static Duration idle = const Duration(seconds: 30);
}

/// The one way to make a client: it gives up when a server does not even
/// accept the connection. Send with [sendWithin], which limits the rest.
HttpClient limitedClient() =>
    HttpClient()..connectionTimeout = HttpLimits.answer;

/// The Basic authorization header for a WebDAV server or a paired device.
String basicAuth(String user, String password) =>
    'Basic ${base64Encode(utf8.encode('$user:$password'))}';

HttpException _silent(Uri uri) =>
    HttpException('The server stopped answering. Try again later.', uri: uri);

/// Sends one request with [http] and returns the answer once it starts.
/// `HttpClient.connectionTimeout` covers the connection only: a server that
/// accepts it and says nothing would hold the caller for ever. Read the
/// answer with [bodyOf] or [textOf], which have the same limit.
Future<HttpClientResponse> sendWithin(
  HttpClient http,
  String method,
  Uri uri, {
  Map<String, String> headers = const {},
  String? body,
}) async {
  Never silent() => throw _silent(uri);
  final request = await http
      .openUrl(method, uri)
      .timeout(HttpLimits.answer, onTimeout: silent);
  headers.forEach(request.headers.set);
  if (body != null) request.write(body);
  return request.close().timeout(HttpLimits.answer, onTimeout: silent);
}

/// The answer's bytes; fails when the server goes silent in between.
Stream<List<int>> bodyOf(HttpClientResponse response, Uri uri) =>
    response.timeout(
      HttpLimits.idle,
      onTimeout: (sink) => sink
        ..addError(_silent(uri))
        ..close(),
    );

Future<String> textOf(HttpClientResponse response, Uri uri) =>
    bodyOf(response, uri).transform(utf8.decoder).join();

/// Writes the answer into [target], for as long as bytes keep coming. [hash]
/// gets the same bytes, so that a big file is not read again to check it.
/// [body] stands in for [bodyOf], for a caller that can also be stopped.
/// [append] adds to what [target] holds already.
Future<void> saveBody(
  HttpClientResponse response,
  Uri uri,
  File target, {
  void Function(int received)? onReceived,
  Sink<List<int>>? hash,
  Stream<List<int>>? body,
  bool append = false,
}) async {
  final out = await target.open(
    mode: append ? FileMode.append : FileMode.write,
  );
  var received = 0;
  try {
    await for (final chunk in body ?? bodyOf(response, uri)) {
      await out.writeFrom(chunk);
      hash?.add(chunk);
      received += chunk.length;
      onReceived?.call(received);
    }
  } finally {
    // Also after an error: Windows can't delete a file that is still open.
    await out.close();
  }
}

/// Sends [body] for as long as the server keeps taking it: a big file on a
/// slow line needs its time, a server that takes nothing any more fails.
Future<void> sendBody(HttpClientRequest request, Stream<List<int>> body) async {
  const piece = 64 * 1024;
  final stalled = Completer<void>();
  Timer? watch;
  void moved() {
    watch?.cancel();
    watch = Timer(HttpLimits.idle, () {
      if (!stalled.isCompleted) stalled.completeError(_silent(request.uri));
    });
  }

  Stream<List<int>> pieces() async* {
    await for (final chunk in body) {
      for (var at = 0; at < chunk.length; at += piece) {
        moved();
        yield chunk.sublist(at, math.min(at + piece, chunk.length));
      }
    }
  }

  var sent = false;
  moved();
  try {
    await Future.any([request.addStream(pieces()), stalled.future]);
    sent = true;
  } finally {
    watch?.cancel();
    if (!sent) request.abort();
  }
}

/// Downloads [uri] into [target]. Throws an [HttpException] for any answer but
/// 200 and for a server that goes silent; the caller deletes [target] then.
Future<void> downloadWithin(
  HttpClient http,
  Uri uri,
  File target, {
  Map<String, String> headers = const {},
  void Function(double progress)? onProgress,
}) async {
  final response = await sendWithin(http, 'GET', uri, headers: headers);
  if (response.statusCode != 200) {
    throw HttpException('HTTP ${response.statusCode}', uri: uri);
  }
  final total = response.contentLength;
  await saveBody(
    response,
    uri,
    target,
    onReceived: (received) {
      if (total > 0) onProgress?.call(received / total);
    },
  );
}
