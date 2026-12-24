// Pages and sheets around a note: links, tasks, documents, reviews, tables.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:anthorum/connectors/connector.dart';
import 'package:anthorum/knowledge_screen.dart';
import 'package:anthorum/review/review_store.dart';
import 'package:anthorum/rich_editor/block_palette.dart';
import 'package:anthorum/table/cell_editor.dart';
import 'package:anthorum/widgets/add_to_note_sheet.dart';
import 'package:anthorum/widgets/ai_setup_share_sheet.dart';
import 'package:anthorum/widgets/document_sheet.dart';
import 'package:anthorum/widgets/enrich_review.dart';
import 'package:anthorum/widgets/external_entity_page.dart';
import 'package:anthorum/widgets/flashcards_screen.dart';
import 'package:anthorum/widgets/link_part_sheet.dart';
import 'package:anthorum/widgets/pick_link_target_sheet.dart';
import 'package:anthorum/widgets/review_sheet.dart';
import 'package:anthorum/widgets/task_edit_sheet.dart';
import 'package:anthorum/widgets/task_pictures.dart';
import 'package:anthorum_core/anthorum_core.dart';
import 'package:anthorum_core/table.dart' show ColumnType, TableColumn;
import 'package:material_ui/material_ui.dart';

import '../flashcards.dart';
import 'every_page.dart';

