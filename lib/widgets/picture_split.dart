import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:anthorum_core/storage.dart' show writeFileAtomic;

import 'app_icons.dart';
import 'constants.dart';

/// From this width a picture and its details sit side by side.
const double kPictureSplitWidth = 720;

/// How this device splits a picture and its details on a wide window:
/// side by side or stacked, and the picture's share of the space. View
/// state only: it never syncs (DS.17).
class PictureSplitLayout {
  const PictureSplitLayout({this.stacked = false, this.share = 0.4});

  final bool stacked;

  /// The picture's share, 0.2..0.8.
  final double share;

  static const minShare = 0.2, maxShare = 0.8;

  PictureSplitLayout copyWith({bool? stacked, double? share}) =>
      PictureSplitLayout(
        stacked: stacked ?? this.stacked,
        share: (share ?? this.share).clamp(minShare, maxShare),
      );

  Map<String, Object?> toJson() => {'stacked': stacked, 'share': share};

  static PictureSplitLayout fromJson(Object? json) {
    if (json is! Map) return const PictureSplitLayout();
    final share = json['share'];
    return const PictureSplitLayout().copyWith(
      stacked: json['stacked'] == true,
      share: share is num ? share.toDouble() : null,
    );
  }

  // ponytail: one app-wide value, loaded at startup like FoldStore; tests
  // and a failed load keep the default and save nothing.
  static final current = ValueNotifier(const PictureSplitLayout());
  static File? _file;
  static Future<void> _writes = Future.value();

  static Future<void> load(File file) async {
    _file = file;
    try {
      current.value = fromJson(jsonDecode(await file.readAsString()));
    } catch (_) {}
  }

  static void set(PictureSplitLayout layout, {bool save = true}) {
    current.value = layout;
    final file = _file;
    if (!save || file == null) return;
    _writes = _writes
        .catchError((Object _) {})
        .then(
          (_) =>
              writeFileAtomic(file, utf8.encode(jsonEncode(layout.toJson()))),
        );
  }
}

/// A picture beside (or above) its details on a wide window. The button on
/// the picture switches side by side and stacked; the divider drags to
/// change the split. Shared by the screenshot view and the scan review so
/// both read the same way (DS.16, DS.17).
class PictureSplit extends StatelessWidget {
  const PictureSplit({
    super.key,
    required this.picture,
    required this.details,
    this.switchOnPicture = true,
  });

  final Widget picture;
  final List<Widget> details;

  /// False when the picture puts a [PictureSplitSwitch] in its own tools.
  final bool switchOnPicture;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<PictureSplitLayout>(
        valueListenable: PictureSplitLayout.current,
        builder: (context, layout, _) => LayoutBuilder(
          builder: (context, box) {
            final stacked = layout.stacked;
            final length = stacked ? box.maxHeight : box.maxWidth;
            final first = (length * layout.share).roundToDouble();
            return Flex(
              direction: stacked ? Axis.vertical : Axis.horizontal,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: stacked ? null : first,
                  height: stacked ? first : null,
                  child: !switchOnPicture
                      ? picture
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            picture,
                            const Align(
                              alignment: Alignment.topRight,
                              child: Padding(
                                padding: EdgeInsets.all(kSpace8),
                                child: PictureSplitSwitch(),
                              ),
                            ),
                          ],
                        ),
                ),
                _Divider(
                  stacked: stacked,
                  onDrag: (delta) => PictureSplitLayout.set(
                    PictureSplitLayout.current.value.copyWith(
                      share:
                          PictureSplitLayout.current.value.share +
                          delta / length,
                    ),
                    save: false,
                  ),
                  onEnd: () =>
                      PictureSplitLayout.set(PictureSplitLayout.current.value),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.all(kSpace16),
                    children: details,
                  ),
                ),
              ],
            );
          },
        ),
      );
}

/// The line between picture and details, with a wider grab area.
class _Divider extends StatelessWidget {
  const _Divider({
    required this.stacked,
    required this.onDrag,
    required this.onEnd,
  });

  final bool stacked;
  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: stacked
        ? SystemMouseCursors.resizeRow
        : SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      key: const ValueKey('picture-split-divider'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: stacked ? null : (d) => onDrag(d.delta.dx),
      onHorizontalDragEnd: stacked ? null : (_) => onEnd(),
      onVerticalDragUpdate: stacked ? (d) => onDrag(d.delta.dy) : null,
      onVerticalDragEnd: stacked ? (_) => onEnd() : null,
      child: SizedBox(
        width: stacked ? null : kSpace8,
        height: stacked ? kSpace8 : null,
        child: Center(
          child: stacked
              ? const Divider(height: 1)
              : const VerticalDivider(width: 1),
        ),
      ),
    ),
  );
}

/// Switches side by side and stacked.
class PictureSplitSwitch extends StatelessWidget {
  const PictureSplitSwitch({super.key});

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<PictureSplitLayout>(
        valueListenable: PictureSplitLayout.current,
        builder: (context, layout, _) => IconButton.filledTonal(
          key: const ValueKey('picture-split-switch'),
          tooltip: layout.stacked
              ? 'Page beside the text'
              : 'Page above the text',
          icon: Icon(
            layout.stacked ? AppIcons.layoutSideBySide : AppIcons.layoutStacked,
          ),
          onPressed: () =>
              PictureSplitLayout.set(layout.copyWith(stacked: !layout.stacked)),
        ),
      );
}
