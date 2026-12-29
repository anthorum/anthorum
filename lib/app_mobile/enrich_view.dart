import 'package:anthorum_core/enrich.dart';

import '../widgets/enrich_review.dart';

/// What the Mentions strip shows for one day.
typedef EnrichView = ({
  List<EnrichDecision> decisions,
  List<EnrichMarkerOffer> markers,
  List<EnrichLoanOffer> loans,
  String source,
});

/// Whether [view] has no suggestion of any kind.
bool nothingFound(EnrichView view) =>
    view.decisions.isEmpty && view.markers.isEmpty && view.loans.isEmpty;

const EnrichView noEnrich = (decisions: [], markers: [], loans: [], source: '');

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
