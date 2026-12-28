// Surface: moreDigitisation
import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_scan/anthorum_scan.dart' show ScanResult;

import 'package:anthorum_ui/table/add_field_dialog.dart' show fieldKey;
import 'package:anthorum_ui/table/content_list.dart';
import 'package:anthorum_ui/table/content_picture.dart';
import 'package:anthorum_ui/vault_storage.dart' show deviceLocalStorage;
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/error_text.dart';
import 'scan_camera.dart';
import 'scan_keep.dart';
import 'scan_capture.dart';
import 'scan_lists.dart';
import 'scan_review.dart';
import 'scan_words.dart';

export 'scan_lists.dart' show ScanListHost;

// Frame: scan_collections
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
      final collection = await archive.createCollection(
        made.$1,
        type: made.$2,
        id: collectionId(made.$1),
      );
      await _load();
      if (mounted) await _open(collection);
    } catch (error, stack) {
      if (mounted) {
        showError(
          ScaffoldMessenger.of(context),
          'create the collection',
          error,
          stack: stack,
        );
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
            ? ScanReadError(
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

/// The folder name of a collection called [name], in any alphabet.
String collectionId(String name) {
  final slug = scanCollectionSlug(name);
  if (slug.isNotEmpty) return slug;
  final key = fieldKey(name).replaceAll('_', '-');
  return key.length > 64 ? key.substring(0, 64) : key;
}

// Frame: scan_new_collection
/// Name and type of a new collection.
class NewCollectionDialog extends StatefulWidget {
  const NewCollectionDialog({super.key});

  @override
  State<NewCollectionDialog> createState() => _NewCollectionDialogState();
}

class _NewCollectionDialogState extends State<NewCollectionDialog> {
  final _name = TextEditingController();
  String _type = 'loan-form';
  bool _unnamed = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _unnamed = true);
      return;
    }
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
            decoration: InputDecoration(
              labelText: 'Name',
              border: kFieldBorder,
              errorText: _unnamed ? 'Give it a name' : null,
            ),
            onChanged: (_) {
              if (_unnamed) setState(() => _unnamed = false);
            },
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

// Frame: scan_collection, scan_collection_table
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
  int _damaged = 0;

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
        final damaged = widget.archive.damaged.length;
        if (damaged > 0 && damaged != _damaged) {
          showSnack(
            context,
            damaged == 1
                ? 'One scan could not be read and is not in the list'
                : '$damaged scans could not be read and are not in the list',
          );
        }
        _damaged = damaged;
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
      // Kept first: flattening takes seconds, and the app can stop meanwhile.
      final kept = await _keep.page(
        widget.collection.id,
        pending.photo,
        pending.quad,
      );
      await _store(kept, () => pending.result);
    }().whenComplete(() => _storing.remove(job));
    _storing.add(job);
    return job;
  }

  /// [flatten] makes the flat page of a page that has none yet.
  Future<void> _store(
    KeptPage page, [
    Future<ScanResult> Function()? flatten,
  ]) async {
    try {
      var flat = page.page;
      if (flat == null) {
        try {
          final result =
              await (flatten?.call() ??
                  flattenKept(page.original, page.corners!));
          flat = result.page;
        } catch (_) {
          // Not flattened: the photo as it was taken is better than nothing.
          flat = page.original;
        }
        page.page = flat;
      }
      await widget.archive.addScan(
        widget.collection,
        original: page.original,
        page: flat,
        id: page.id,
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

  /// [left]: photos not looked at, as the person went back.
  void _tellSaved(int saved, {int left = 0}) {
    if (!mounted) return;
    String pages(int n) => '$n ${n == 1 ? 'page' : 'pages'}';
    if (_unsaved.isNotEmpty) {
      final rest = left == 0 ? '' : ' ${pages(left)} not imported.';
      showSnack(
        context,
        _unsaved.every((page) => page.onDevice)
            ? 'Could not save ${pages(_unsaved.length)}. '
                  '${_unsaved.length == 1 ? 'It is' : 'They are'} kept on this '
                  'device.$rest'
            : 'Could not save ${pages(_unsaved.length)}. Keep this screen open, '
                  'free some space and try again.$rest',
        action: SnackBarAction(
          label: 'Try again',
          onPressed: () => unawaited(_storeUnsaved()),
        ),
        persist: true,
      );
    } else if (saved > 0 || left > 1) {
      showSnack(
        context,
        '${pages(saved)} saved${left == 0 ? '' : ', $left not imported'}',
      );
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
    var left = 0;
    for (final (i, photo) in photos.indexed) {
      if (!mounted) return;
      var unreadable = false;
      final pending = await Navigator.push<PendingScan>(
        context,
        MaterialPageRoute(
          builder: (_) => PageCheckScreen(
            photo: photo,
            onUnreadable: () => unreadable = true,
          ),
        ),
      );
      if (pending == null) {
        if (unreadable) {
          // Only Back is there for such a file: the others go on.
          left++;
          continue;
        }
        left += photos.length - i;
        break;
      }
      try {
        await _save(pending);
        saved++;
      } catch (_) {
        // In [_unsaved]; the other photos go on.
      }
    }
    await _load();
    _tellSaved(saved, left: left);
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
      }).catchError((Object error, StackTrace stack) {
        unawaited(AppLog.instance?.record('put the page back', error, stack));
        if (!mounted) return;
        // The files are only in memory now: stays until answered.
        showSnack(
          context,
          errorText(error, doing: 'put the page back'),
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
    } catch (error, stack) {
      if (!mounted) return;
      setState(() => _scans = withIt(_scans ?? const []));
      final messenger = ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar(); // its Undo
      showError(messenger, 'delete the page', error, stack: stack);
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
            ? ScanReadError(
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
