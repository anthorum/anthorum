import 'package:anthorum_core/anthorum_core.dart';

import '../write_turns.dart';

/// Reads the board file [id] again and writes what [change] makes of it, in one
/// write turn: what a sync brought meanwhile stays, and none comes in between.
/// [change] gets null when there is no file; null from it writes nothing.
Future<Board?> changeBoard(
  VaultStorage storage,
  String id,
  Board? Function(Board? current) change,
) => inWriteTurn(storage, boardPath(id), () async {
  final next = change(await readBoard(storage, id));
  if (next != null) await writeBoard(storage, next);
  return next;
});
