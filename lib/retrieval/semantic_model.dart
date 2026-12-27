import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/storage.dart' show writeFileAtomic;
import 'package:crypto/crypto.dart';

import 'package:anthorum_ui/http_limits.dart';

const kSemanticModelId = 'multilingual-e5-small@ccc66d3/O4';

class SemanticModelFile {
  const SemanticModelFile(this.name, this.bytes, this.sha256);

  final String name;
  final int bytes;
  final String sha256;
}

const kSemanticModelManifest = [
  SemanticModelFile(
    'model_O4.onnx',
    235052531,
    '4654c156f3e4171abc9c716cdb771bf9116455d15ac1aab364aeeede0e3205b0',
  ),
  SemanticModelFile(
    'tokenizer.json',
    17082730,
    '0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39',
  ),
];

class SemanticModelStore {
  SemanticModelStore(
    this.root, {
    List<SemanticModelFile>? manifest,
    String? baseUrl,
  }) : manifest = manifest ?? kSemanticModelManifest,
       baseUrl = baseUrl ?? _base;

  final Directory root;
  final List<SemanticModelFile> manifest;
  final String baseUrl;
  static const _revision = 'ccc66d3bcd826f577e26b9a4072cc5fe3a7ad6a3';
  static const _base =
      'https://huggingface.co/intfloat/multilingual-e5-small/resolve/$_revision/onnx';
  static const _marker = 'verified';

  Future<({String model, String tokenizer})?> installed() async {
    if (!await File('${root.path}/$_marker').exists()) {
      return null;
    }
    for (final item in manifest) {
      final file = File('${root.path}/${item.name}');
      if (!await file.exists() || await file.length() != item.bytes) {
        return null;
      }
    }
    final model = manifest.firstWhere((item) => item.name == 'model_O4.onnx');
    final tokenizer = manifest.firstWhere(
      (item) => item.name == 'tokenizer.json',
    );
    return (
      model: File('${root.path}/${model.name}').path,
      tokenizer: File('${root.path}/${tokenizer.name}').path,
    );
  }

  /// Whether [item] is already here whole, from a download that broke later.
  Future<bool> _here(SemanticModelFile item) async {
    final file = File('${root.path}/${item.name}');
    return await file.exists() &&
        await file.length() == item.bytes &&
        '${await sha256.bind(file.openRead()).first}' == item.sha256;
  }

  Future<void> download({
    /// Called with bytes received across all files and the manifest total.
    void Function(int received, int total)? onProgress,
    bool Function()? cancelled,
    HttpClient Function()? client,
  }) async {
    await root.create(recursive: true);
    await _delete(File('${root.path}/$_marker'));
    final http = (client ?? limitedClient)();
    try {
      final totalBytes = manifest.fold<int>(0, (sum, item) => sum + item.bytes);
      var doneBytes = 0;
      for (final item in manifest) {
        if (cancelled?.call() ?? false) throw _Cancelled();
        final part = File('${root.path}/${item.name}.part');
        final target = File('${root.path}/${item.name}');
        if (await _here(item)) {
          doneBytes += item.bytes;
          onProgress?.call(doneBytes, totalBytes);
          continue;
        }
        // A download that broke goes on where it stopped.
        var kept = await part.exists() ? await part.length() : 0;
        if (kept >= item.bytes) kept = 0;
        final uri = Uri.parse('$baseUrl/${item.name}');
        final response = await sendWithin(
          http,
          'GET',
          uri,
          headers: {
            if (kept > 0) ...{
              HttpHeaders.rangeHeader: 'bytes=$kept-',
              // The place counts bytes of the file, not of a packed answer.
              HttpHeaders.acceptEncodingHeader: 'identity',
            },
          },
        );
        final goesOn =
            kept > 0 &&
            response.statusCode == HttpStatus.partialContent &&
            (response.headers
                    .value(HttpHeaders.contentRangeHeader)
                    ?.startsWith('bytes $kept-') ??
                false);
        if (!goesOn && response.statusCode != HttpStatus.ok) {
          // The server refused the rest: the next try starts from nothing.
          if (response.statusCode == HttpStatus.partialContent ||
              response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
            await _delete(part);
          }
          throw HttpException('download failed: ${response.statusCode}');
        }
        if (!goesOn) kept = 0;
        final digestSink = _DigestSink();
        final converter = sha256.startChunkedConversion(digestSink);
        if (goesOn) await part.openRead().forEach(converter.add);
        var received = kept;
        await saveBody(
          response,
          uri,
          part,
          append: goesOn,
          hash: converter,
          body: _watched(response, cancelled),
          onReceived: (bytes) {
            received = kept + bytes;
            onProgress?.call(doneBytes + received, totalBytes);
          },
        );
        converter.close();
        if (received < item.bytes) {
          throw const HttpException('The download broke off. Try again.');
        }
        if (received != item.bytes || digestSink.value != item.sha256) {
          await _delete(part);
          throw StateError('verification failed for ${item.name}');
        }
        await _delete(target);
        await part.rename(target.path);
        doneBytes += item.bytes;
      }
      await writeFileAtomic(
        File('${root.path}/$_marker'),
        utf8.encode('verified\n'),
      );
    } catch (error) {
      if (error is _Cancelled) {
        for (final item in manifest) {
          await _delete(File('${root.path}/${item.name}.part'));
        }
      }
      await _delete(File('${root.path}/$_marker'));
      rethrow;
    } finally {
      http.close(force: true);
    }
  }
}

/// [bytes], ended by [cancelled] or by a server that went silent. Both are
/// looked at each half second, not only when bytes arrive.
Stream<List<int>> _watched(
  Stream<List<int>> bytes,
  bool Function()? cancelled,
) async* {
  const step = Duration(milliseconds: 500);
  final silence = Stopwatch()..start();
  final watched = bytes.timeout(
    step,
    onTimeout: (sink) {
      if (cancelled?.call() ?? false) {
        sink.addError(_Cancelled());
      } else if (silence.elapsed > HttpLimits.idle) {
        sink.addError(
          const HttpException('The server stopped answering. Try again later.'),
        );
      }
    },
  );
  await for (final part in watched) {
    if (cancelled?.call() ?? false) throw _Cancelled();
    silence.reset();
    yield part;
  }
}

Future<void> _delete(File file) async {
  if (await file.exists()) await file.delete();
}

class _DigestSink implements Sink<Digest> {
  String value = '';
  @override
  void add(Digest data) => value = data.toString();
  @override
  void close() {}
}

class _Cancelled implements Exception {}
