/// The News desk extension: the drafts and channels of a news bot. What a
/// decision is and where it goes is in anthorum_core (`news_desk.dart`).
library;

import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:anthorum_ui/table/database_view_store.dart';
import 'package:flutter/widgets.dart';

import 'src/news_desk_actions.dart';

class NewsExtension extends AppExtension {
  const NewsExtension();

  @override
  String get id => 'news';

  @override
  List<ExtensionEntry> get more => const [
    ExtensionEntry(Surface.moreNewsDesk, AppIcons.newsDesk, _openStories),
    ExtensionEntry(Surface.moreChannels, AppIcons.channels, _openChannels),
  ];

  @override
  Set<String> get keptKinds => const {newsItemKind, channelKind};

  /// The decision buttons for a record a news bot keeps.
  @override
  Widget? recordActions(VaultStorage storage, NoteRef note) {
    final owner = note.properties['owner'];
    if (owner is! String || !keptKinds.contains(note.kind)) return null;
    return NewsDeskActions(
      key: ValueKey(note.path),
      storage: storage,
      record: note.id,
      path: note.path,
      kind: note.kind,
      owner: owner,
      properties: note.properties,
    );
  }
}

Future<void> _openStories(ExtensionHost host) =>
    _open(host, newsItemKind, viewId: 'pending');

Future<void> _openChannels(ExtensionHost host) =>
    _open(host, channelKind, viewId: 'review');

/// Opens the table of [kind]; the first time, with the desk's own views.
Future<void> _open(
  ExtensionHost host,
  String kind, {
  required String viewId,
}) async {
  final storage = host.storage;
  if (!await storage.exists(DatabaseViewStore.pathFor(kind))) {
    final store = DatabaseViewStore(storage, kind);
    await store.load();
    await store.save(newsDeskViews(kind));
  }
  await host.openKindTable(kind, viewId: viewId);
}
