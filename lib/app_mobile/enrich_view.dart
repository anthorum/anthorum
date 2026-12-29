import 'package:anthorum_core/anthorum_core.dart' show EnrichArticleTag;
import 'package:anthorum_core/enrich.dart';

import '../widgets/enrich_review.dart';

/// What the Mentions strip shows for one day.
typedef EnrichView = ({
  List<EnrichDecision> decisions,
  List<String> tags,
  List<EnrichMarkerOffer> markers,
  List<EnrichLoanOffer> loans,
  List<EnrichArticleTag> articleTags,
  String source,
});

/// Whether [view] has no suggestion of any kind.
bool nothingFound(EnrichView view) =>
    view.decisions.isEmpty &&
    view.tags.isEmpty &&
    view.markers.isEmpty &&
    view.loans.isEmpty &&
    view.articleTags.isEmpty;

const EnrichView noEnrich = (
  decisions: [],
  tags: [],
  markers: [],
  loans: [],
  articleTags: [],
  source: '',
);

/// What the enrich worker proposes as new pages, with the lines it saw.
typedef ProposalData = ({
  List<ProposedEntity> proposals,
  List<ProposedEntity> candidates,
  Map<String, EnrichMentions> mentions,

  /// A line that names each of [proposals], by its key.
  Map<String, String> examples,
});

const suggestionsNotAllRead = 'Some suggestions could not be read. Try again.';
const enrichNotSaved = 'Nothing was saved. It is still here.';
const enrichStillSaving = 'Your last answer was still being saved. Tap again.';
