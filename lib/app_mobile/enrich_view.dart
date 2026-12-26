import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anthorum_core/anthorum_core.dart'
    show
        acceptLoan,
        acceptWaitingFact,
        AgentProposal,
        ClassReadiness,
        Decision,
        EnrichArticleTag,
        EnrichSkipped,
        HealOutcome,
        HealRecord,
        loadDecisions,
        loadEnrichLessons,
        loadOntology,
        mayAcceptAutomatically,
        recordFactDecision,
        runClusterStep,
        WaitingFact,
        waitingFacts;
import 'package:anthorum_core/enrich.dart';
import 'package:anthorum_core/page_format.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, compute, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../atlas.dart';
import '../connectors/olt_today.dart';
import '../date_format.dart';
import '../diagnostics/app_log.dart';
import '../ds/app_icons.dart';
import '../ds/app_sheet.dart';
import '../ds/constants.dart';
import '../ds/dialogs.dart';
import '../ds/guarded.dart';
import '../ds/loading.dart';
import '../ds/snack.dart';
import '../enrich_ledger_retry.dart';
import '../enrich_support.dart';
import '../graph.dart';
import '../incoming_writes.dart';
import '../models.dart';
import '../olt/olt_cache.dart';
import '../review_queue.dart';
import '../scanner.dart';
import '../surfaces.dart';
import '../vault.dart';
import '../widgets/agent_proposal_tile.dart';
import '../widgets/enrich_review.dart';
import '../widgets/fact_decision_tile.dart';
import '../widgets/format_fix_dialog.dart';
import '../widgets/heal_cards.dart';
import '../widgets/proposed_entities.dart';
import '../widgets/slm_card.dart';
import '../widgets/topic_change_tile.dart';
import 'home_flow.dart';

/// What the Mentions strip shows for one day.
typedef EnrichView = ({
  List<EnrichDecision> decisions,
  List<String> tags,
  List<EnrichMarkerOffer> markers,
  List<EnrichLoanOffer> loans,
  List<EnrichArticleTag> articleTags,
  String source,
});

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
  Map<String, List<ProposedMention>> lines,
});

const enrichNotSaved = 'Nothing was saved. It is still here.';
const enrichStillSaving = 'Your last answer was still being saved. Tap again.';

