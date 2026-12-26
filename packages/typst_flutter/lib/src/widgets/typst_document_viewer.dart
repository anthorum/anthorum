import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:typst_flutter/src/compiler.dart';
import 'package:typst_flutter/src/document.dart';
import 'package:typst_flutter/src/exceptions.dart';
import 'package:typst_flutter/src/widgets/typst_view.dart';

/// A scrollable, multi-page viewer for a Typst document.
///
/// This widget compiles the Typst source **once** and lazily renders pages as
/// they are scrolled into view.
///
/// ```dart
/// TypstDocumentViewer(source: myMarkup)
/// ```
class TypstDocumentViewer extends StatefulWidget {
  /// Creates a [TypstDocumentViewer] that manages its own compilation.
  const TypstDocumentViewer({
    required this.source,
    super.key,
    this.files,
    this.inputs,
    this.date,
    this.pixelsPerPt = 2.0,
    this.loadingBuilder,
    this.errorBuilder,
    this.pageSpacing = 8.0,
    this.pageElevation = 2.0,
  });

  /// The Typst markup source to compile and render.
  final String source;

  /// String values exposed to Typst through `sys.inputs`.
  final Map<String, String>? inputs;

  /// Virtual files (images, data, includes) the markup may reference,
  /// keyed by the virtual path used in the markup.
  final Map<String, Uint8List>? files;

  /// The date to inject for `#datetime.today()`.
  final DateTime? date;

  /// Density for the raster fallback.
  final double pixelsPerPt;

  /// Builder for the loading state shown while the compiler is running.
  final WidgetBuilder? loadingBuilder;

  /// Builder for the error state shown when an error occurs.
  ///
  /// Receives the [BuildContext] and the [TypstException] that caused the
  /// failure. Inspect the concrete type to distinguish between compile
  /// errors ([TypstCompileException]) and render errors
  /// ([TypstRenderException]).
  final Widget Function(BuildContext context, TypstException error)?
  errorBuilder;

  /// Spacing between pages in the list.
  final double pageSpacing;

  /// Elevation of the page cards.
  final double pageElevation;

  @override
  State<TypstDocumentViewer> createState() => _TypstDocumentViewerState();
}

class _TypstDocumentViewerState extends State<TypstDocumentViewer> {
  Future<TypstCompiler>? _compiler;

  /// Counts compiles: only the newest one may change what is shown.
  int _generation = 0;
  bool _loading = true;
  TypstException? _error;
  TypstDocument? _ownedDocument;

  bool _didInit = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInit) {
      _didInit = true;
      unawaited(_compileDocument());
    }
  }

  @override
  void didUpdateWidget(TypstDocumentViewer old) {
    super.didUpdateWidget(old);
    if (widget.source != old.source ||
        widget.date != old.date ||
        !mapEquals(widget.inputs, old.inputs) ||
        !_sameFiles(widget.files, old.files)) {
      unawaited(_compileDocument());
    }
  }

  /// The parent makes `files` again on every build, bytes included, and two
  /// byte lists with the same content are not `==`: without this look at the
  /// bytes any rebuild around the page would draw it from the start.
  static bool _sameFiles(
    Map<String, Uint8List>? files,
    Map<String, Uint8List>? old,
  ) {
    if (identical(files, old)) return true;
    if (files == null || old == null || files.length != old.length) {
      return false;
    }
    for (final MapEntry(:key, :value) in files.entries) {
      if (!listEquals(value, old[key])) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _ownedDocument?.dispose();
    _compiler?.then((compiler) => compiler.dispose()).ignore();
    super.dispose();
  }

  Future<void> _compileDocument() async {
    final generation = ++_generation;
    bool stale() => !mounted || generation != _generation;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final TypstCompiler compiler;
      try {
        compiler = await (_compiler ??= TypstCompiler.create());
      } on Object {
        _compiler = null; // The next compile tries again.
        rethrow;
      }
      // Newer text arrived meanwhile: its own compile is on the way.
      if (stale()) return;
      // The page as it was a moment ago is of no use now.
      compiler.stop();
      final doc = await compiler.compile(
        source: widget.source,
        files: widget.files,
        inputs: widget.inputs,
        date: widget.date,
      );

      // Disposed, or overtaken by a newer compile: release the document.
      if (stale()) {
        doc.dispose();
        return;
      }

      final previousDoc = _ownedDocument;
      setState(() {
        _ownedDocument = doc;
        _loading = false;
      });
      previousDoc?.dispose();
    } on TypstException catch (e) {
      if (stale()) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    } on Object catch (e) {
      if (stale()) return;
      setState(() {
        _error = TypstRenderException(e.toString());
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return widget.loadingBuilder?.call(context) ??
          const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return widget.errorBuilder?.call(context, _error!) ??
          Center(
            child: Text(
              _error.toString(),
              style: const TextStyle(color: Colors.red),
            ),
          );
    }

    final doc = _ownedDocument;
    if (doc == null) return const SizedBox.shrink();

    return ListView.separated(
      padding: EdgeInsets.symmetric(vertical: widget.pageSpacing),
      itemCount: doc.pageCount,
      separatorBuilder: (context, index) =>
          SizedBox(height: widget.pageSpacing),
      itemBuilder: (context, index) => Padding(
        padding: EdgeInsets.symmetric(horizontal: widget.pageSpacing),
        child: Card(
          elevation: widget.pageElevation,
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          child: TypstView(
            document: doc,
            pageIndex: index,
            pixelsPerPt: widget.pixelsPerPt,
          ),
        ),
      ),
    );
  }
}