final Map<String, OpenPage> notePages = {
  // Behind it: the answer side and the end of the round.
  'FlashcardsScreen': (context) async {
    final vault = MemoryVaultStorage();
    await vault.writeText(
      'notes/week-1.typ',
      '= Portuguese\n\n$flashcardLines\n',
    );
    if (!context.mounted) return;
    await openPage(
      context,
      FlashcardsScreen(
        storage: vault,
        notes: const [
          NoteRef(
            id: 'week-1',
            path: 'notes/week-1.typ',
            title: 'Portuguese, week 1',
            outgoingLinks: [],
            tags: ['flashcards'],
          ),
        ],
        device: 'phone',
        onOpenPage: (_) {},
      ),
    );
  },
  'AddToNoteSheet': (context) =>
      openSheet(context, const AddToNoteSheet(canDraft: true)),
  'BlockPaletteSheet': (context) =>
      openSheet(context, const BlockPaletteSheet()),
  'DocumentSheet': (context) => openSheet(
    context,
    const DocumentSheet(
      project: TypstProject(
        root: 'projects/garden',
        main: 'garden/main.typ',
        name: 'Garden guide',
        style: 'apa',
        deadline: '2027-06-30',
      ),
      chapters: [
        DocumentChapter(
          path: 'projects/garden/garden/chapters/01-soil.typ',
          title: 'Soil',
          words: 2140,
          included: true,
        ),
        DocumentChapter(
          path: 'projects/garden/garden/chapters/02-seeds.typ',
          title: 'Seeds',
          words: 412,
          included: false,
        ),
      ],
      inbox: [
        DocumentInboxLine(
          path: 'daily/2026/12/2026-12-15.typ',
          line: 4,
          text: 'Add a picture of the compost',
        ),
      ],
      daysLeft: 197,
      inboxTag: 'garden',
    ),
  ),
  'LinkPartSheet': (context) => openSheet(
    context,
    const LinkPartSheet(
      title: 'Garden guide',
      parts: [
        PagePart.heading('Soil', 1),
        PagePart.heading('Compost', 2),
        PagePart.passage(Passage(id: 'b-p4-a3f', page: 4, quote: 'dark soil')),
      ],
    ),
  ),
  'PickLinkTargetSheet': (context) => openSheet(
    context,
    const PickLinkTargetSheet(
      target: 'Shed',
      notePath: 'notes/Plans.typ',
      candidates: [
        (id: 'shed', title: 'Shed', path: 'notes/Shed.typ'),
        (id: 'garden-shed', title: 'Shed', path: 'projects/garden/Shed.typ'),
      ],
    ),
  ),
  'TriageMissingPagesScreen': (context) => openPage(
    context,
    const TriageMissingPagesScreen(
      targets: [
        UnresolvedTarget('Compost', ['notes/Plans.typ', 'notes/Shed.typ']),
        UnresolvedTarget('Ines', ['notes/Plans.typ']),
      ],
    ),
  ),
  'ReviewSheet': (context) => openSheet(
    context,
    ReviewSheet(
      review: const DocumentReview(
        own: [
          Annotation(
            id: 'a-1',
            target: 'soil',
            kind: AnnotationKind.highlight,
            quote: 'dark soil',
          ),
          Annotation(
            id: 'a-2',
            target: 'soil',
            kind: AnnotationKind.comment,
            quote: 'compost',
            comment: 'How much of it?',
            resolved: true,
          ),
        ],
        received: {
          'from-oskar-garden': [
            Annotation(
              id: 'a-3',
              target: 'soil',
              kind: AnnotationKind.tag,
              quote: 'seeds',
              tag: 'spring',
              author: 'Oskar',
            ),
          ],
        },
      ),
      onResolve: (_, _, _) {},
      onMakeTask: (_) {},
    ),
  ),
  // Every part of the form: a parent, an own field, a file and pictures.
  'TaskEditSheet': (context) => openSheet(
    context,
    TaskEditSheet(
      task: _task,
      onSetText: (_, _) async {},
      onSetStatus: (_, _) async {},
      onSetField: (_, _, _) async {},
      onOpenNote: () {},
      parent: const TaskRef(
        id: 'garden',
        notePath: 'notes/Plans.typ',
        text: 'Get the garden ready',
      ),
      onPickParent: () async => null,
      onSetParent: (_, _) async {},
      fields: const [TableColumn('cost', ColumnType.number)],
      onSetOwnField: (_, _, _) async {},
      onOpenFile: (_) {},
      pictures: _pictures,
      readPicture: _readPicture,
      onAddPictures: () {},
      onOpenPicture: (_) {},
    ),
  ),
  'TaskPicturesPage': (context) => openPage(
    context,
    TaskPicturesPage(
      title: _task.text,
      pictures: _pictures,
      read: _readPicture,
      onChanged: (_) {},
    ),
  ),
  'EnrichReview': (context) => openPage(
    context,
    Scaffold(
      appBar: AppBar(),
      body: ListView(
        children: [
          EnrichReview(
            source: _day,
            pages: const [_ines, _camera, _article],
            decisions: const [
              EnrichDecision(
                EnrichMention(surface: 'Ines', type: 'person', line: 1),
                EnrichStatus.review,
                [EnrichCandidate(_ines, 1, strong: false)],
              ),
            ],
            proposals: const [
              ProposedEntity(
                key: 'oskar',
                name: 'Oskar',
                type: 'person',
                typeVotes: {'person': 2},
                notes: {'notes/Plans.typ'},
                sources: {'enrich'},
                days: {'2026-12-15'},
                surfaces: ['Oskar'],
                score: 2,
              ),
            ],
            proposalMentions: const {
              'oskar': [
                (
                  path: 'notes/Plans.typ',
                  title: 'Plans',
                  subtitle: '15 December',
                  line: 'Oskar brings seeds',
                ),
              ],
            },
            onCreateProposal: (_, _) async => true,
            onRejectProposal: (_) async {},
            tags: const ['garden'],
            loans: const [
              EnrichLoanOffer(
                line: 2,
                text: 'Oskar borrowed Camera',
                ledgerSurface: 'Oskar borrowed Camera',
                equipment: [_camera],
                borrower: 'Oskar',
              ),
            ],
            onAcceptLoan: (_) async {},
            onRejectLoan: (_) async {},
            markers: const [
              EnrichMarkerOffer(
                NoteRef(
                  id: 'buy',
                  path: 'notes/Buy.typ',
                  title: 'Buy',
                  outgoingLinks: [],
                ),
                3,
                'Get more seeds',
              ),
            ],
            onAcceptMarker: (_) async {},
            onRejectMarker: (_) async {},
            onAccept: (_, _) async {},
            onReject: (_, _) async {},
            onCreate: (_) async {},
            onIgnore: (_) async {},
            onAcceptTag: (_) async {},
            onRejectTag: (_) async {},
            onSkipLine: (_) {},
            articleTags: const [
              EnrichArticleTag(line: 4, article: _article, tag: 'compost'),
            ],
            onAcceptArticleTag: (_) async {},
            onRejectArticleTag: (_) async {},
          ),
        ],
      ),
    ),
  ),
  // A place, so it shows children, assets, stock and references.
  'ExternalEntityPage': (context) => openPage(
    context,
    ExternalEntityPage(
      entity: const ExternalEntity(
        id: 'olt:place:R1',
        kind: 'place',
        title: 'Workshop',
        properties: {
          'stock': [
            {'name': 'Seed trays', 'qty': 12, 'unit': 'pcs'},
          ],
        },
      ),
      notes: const [
        NoteRef(
          id: 'shelf',
          path: 'notes/Shelf.typ',
          title: 'Shelf',
          outgoingLinks: [],
          partOf: ['olt:place:R1'],
        ),
        NoteRef(
          id: 'drill',
          path: 'olt:asset:drill',
          title: 'Drill',
          outgoingLinks: [],
          partOf: ['olt:place:R1'],
          properties: {'item': 'Drill', 'condition': 'good'},
        ),
        NoteRef(
          id: 'plans',
          path: 'notes/Plans.typ',
          title: 'Plans',
          outgoingLinks: ['olt:place:R1'],
        ),
      ],
      onOpen: (_) {},
      offlineSince: DateTime(2026, 12, 15, 9, 30),
      signedOut: true,
    ),
  ),
  '_RichCellDialog': (context) async => unawaited(
    editRichCell(context, source: '*Seeds*', submit: (_) async => null),
  ),
  'AiSetupShareSheet': (context) => openSheet(
    context,
    const AiSetupShareSheet(
      servers: [('pc', 'Studio PC', 'desktop-pc')],
      tasks: ['screenshots', 'transcribe'],
    ),
  ),
};

const _task = TaskRef(
  id: 'seeds',
  notePath: 'notes/Plans.typ',
  text: 'Sow the seeds',
  priority: 'high',
  due: '2026-12-28',
  properties: {'files': 'notes/Shed.typ'},
);

const _pictures = ['assets/bed.png', 'assets/shed.png'];

/// A one-pixel PNG.
Future<Uint8List?> _readPicture(String path) async => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJ'
  'AAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

const _day =
    'Met Ines in the garden\n'
    'Oskar borrowed Camera\n'
    'Get more seeds\n'
    '- Added: How compost works';

const _ines = NoteRef(
  id: 'ines',
  path: 'people/Ines.typ',
  title: 'Ines',
  kind: 'person',
  outgoingLinks: [],
);

const _camera = NoteRef(
  id: 'TL-1',
  path: 'equipment/Camera.typ',
  title: 'Camera TL-1',
  kind: 'equipment',
  outgoingLinks: [],
);

const _article = NoteRef(
  id: 'compost',
  path: 'notes/Compost.typ',
  title: 'How compost works',
  kind: 'article',
  outgoingLinks: [],
);
