import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_scan/anthorum_scan.dart';

import '../table/content_list.dart';
import '../table/content_picture.dart';
import '../vault_storage.dart' show deviceLocalStorage;
import '../widgets/app_icons.dart';
import '../widgets/constants.dart';
import '../widgets/ds/app_empty_state.dart';
import '../widgets/loading.dart';
import '../widgets/picture_split.dart';
import '../widgets/picture_viewer.dart';
import '../widgets/snack.dart';
import 'scan_camera.dart';
import 'scan_keep.dart';
import 'scan_lists.dart';

export 'scan_lists.dart' show ScanListHost;

/// Digitisation extension (DS.3–DS.8): collections of paper scans in this
/// vault. Plan: docs/plans/2026-12-14-digitisation-extension-plan.md.
class DigitisationScreen extends StatefulWidget {
  const DigitisationScreen({
    super.key,
    required this.storage,
    this.pickPhotos,
    this.cameraFactory,
    this.host = const ScanListHost(),
  });

  final VaultStorage storage;

  /// Photos to import (JPEG/PNG bytes); null hides Import.
  final Future<List<Uint8List>> Function()? pickPhotos;

  /// The camera for the Scan screen; null hides Scan (desktops).
  final ScanCamera Function()? cameraFactory;

  final ScanListHost host;

  @override
  State<DigitisationScreen> createState() => _DigitisationScreenState();
}

String scanCountsLine(Map<String, int> counts) {
  final total = counts.values.fold(0, (a, b) => a + b);
  if (total == 0) return 'No scans yet';
  const order = ['new', 'read', 'reviewed', 'sent', 'skip'];
  const names = {'skip': 'skipped'};
  return [
    '$total ${total == 1 ? 'scan' : 'scans'}',
    for (final key in order)
      if ((counts[key] ?? 0) > 0) '${counts[key]} ${names[key] ?? key}',
  ].join(' · ');
}

/// Counts by status (and `skip`), as [ScanArchive.counts] gives them.
Map<String, int> scanCounts(Iterable<ScanRecord> records) {
  final out = <String, int>{};
  for (final record in records) {
    final key = record.skip != null ? 'skip' : record.status.label;
    out[key] = (out[key] ?? 0) + 1;
  }
  return out;
}

const _fieldNames = {
  'out_on': 'taken on',
  'back_on': 'returned on',
  'name': 'name',
  'student_number': 'student number',
  'course': 'course',
  'lines': 'items',
};

/// The reader's accuracy over reviewed scans, or null before any review.
String? scanAccuracyLine(ScanAccuracy accuracy) {
  final share = accuracy.share;
  if (share == null) return null;
  final fixed = accuracy.byField.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return [
    'Reader right on ${(share * 100).round()}% of fields '
        '(${accuracy.scans} checked)',
    '${accuracy.perfect} with no fix',
    if (fixed.isNotEmpty)
      'most fixed: ${_fieldNames[fixed.first.key] ?? fixed.first.key}',
  ].join(' · ');
}

class _DigitisationScreenState extends State<DigitisationScreen> {
  late final archive = ScanArchive(
    widget.storage,
    summaries: deviceLocalStorage(widget.storage),
  );
  List<ScanShelf>? _collections;
  Object? _error;
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final list = <ScanShelf>[];
      for (final collection in await archive.collections(now: true)) {
        final scans = await archive.scans(collection.id, now: true);
        list.add((collection, scanCounts(scans), scans));
      }
      if (mounted) {
        setState(() {
          _collections = list;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _newCollection() async {
    final made = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const NewCollectionDialog(),
    );
    if (made == null) return;
    try {
      final collection = await archive.createCollection(made.$1, type: made.$2);
      await _load();
      if (mounted) await _open(collection);
    } catch (error) {
      if (mounted) {
        showSnack(context, 'Could not create the collection: $error');
      }
    }
  }

  Future<void> _open(
    ScanCollection collection, [
    List<ScanRecord>? scans,
  ]) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => CollectionScreen(
          archive: archive,
          collection: collection,
          initialScans: scans,
          pickPhotos: widget.pickPhotos,
          cameraFactory: widget.cameraFactory,
          host: widget.host,
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final collections = _collections;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Digitisation'),
        actions: [
          if (collections != null && collections.isNotEmpty)
            _SearchButton(
              open: _searching,
              onPressed: () => setState(() => _searching = !_searching),
            ),
          IconButton(
            tooltip: 'New collection',
            icon: const Icon(Icons.add),
            onPressed: _newCollection,
          ),
        ],
      ),
      body: SafeArea(
        child: collections == null && _error != null
            ? _ReadError(
                error: _error!,
                onRetry: () {
                  setState(() => _error = null);
                  unawaited(_load());
                },
              )
            : collections == null
            ? const Center(child: LoadingIndicator())
            : collections.isEmpty
            ? AppEmptyState(
                icon: AppIcons.scan,
                title: 'No collections yet',
                hint:
                    'A collection holds the scans of one kind of paper, '
                    'such as the lab loan forms.',
                primaryAction: FilledButton(
                  onPressed: _newCollection,
                  child: const Text('New collection'),
                ),
              )
            : ContentList<ScanShelf>(
                name: 'scan-collections',
                title: 'Collections',
                icon: AppIcons.scan,
                items: collections,
                fields: scanCollectionFields(),
                pathOf: (shelf) => scanCollectionNotePath(shelf.$1.id),
                onOpen: (shelf) => _open(shelf.$1, shelf.$3),
                chipFields: const ['type'],
                cardOf: (context, shelf) => ContentCard(
                  leading: Icon(_collectionIcon(shelf.$1)),
                  title: shelf.$1.name,
                  subtitle: scanCountsLine(shelf.$2),
                  onOpen: () => _open(shelf.$1, shelf.$3),
                ),
                pictureOf: (shelf) =>
                    Icon(_collectionIcon(shelf.$1), size: kIcon),
                emptyTitle: 'No collections yet',
                emptyHint: 'A collection holds the scans of one kind of paper.',
                storage: widget.storage,
                prefs: widget.host.prefs?.call() ?? const {},
                onPrefsChanged: widget.host.onPrefsChanged,
                searchOpen: _searching,
              ),
      ),
    );
  }
}

IconData _collectionIcon(ScanCollection collection) =>
    collection.readsLoanForms ? AppIcons.lab : AppIcons.scan;

/// Opens and closes the search field of the list below.
class _SearchButton extends StatelessWidget {
  const _SearchButton({required this.open, required this.onPressed});

  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: open ? 'Close search' : 'Search',
    icon: Icon(open ? AppIcons.close : Icons.search),
    onPressed: onPressed,
  );
}

/// Name and type of a new collection.
class NewCollectionDialog extends StatefulWidget {
  const NewCollectionDialog({super.key});

  @override
  State<NewCollectionDialog> createState() => _NewCollectionDialogState();
}

