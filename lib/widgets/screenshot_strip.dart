import 'dart:async';
import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/constants.dart';
import 'package:anthorum_ui/date_format.dart';
import 'package:anthorum_core/models.dart';
import '../controlled_editor.dart' show localTime;
import '../incoming_day.dart';
import 'package:anthorum_ui/ds/kept_picture.dart';
import 'package:anthorum_ui/ds/app_sheet.dart';

/// `28 Dec 23:59`, or only the day.
String _eventWhen(NoteRef note) {
  final date = DateTime.tryParse(note.date ?? '');
  if (date == null) return '';
  final start = '${note.properties['start'] ?? ''}'.split('T').last;
  return [dayMonth(date), if (start.isNotEmpty) start].join(' ');
}

class ScreenshotThumbnail extends StatefulWidget {
  const ScreenshotThumbnail({
    super.key,
    required this.note,
    this.imageResolver,
    this.width = 72,
    this.height = 64,
  });
  final double? width;
  final double? height;
  final NoteRef note;
  final Future<Uint8List?> Function(String)? imageResolver;

  @override
  State<ScreenshotThumbnail> createState() => _ScreenshotThumbnailState();
}

class _ScreenshotThumbnailState extends State<ScreenshotThumbnail> {
  // Read once per asset: every sync/index update rebuilds the page, and a
  // fresh read each build blanked every thumbnail (the "flicker").
  final _picture = KeptPicture();

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    height: widget.height,
    child: FutureBuilder<Uint8List?>(
      future: _picture.of(
        screenshotAssetPath(widget.note),
        widget.imageResolver,
      ),
      builder: (context, snapshot) => snapshot.data == null
          ? const Icon(AppIcons.screenshot)
          : Image.memory(
              snapshot.data!,
              fit: BoxFit.cover,
              cacheWidth: 216,
              // A changed image keeps the old frame until the new decodes.
              gaplessPlayback: true,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined),
            ),
    ),
  );
}

class ScreenshotStrip extends StatelessWidget {
  const ScreenshotStrip({
    super.key,
    required this.index,
    required this.day,
    required this.onOpenPath,
    this.imageResolver,
    this.incoming = false,
    this.onDecide,
    this.external = const [],
  });
  final VaultIndex? index;
  final String day;
  final ValueChanged<String> onOpenPath;
  final Future<Uint8List?> Function(String)? imageResolver;
  final bool incoming;
  final void Function(NoteRef note, String action)? onDecide;
  final List<NoteRef> external;
  @override
  Widget build(BuildContext context) {
    final notes = incoming
        ? [...incomingOnDay(index, day), ...external]
        : screenshotsOnDay(index, day);
    if (notes.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(kSpace8),
          child: Text(
            '${incoming ? 'Incoming' : 'Screenshots'} (${notes.length})',
          ),
        ),
        SizedBox(
          height: 116,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (note, decide) in [
                for (final note in notes)
                  (
                    note,
                    incoming && onDecide != null
                        ? () => unawaited(_decide(context, note))
                        : null,
                  ),
              ])
                SizedBox(
                  // Tiles follow their screenshot when the list changes.
                  key: ValueKey(note.path),
                  width: 112,
                  child: InkWell(
                    // A conflict has no page to open, only a choice.
                    onTap: note.kind == 'github-conflict'
                        ? decide
                        : () => _open(context, note),
                    // The same with a mouse, where nobody holds a button.
                    onSecondaryTap: decide,
                    onLongPress: decide,
                    child: Column(
                      children: [
                        if (note.kind == 'screenshot')
                          ScreenshotThumbnail(
                            note: note,
                            imageResolver: imageResolver,
                          ),
                        if (note.kind == 'screenshot')
                          if (screenshotCapturedAt(note) case final time?)
                            Text(localTime(time)),
                        if (note.kind != 'screenshot')
                          Icon(
                            note.kind == 'booking' || note.kind == 'event'
                                ? Icons.event_available
                                : note.kind == 'audio'
                                ? Icons.mic
                                : note.kind == 'article'
                                ? Icons.article_outlined
                                : Icons.lightbulb_outline,
                          ),
                        if (note.kind == 'event') Text(_eventWhen(note)),
                        Text(
                          note.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _open(BuildContext context, NoteRef note) {
    final properties = note.properties;
    if (properties['source'] == 'lab') {
      onOpenPath(properties['note'] as String);
      return;
    }
    if (!note.path.startsWith('olt:')) {
      onOpenPath(note.path);
      return;
    }
    String clock(String key) =>
        localTime(DateTime.parse('${properties[key]}').toLocal());
    unawaited(
      showAppSheet<void>(
        context,
        builder: (context) => AppSheet(
          title: note.title,
          children: [
            if (properties['starts_at'] != null)
              ListTile(
                title: Text(
                  '${note.date == null ? '' : '${note.date} · '}'
                  '${clock('starts_at')}'
                  '${properties['ends_at'] == null ? '' : ' – ${clock('ends_at')}'}',
                ),
              ),
            for (final key in const ['places', 'summary'])
              if ('${properties[key] ?? ''}'.isNotEmpty)
                ListTile(title: Text('${properties[key]}')),
          ],
        ),
      ),
    );
  }

  Future<void> _decide(BuildContext context, NoteRef note) async {
    final choices = switch (note) {
      NoteRef(kind: 'github-conflict') => const [
        ('Keep mine', 'keep-mine'),
        ('Take theirs', 'take-theirs'),
      ],
      _ when _botItem.hasMatch(note.path) => const [
        ('Accept', 'accepted'),
        ('Reject', 'rejected'),
      ],
      NoteRef(kind: 'event') => const [
        ('Keep', 'accepted'),
        ('Remove from calendar', 'removed'),
      ],
      _ => const [
        ('Add to today', 'added-to-today'),
        ('Schedule…', 'scheduled'),
        ('Dismiss', 'dismissed'),
      ],
    };
    // Frame: incoming_day_choice
    final action = await showAppSheet<String>(
      context,
      builder: (context) => AppSheet(
        title: note.title,
        children: [
          for (final (label, value) in choices)
            ListTile(
              title: Text(label),
              onTap: () => Navigator.pop(context, value),
            ),
        ],
      ),
    );
    if (action != null) onDecide!(note, action);
  }

  static final _botItem = RegExp(r'^ext/[^/]+/items/item-[a-zA-Z0-9_-]+\.typ$');
}
