/// Native Typst typesetting compiler for Flutter.
///
/// Compiles [Typst](https://typst.app) markup natively via Rust FFI —
/// no WASM, no WebView, no server, no subprocess.
///
/// ### Quick start
/// ```dart
/// // 1. Compile to PDF
/// final compiler = await TypstCompiler.create();
/// final doc = await compiler.compile(source: r'= Hello, Typst!');
/// final pdf = await doc.exportPdf(); // the raw PDF bytes
/// doc.dispose(); // both hold memory outside Dart
/// compiler.dispose(); // or keep it for the next text
///
/// // 2. Render a page as a Flutter widget (live reload)
/// TypstDocumentViewer(source: myMarkupString)
/// ```
library;

// The app draws formulas from the engine's SVG (lib/rich_editor/math_view.dart).
export 'package:flutter_svg/flutter_svg.dart' show SvgPicture;
export 'src/compiler.dart';
export 'src/document.dart';
export 'src/exceptions.dart';
export 'src/markdown_import.dart';
export 'src/rust/api/markdown_import.dart'
    show MarkdownImportDiagnostic, MarkdownTypstResult;
export 'src/rust/api/vault_import.dart' show VaultNoteProperty, VaultNoteResult;
export 'src/vault_import.dart';
export 'src/rust/api/typst.dart' show TypstDiagnostic;
export 'src/rust/api/embedding.dart' show EmbeddingResult, embed;
export 'src/widgets/typst_document_viewer.dart';
export 'src/widgets/typst_view.dart';

export 'src/p2p_tunnel.dart';
