import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../../tool/design_ratchet.dart';

void main() {
  test('screens.json passes the ratchet for every real frame', () {
    final screensFile = File('design/screens.json');
    expect(screensFile.existsSync(), isTrue);

    final screens = (jsonDecode(screensFile.readAsStringSync()) as Map)
        .cast<String, Object?>();
    final specHashes = <String, String>{};
    final specsDirectory = Directory('design/figcraft/specs');
    for (final entity in specsDirectory.listSync(recursive: true)) {
      if (entity is! File || entity.path.contains('/alternatives/')) continue;
      final name = entity.uri.pathSegments.last;
      if (!name.endsWith('_light.json')) continue;
      final frame = name.substring(0, name.length - '_light.json'.length);
      final darkFile = File(
        '${entity.path.substring(0, entity.path.length - '_light.json'.length)}_dark.json',
      );
      if (!darkFile.existsSync()) continue;
      Map<String, Object?> readSpec(File file) =>
          (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();
      specHashes[frame] = specHash(readSpec(entity), readSpec(darkFile));
    }

    final violations = checkRatchet(
      screens: screens,
      specHashes: specHashes,
      readTest: (path) =>
          File(path).existsSync() ? File(path).readAsStringSync() : null,
    );
    expect(violations, isEmpty, reason: violations.join('\n'));

    final frames = ((screens['frames'] as Map?) ?? const {})
        .cast<String, Object?>();
    final planned = <String>{
      'graph_structure',
      'graph_timeline_window',
      'graph_local_depth',
      'review_slm_card',
    };
    expect(frames.keys.toSet(), equals({...specHashes.keys, ...planned}));
<<<<<<< HEAD
<<<<<<< HEAD
    expect(
      specHashes,
<<<<<<< HEAD
<<<<<<< HEAD
<<<<<<< HEAD
      hasLength(178),
    ); // 42 + the four W60.F frames + the W62.F6 split + 9 W64 frames + the W67.C-29 palette + the three sync frames + the two repo map frames + the flowchart and journey boards + the two family tree board frames + the Incoming topic changes frame + the New page type frame + 9 Settings page frames + 5 Settings dialog frames + the Extensions page (EXT.4) + the Incoming decisions frame (AMS.5) + 6 Digitisation frames (DS.4) + 2 News desk peeks + the Update available dialog + 6 family tree view frames (FV.3) + 4 sharing frames (SH.6) + 3 live-share frames (SH.12) + the board print sheet + the reading review marks frame (RT.6) + the review sheet (RT.4) + the purpose sheet and Browse and detail pages (CX.6, CX.7) + the New document sheet (DV.2) + the Document sheet (DV.4) + News desk editing + the desktop scan review and its stacked layout (DS.16, DS.17) + the AI setup share sheet (AIP.4) + the sync overview page and device sheet (SO.1) + the graph Scope filter (PG.1) + the Library search empty-tab frame (J-004) + one extension's own page (EXT.5) + the first-start folder sheet (AF.6) + 8 removal Undo and ask frames (RM.1) + 7 wave 2 removal frames (RM.2) + the pair confirm sheet + the tag view, give-vault and offer sheets (SO.2) + the Keep Anthorum syncing dialog (SN.1) + the devices dashboard rework: vaults, wide, device page, vault page, rename dialog, minus the device sheet (SO.4) + the Gantt board phone and wide frames (GR.5) + the library delete ask (RM.3) + the pick link target sheet (GF.6) + the graph Views menu (GF.7) + the start page, its computer and test version forms and the existing notes sheet, minus the purpose sheet and the first-start folder sheet (FS.1)
    expect(frames, hasLength(178));
=======
      hasLength(179),
    ); // 42 + the four W60.F frames + the W62.F6 split + 9 W64 frames + the W67.C-29 palette + the three sync frames + the two repo map frames + the flowchart and journey boards + the two family tree board frames + the Incoming topic changes frame + the New page type frame + 9 Settings page frames + 5 Settings dialog frames + the Extensions page (EXT.4) + the Incoming decisions frame (AMS.5) + 6 Digitisation frames (DS.4) + 2 News desk peeks + the Update available dialog + 6 family tree view frames (FV.3) + 4 sharing frames (SH.6) + 3 live-share frames (SH.12) + the board print sheet + the reading review marks frame (RT.6) + the review sheet (RT.4) + the purpose sheet and Browse and detail pages (CX.6, CX.7) + the New document sheet (DV.2) + the Document sheet (DV.4) + News desk editing + the desktop scan review and its stacked layout (DS.16, DS.17) + the AI setup share sheet (AIP.4) + the sync overview page and device sheet (SO.1) + the graph Scope filter (PG.1) + the Library search empty-tab frame (J-004) + one extension's own page (EXT.5) + the first-start folder sheet (AF.6) + 8 removal Undo and ask frames (RM.1) + 7 wave 2 removal frames (RM.2) + the pair confirm sheet + the tag view, give-vault and offer sheets (SO.2) + the Keep Anthorum syncing dialog (SN.1) + the devices dashboard rework: vaults, wide, device page, vault page, rename dialog, minus the device sheet (SO.4) + the Gantt board phone and wide frames (GR.5) + the library delete ask (RM.3) + the pick link target sheet (GF.6) + the graph Views menu (GF.7) + the page changed dialog, the deleted page conflict and the Resolve all sheet
    expect(frames, hasLength(179));
>>>>>>> f404363 (Conflicts: keep both by default, show only what differs)
=======
      hasLength(177),
    ); // 42 + the four W60.F frames + the W62.F6 split + 9 W64 frames + the W67.C-29 palette + the three sync frames + the two repo map frames + the flowchart and journey boards + the two family tree board frames + the Incoming topic changes frame + the New page type frame + 9 Settings page frames + 5 Settings dialog frames + the Extensions page (EXT.4) + the Incoming decisions frame (AMS.5) + 6 Digitisation frames (DS.4) + 2 News desk peeks + the Update available dialog + 6 family tree view frames (FV.3) + 4 sharing frames (SH.6) + 3 live-share frames (SH.12) + the board print sheet + the reading review marks frame (RT.6) + the review sheet (RT.4) + the purpose sheet and Browse and detail pages (CX.6, CX.7) + the New document sheet (DV.2) + the Document sheet (DV.4) + News desk editing + the desktop scan review and its stacked layout (DS.16, DS.17) + the AI setup share sheet (AIP.4) + the sync overview page and device sheet (SO.1) + the graph Scope filter (PG.1) + the Library search empty-tab frame (J-004) + one extension's own page (EXT.5) + the first-start folder sheet (AF.6) + 8 removal Undo and ask frames (RM.1) + 7 wave 2 removal frames (RM.2) + the pair confirm sheet + the tag view, give-vault and offer sheets (SO.2) + the Keep Anthorum syncing dialog (SN.1) + the devices dashboard rework: vaults, wide, device page, vault page, rename dialog, minus the device sheet (SO.4) + the Gantt board phone and wide frames (GR.5) + the library delete ask (RM.3) + the pick link target sheet (GF.6) + the graph Views menu (GF.7) + the News desk story menu (design review finding 3)
    expect(frames, hasLength(177));
>>>>>>> cca6967 (News desk: one decision row and a menu for a story)
=======
      hasLength(177),
    ); // 42 + the four W60.F frames + the W62.F6 split + 9 W64 frames + the W67.C-29 palette + the three sync frames + the two repo map frames + the flowchart and journey boards + the two family tree board frames + the Incoming topic changes frame + the New page type frame + 9 Settings page frames + 5 Settings dialog frames + the Extensions page (EXT.4) + the Incoming decisions frame (AMS.5) + 6 Digitisation frames (DS.4) + 2 News desk peeks + the Update available dialog + 6 family tree view frames (FV.3) + 4 sharing frames (SH.6) + 3 live-share frames (SH.12) + the board print sheet + the reading review marks frame (RT.6) + the review sheet (RT.4) + the purpose sheet and Browse and detail pages (CX.6, CX.7) + the New document sheet (DV.2) + the Document sheet (DV.4) + News desk editing + the desktop scan review and its stacked layout (DS.16, DS.17) + the AI setup share sheet (AIP.4) + the sync overview page and device sheet (SO.1) + the graph Scope filter (PG.1) + the Library search empty-tab frame (J-004) + one extension's own page (EXT.5) + the first-start folder sheet (AF.6) + 8 removal Undo and ask frames (RM.1) + 7 wave 2 removal frames (RM.2) + the pair confirm sheet + the tag view, give-vault and offer sheets (SO.2) + the Keep Anthorum syncing dialog (SN.1) + the devices dashboard rework: vaults, wide, device page, vault page, rename dialog, minus the device sheet (SO.4) + the Gantt board phone and wide frames (GR.5) + the library delete ask (RM.3) + the pick link target sheet (GF.6) + the graph Views menu (GF.7) + the type-a-code dialog of Add device
    expect(frames, hasLength(177));
>>>>>>> 4f0738f (Add device: the QR code at once, one button to scan, the rest behind Type or paste a code)
=======
    // 42 + the four W60.F frames + the W62.F6 split + 9 W64 frames + the
    // W67.C-29 palette + the three sync frames + the two repo map frames + the
    // flowchart and journey boards + the two family tree board frames + the
    // Incoming topic changes frame + the New page type frame + 9 Settings page
    // frames + 5 Settings dialog frames + the Extensions page (EXT.4) + the
    // Incoming decisions frame (AMS.5) + 6 Digitisation frames (DS.4) + 2 News
    // desk peeks + the Update available dialog + 6 family tree view frames
    // (FV.3) + 4 sharing frames (SH.6) + 3 live-share frames (SH.12) + the
    // board print sheet + the reading review marks frame (RT.6) + the review
    // sheet (RT.4) + the purpose sheet and Browse and detail pages (CX.6, CX.7)
    // + the New document sheet (DV.2) + the Document sheet (DV.4) + News desk
    // editing + the desktop scan review and its stacked layout (DS.16, DS.17) +
    // the AI setup share sheet (AIP.4) + the sync overview page and device
    // sheet (SO.1) + the graph Scope filter (PG.1) + the Library search
    // empty-tab frame (J-004) + one extension's own page (EXT.5) + the
    // first-start folder sheet (AF.6) + 8 removal Undo and ask frames (RM.1) +
    // 7 wave 2 removal frames (RM.2) + the pair confirm sheet + the tag view,
    // give-vault and offer sheets (SO.2) + the Keep Anthorum syncing dialog
    // (SN.1) + the devices dashboard rework: vaults, wide, device page, vault
    // page, rename dialog, minus the device sheet (SO.4) + the Gantt board
    // phone and wide frames (GR.5) + the library delete ask (RM.3) + the pick
    // link target sheet (GF.6) + the graph Views menu (GF.7) + the task edit
    // dialog
    expect(specHashes, hasLength(177));
    expect(frames, hasLength(177));
>>>>>>> Task form: the board's own statuses
=======
    // 176 existing frame pairs plus Duplicates.
    expect(specHashes, hasLength(177));
    expect(frames, hasLength(177));
>>>>>>> Duplicates: tick the page to keep
    for (final name in planned) {
      expect(
        (frames[name] as Map)['status'],
        anyOf('pending', 'covered'),
        reason: '$name is planned by W60.F1 to W60.F4',
      );
    }
  });
}