class _NewCollectionDialogState extends State<NewCollectionDialog> {
  final _name = TextEditingController();
  String _type = 'loan-form';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final name = _name.text.trim();
    if (name.isEmpty || scanCollectionSlug(name).isEmpty) return;
    Navigator.pop(context, (name, _type));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New collection'),
    content: SizedBox(
      width: double.maxFinite,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Name',
              border: kFieldBorder,
            ),
            onSubmitted: (_) => _create(),
          ),
          const SizedBox(height: kSpace16),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'loan-form', label: Text('Loan forms')),
              ButtonSegment(value: 'paper', label: Text('Any paper')),
            ],
            selected: {_type},
            onSelectionChanged: (value) => setState(() => _type = value.first),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _create, child: const Text('Create')),
    ],
  );
}

String scanTitle(ScanRecord record) {
  final name = record.fields['name'];
  if (name is String && name.trim().isNotEmpty) return name.trim();
  if (record.source case final source?) return source;
  final c = record.created;
  String two(int v) => v.toString().padLeft(2, '0');
  return 'Scan ${c.year}-${two(c.month)}-${two(c.day)} ${two(c.hour)}:${two(c.minute)}';
}

/// When the photo was taken (or imported): `2026-12-14 18:30`.
String scanTakenLine(ScanRecord record) {
  final c = record.created;
  String two(int v) => v.toString().padLeft(2, '0');
  return '${c.year}-${two(c.month)}-${two(c.day)} ${two(c.hour)}:${two(c.minute)}';
}

/// The list line under a scan: its state and, unless the title already
/// is the time, when the photo was taken.
String scanListLine(ScanRecord record) {
  final taken = scanTakenLine(record);
  // The chip's word: the longer one leaves no room for the time on a phone.
  final status = record.skip == null && record.status == ScanStatus.read
      ? scanStage(record)
      : scanStatusLine(record);
  return scanTitle(record).endsWith(taken) ? status : '$status · $taken';
}

String scanStatusLine(ScanRecord record) => switch (record) {
  ScanRecord(skip: final reason?) => 'Skipped: $reason',
  ScanRecord(status: ScanStatus.fresh) => 'Waiting for the reader',
  ScanRecord(status: ScanStatus.read) => 'Read, check it',
  ScanRecord(status: ScanStatus.reviewed) => 'Reviewed',
  ScanRecord(status: ScanStatus.sent) => 'Sent to the lab archive',
};

/// One collection: its scans as cards, table or board, newest first until
/// sorted, with Scan and Import.
class CollectionScreen extends StatefulWidget {
  const CollectionScreen({
    super.key,
    required this.archive,
    required this.collection,
    this.initialScans,
    this.pickPhotos,
    this.cameraFactory,
    this.host = const ScanListHost(),
  });

  final ScanArchive archive;
  final ScanCollection collection;
  final List<ScanRecord>? initialScans;
  final Future<List<Uint8List>> Function()? pickPhotos;
  final ScanCamera Function()? cameraFactory;
  final ScanListHost host;

  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  List<ScanRecord>? _scans;
  Object? _error;
  bool _searching = false;
  late final _keep = ScanKeep(widget.archive.storage);

  /// Pages that could not be stored; Try again and the next opening do it.
  final _unsaved = <KeptPage>[];

  @override
  void initState() {
    super.initState();
    // The shelf just read these for its counts. Paint them while refreshing
    // changes made by the reader since then.
    _scans = widget.initialScans;
    unawaited(_load());
    unawaited(_storeLeft());
  }

  @override
  void dispose() {
    _unsaved.forEach(_keep.release);
    super.dispose();
  }

  /// Reading a large collection takes seconds, so a removed page and its Undo
  /// change the list by themselves. What was read before or during such a
  /// change is old: it is dropped and read again after the last change.
  int _turn = 0, _changes = 0;
  bool _reading = false, _readAgain = false;

  Future<void> _load() async {
    if (_changes > 0) {
      _readAgain = true;
      return;
    }
    final turn = ++_turn;
    _reading = true;
    try {
      final scans = await widget.archive.scans(widget.collection.id, now: true);
      if (mounted && turn == _turn) {
        setState(() {
          _scans = scans;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted && turn == _turn) setState(() => _error = error);
    } finally {
      if (turn == _turn) _reading = false;
    }
  }

  /// Shows [shown] now and runs [work] on the files.
  Future<T> _change<T>(
    List<ScanRecord> Function(List<ScanRecord> scans) shown,
    Future<T> Function() work,
  ) async {
    if (_reading) _readAgain = true;
    _reading = false;
    _turn++;
    _changes++;
    if (mounted) setState(() => _scans = shown(_scans ?? const []));
    try {
      return await work();
    } catch (_) {
      _readAgain = true;
      rethrow;
    } finally {
      _changes--;
      if (_changes == 0 && _readAgain) {
        _readAgain = false;
        if (mounted) unawaited(_load());
      }
    }
  }

  Future<Uint8List?> _picture(String path) async {
    try {
      return await widget.archive.storage.readBytes(path);
    } catch (_) {
      return null;
    }
  }

  final _storing = <Future<void>>{};

  Future<void> _save(PendingScan pending) {
    late final Future<void> job;
    job = () async {
      Uint8List original, page;
      try {
        final result = await pending.result;
        (original, page) = (result.original, result.page);
      } catch (_) {
        // Not flattened: the photo as it was taken is better than nothing.
        final photo = pending.photo;
        if (photo == null) rethrow;
        original = page = photo;
      }
      await _store(await _keep.page(widget.collection.id, original, page));
    }().whenComplete(() => _storing.remove(job));
    _storing.add(job);
    return job;
  }

  Future<void> _store(KeptPage page) async {
    try {
      await widget.archive.addScan(
        widget.collection,
        original: page.original,
        page: page.page,
      );
    } catch (_) {
      if (mounted) {
        _unsaved.add(page);
      } else {
        _keep.release(page);
      }
      rethrow;
    }
    await _keep.drop(page);
  }

  /// Pages an earlier visit could not store, or was closed on.
  Future<void> _storeLeft() async {
    final left = await _keep.left(widget.collection.id);
    if (left.isEmpty) return;
    if (!mounted) return left.forEach(_keep.release);
    _unsaved.addAll(left);
    await _storeUnsaved();
  }

  /// Tries the pages in [_unsaved] again and says how it went.
  Future<void> _storeUnsaved() async {
    final pages = List.of(_unsaved);
    _unsaved.clear();
    var saved = 0;
    for (final page in pages) {
      try {
        await _store(page);
        saved++;
      } catch (_) {
        // In _unsaved again.
      }
    }
    await _load();
    _tellSaved(saved);
  }

  void _tellSaved(int saved) {
    if (!mounted) return;
    String pages(int n) => '$n ${n == 1 ? 'page' : 'pages'}';
    if (_unsaved.isNotEmpty) {
      showSnack(
        context,
        'Could not save ${pages(_unsaved.length)}. '
        '${_unsaved.length == 1 ? 'It is' : 'They are'} kept on this device.',
        action: SnackBarAction(
          label: 'Try again',
          onPressed: () => unawaited(_storeUnsaved()),
        ),
        persist: true,
      );
    } else if (saved > 0) {
      showSnack(context, '${pages(saved)} saved');
    }
  }

  Future<void> _scan() async {
    final factory = widget.cameraFactory;
    if (factory == null) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => CaptureScreen(camera: factory(), onSave: _save),
      ),
    );
    // Pages taken last may still be flattening. Those that fail are in
    // [_unsaved].
    await Future.wait([
      for (final job in _storing.toList()) job.catchError((_) {}),
    ]);
    await _load();
    _tellSaved(0);
  }

