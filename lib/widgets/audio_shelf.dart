import 'package:material_ui/material_ui.dart';

import 'package:anthorum_core/anthorum_core.dart'
    show queryNeedles, containsAnyNeedle;

import '../models.dart';
import 'audio_sheets.dart';
import 'constants.dart';
import 'ds/library_toolbar.dart';
import 'ds/app_empty_state.dart';
import 'debounced_search_paths.dart';

/// Library > Audio: every `kind: audio` note, newest first, plus record/import.
class AudioShelf extends StatefulWidget {
  const AudioShelf({
    super.key,
    required this.notes,
    required this.onOpen,
    required this.onRecord,
    required this.onImport,
    this.searchPaths,
  });

  final Future<Set<String>> Function(String query)? searchPaths;

  final List<NoteRef> notes;
  final ValueChanged<NoteRef> onOpen;
  final VoidCallback onRecord;
  final VoidCallback onImport;

  @override
  State<AudioShelf> createState() => _AudioShelfState();
}

class _AudioShelfState extends State<AudioShelf> {
  final _query = TextEditingController();
  late final _textHits = DebouncedSearchPaths(
    search: widget.searchPaths,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void dispose() {
    _textHits.dispose();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needles = queryNeedles(_query.text);
    final audio = [
      for (final n in widget.notes)
        if (n.kind == 'audio' &&
            (needles.isEmpty ||
                _textHits.paths.contains(n.path) ||
                containsAnyNeedle(n.title, needles) ||
                n.aliases.any((alias) => containsAnyNeedle(alias, needles))))
          n,
    ]..sort((a, b) => b.id.compareTo(a.id)); // ids carry the timestamp
    return Column(
      children: [
        LibraryToolbar(
          controller: _query,
          searchKey: const Key('audio-search'),
          hintText: 'Search audio',
          onChanged: (text) {
            _textHits.update(text);
            setState(() {});
          },
        ),
        Padding(
          padding: const EdgeInsets.all(kSpace16),
          child: Row(
            children: [
              FilledButton.icon(
                onPressed: widget.onRecord,
                icon: const Icon(Icons.mic, size: kIcon),
                label: const Text('Record'),
              ),
              const SizedBox(width: kSpace8),
              OutlinedButton.icon(
                onPressed: widget.onImport,
                icon: const Icon(Icons.audio_file_outlined, size: kIcon),
                label: const Text('Import file'),
              ),
            ],
          ),
        ),
        Expanded(
          child: audio.isEmpty
              ? AppEmptyState(
                  icon: Icons.graphic_eq,
                  title: needles.isEmpty
                      ? 'No recordings yet'
                      : 'Nothing matches',
                  hint: needles.isEmpty
                      ? 'Record or import audio to get started.'
                      : 'Try another search.',
                )
              : ListView.builder(
                  itemCount: audio.length,
                  itemBuilder: (context, i) {
                    final n = audio[i];
                    final ms = n.properties['duration_ms'];
                    final parts = [
                      if (n.aliases.isNotEmpty) n.title,
                      if (ms is int)
                        formatClock(Duration(milliseconds: ms)),
                    ];
                    return ListTile(
                      leading: const Icon(Icons.graphic_eq, size: kIcon),
                      title: Text(
                        n.aliases.isEmpty ? n.title : n.aliases.first,
                      ),
                      subtitle: parts.isEmpty
                          ? null
                          : Text(parts.join(' · ')),
                      onTap: () => widget.onOpen(n),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
