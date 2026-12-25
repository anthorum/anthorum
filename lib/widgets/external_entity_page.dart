import 'package:material_ui/material_ui.dart';

import '../connectors/connector.dart';
import '../models.dart';
import '../olt/olt_cache.dart';
import 'ds/page_header.dart' show BarTitle;

class ExternalEntityPage extends StatelessWidget {
  const ExternalEntityPage({
    super.key,
    required this.entity,
    required this.notes,
    required this.onOpen,
    this.offlineSince,
    this.signedOut = false,
    this.onSignIn,
  });

  final DateTime? offlineSince;
  final bool signedOut;

  /// Opens the OpenLabTwin settings, where one signs in.
  final VoidCallback? onSignIn;
  final ExternalEntity entity;
  final List<NoteRef> notes;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final children = childrenByParent(notes)[entity.id] ?? const <NoteRef>[];
    final assets = children.where((note) => note.path.startsWith('olt:asset:'));
    final stock = [
      if (entity.properties['stock'] case final List rows)
        for (final row in rows)
          if (row is Map && row['name'] != null) row,
    ];
    final parts = children
        .where((note) => !note.path.startsWith('olt:asset:'))
        .toList();
    final references = notes.where(
      (note) => note.outgoingLinks.any(
        (link) => link == entity.id || entity.aliases.contains(link),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: BarTitle(entity.title)),
      body: ListView(
        children: [
          const ListTile(
            title: Text('OpenLabTwin'),
            subtitle: Text('Read only'),
          ),
          if (entity.kind == 'place' && (offlineSince != null || signedOut))
            ListTile(
              dense: true,
              onTap: signedOut ? onSignIn : null,
              subtitle: Text(
                [
                  if (signedOut) 'Signed out',
                  if (signedOut && onSignIn != null) 'tap to sign in',
                  if (offlineSince != null)
                    'offline since ${formatOltTime(offlineSince!)}',
                ].join(' · '),
              ),
            ),
          if (parts.isNotEmpty) const ListTile(title: Text('Parts')),
          for (final child in parts)
            ListTile(title: Text(child.title), onTap: () => onOpen(child.path)),
          if (entity.kind == 'place') ...[
            if (assets.isNotEmpty) const ListTile(title: Text('Assets here')),
            for (final asset in assets)
              ListTile(
                title: Text(asset.title),
                subtitle: Text(
                  [
                    asset.properties['item'],
                    asset.properties['condition'],
                    asset.properties['seen'],
                  ].where((v) => v != null && '$v'.isNotEmpty).join(' · '),
                ),
                onTap: () => onOpen(asset.path),
              ),
            if (stock.isNotEmpty) const ListTile(title: Text('Stock')),
            for (final row in stock)
              ListTile(
                title: Text('${row['name']}'),
                subtitle: Text(
                  [
                    row['qty'],
                    row['unit'],
                  ].where((v) => v != null && '$v'.isNotEmpty).join(' '),
                ),
              ),
          ],
          if (references.isNotEmpty)
            const ListTile(title: Text('Linked references')),
          for (final ref in references)
            ListTile(title: Text(ref.title), onTap: () => onOpen(ref.path)),
        ],
      ),
    );
  }
}