  Future<void> _import() async {
    final photos = await widget.pickPhotos?.call() ?? const [];
    var saved = 0;
    for (final photo in photos) {
      if (!mounted) return;
      final pending = await Navigator.push<PendingScan>(
        context,
        MaterialPageRoute(builder: (_) => PageCheckScreen(photo: photo)),
      );
      if (pending == null) break;
      try {
        await _save(pending);
        saved++;
      } catch (_) {
        // In [_unsaved]; the other photos go on.
      }
    }
    await _load();
    _tellSaved(saved);
  }

  /// Deletes the scan at once and offers Undo, which writes its files back
  /// (the shared removal rule, docs/design-system.md → Removing).
  Future<void> _delete(ScanRecord record) async {
    List<ScanRecord> without(List<ScanRecord> scans) => [
      for (final scan in scans)
        if (scan.id != record.id) scan,
    ];
    // Newest first, as the archive reads them.
    List<ScanRecord> withIt(List<ScanRecord> scans) =>
        [...without(scans), record]
          ..sort((a, b) => b.created.compareTo(a.created));

    final files = _change(without, () => widget.archive.deleteScan(record));
    void putBack() => unawaited(
      _change(withIt, () async {
        await widget.archive.restoreScan(await files);
      }).catchError((Object error) {
        if (!mounted) return;
        // The files are only in memory now: stays until answered.
        showSnack(
          context,
          'Could not put the page back: $error',
          action: SnackBarAction(label: 'Try again', onPressed: putBack),
          persist: true,
        );
      }),
    );
    showUndoSnack(
      context,
      'Removed ${scanTitle(record)}',
      putBack,
      // A deleted photo can't be taken again: time to notice the slip.
      duration: const Duration(seconds: 10),
    );
    try {
      await files;
    } catch (error) {
      if (!mounted) return;
      setState(() => _scans = withIt(_scans ?? const []));
      ScaffoldMessenger.of(context).hideCurrentSnackBar(); // its Undo
      showSnack(context, 'Could not delete the page: $error');
    }
  }

  /// Scans a person still has to check, in list order (never the empty
  /// form a form collection's fields came from).
  List<ScanRecord> _toCheck(Iterable<ScanRecord> scans) => [
    for (final scan in scans)
      if (scan.skip == null &&
          scan.status == ScanStatus.read &&
          scan.id != widget.collection.template)
        scan,
  ];

  /// Opens [record]; when it is done the next scan to check follows.
  Future<void> _review(ScanRecord record) async {
    final scans = _scans ?? const <ScanRecord>[];
    final after = scans.skipWhile((s) => s.id != record.id).skip(1);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ScanReviewScreen(
          archive: widget.archive,
          collection: widget.collection,
          record: record,
          queue: _toCheck(after),
          scans: scans,
        ),
      ),
    );
    await _load();
  }

  /// How well the reader does, above the first card; the chips count the rest.
  Widget? _accuracy(BuildContext context, List<ScanRecord> scans) {
    if (!widget.collection.readsLoanForms && !widget.collection.readsOwnForm) {
      return null;
    }
    final line = scanAccuracyLine(ScanAccuracy.of(scans));
    if (line == null) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(kSpace16, kSpace8, kSpace16, kSpace8),
      child: Text(
        line,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  bool _isTemplate(ScanRecord record) =>
      record.id == widget.collection.template;

  List<ListAction> _actions(ScanRecord record) => [
    ListAction('Open', Icons.open_in_new, () => unawaited(_review(record))),
    if (!_isTemplate(record))
      ListAction(
        'Delete page',
        AppIcons.delete,
        () => unawaited(_delete(record)),
        destructive: true,
      ),
  ];

  Widget _page(ScanRecord record, double size) => ContentPicture(
    key: ValueKey('scan-picture-${record.id}'),
    path: scanPagePath(record.collection, record.id),
    icon: AppIcons.scan,
    imageResolver: _picture,
    size: size,
  );

  @override
  Widget build(BuildContext context) {
    final scans = _scans;
    final toCheck = scans == null ? const <ScanRecord>[] : _toCheck(scans);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.collection.name),
        actions: [
          if (scans != null && scans.isNotEmpty)
            _SearchButton(
              open: _searching,
              onPressed: () => setState(() => _searching = !_searching),
            ),
          if (widget.pickPhotos != null)
            IconButton(
              tooltip: 'Import photos',
              icon: const Icon(AppIcons.photoImport),
              onPressed: _import,
            ),
          if (widget.cameraFactory != null)
            IconButton(
              tooltip: 'Scan',
              icon: const Icon(AppIcons.scan),
              onPressed: _scan,
            ),
        ],
      ),
      floatingActionButton: toCheck.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _review(toCheck.first),
              icon: const Icon(AppIcons.checkNext),
              label: const Text('Check next'),
            ),
      body: SafeArea(
        child: scans == null && _error != null
            ? _ReadError(
                error: _error!,
                onRetry: () {
                  setState(() => _error = null);
                  unawaited(_load());
                },
              )
            : scans == null
            ? const Center(child: LoadingIndicator())
            : scans.isEmpty
            ? AppEmptyState(
                icon: AppIcons.scan,
                title: 'No scans yet',
                hint: widget.cameraFactory != null
                    ? 'Scan a page with the camera; the page is found and flattened for you.'
                    : 'Import photos of the pages; each is found and flattened for you.',
              )
            : ContentList<ScanRecord>(
                // Each collection has its own columns, so its own views.
                name: 'scans-${widget.collection.id}',
                title: 'Scans',
                icon: AppIcons.scan,
                items: scans,
                fields: scanFields(
                  widget.collection,
                  scans,
                  titleOf: scanTitle,
                ),
                pathOf: (scan) => scanNotePath(scan.collection, scan.id),
                modifiedOf: (scan) =>
                    (scan.reviewedAt ?? scan.created).millisecondsSinceEpoch,
                onOpen: _review,
                chipFields: const ['status'],
                cardOf: (context, scan) => ContentCard(
                  leading: _page(scan, kMinTapTarget),
                  title: scanTitle(scan),
                  subtitle: _isTemplate(scan)
                      ? 'Empty form: the fields come from it'
                      : scanListLine(scan),
                  actions: () => _actions(scan),
                  onOpen: () => _review(scan),
                ),
                pictureOf: (scan) => _page(scan, kMinTapTarget - kSpace8),
                actionsOf: _actions,
                top: [?_accuracy(context, scans)],
                emptyTitle: 'No scans yet',
                emptyHint: 'Pages you scan or import show here.',
                storage: widget.archive.storage,
                prefs: widget.host.prefs?.call() ?? const {},
                onPrefsChanged: widget.host.onPrefsChanged,
                searchOpen: _searching,
                searchPaths: widget.host.searchPaths,
              ),
      ),
    );
  }
}

/// The scans could not be read: says so instead of a spinner without end.
class _ReadError extends StatelessWidget {
  const _ReadError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => AppEmptyState.error(
    title: 'Could not read the scans',
    hint: 'The folder may be busy or not reachable now.',
    details: '$error',
    primaryAction: FilledButton(onPressed: onRetry, child: const Text('Retry')),
  );
}

