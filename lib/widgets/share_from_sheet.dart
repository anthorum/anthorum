import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:anthorum_core/helper_name.dart';
import 'package:anthorum_core/anthorum_core.dart'
    show queryNeedles, containsAnyNeedle;
import 'package:anthorum_core/values.dart';

import '../models.dart';
import 'constants.dart';
import 'ds/app_search_field.dart';
import 'ds/app_sheet.dart';

/// Adds a sender without replacing the existing body or its daily reference.
String addShareSender(String source, NoteRef person) {
  final line =
      'From: #$helperName.ref-note(${jsonEncode(person.id)})[${escapeMarkup(person.title)}]';
  final from = RegExp(r'^From:.*$', multiLine: true).firstMatch(source);
  if (from != null) {
    return source.replaceRange(from.end, from.end, '\n$line');
  }
  final comments = source.indexOf('== Comments');
  if (comments >= 0) {
    return source.replaceRange(comments, comments, '$line\n\n');
  }
  return '$source\n$line\n';
}

Future<File> _recentFile() async => File(
  '${(await getApplicationSupportDirectory()).path}/share-from-recent.json',
);

/// Recent senders per source app ('' = any app). The file was a plain list
/// before 0.36.0; that list is read as the any-app entry.
Future<Map<String, List<String>>> _readRecentMap() async {
  try {
    final data = jsonDecode(await (await _recentFile()).readAsString());
    if (data is List) return {'': data.whereType<String>().toList()};
    return {
      for (final e in (data as Map).entries)
        '${e.key}': (e.value as List).whereType<String>().toList(),
    };
  } catch (_) {
    return {};
  }
}

/// Up to 5 recent senders, newest first: those picked for [app] first, then
/// the any-app list.
Future<List<String>> readShareRecents({String? app}) async {
  final map = await _readRecentMap();
  return {...?map[app ?? ''], ...?map['']}.take(5).toList();
}

Future<void> rememberSharePerson(String id, {String? app}) async {
  final map = await _readRecentMap();
  List<String> bump(List<String>? list) =>
      [id, ...?list?.where((e) => e != id)].take(5).toList();
  map[''] = bump(map['']);
  if (app != null && app.isNotEmpty) map[app] = bump(map[app]);
  final file = await _recentFile();
  await file.parent.create(recursive: true);
  await file.writeAsString(jsonEncode(map));
}

class ShareFromSheet extends StatefulWidget {
  const ShareFromSheet({
    super.key,
    required this.notes,
    required this.recent,
    this.app,
  });
  final List<NoteRef> notes;
  final List<String> recent;

  /// Source app of the share ('Telegram'), shown in the title.
  final String? app;

  @override
  State<ShareFromSheet> createState() => _ShareFromSheetState();
}

class _ShareFromSheetState extends State<ShareFromSheet> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final candidates = widget.notes
        .where((n) => n.kind == 'person' || n.kind == 'note')
        .toList();
    final needles = queryNeedles(query);
    final visible = query.trim().isEmpty
        ? [
            for (final id in widget.recent)
              ...candidates.where((n) => n.id == id).take(1),
          ]
        : candidates
              .where(
                (n) =>
                    containsAnyNeedle(n.title, needles) ||
                    n.aliases.any((a) => containsAnyNeedle(a, needles)),
              )
              .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: 400,
        child: AppSheet.body(
          title: widget.app == null
              ? 'From whom?'
              : 'From whom? (${widget.app})',
          trailing: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Skip'),
          ),
          child: Column(
            children: [
              AppSearchField(
                hintText: 'Search people or pages',
                onChanged: (value) => setState(() => query = value),
                onSubmitted: (_) {
                  if (query.trim().isNotEmpty && visible.isNotEmpty) {
                    Navigator.pop(context, visible.first);
                  }
                },
              ),
              Expanded(
                child: ListView(
                  children: [
                    // One tap for the usual sender (Telegram gives no sender).
                    if (query.trim().isEmpty && visible.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: kSpace16),
                        child: FilledButton.icon(
                          key: const Key('share-from-last'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, kMinTapTarget),
                          ),
                          icon: const Icon(Icons.person),
                          label: Text('From ${visible.first.title}'),
                          onPressed: () =>
                              Navigator.pop(context, visible.first),
                        ),
                      ),
                    if (query.trim().isEmpty && visible.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: kSpace16),
                        child: Text(
                          'Recent',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                              ),
                        ),
                      ),
                    if (visible.isEmpty)
                      ListTile(
                        title: Text(
                          query.trim().isEmpty
                              ? 'Search for a person or page'
                              : 'No matching people or pages',
                        ),
                      ),
                    if (visible.isEmpty && query.trim().isNotEmpty)
                      ListTile(
                        key: const Key('share-create-person'),
                        leading: const Icon(Icons.person_add_alt),
                        title: Text('Create person "${query.trim()}"'),
                        onTap: () => Navigator.pop(
                          context,
                          NoteRef(
                            id: '',
                            path: '',
                            title: query.trim(),
                            kind: 'person',
                            outgoingLinks: const [],
                          ),
                        ),
                      ),
                    for (final note in visible)
                      ListTile(
                        title: Text(note.title),
                        onTap: () => Navigator.pop(context, note),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
