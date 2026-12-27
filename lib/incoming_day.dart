import 'package:anthorum_core/anthorum_core.dart'
    show attentionOf, dropImageExtensions, dropResultsDir;

import 'github/github_outbox.dart';
import 'index_views.dart';
import 'package:anthorum_core/models.dart';
import 'screenshot_events.dart' show kEventFoundOn;

/// What came in on a day, and where the picture of a screenshot lies: the
/// rules, for every list that shows them.
List<NoteRef> githubConflictNotes(Iterable<GitHubOutboxEntry> entries) => [
  for (final entry in entries.where((entry) => entry.state == 'conflict'))
    NoteRef(
      id: 'github-${entry.mountId}-${entry.id}',
      path: 'github-conflict:${entry.mountId}/${entry.id}',
      title: 'GitHub conflict: ${entry.path}',
      kind: 'github-conflict',
      outgoingLinks: const [],
    ),
];

DateTime? screenshotCapturedAt(NoteRef note) =>
    DateTime.tryParse('${note.properties['captured_at'] ?? ''}')?.toLocal();

List<NoteRef> screenshotsOnDay(VaultIndex? index, String day) =>
    (index?.notesOfKindView('screenshot') ?? const <NoteRef>[])
        .where((n) => n.date == day)
        .toList()
      ..sort((a, b) {
        final first = screenshotCapturedAt(a);
        final second = screenshotCapturedAt(b);
        final order = first == null
            ? (second == null ? 0 : 1)
            : second == null
            ? -1
            : first.compareTo(second);
        return order == 0 ? a.path.compareTo(b.path) : order;
      });

List<NoteRef> incomingOnDay(VaultIndex? index, String day) {
  final notes = (index?.notesView ?? const <NoteRef>[]).where((note) {
    if (attentionOf(note) != 'new') return false;
    // An event found in a screenshot is news on the day it was found.
    if (note.kind == 'event') return note.properties[kEventFoundOn] == day;
    if (note.date == day) return true;
    if (note.kind != 'audio' || note.date != null) return false;
    final stamp = RegExp(r'^audio-(\d{8})-').firstMatch(note.id)?.group(1);
    if (stamp == null) return false;
    final derived =
        '${stamp.substring(0, 4)}-${stamp.substring(4, 6)}-${stamp.substring(6, 8)}';
    return derived == day;
  }).toList();
  notes.sort((a, b) {
    if (a.kind == 'screenshot' && b.kind != 'screenshot') return -1;
    if (a.kind != 'screenshot' && b.kind == 'screenshot') return 1;
    if (a.kind == 'screenshot') {
      final first = screenshotCapturedAt(a);
      final second = screenshotCapturedAt(b);
      final order = first == null
          ? (second == null ? 0 : 1)
          : second == null
          ? -1
          : first.compareTo(second);
      if (order != 0) return order;
    }
    return a.path.compareTo(b.path);
  });
  return notes;
}

/// The name the bot gave an item: its file's.
String botItemId(NoteRef note) =>
    note.path.split('/').last.replaceFirst(RegExp(r'\.typ$'), '');

List<NoteRef> botIncomingOnDay(VaultIndex? index, Set<String> botMountIds) =>
    (index?.notesView ?? const <NoteRef>[])
        .where(
          (note) => botMountIds.any(
            (id) => RegExp(
              '^ext/${RegExp.escape(id)}/items/item-[a-zA-Z0-9_-]+\\.typ\$',
            ).hasMatch(note.path),
          ),
        )
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

String? screenshotAssetPath(NoteRef note) {
  // A note that came back from the owner of a shared space names the picture
  // that was sent (docs/sharing.md, Family AI).
  if (note.id.startsWith('drop-')) {
    for (final attachment in note.attachments) {
      final sent = attachment.path.replaceFirst(RegExp(r'^/+'), '');
      if (sent.startsWith('$dropResultsDir/') &&
          dropImageExtensions.any(sent.toLowerCase().endsWith)) {
        return sent;
      }
    }
    return null;
  }
  final date = note.date;
  if (date == null ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
      !RegExp(r'^shot-[a-f0-9]{16}$').hasMatch(note.id)) {
    return null;
  }
  final path =
      'assets/screenshots/${date.substring(0, 4)}/${date.substring(5, 7)}/${note.id}';
  // An imported picture keeps its own format and is named in the page.
  for (final attachment in note.attachments) {
    final own = attachment.path.replaceFirst(RegExp(r'^/+'), '');
    if (own.startsWith('$path.')) return own;
  }
  return '$path.webp';
}