/// Paints a page outline given in frame-relative coordinates (0..1).
class _OutlinePainter extends CustomPainter {
  _OutlinePainter(this.quad, this.color, {this.handles = false});
  final Quad? quad;
  final Color color;
  final bool handles;

  @override
  void paint(Canvas canvas, Size size) {
    final q = quad;
    if (q == null) return;
    final points = [
      for (final p in q.points) Offset(p.x * size.width, p.y * size.height),
    ];
    final path = Path()..addPolygon(points, true);
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.18)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    if (handles) {
      for (final p in points) {
        canvas.drawCircle(p, kSpace12, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_OutlinePainter old) =>
      old.quad != quad || old.color != color || old.handles != handles;
}

/// The camera with the page outline found live; takes the page when the
/// outline holds still, or on the shutter (DS.5).
class CaptureScreen extends StatefulWidget {
  const CaptureScreen({
    super.key,
    required this.camera,
    required this.onSave,
    this.initialSaved = 0,
  });

  final ScanCamera camera;

  /// Pages already saved in this session (the title counts on from it).
  final int initialSaved;

  /// Stores a page; [PendingScan.result] may still be flattening, so the
  /// camera is ready for the next page at once.
  final Future<void> Function(PendingScan scan) onSave;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

/// How the Scan screen takes pages: by hand, when the page holds still,
/// or hands-free (phone on a stand): taken when still, then saved after a
/// short countdown unless you touch the check screen, while you change
/// the sheet.
enum CaptureMode { manual, auto, handsFree3, handsFree5 }

extension on CaptureMode {
  Duration? get countdown => switch (this) {
    CaptureMode.handsFree3 => const Duration(seconds: 3),
    CaptureMode.handsFree5 => const Duration(seconds: 5),
    _ => null,
  };
  String get label => switch (this) {
    CaptureMode.manual => 'By hand',
    CaptureMode.auto => 'Auto capture',
    CaptureMode.handsFree3 => 'Hands-free, 3 s',
    CaptureMode.handsFree5 => 'Hands-free, 5 s',
  };
}

class _CaptureScreenState extends State<CaptureScreen> {
  /// Kept while the app runs: the next session starts the same way.
  static CaptureMode _lastMode = CaptureMode.auto;

  StreamSubscription<GrayFrame>? _frames;
  var _live = AutoCapture();
  double? _frameAspect;
  bool _detecting = false;
  bool _torch = false;
  List<double> _zooms = const [];
  double _zoom = 1;
  late int _saved = widget.initialSaved;
  bool _busy = false;
  CaptureMode _mode = _lastMode;
  bool get _auto => _mode != CaptureMode.manual;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await widget.camera.start();
      _frames = widget.camera.frames.listen(_onFrame);
      final zooms = await widget.camera.zoomSteps();
      if (mounted) setState(() => _zooms = zooms);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  /// Detection runs off the UI thread; frames that arrive meanwhile are
  /// skipped, so the preview never stutters.
  Future<void> _onFrame(GrayFrame frame) async {
    if (_busy || _detecting) return;
    _detecting = true;
    final previous = _live.previous?.scaleXY(
      frame.width.toDouble(),
      frame.height.toDouble(),
    );
    (Quad, Float32List)? found;
    try {
      found = await _detectInFrame(frame, previous);
    } finally {
      _detecting = false;
    }
    if (!mounted || _busy) return;
    _frameAspect = frame.width / frame.height;
    final take = _live.add(
      found?.$1.scaleXY(1 / frame.width, 1 / frame.height),
      signature: found?.$2,
    );
    setState(() {});
    if (_auto && take) unawaited(_capture());
  }

  Future<void> _capture() async {
    if (_busy) return;
    setState(() => _busy = true);
    final hint = _live.previous ?? _live.shown, hintAspect = _frameAspect;
    _live.taken();
    final countdown = _mode.countdown;
    try {
      final photo = await widget.camera.takePicture();
      if (!mounted) return;
      final pending = await Navigator.push<PendingScan>(
        context,
        MaterialPageRoute(
          builder: (_) => PageCheckScreen(
            photo: photo,
            hint: hint,
            hintAspect: hintAspect,
            autoSave: countdown,
          ),
        ),
      );
      if (pending != null) unawaited(_store(pending));
      // Hands-free: the sheet was changed during the countdown, unseen by
      // the camera, so the next steady page is a new one.
      if (countdown != null && pending != null) _live = AutoCapture();
    } catch (error) {
      if (mounted) showSnack(context, 'Could not take the page: $error');
    } finally {
      // The camera rests while the page is checked (less heat).
      await widget.camera.resume();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Flattening and storing run while the camera looks for the next page.
  Future<void> _store(PendingScan pending) async {
    try {
      await widget.onSave(pending);
      if (mounted) setState(() => _saved++);
    } catch (error) {
      if (mounted) showSnack(context, 'Could not save the page: $error');
    }
  }

  Future<void> _toggleTorch() async {
    final on = !_torch;
    final done = await widget.camera.setTorch(on);
    if (!mounted) return;
    if (done) {
      setState(() => _torch = on);
    } else {
      showSnack(context, 'This camera has no flashlight');
    }
  }

  /// Steps 1x, 2x, 3x ... and back to 1x. A page the phone fills less of
  /// keeps the camera out of its own shadow and lets a telephoto lens in.
  Future<void> _nextZoom() async {
    if (_zooms.length < 2) return;
    final i = _zooms.indexOf(_zoom);
    final next = _zooms[(i + 1) % _zooms.length];
    try {
      await widget.camera.setZoom(next);
      if (mounted) setState(() => _zoom = next);
    } catch (error) {
      if (mounted) showSnack(context, 'Could not zoom: $error');
    }
  }

  String get _zoomLabel =>
      '${_zoom == _zoom.roundToDouble() ? _zoom.round() : _zoom}×';

  @override
  void dispose() {
    unawaited(_frames?.cancel());
    unawaited(widget.camera.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          [
            'Scan',
            if (_zoom != 1) _zoomLabel,
            if (_saved > 0) '$_saved saved',
          ].join(' · '),
        ),
        actions: [
          if (_zooms.length > 1)
            IconButton(
              tooltip: 'Zoom $_zoomLabel',
              icon: const Icon(Icons.zoom_in_outlined),
              onPressed: _error == null ? _nextZoom : null,
            ),
          IconButton(
            tooltip: _torch ? 'Flashlight on' : 'Flashlight off',
            isSelected: _torch,
            icon: const Icon(Icons.flashlight_off_outlined),
            selectedIcon: const Icon(Icons.flashlight_on_outlined),
            onPressed: _error == null ? _toggleTorch : null,
          ),
          PopupMenuButton<CaptureMode>(
            tooltip: _mode.label,
            initialValue: _mode,
            icon: Icon(switch (_mode) {
              CaptureMode.manual => Icons.motion_photos_off_outlined,
              CaptureMode.auto => Icons.motion_photos_auto_outlined,
              _ => Icons.timer_outlined,
            }),
            onSelected: (mode) => setState(() {
              _mode = _lastMode = mode;
              _live = AutoCapture();
            }),
            itemBuilder: (_) => [
              for (final mode in CaptureMode.values)
                CheckedPopupMenuItem(
                  value: mode,
                  checked: mode == _mode,
                  child: Text(mode.label),
                ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: _error != null
            ? AppEmptyState.error(
                title: 'Camera unavailable',
                hint:
                    'Allow the camera for Anthorum, or import photos instead.',
                details: '$_error',
              )
            : Center(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    widget.camera.preview(),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: _OutlinePainter(_live.shown, scheme.primary),
                        ),
                      ),
                    ),
                    if (_busy) const LoadingIndicator(),
                  ],
                ),
              ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: _error == null
          ? FloatingActionButton.large(
              tooltip: 'Take the page',
              onPressed: _busy ? null : _capture,
              child: const Icon(Icons.camera_alt_outlined),
            )
          : null,
    );
  }
}

// Image work on another isolate. These stay top-level: a closure made inside a
// State method can carry the State with it, and Isolate.run then throws
// "object is unsendable".

/// One live frame's page outline and its signature.
Future<(Quad, Float32List)?> _detectInFrame(GrayFrame frame, Quad? previous) =>
    Isolate.run(() {
      final quad = detectPage(
        frame.gray,
        frame.width,
        frame.height,
        cb: frame.cb,
        cr: frame.cr,
        previous: previous,
      );
      if (quad == null) return null;
      return (quad, pageSignature(frame.gray, frame.width, frame.height, quad));
    });

Future<(Quad, bool)> _findPage(
  RgbaImage image,
  Quad? hint,
  double? hintAspect,
) => Isolate.run(() => findPage(image, hint: hint, hintAspect: hintAspect));

Future<Uint8List> _blackAndWhitePreview(RgbaImage image, Quad quad) =>
    Isolate.run(() {
      final page = flattenPage(image, quad, maxSide: 1600);
      return encodeJpeg(filteredPage(page, const ViewFilter()), quality: 85);
    });

Future<ScanResult> _flattenPhoto(Uint8List photo, RgbaImage image, Quad quad) =>
    Isolate.run(() => scanFromDecoded(photo, image, quad));

/// A page the reviewer accepted: the flat page is still being made (in an
/// isolate) while the camera goes on.
class PendingScan {
  const PendingScan(this.result, {this.photo});
  final Future<ScanResult> result;

  /// The photo as taken, saved as the page when flattening fails.
  final Uint8List? photo;
}

/// Corners of the found page over the photo: drag to fix, then save the flat
/// page. The contrast button previews the black-and-white view (DS.6).
class PageCheckScreen extends StatefulWidget {
  const PageCheckScreen({
    super.key,
    required this.photo,
    this.hint,
    this.hintAspect,
    this.autoSave,
  });

  final Uint8List photo;

  /// Hands-free: save the found page after this long unless the screen is
  /// touched first. Null waits for Save.
  final Duration? autoSave;

  /// The live view's outline just before the photo (frame-relative) and the
  /// live frame's width / height: the photo check starts from it.
  final Quad? hint;
  final double? hintAspect;

  @override
  State<PageCheckScreen> createState() => _PageCheckScreenState();
}

/// The photo decoded by the platform (fast, native; upright as the device
/// shows it), as RGBA. Falls back to the Dart decoder.
Future<RgbaImage> decodeOnPlatform(Uint8List encoded) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(encoded);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final codec = await descriptor.instantiateCodec();
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width, height = image.height;
    image.dispose();
    if (data == null) throw StateError('no pixels');
    return RgbaImage(data.buffer.asUint8List(), width, height);
  } catch (_) {
    return Isolate.run(() => decodePhoto(encoded));
  }
}

class _PageCheckScreenState extends State<PageCheckScreen> {
  Quad? _quad; // in photo pixels
  RgbaImage? _image; // decoded once, reused for preview and save
  int _width = 1, _height = 1;
  bool _found = true;
  bool _filter = false;
  bool _saving = false;
  Uint8List? _preview;
  int? _dragging;
  Object? _error;
  Timer? _countdown;
  int _secondsLeft = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_detect());
  }

