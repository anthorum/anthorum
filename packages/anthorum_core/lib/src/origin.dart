import 'models.dart';

/// Where a note came from (`docs/thesis/conceptual-model.md`, "Source and
/// derivation"). Derived at build time, never stored: no index bump.
/// Append only: saved views store the names.
enum NoteOrigin { typed, extracted, institutional, imported }

NoteOrigin originOf(NoteRef note) {
  final source = note.properties['source'];
  if (source == 'openlabtwin' || source == 'lab') {
    return NoteOrigin.institutional;
  }
  if (source == 'contacts') return NoteOrigin.imported;
  return switch (note.kind) {
    'screenshot' || 'audio' => NoteOrigin.extracted,
    // Clipped by the article pipeline, not written by the user.
    'article' => NoteOrigin.imported,
    _ => NoteOrigin.typed,
  };
}
