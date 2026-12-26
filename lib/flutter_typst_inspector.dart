import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum_core/scanner.dart';
import 'package:typst_flutter/typst_flutter.dart';

/// [source] as the metadata query compiles it. The sources of a citation are
/// not in the page (Preview adds them), and one `@key` the page can't resolve
/// would fail the whole query, so references are left out. On the first line:
/// line numbers in an error stay right.
String metadataQuerySource(String source) =>
    '#show ref: none;#show cite: none;$source';

class FlutterTypstInspector
    implements TypstInspector, RecoverableInspector, BaseFilesInspector {
  FlutterTypstInspector._(this._compiler);

  TypstCompiler _compiler;
  Map<String, Uint8List>? _baseFiles;

  static Future<FlutterTypstInspector> create() async =>
      FlutterTypstInspector._(await TypstCompiler.create());

  @override
  Future<void> setBaseFiles(Map<String, Uint8List> files) async {
    _baseFiles = files;
    await _compiler.setBaseFiles(files);
  }

  /// Rebuilds the native engine after a compile has wedged it. The old engine
  /// keeps its (leaked) write lock, so we drop it and swap in a fresh one;
  /// `create()` only allocates the engine — `RustLib.init()` already ran — so
  /// this is cheap enough to do mid-scan. The fresh engine starts with an
  /// empty VFS, so the scan's base files are re-installed before it serves
  /// its next query.
  @override
  Future<void> recover() async {
    final old = _compiler;
    _compiler = await TypstCompiler.create();
    old.dispose();
    final base = _baseFiles;
    if (base != null) await _compiler.setBaseFiles(base);
  }

  @override
  Future<List<TypstMetadataRecord>> inspect(TypstDocumentInput input) async {
    // The scan goes on without this page then; so must the engine.
    final late = Timer(typstInspectTimeout, _compiler.stop);
    final TypstDocument document;
    try {
      document = await _compiler.compile(
        source: metadataQuerySource(input.source),
        files: input.files,
      );
    } finally {
      late.cancel();
    }
    try {
      return decodeTypstMetadataRecords(
        await _compiler.query(document: document, selector: 'metadata'),
      );
    } finally {
      document.dispose();
    }
  }

  void dispose() => _compiler.dispose();
}
