import 'package:anthorum_core/src/heal_detect.dart';
import 'package:anthorum_core/src/heal_record.dart';
import 'package:anthorum_core/src/models.dart';

NoteRef healNote(
  String id,
  String path,
  String title, {
  List<String> aliases = const [],
  String kind = 'note',
  Map<String, Object?> properties = const {},
}) => NoteRef(
  id: id,
  path: path,
  title: title,
  aliases: aliases,
  kind: kind,
  properties: properties,
  outgoingLinks: const [],
);

HealContext healCtx({
  required List<NoteRef> notes,
  required Map<String, String> files,
  List<(String, String)> broken = const [],
  Map<String, String> redirects = const {},
  DateTime? now,
}) {
  final index = VaultIndex(
    notesByPath: {for (final note in notes) note.path: note},
    backlinksByTarget: const {},
    problems: [
      for (final (path, target) in broken)
        PkmsProblem(
          code: 'broken-link',
          severity: PkmsSeverity.warning,
          subject: path,
          message: 'unresolved link: $target',
        ),
    ],
  );
  return healContextFor(
    index,
    (path) async => files[path]!,
    ledger: HealLedger(const []),
    now: now ?? DateTime.utc(2026, 12, 3),
    device: 'devA',
    redirects: redirects,
  );
}

Future<List<HealRecord>> run(HealDetector detector, HealContext context) =>
    detector(context);
