import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// The small round picture of an item, such as a face, or [icon] while there
/// is none.
class ContentPicture extends StatefulWidget {
  const ContentPicture({
    super.key,
    required this.path,
    required this.icon,
    required this.imageResolver,
    required this.size,
  });

  final String? path;
  final IconData icon;
  final Future<Uint8List?> Function(String)? imageResolver;
  final double size;

  @override
  State<ContentPicture> createState() => _ContentPictureState();
}

class _ContentPictureState extends State<ContentPicture> {
  // Read once per path: a fresh read on each rebuild blanks the picture. A
  // picture replaced at the same path shows when the list is opened again.
  String? _path;
  Future<Uint8List?>? _bytes;

  Future<Uint8List?>? _load() {
    final path = widget.path;
    if (path != _path || _bytes == null) {
      _path = path;
      _bytes = path == null ? null : widget.imageResolver?.call(path);
    }
    return _bytes;
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(widget.icon);
    return SizedBox.square(
      dimension: widget.size,
      child: FutureBuilder<Uint8List?>(
        future: _load(),
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (data == null || data.isEmpty) return Center(child: icon);
          return ClipOval(
            child: Image.memory(
              data,
              fit: BoxFit.cover,
              cacheWidth: (widget.size * MediaQuery.devicePixelRatioOf(context))
                  .round(),
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Center(child: icon),
            ),
          );
        },
      ),
    );
  }
}