  @override
  void dispose() {
    _countdown?.cancel();
    super.dispose();
  }

  void _startCountdown() {
    final wait = widget.autoSave;
    if (wait == null || !_found) return;
    _secondsLeft = wait.inSeconds;
    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return timer.cancel();
      if (_secondsLeft <= 1) {
        timer.cancel();
        _save();
      } else {
        setState(() => _secondsLeft--);
      }
    });
  }

  /// Any touch means the page needs a look: wait for Save.
  void _stopCountdown() {
    if (_countdown == null) return;
    _countdown!.cancel();
    _countdown = null;
    setState(() => _secondsLeft = 0);
  }

  Future<void> _detect() async {
    try {
      final image = await decodeOnPlatform(widget.photo);
      final (quad, found) = await _findPage(
        image,
        widget.hint,
        widget.hintAspect,
      );
      final width = image.width, height = image.height;
      if (!mounted) return;
      setState(() {
        _image = image;
        _quad = quad;
        _found = found;
        _width = width;
        _height = height;
      });
      _startCountdown();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _togglePreview() async {
    if (_filter) {
      setState(() => _filter = false);
      return;
    }
    final quad = _quad, image = _image;
    if (quad == null || image == null) return;
    setState(() {
      _filter = true;
      _preview = null;
    });
    try {
      final bytes = await _blackAndWhitePreview(image, quad);
      if (mounted && _filter) setState(() => _preview = bytes);
    } catch (error) {
      if (!mounted) return;
      setState(() => _filter = false);
      showSnack(context, 'Could not make the black-and-white view: $error');
    }
  }

  /// Hands the page back at once; flattening and encoding (seconds on a
  /// phone at 2160p) finish in the background.
  void _save() {
    final quad = _quad, image = _image;
    if (quad == null || image == null || _saving) return;
    setState(() => _saving = true);
    Navigator.pop(
      context,
      PendingScan(
        _flattenPhoto(widget.photo, image, quad),
        photo: widget.photo,
      ),
    );
  }

  Widget _editor(BoxConstraints box) {
    final quad = _quad!;
    final scale = [
      box.maxWidth / _width,
      box.maxHeight / _height,
    ].reduce((a, b) => a < b ? a : b);
    final size = Size(_width * scale, _height * scale);
    final relative = quad.scaleXY(1 / _width, 1 / _height);
    return Center(
      child: SizedBox.fromSize(
        size: size,
        child: GestureDetector(
          onPanStart: (d) {
            var best = 0;
            var distance = double.infinity;
            for (var i = 0; i < 4; i++) {
              final p = relative.points[i];
              final dx = p.x * size.width - d.localPosition.dx;
              final dy = p.y * size.height - d.localPosition.dy;
              final dd = dx * dx + dy * dy;
              if (dd < distance) {
                distance = dd;
                best = i;
              }
            }
            _dragging = distance < kMinTapTarget * kMinTapTarget * 4
                ? best
                : null;
          },
          onPanUpdate: (d) {
            final i = _dragging;
            if (i == null) return;
            final x = (d.localPosition.dx / scale).clamp(0, _width - 1.0);
            final y = (d.localPosition.dy / scale).clamp(0, _height - 1.0);
            final moved = quad.withPoint(i, Pt(x.toDouble(), y.toDouble()));
            if (moved.isConvex) setState(() => _quad = moved);
          },
          onPanEnd: (_) => _dragging = null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.memory(widget.photo, fit: BoxFit.fill, cacheWidth: 1600),
              CustomPaint(
                painter: _OutlinePainter(
                  relative,
                  Theme.of(context).colorScheme.primary,
                  handles: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _stopCountdown(),
    child: _scaffold(context),
  );

  Widget _scaffold(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _countdown != null
            ? 'Saving in $_secondsLeft s · touch to adjust'
            : _found
            ? 'Check page'
            : 'Mark the page',
      ),
      actions: [
        IconButton(
          tooltip: 'Black and white',
          isSelected: _filter,
          icon: const Icon(AppIcons.viewFilter),
          onPressed: _quad == null ? null : _togglePreview,
        ),
        IconButton(
          tooltip: 'Save page',
          icon: const Icon(AppIcons.accept),
          onPressed: _quad == null || _saving ? null : _save,
        ),
      ],
    ),
    body: SafeArea(
      child: _error != null
          ? AppEmptyState.error(
              title: 'Not a photo',
              hint: 'This file could not be read as an image.',
              details: '$_error',
            )
          : _quad == null || _saving || (_filter && _preview == null)
          ? const Center(child: LoadingIndicator())
          : _filter
          ? InteractiveViewer(
              maxScale: 6,
              child: Center(child: Image.memory(_preview!)),
            )
          : Padding(
              padding: const EdgeInsets.all(kSpace16),
              child: LayoutBuilder(builder: (_, box) => _editor(box)),
            ),
    ),
  );
}

/// The reader's fields beside the page: fix them, then mark the scan
/// reviewed or skip it (DS.8). On a wide window the page sits on the left at
/// full height and the fields on the right, like a screenshot (DS.16).
class ScanReviewScreen extends StatefulWidget {
  const ScanReviewScreen({
    super.key,
    required this.archive,
    required this.collection,
    required this.record,
    this.queue = const [],
    this.scans = const [],
  });

  final ScanArchive archive;
  final ScanCollection collection;
  final ScanRecord record;

  /// The collection's scans in list order, for Prev and Next.
  final List<ScanRecord> scans;

  /// Scans to check after this one: Mark reviewed and Skip show the next
  /// in place (black and white stays on).
  final List<ScanRecord> queue;

  @override
  State<ScanReviewScreen> createState() => _ScanReviewScreenState();
}

/// A page's size in pixels and where its writing is (fractions), read
/// from a small copy the platform decodes (DS.18).
Future<(Size, Rect?)> pageGeometry(Uint8List page) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(page);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final size = Size(descriptor.width.toDouble(), descriptor.height.toDouble());
  const across = 300;
  final codec = await descriptor.instantiateCodec(
    targetWidth: math.min(across, descriptor.width),
    targetHeight:
        (math.min(across, descriptor.width) *
                descriptor.height /
                descriptor.width)
            .round()
            .clamp(1, descriptor.height),
  );
  final small = (await codec.getNextFrame()).image;
  final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
  final (w, h) = (small.width, small.height);
  small.dispose();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  final box = textBounds(data!.buffer.asUint8List(), w, h);
  return (
    size,
    box == null ? null : Rect.fromLTRB(box.$1, box.$2, box.$3, box.$4),
  );
}

/// The black-and-white view of a page, long side at most [maxSide]. The
/// platform decoder shrinks the page and the result stays a GPU image, so
/// no JPEG is decoded or encoded in Dart (DS.16: that took minutes).
Future<ui.Image> blackAndWhitePage(Uint8List page, {int maxSide = 2400}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(page);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final shrink = math.min(
    1.0,
    maxSide / math.max(descriptor.width, descriptor.height),
  );
  final codec = await descriptor.instantiateCodec(
    targetWidth: (descriptor.width * shrink).round(),
    targetHeight: (descriptor.height * shrink).round(),
  );
  final colour = (await codec.getNextFrame()).image;
  final width = colour.width, height = colour.height;
  final data = await colour.toByteData(format: ui.ImageByteFormat.rawRgba);
  colour.dispose();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  final rgba = data!.buffer.asUint8List();
  final grey = await Isolate.run(
    () => applyViewFilter(rgba, width, height, const ViewFilter()),
  );
  final out = await ui.ImmutableBuffer.fromUint8List(grey);
  final raw = ui.ImageDescriptor.raw(
    out,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.rgba8888,
  );
  final rawCodec = await raw.instantiateCodec();
  final image = (await rawCodec.getNextFrame()).image;
  rawCodec.dispose();
  raw.dispose();
  out.dispose();
  return image;
}

/// `2 × Arduino Uno` lines <-> `[{text, qty}]`.
String linesToText(Object? lines) => [
  if (lines is List)
    for (final line in lines)
      if (line is Map && line['text'] is String)
        '${line['qty'] is num ? line['qty'] : 1} × ${line['text']}',
].join('\n');

/// A number counts only with its sign: "9 V battery" is one battery.
final _quantity = RegExp(r'^\s*(\d{1,3})\s*(?:×\s*|[xX]\s+)(\S.*)$');

List<Map<String, Object?>> linesFromText(String text) => [
  for (final raw in text.split('\n'))
    if (raw.trim().isNotEmpty)
      switch (_quantity.firstMatch(raw)) {
        final m? when int.parse(m[1]!) > 0 => {
          'text': m[2]!.trim(),
          'qty': int.parse(m[1]!),
        },
        _ => {'text': raw.trim(), 'qty': 1},
      },
];

class _ScanReviewScreenState extends State<ScanReviewScreen> {
  static const _fields = [
    ('out_on', 'Taken on (YYYY-MM-DD)', 'dates'),
    ('back_on', 'Returned on (YYYY-MM-DD)', 'dates'),
    ('name', 'Name', 'name'),
    ('student_number', 'Student number', null),
    ('course', 'Course or project', null),
  ];

  late ScanRecord record = widget.record;
  late final _queue = List.of(widget.queue);

  /// The page view; a pinned one also carries over to the next scan you
  /// open from the list, until the app closes.
  static PictureView _lastView = const PictureView();
  late final ValueNotifier<PictureView> _view = ValueNotifier(
    _lastView.pinned ? _lastView.next() : const PictureView(),
  )..addListener(() => _lastView = _view.value);
  Size? _pageSize;
  Rect? _textBox;
  final _controllers = <String, TextEditingController>{};
  final _lines = TextEditingController();
  final _notes = TextEditingController();
  Map<String, double> _confidence = const {};

  /// The reader's fields while the scan is not reviewed yet: a field that
  /// differs from them is marked Corrected and counted.
  Map<String, Object?>? _read;
  Uint8List? _page;
  ui.Image? _filtered;
  bool _filter = false;
  bool _loading = true;
  bool _saving = false;
  Object? _error;

  late final _keep = ScanKeep(widget.archive.storage);

  /// The fields as the files have them; null while there is nothing to keep.
  Map<String, String>? _stored;
  bool _fromDraft = false;

  /// A phone may close the app while it is out of view.
  late final _lifecycle = AppLifecycleListener(onHide: _keepDraft);

  Map<String, String> get _texts => {
    for (final MapEntry(:key, :value) in _controllers.entries) key: value.text,
    'lines': _lines.text,
    'notes': _notes.text,
  };

  /// Keeps what was typed and is not marked reviewed: it is back when this
  /// scan is opened again.
  void _keepDraft() {
    final stored = _stored;
    if (stored == null || _locked) return;
    final typed = {
      for (final MapEntry(:key, :value) in _texts.entries)
        if (value != stored[key]) key: value,
    };
    if (typed.isNotEmpty || _fromDraft) {
      unawaited(_keep.keepDraft(record, typed));
      _fromDraft = typed.isNotEmpty;
    }
  }

  bool get _form => widget.collection.readsLoanForms;

  /// A form collection's own fields (game design loans, ...): one input
  /// each, a list field one item per line.
  List<ScanFormField> get _own =>
      widget.collection.readsOwnForm ? widget.collection.fields : const [];
  bool get _locked => record.status == ScanStatus.sent;

  @override
  void initState() {
    super.initState();
    for (final (key, _, _) in _fields) {
      _controllers[key] = TextEditingController();
    }
    for (final field in _own) {
      _controllers.putIfAbsent(field.key, TextEditingController.new);
    }
    _lifecycle;
    unawaited(_load());
  }

  @override
  void dispose() {
    _keepDraft();
    _lifecycle.dispose();
    for (final c in _controllers.values) {
      c.dispose();
    }
    _lines.dispose();
    _notes.dispose();
    _view.dispose();
    for (final id in List.of(_blackAndWhite.keys)) {
      _forget(id);
    }
    super.dispose();
  }

  Future<void> _load() async {
    final shown = record;
    try {
      await _loadRecord();
    } catch (error) {
      if (mounted && identical(shown.id, record.id)) {
        setState(() {
          _error = error;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadRecord() async {
    // Read it again: a scan met earlier may have been reviewed since.
    final fresh = await widget.archive.scan(
      this.record.collection,
      this.record.id,
    );
    if (!mounted) return;
    if (fresh != null && fresh.id == this.record.id) this.record = fresh;
    final record = this.record;
    final reading = await widget.archive.reading(record);
    Uint8List? page;
    try {
      page = await widget.archive.storage.readBytes(
        scanPagePath(record.collection, record.id),
      );
    } catch (_) {}
    final draft = await _keep.draft(record);
    if (!mounted || record != this.record) return;
    // A reviewed scan shows its reviewed fields; otherwise the reader's.
    final reviewed =
        record.status == ScanStatus.reviewed ||
        record.status == ScanStatus.sent;
    final fields = reviewed || reading == null ? record.fields : reading.fields;
    for (final (key, _, _) in _fields) {
      final v = fields[key];
      _controllers[key]!.text = v == null ? '' : '$v';
    }
    for (final field in _own) {
      final v = fields[field.key];
      _controllers[field.key]!.text = v is List
          ? v.map((e) => '$e').join('\n')
          : (v == null ? '' : '$v');
    }
    _lines.text = linesToText(fields['lines']);
    final notes = _form || _own.isNotEmpty
        ? fields['notes']
        : (record.text ?? reading?.text);
    _notes.text = notes is String ? notes : '';
    final stored = _texts;
    for (final MapEntry(:key, :value) in draft.entries) {
      (key == 'lines'
                  ? _lines
                  : key == 'notes'
                  ? _notes
                  : _controllers[key])
              ?.text =
          value;
    }
    (Size, Rect?)? geometry;
    if (page != null) {
      try {
        geometry = await pageGeometry(page);
      } catch (_) {}
    }
    if (!mounted || record != this.record) return;
    setState(() {
      _page = page;
      _pageSize = geometry?.$1;
      _textBox = geometry?.$2;
      _read = reviewed || reading == null ? null : reading.fields;
      _confidence = reviewed ? const {} : reading?.confidence ?? const {};
      _stored = stored;
      _fromDraft = draft.isNotEmpty && !_locked;
      _loading = false;
    });
    if (_filter) unawaited(_makeFiltered());
  }

  /// Black-and-white pages by scan id, made off the UI isolate. The next
  /// scan's is started while this one is checked, so moving on is instant.
  final _blackAndWhite = <String, Future<ui.Image?>>{};

  Future<ui.Image?> _blackAndWhiteOf(ScanRecord scan, [Uint8List? page]) =>
      _blackAndWhite.putIfAbsent(scan.id, () async {
        try {
          final bytes =
              page ??
              await widget.archive.storage.readBytes(
                scanPagePath(scan.collection, scan.id),
              );
          return await blackAndWhitePage(bytes);
        } catch (_) {
          return null;
        }
      });

  void _forget(String id) {
    final image = _blackAndWhite.remove(id);
    if (image != null) unawaited(image.then((i) => i?.dispose()));
  }

  Future<void> _makeFiltered() async {
    final page = _page;
    final scan = record;
    if (page == null || _filtered != null) return;
    final image = await _blackAndWhiteOf(scan, page);
    if (!mounted || scan != record || !_filter) return;
    if (image == null) {
      setState(() => _filter = false);
      showSnack(context, 'Could not make the black and white page');
      return;
    }
    setState(() => _filtered = image);
    if (_queue.isNotEmpty) unawaited(_blackAndWhiteOf(_queue.first));
  }

  void _toggleFilter() {
    setState(() => _filter = !_filter && _page != null);
    if (_filter) unawaited(_makeFiltered());
  }

  Map<String, Object?> _collect() {
    String? text(String key) {
      final v = _controllers[key]!.text.trim();
      return v.isEmpty ? null : v;
    }

    if (_own.isNotEmpty) {
      return {
        for (final field in _own)
          field.key: field.isList
              ? formItemsFromText(_controllers[field.key]!.text)
              : text(field.key),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      };
    }
    return {
      for (final (key, _, _) in _fields) key: text(key),
      'lines': linesFromText(_lines.text),
      'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
    };
  }

  /// Shows the next scan to check in place, or goes back to the list.
  void _next() {
    _queue.removeWhere((s) => s.id == record.id);
    if (_queue.isEmpty) {
      Navigator.pop(context);
      return;
    }
    _show(_queue.removeAt(0));
  }

  /// The scan [step] places away in the collection list, or null at an end.
  ScanRecord? _neighbour(int step) {
    final scans = widget.scans;
    final i = scans.indexWhere((s) => s.id == record.id);
    final j = i + step;
    return i < 0 || j < 0 || j >= scans.length ? null : scans[j];
  }

  /// Prev and Next: move through the collection without marking anything.
  void _browse(int step) {
    final to = _neighbour(step);
    if (to == null || _saving) return;
    _queue.removeWhere((s) => s.id == to.id);
    _show(to);
  }

  void _show(ScanRecord to) {
    final keep = _queue.isEmpty ? null : _queue.first.id;
    for (final id in List.of(_blackAndWhite.keys)) {
      if (id != to.id && id != keep) _forget(id);
    }
    _view.value = _view.value.next();
    _keepDraft();
    setState(() {
      record = to;
      _stored = null;
      _fromDraft = false;
      _error = null;
      _filtered = null;
      _read = null;
      _confidence = const {};
      _page = null;
      _pageSize = null;
      _textBox = null;
      _loading = true;
      _saving = false;
    });
    unawaited(_load());
  }

  Future<void> _markReviewed() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      record = _form || _own.isNotEmpty
          ? await widget.archive.review(
              record,
              fields: _collect(),
              read: _read,
              checked: widget.collection.checkedFields,
            )
          : await widget.archive.review(
              record,
              fields: const {},
              text: _notes.text.trim(),
            );
      _stored = null;
      unawaited(_keep.keepDraft(record, const {}));
      if (mounted) _next();
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, 'Could not save the review: $error');
      }
    }
  }

  Future<void> _skip(String reason) async {
    try {
      record = await widget.archive.setSkip(record, reason);
      if (mounted) _next();
    } catch (error) {
      if (mounted) showSnack(context, 'Could not skip: $error');
    }
  }

  /// Corrected when the field differs from what the reader wrote; else the
  /// low-confidence warning, if any.
  String? _hint(String key, String? confidence, Object? value) {
    final read = _read;
    if (read != null && scanFieldText(read[key]) != scanFieldText(value)) {
      return 'Corrected';
    }
    return confidence != null && (_confidence[confidence] ?? 1) < 0.8
        ? 'Check: read with low confidence'
        : null;
  }

  Widget _field(
    TextEditingController controller,
    String key,
    String label,
    String? confidence, {
    bool lines = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: kSpace12),
    child: ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (_, value, _) => TextField(
        controller: controller,
        readOnly: _locked,
        minLines: lines ? 2 : 1,
        maxLines: lines ? null : 1,
        decoration: InputDecoration(
          labelText: label,
          helperText: _hint(
            key,
            confidence,
            !lines
                ? value.text
                : key == 'lines'
                ? linesFromText(value.text)
                : formItemsFromText(value.text),
          ),
        ),
      ),
    ),
  );

  Widget _picture({bool wide = false}) {
    final page = _page;
    final filtered = _filtered;
    if (page == null || (_filter && filtered == null)) {
      if (!_filter) return const Center(child: Icon(AppIcons.scan));
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const LoadingIndicator(),
            const SizedBox(height: kSpace8),
            Text(
              'Making the black and white page',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
    }
    return PictureViewer(
      key: ValueKey(record.id),
      view: _view,
      imageSize: _pageSize,
      textBox: _textBox,
      tools: [if (wide) const PictureSplitSwitch()],
      picture: () => _filter
          ? RawImage(
              key: const ValueKey('scan-black-and-white'),
              image: filtered,
              fit: BoxFit.contain,
            )
          : Image.memory(page, fit: BoxFit.contain, gaplessPlayback: true),
    );
  }

  List<Widget> _details(BuildContext context) => [
    Text(
      [
        scanStatusLine(record),
        'photo ${scanTakenLine(record)}',
        if (_fromDraft) 'your changes are not marked reviewed yet',
        if (_queue.isNotEmpty) '${_queue.length} more to check',
      ].join(' · '),
      style: Theme.of(context).textTheme.bodySmall,
    ),
    const SizedBox(height: kSpace8),
  ];

  List<Widget> _inputs() => [
    for (final field in _own)
      _field(
        _controllers[field.key]!,
        field.key,
        field.isList
            ? '${field.label}, one per line'
            : field.kind == 'date'
            ? '${field.label} (YYYY-MM-DD)'
            : field.label,
        field.key,
        lines: field.isList,
      ),
    if (_form)
      for (final (key, label, confidence) in _fields)
        _field(_controllers[key]!, key, label, confidence),
    if (_form)
      _field(
        _lines,
        'lines',
        'Items, one per line (2 × Arduino)',
        'lines',
        lines: true,
      ),
    TextField(
      controller: _notes,
      readOnly: _locked,
      minLines: _form || _own.isNotEmpty ? 1 : 6,
      maxLines: null,
      decoration: InputDecoration(
        labelText: _form || _own.isNotEmpty ? 'Notes' : 'Text of the page',
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () =>
          _browse(-1),
      const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () =>
          _browse(1),
      const SingleActivator(LogicalKeyboardKey.keyB, alt: true): () {
        if (_page != null) _toggleFilter();
      },
      const SingleActivator(LogicalKeyboardKey.keyR, alt: true): () =>
          _view.value = _view.value.rotated(),
      const SingleActivator(LogicalKeyboardKey.keyP, alt: true): () =>
          _view.value = _view.value.withPinned(!_view.value.pinned),
      for (final (key, fit) in const [
        (LogicalKeyboardKey.digit0, PictureFit.page),
        (LogicalKeyboardKey.keyW, PictureFit.width),
        (LogicalKeyboardKey.keyH, PictureFit.height),
        (LogicalKeyboardKey.digit1, PictureFit.actual),
        (LogicalKeyboardKey.keyT, PictureFit.text),
        (LogicalKeyboardKey.keyC, PictureFit.center),
      ])
        SingleActivator(key, alt: true): () =>
            _view.value = _view.value.withFit(fit),
    },
    child: Focus(autofocus: true, child: _scaffold(context)),
  );

  Widget _scaffold(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          MediaQuery.sizeOf(context).width < kPictureSplitWidth
              ? scanTitle(record).split('/').last
              : scanTitle(record),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (widget.scans.length > 1) ...[
            IconButton(
              tooltip: withKeys('Previous scan', 'Alt+Left'),
              icon: const Icon(Icons.chevron_left),
              onPressed: _neighbour(-1) == null ? null : () => _browse(-1),
            ),
            IconButton(
              tooltip: withKeys('Next scan', 'Alt+Right'),
              icon: const Icon(Icons.chevron_right),
              onPressed: _neighbour(1) == null ? null : () => _browse(1),
            ),
          ],
          IconButton(
            tooltip: withKeys('Black and white', 'Alt+B'),
            isSelected: _filter,
            icon: const Icon(AppIcons.viewFilter),
            onPressed: _page == null ? null : _toggleFilter,
          ),
          if (!_locked)
            PopupMenuButton<String>(
              tooltip: 'Skip',
              icon: const Icon(AppIcons.skip),
              onSelected: _skip,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'not a form', child: Text('Not a form')),
                PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                PopupMenuItem(value: 'unreadable', child: Text('Unreadable')),
              ],
            ),
          if (!_locked)
            IconButton(
              tooltip: 'Mark reviewed',
              icon: const Icon(AppIcons.accept),
              onPressed: _loading || _saving || _error != null
                  ? null
                  : _markReviewed,
            ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: LoadingIndicator())
            : _error != null
            ? _ReadError(
                error: _error!,
                onRetry: () {
                  setState(() {
                    _error = null;
                    _loading = true;
                  });
                  unawaited(_load());
                },
              )
            : LayoutBuilder(
                builder: (context, box) => box.maxWidth >= kPictureSplitWidth
                    ? PictureSplit(
                        switchOnPicture: false,
                        picture: _picture(wide: true),
                        details: [..._details(context), ..._inputs()],
                      )
                    : ListView(
                        padding: const EdgeInsets.all(kSpace16),
                        children: [
                          ..._details(context),
                          SizedBox(
                            height: MediaQuery.sizeOf(context).height * 0.45,
                            child: _picture(),
                          ),
                          const SizedBox(height: kSpace16),
                          ..._inputs(),
                        ],
                      ),
              ),
      ),
    );
  }
}

/// A list field's items: one per non-empty line.
List<String> formItemsFromText(String text) => [
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];
