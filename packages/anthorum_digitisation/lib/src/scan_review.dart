// Surface: moreDigitisation
import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_scan/anthorum_scan.dart';

import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/loading.dart';
import 'package:anthorum_ui/widgets/picture_split.dart';
import 'package:anthorum_ui/widgets/picture_viewer.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/ds/unsaved_guard.dart';
import 'scan_keep.dart';
import 'scan_words.dart';

// Frame: scan_review, scan_review_desktop, scan_review_desktop_stacked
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
  /// The one-line fields of a loan form; `lines` has an input of its own.
  static final _fields = [
    for (final field in loanFormFields)
      if (!field.isList) field,
  ];

  /// The reader rates both dates as one.
  static String? _rated(ScanFormField field) => switch (field) {
    ScanFormField(kind: 'date') => 'dates',
    ScanFormField(key: 'name') => 'name',
    _ => null,
  };

  static String _label(ScanFormField field) => field.isList
      ? '${field.label}, one per line'
      : field.kind == 'date'
      ? '${field.label} (YYYY-MM-DD)'
      : field.label;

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
  Timer? _draftTimer;
  Map<String, String>? _lastDraftTexts;
  Future<void> _draftWrite = Future.value();
  bool _draftTold = false;

  void _draftChanged(String _) {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 400), () {
      unawaited(_keepDraft());
    });
  }

  /// A phone may close the app while it is out of view.
  late final _lifecycle = AppLifecycleListener(
    onHide: () => unawaited(_keepDraft()),
  );

  Map<String, String> get _texts => {
    for (final MapEntry(:key, :value) in _controllers.entries) key: value.text,
    if (!_controllers.containsKey('lines')) 'lines': _lines.text,
    if (!_ownNotes) 'notes': _notes.text,
  };

  /// Keeps what was typed and is not marked reviewed: it is back when this
  /// scan is opened again.
  Future<void> _keepDraft() async {
    _draftTimer?.cancel();
    final stored = _stored;
    if (stored == null || _locked) return;
    final texts = _texts;
    if (mapEquals(texts, _lastDraftTexts)) return _draftWrite;
    _lastDraftTexts = texts;
    final typed = {
      for (final MapEntry(:key, :value) in texts.entries)
        if (value != stored[key]) key: value,
    };
    if (typed.isNotEmpty || _fromDraft) {
      _fromDraft = typed.isNotEmpty;
      final scan = record;
      _draftWrite = _draftWrite.then((_) async {
        if (await _keep.keepDraft(scan, typed) || _draftTold || !mounted) {
          return;
        }
        _draftTold = true;
        showSnack(
          context,
          'What you typed could not be saved yet. Keep the app open and tap '
          'Mark reviewed.',
        );
      });
      await _draftWrite;
    }
  }

  bool get _form => widget.collection.readsLoanForms;

  /// A form collection's own fields (game design loans, ...): one input
  /// each, a list field one item per line.
  List<ScanFormField> get _own =>
      widget.collection.readsOwnForm ? widget.collection.fields : const [];

  /// The form has a field called `notes`: it takes the place of the Notes box,
  /// which is kept under the same name.
  bool get _ownNotes => _own.any((field) => field.key == 'notes');
  bool get _locked => record.status == ScanStatus.sent;

  @override
  void initState() {
    super.initState();
    for (final ScanFormField(:key) in _fields) {
      _controllers[key] = TextEditingController();
    }
    for (final field in _own) {
      _controllers.putIfAbsent(field.key, TextEditingController.new);
    }
    _lifecycle;
    exitSavers.add(_keepDraft);
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_keepDraft());
    exitSavers.remove(_keepDraft);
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

  void _fill(Map<String, String> draft) {
    for (final MapEntry(:key, :value) in draft.entries) {
      (_controllers[key] ??
                  switch (key) {
                    'lines' => _lines,
                    'notes' => _notes,
                    _ => null,
                  })
              ?.text =
          value;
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
    // A sent scan shows what was sent, not what was typed here before.
    final draft = record.status == ScanStatus.sent
        ? const <String, String>{}
        : await _keep.draft(record);
    if (!mounted || record != this.record) return;
    // A reviewed scan shows its reviewed fields; otherwise the reader's.
    final reviewed =
        record.status == ScanStatus.reviewed ||
        record.status == ScanStatus.sent;
    final fields = reviewed || reading == null ? record.fields : reading.fields;
    for (final ScanFormField(:key) in _fields) {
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
    _fill(draft);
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
      _lastDraftTexts = _texts;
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
        if (!_ownNotes)
          'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      };
    }
    return {
      for (final ScanFormField(:key) in _fields) key: text(key),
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
    unawaited(_keepDraft());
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

  /// Corrections typed here earlier that could not be read: marking the scan
  /// would remove them unseen. They are read again and shown, else said once.
  Future<bool> _showsUnreadDraft() async {
    if (!_keep.unread(record)) return false;
    await _keepDraft();
    final scan = record;
    final draft = await _keep.draft(scan);
    if (!mounted || scan != record) return true;
    if (_keep.unread(scan)) {
      if (_unreadTold == scan.id) return false;
      _unreadTold = scan.id;
      showSnack(
        context,
        'Corrections typed here earlier can’t be read. Mark reviewed again to '
        'go on without them.',
      );
      return true;
    }
    final before = _texts;
    _fill(draft);
    _fromDraft = draft.isNotEmpty;
    if (mapEquals(before, _texts)) return false;
    showSnack(
      context,
      'Corrections typed here earlier are back. Look at them, then mark the '
      'scan again.',
    );
    return true;
  }

  String? _unreadTold;

  Future<void> _markReviewed() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (await _showsUnreadDraft()) {
        if (mounted) setState(() => _saving = false);
        return;
      }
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
      _draftTimer?.cancel();
      await _draftWrite;
      final forgotten = await _keep.keepDraft(record, const {}, reviewed: true);
      if (!forgotten && mounted) {
        showSnack(
          context,
          'Marked. What was typed before could not be removed: if it is back '
          'in this scan, mark it again.',
        );
      }
      if (mounted) {
        _tellOutdatedNote();
        _next();
      }
    } catch (error, stack) {
      if (mounted) {
        setState(() => _saving = false);
        showError(
          ScaffoldMessenger.of(context),
          'mark the page as checked',
          error,
          stack: stack,
        );
      }
    }
  }

  /// The record is saved; its note may have been left as it was.
  void _tellOutdatedNote() {
    final note = scanNotePath(record.collection, record.id);
    if (!widget.archive.outdated.contains(note)) return;
    showSnack(
      context,
      'Saved, but the page of this scan is not updated: its collection '
      'cannot be read.',
    );
  }

  Future<void> _skip(String reason) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      record = await widget.archive.setSkip(record, reason);
      if (mounted) {
        _tellOutdatedNote();
        _next();
      }
    } catch (error, stack) {
      if (mounted) {
        setState(() => _saving = false);
        showError(
          ScaffoldMessenger.of(context),
          'skip the page',
          error,
          stack: stack,
        );
      }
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
        onChanged: _draftChanged,
        readOnly: _locked || _saving,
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
        _label(field),
        field.key,
        lines: field.isList,
      ),
    if (_form)
      for (final field in _fields)
        _field(
          _controllers[field.key]!,
          field.key,
          _label(field),
          _rated(field),
        ),
    if (_form)
      _field(
        _lines,
        'lines',
        'Items, one per line (2 × Arduino)',
        'lines',
        lines: true,
      ),
    if (!_ownNotes)
      TextField(
        controller: _notes,
        onChanged: _draftChanged,
        readOnly: _locked || _saving,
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
              onPressed: _saving || _neighbour(-1) == null
                  ? null
                  : () => _browse(-1),
            ),
            IconButton(
              tooltip: withKeys('Next scan', 'Alt+Right'),
              icon: const Icon(Icons.chevron_right),
              onPressed: _saving || _neighbour(1) == null
                  ? null
                  : () => _browse(1),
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
              enabled: !_saving,
              onSelected: _skip,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'not a form', child: Text('Not a form')),
                PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                PopupMenuItem(value: 'unreadable', child: Text('Unreadable')),
              ],
            ),
        ],
      ),
      bottomNavigationBar: _locked
          ? null
          : SafeArea(
              child: Center(
                heightFactor: 1,
                child: Container(
                  width: kSheetMaxWidth,
                  padding: const EdgeInsets.all(kSpace16),
                  child: FilledButton.icon(
                    icon: const Icon(AppIcons.accept),
                    label: const Text('Mark reviewed'),
                    onPressed: _loading || _saving || _error != null
                        ? null
                        : _markReviewed,
                  ),
                ),
              ),
            ),
      body: SafeArea(
        child: _loading
            ? const Center(child: LoadingIndicator())
            : _error != null
            ? ScanReadError(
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
