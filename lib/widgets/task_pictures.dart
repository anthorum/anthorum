import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum_core/anthorum_core.dart' show storeAsset;
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../vault.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/ds/app_empty_state.dart';
import 'package:anthorum_ui/ds/snack.dart';

/// Reads a picture of the vault; null when it is not on this device (yet).
typedef PictureReader = Future<Uint8List?> Function(String path);

/// Asks for pictures from the gallery or the file dialog, copies them into
/// [directory] of the vault and gives their paths; empty when cancelled.
Future<List<String>> pickPictures(Vault vault, String directory) async {
  final paths = <String>[];
  for (final file in await FilePicker.pickFiles(type: FileType.image)) {
    final path = await storeAsset(
      vault.storage,
      directory,
      await file.readAsBytes(),
      file.extension ?? '',
    );
    vault.restoreWriteMarkers(path, stale: false, pendingSync: true);
    paths.add(path);
  }
  return paths;
}

/// A task's picture as a small square, on a card, in the table and in the
/// opened task. [more] is how many other pictures the task has.
class TaskPictureThumb extends StatefulWidget {
  const TaskPictureThumb({
    super.key,
    required this.path,
    required this.read,
    this.more = 0,
    this.onTap,
  });

  final String path;
  final PictureReader read;
  final int more;
  final VoidCallback? onTap;

  @override
  State<TaskPictureThumb> createState() => _TaskPictureThumbState();
}

class _TaskPictureThumbState extends State<TaskPictureThumb> {
  // Read once per picture: a board rebuilds on every index update. One that
  // could not be read is read again with the next of them.
  late Future<Uint8List?> _bytes = _read();
  bool _missing = false;

  Future<Uint8List?> _read() async {
    final path = widget.path;
    final bytes = await widget.read(path);
    if (path == widget.path) _missing = bytes == null;
    return bytes;
  }

