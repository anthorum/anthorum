// A made-up app with two pages: just enough for every part of button_walk.
import 'package:material_ui/material_ui.dart';

void main() => runApp(const SongList());

class SongList extends StatelessWidget {
  const SongList({super.key, this.songs = const ['First Song', 'Second Song']});
  final List<String> songs;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Song List',
    home: SongsScreen(songs: [...songs]),
  );
}

class SongsScreen extends StatefulWidget {
  const SongsScreen({super.key, required this.songs});
  final List<String> songs;

  @override
  State<SongsScreen> createState() => SongsScreenState();
}

class SongsScreenState extends State<SongsScreen> {
  Future<void> _add() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const AddSongDialog(),
    );
    if (name != null) setState(() => widget.songs.add(name));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Songs')),
    body: widget.songs.isEmpty
        ? const Center(child: Text('No songs yet. Add your first one.'))
        : ListView(
            children: [
              for (final song in widget.songs)
                ListTile(
                  title: Text(song),
                  trailing: IconButton(
                    tooltip: 'Remove $song',
                    icon: const Icon(Icons.delete),
                    onPressed: () => setState(() => widget.songs.remove(song)),
                  ),
                ),
            ],
          ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _add,
      label: const Text('Add song'),
      icon: const Icon(Icons.add),
    ),
  );
}

class AddSongDialog extends StatefulWidget {
  const AddSongDialog({super.key});

  @override
  State<AddSongDialog> createState() => _AddSongDialogState();
}

class _AddSongDialogState extends State<AddSongDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add song'),
    content: TextField(
      controller: _name,
      decoration: const InputDecoration(labelText: 'Name of the song'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final name = _name.text.trim();
          // A song without a name would be a row with only a bin.
          if (name.isNotEmpty) Navigator.pop(context, name);
        },
        child: const Text('Add'),
      ),
    ],
  );
}
