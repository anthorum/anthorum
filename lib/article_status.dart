/// Reading-triage pipeline stages, in order. Free-form legacy/custom status
/// values are folded onto these five by `articleStatusStage`.
const articleStatusOptions = [
  'unread',
  'skimmed',
  'read',
  'extracted',
  'cited',
];
const articleStatusLabels = {
  'unread': 'Unread',
  'skimmed': 'Skimmed',
  'read': 'Read',
  'extracted': 'Extracted',
  'cited': 'Cited',
};

/// Relevance rating for triage — how much an article matters to the user's work.
const relevanceOptions = ['high', 'medium', 'low'];
const relevanceLabels = {'high': 'High', 'medium': 'Medium', 'low': 'Low'};

/// Collapses any stored status string onto one of the five pipeline stages.
/// Legacy import default `processed` and empty status are unread; the older
/// `reading` in-progress state and unknown completion values count as read;
/// `summarized` (a custom extraction value) maps to extracted.
String articleStatusStage(String? status) => switch (status ?? 'unread') {
  'unread' || 'processed' || '' => 'unread',
  'skimmed' => 'skimmed',
  'extracted' || 'summarized' => 'extracted',
  'cited' => 'cited',
  _ => 'read',
};

/// The further-along of two stored status values, folded onto the pipeline.
///
/// Imports can carry two competing claims — a bookkeeping `status` and a
/// separate `read_status` — and they disagree in both directions in real data.
/// Taking the later stage means merging them never walks a genuinely-read
/// article back to unread.
String laterArticleStatusStage(String? a, String? b) {
  final left = articleStatusStage(a);
  final right = articleStatusStage(b);
  return articleStatusOptions.indexOf(left) >=
          articleStatusOptions.indexOf(right)
      ? left
      : right;
}
