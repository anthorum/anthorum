/// A book or PDF open for reading, before anything is in a vault (NU.3):
/// "Not saved yet", "Keep in" and the vault's name with the choice of another one, and
/// "Copy text to my pages".
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:anthorum_core/book_import.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/page_header.dart' show BarTitle;
import 'package:material_ui/material_ui.dart';

import '../import/outside_file.dart';
import '../pdf/pdf_convert.dart' show isReadablePdf;
import '../pdf/pdf_reader_screen.dart';
import 'book_view.dart';

/// Whether a PDF opens at all. A widget test has no PDF engine to ask.
@visibleForTesting
Future<bool> Function(Uint8List bytes) outsidePdfCheck = isReadablePdf;

/// The pages of a PDF with [bar] below them.
@visibleForTesting
Widget Function(Uint8List bytes, String name, Widget? bar) outsidePdfView =
    (bytes, name, bar) => PdfReaderScreen(
      bytes: bytes,
      path: name,
      database: null,
      bottomBar: bar,
    );

/// A vault the file can be kept in.
typedef KeepPlace = ({String id, String name});

// Surface: createBook
// Frame: outside_reader
class OutsideReaderScreen extends StatefulWidget {
  const OutsideReaderScreen({
    super.key,
    required this.file,
    this.places = const [],
    this.place,
    this.onKeep,
    this.onTurnIntoPages,
    this.onRead,
  });

  final OutsideFile file;
  final List<KeepPlace> places;

  /// The id of the open vault, named on the button to begin with.
  final String? place;

  /// Writes the file into that vault; false when that failed. Null for a file
  /// that is kept already: no bar then.
  final Future<bool> Function(String id)? onKeep;

  /// Keeps and converts it; true when the file is in that vault now.
  final Future<bool> Function(String id, VoidCallback closeReader)?
  onTurnIntoPages;

  /// Told once: null when the file opened, else the words on why not.
  final void Function(String? problem)? onRead;

  @override
  State<OutsideReaderScreen> createState() => _OutsideReaderScreenState();
}

/// What the file turned out to be: a book, a PDF, or words on why neither.
typedef _Read = ({BookSource? book, String? problem});

class _OutsideReaderScreenState extends State<OutsideReaderScreen> {
  late final Future<_Read> _read = _open();
  late String? _place = widget.place;
  String? _keptIn;
  var _busy = false;

  Future<_Read> _open() async {
    final file = widget.file;
    const damaged =
        'The file may be damaged or not complete. Get it again '
        'where it came from.';
    try {
      if (file.isPdf) {
        final ok = await outsidePdfCheck(file.bytes);
        return (book: null, problem: ok ? null : damaged);
      }
      return (book: await _readBook(file.bytes, file.name), problem: null);
    } on BookProblem catch (problem) {
      return (book: null, problem: problem.message);
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('read-book', error, stack));
      return (book: null, problem: damaged);
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.onRead case final told?) {
      unawaited(_read.then((read) => told(read.problem)));
    }
  }

  KeepPlace? get _chosen =>
      widget.places.where((p) => p.id == _place).firstOrNull ??
      widget.places.firstOrNull;

  Future<void> _run(Future<bool> Function(String id) action) async {
    final place = _chosen;
    if (place == null || _busy) return;
    setState(() => _busy = true);
    try {
      final kept = await action(place.id);
      if (kept && mounted) setState(() => _keptIn = place.name);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _close() {
    // The person closed it while its text was still copied.
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  Widget? _bar() {
    final keep = widget.onKeep;
    final place = _chosen;
    if (keep == null || place == null) return null;
    final turn = widget.onTurnIntoPages;
    return Material(
      key: const ValueKey('outside-bar'),
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(kSpace8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSpace8),
                child: Text(
                  _keptIn == null ? 'Not saved yet' : 'Kept in $_keptIn',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: kSpace8),
              Wrap(
                spacing: kSpace8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_keptIn == null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: FilledButton(
                            key: const ValueKey('outside-keep'),
                            onPressed: _busy
                                ? null
                                : () => unawaited(_run(keep)),
                            child: Text(
                              'Keep in ${place.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        if (widget.places.length > 1)
                          PopupMenuButton<String>(
                            key: const ValueKey('outside-place'),
                            tooltip: 'Keep it somewhere else',
                            enabled: !_busy,
                            icon: const Icon(Icons.arrow_drop_down),
                            onSelected: (id) => setState(() => _place = id),
                            itemBuilder: (context) => [
                              for (final p in widget.places)
                                CheckedPopupMenuItem(
                                  value: p.id,
                                  checked: p.id == place.id,
                                  child: Text(p.name),
                                ),
                            ],
                          ),
                      ],
                    ),
                  if (turn != null)
                    TextButton(
                      key: const ValueKey('outside-turn'),
                      onPressed: _busy
                          ? null
                          : () => unawaited(_run((id) => turn(id, _close))),
                      child: const Text('Copy text to my pages'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_Read>(
    future: _read,
    builder: (context, read) {
      final name = widget.file.name;
      final data = read.data;
      if (data != null && data.problem == null && widget.file.isPdf) {
        return outsidePdfView(widget.file.bytes, name, _bar());
      }
      final book = data?.book;
      return Scaffold(
        appBar: AppBar(title: BarTitle(book?.title ?? name)),
        body: data == null
            ? const Center(child: LoadingIndicator())
            : book != null
            ? BookView(book: book)
            : AppEmptyState.error(
                title: '$name can\'t be opened',
                hint: data.problem!,
              ),
        bottomNavigationBar: book == null ? null : _bar(),
      );
    },
  );
}

// On its own, so that the isolate gets only what it names.
Future<BookSource> _readBook(Uint8List bytes, String name) =>
    Isolate.run(() => readBook(bytes, name));
