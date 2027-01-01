import 'package:anthorum_core/anthorum_core.dart' show NoteRef;
import 'package:material_ui/material_ui.dart';

import '../metadata_lines.dart';
import 'package:anthorum_ui/ds/constants.dart';

/// Title, kind and details of [note] as text to edit. Returns what the edit
/// does to the page's source, or null when the person cancels.
Future<String Function(String source)?> showEditDetailsDialog(
  BuildContext context,
  NoteRef note,
  Iterable<NoteRef> notes, {
  Map<String, String> synonyms = const {},
}) async {
  final title = TextEditingController(text: note.title);
  // The plain kind is `note` in the file and Page on the screen.
  final kind = TextEditingController(
    text: note.kind == 'note' ? 'page' : note.kind,
  );
  final details = TextEditingController(text: metadataLines(note, notes));
  final hidden = metadataNotInLines(note);
  String? unreadable;
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('Edit details'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText('ID: ${note.id}'),
              const SizedBox(height: kSpace12),
              TextField(
                controller: title,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  border: kFieldBorder,
                ),
              ),
              const SizedBox(height: kSpace12),
              TextField(
                controller: kind,
                decoration: const InputDecoration(
                  labelText: 'Kind',
                  hintText: 'page, project, person, place…',
                  border: kFieldBorder,
                ),
              ),
              const SizedBox(height: kSpace12),
              TextField(
                key: const Key('metadata-details'),
                controller: details,
                minLines: 4,
                maxLines: 12,
                decoration: InputDecoration(
                  border: kFieldBorder,
                  labelText: 'Details',
                  helperText:
                      'One detail per line, written name:: value. For alias, '
                      'tags and part of, put commas between several values.'
                      '${hidden.isEmpty ? '' : ' Not shown here, and kept: '
                                '${hidden.join(', ')}.'}',
                  helperMaxLines: 8,
                  errorText: unreadable == null
                      ? null
                      : 'Write this line as name:: value: $unreadable',
                  errorMaxLines: 3,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final line = unreadableMetadataLine(details.text);
              if (line == null) return Navigator.pop(context, true);
              setDialogState(() => unreadable = line);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
  if (saved != true) return null;
  final newTitle = title.text.trim(), typed = kind.text.trim();
  final newKind = typed.toLowerCase() == 'page' ? 'note' : typed;
  return (source) => editMetadataLines(
    source,
    note,
    details.text,
    notes,
    title: newTitle.isEmpty ? null : newTitle,
    kind: newKind.isEmpty ? null : newKind,
    synonyms: synonyms,
  );
}