  @override
  void didUpdateWidget(TaskPictureThumb old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || _missing) {
      _missing = false;
      _bytes = _read();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final count = widget.more + 1;
    return Semantics(
      label: count == 1 ? 'Picture' : '$count pictures',
      button: widget.onTap != null,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: SizedBox.square(
        dimension: kMinTapTarget,
        child: Material(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(kRadiusSmall),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              FutureBuilder<Uint8List?>(
                future: _bytes,
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  return bytes == null
                      ? const Icon(Icons.image_outlined, size: kIconSmall)
                      : Image.memory(
                          bytes,
                          fit: BoxFit.cover,
                          // Wide pictures are cropped, so they need more
                          // pixels than the square is wide.
                          cacheWidth:
                              (kMinTapTarget *
                                      2 *
                                      MediaQuery.devicePixelRatioOf(context))
                                  .round(),
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.broken_image_outlined,
                            size: kIconSmall,
                          ),
                        );
                },
              ),
              if (widget.more > 0)
                Align(
                  alignment: Alignment.bottomRight,
                  child: ColoredBox(
                    color: scheme.surfaceContainerHighest,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: kSpace4),
                      child: Text(
                        '+${widget.more}',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                  ),
                ),
              if (widget.onTap != null)
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: widget.onTap),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// Surface: libraryTasks
// Frame: task_pictures_page
/// A task's pictures full screen: swipe between them (or use the arrows, where
/// there is room for them), pinch to zoom, remove.
class TaskPicturesPage extends StatefulWidget {
  const TaskPicturesPage({
    super.key,
    required this.title,
    required this.pictures,
    required this.read,
    this.onChanged,
    this.start = 0,
  });

  final String title;
  final List<String> pictures;
  final int start;
  final PictureReader read;

  /// Keeps the pictures that are left, and all of them again after an Undo.
  /// Without it the pictures are only shown. False when they were not saved.
  final Future<bool> Function(List<String> pictures)? onChanged;

  @override
  State<TaskPicturesPage> createState() => _TaskPicturesPageState();
}

class _TaskPicturesPageState extends State<TaskPicturesPage> {
  late List<String> _pictures = widget.pictures;

  /// The pictures as they were last saved.
  late List<String> _saved = widget.pictures;
  late int _at = widget.start;
  late final _pages = PageController(initialPage: widget.start);
  final _bytes = <String, Future<Uint8List?>>{};

  /// A picture that could not be read is read again the next time it shows.
  Future<Uint8List?> _read(String path) =>
      _bytes[path] ??= widget.read(path).then((bytes) {
        if (bytes == null) unawaited(_bytes.remove(path));
        return bytes;
      });

  /// The zoom of the picture on screen. Zoomed in, a drag moves the picture
  /// instead of turning the page.
  late final TransformationController _zoom = TransformationController()
    ..addListener(() {
      final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
    });
  bool _zoomed = false;

  void _turn(int by) => _pages.animateToPage(
    _at + by,
    duration: kDurationMedium1,
    curve: kEasingStandard,
  );

  void _turned(int page) {
    _zoom.value = Matrix4.identity();
    setState(() => _at = page);
  }

  @override
  void dispose() {
    _pages.dispose();
    _zoom.dispose();
    super.dispose();
  }

  /// The saves, one after the other, and how many of them failed.
  Future<void> _saving = Future.value();
  int _failed = 0;

  Future<void> _show(List<String> pictures) {
    void show(List<String> next) {
      if (!mounted) return;
      setState(() {
        _pictures = next;
        _at = next.isEmpty ? 0 : _at.clamp(0, next.length - 1);
      });
    }

    show(pictures);
    final failed = _failed;
    return _saving = _saving.then((_) async {
      // The next change must not carry one that was not saved.
      if (failed != _failed) return;
      if (await widget.onChanged?.call(pictures) ?? true) {
        _saved = pictures;
      } else {
        _failed++;
        show(_saved);
      }
    });
  }

  void _remove() {
    final before = _pictures;
    unawaited(_show([...before]..removeAt(_at)));
    // The file stays in the vault, so Undo only has to name it again.
    showUndoSnack(context, 'Removed picture', () => unawaited(_show(before)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        if (_pictures.length > 1) ...[
          if (MediaQuery.sizeOf(context).width >= 600)
            IconButton(
              tooltip: 'Previous picture',
              onPressed: _at == 0 ? null : () => _turn(-1),
              icon: const Icon(Icons.chevron_left),
            ),
          Text('${_at + 1} of ${_pictures.length}'),
          if (MediaQuery.sizeOf(context).width >= 600)
            IconButton(
              tooltip: 'Next picture',
              onPressed: _at == _pictures.length - 1 ? null : () => _turn(1),
              icon: const Icon(Icons.chevron_right),
            ),
        ],
        if (_pictures.isNotEmpty && widget.onChanged != null)
          IconButton(
            key: const Key('task-picture-remove'),
            tooltip: 'Remove picture',
            onPressed: _remove,
            icon: const Icon(AppIcons.delete),
          ),
      ],
    ),
    body: _pictures.isEmpty
        ? const AppEmptyState(
            icon: Icons.image_outlined,
            title: 'No pictures',
            hint: 'Add one in the opened task.',
          )
        : PageView.builder(
            controller: _pages,
            itemCount: _pictures.length,
            physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
            onPageChanged: _turned,
            itemBuilder: (context, i) => InteractiveViewer(
              key: ValueKey(_pictures[i]),
              transformationController: i == _at ? _zoom : null,
              maxScale: 5,
              child: FutureBuilder<Uint8List?>(
                future: _read(_pictures[i]),
                builder: (context, snapshot) {
                  final bytes = snapshot.data;
                  if (bytes != null) {
                    return Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const AppEmptyState(
                        icon: Icons.broken_image_outlined,
                        title: 'This picture cannot be shown',
                        hint: 'Its file is damaged or of an unknown kind.',
                      ),
                    );
                  }
                  return snapshot.connectionState == ConnectionState.done
                      ? const AppEmptyState(
                          icon: Icons.image_not_supported_outlined,
                          title: 'Not on this device yet',
                          hint: 'It appears after the next sync.',
                        )
                      : const SizedBox.shrink();
                },
              ),
            ),
          ),
  );
}
