import 'dart:async';
import 'dart:convert';

import 'package:anthorum_core/safe_file_name.dart' show exportFileStem;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'package:anthorum_ui/atlas.dart';
import 'package:anthorum_ui/desktop.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/graph.dart';
import '../graph_export.dart';
import '../widgets/share_sheets.dart';
import 'home_flow.dart';

/// What [ShareFlow] needs from the home screen besides [HomeHost].
abstract interface class ShareHost implements HomeHost {
  Future<void>? get assetLoadFuture;

  int get assetRevision;

  AtlasState get atlas;

  Future<Uint8List> compilePdf({
    required String source,
    required Map<String, Uint8List> files,
    String paper,
  });

  Future<void> handOutPdf(String name, Uint8List pdf);

  void magicFeedback(String message);

  String previewSource();

  Future<void> refreshNoteAssets(String source, {bool force});

  Future<void> showTypstHelp({String? error});

  Map<String, Uint8List> typstFiles();
}

/// What leaves the app: a page as PDF, a file, the calendar, the graph.
class ShareFlow extends HomeFlow<ShareHost> {
  ShareFlow(super.home);

  /// Compiles the open note to PDF and hands it to the platform share sheet.
  ///
  /// Shares bytes rather than a path on purpose: on Android the vault lives
  /// behind SAF, so the note has no filesystem path to give anyone, and the
  /// exported PDF should not have to be written into the vault just to leave the
  /// app — reports already do that and land in `outputs/`, where a SAF user
  /// cannot easily reach them.
  ///
  /// Compiles the *preview* source and file map, so what gets shared is exactly
  /// what Preview renders, bibliography and all.
  Future<void> sharePdf() async {
    final exportVault = vault;
    final exportPath = note;
    if (exportVault == null || exportPath == null) {
      home.magicFeedback('Open a page first');
      return;
    }
    if (!workspace.typstPackagesReady) {
      home.magicFeedback('Loading packages…');
      return;
    }
    // A dirty buffer would otherwise share the last-saved bytes.
    if (dirty && !await save(syncAfter: false)) return;
    if (!context.mounted || vault != exportVault || note != exportPath) return;
    final exportSource = home.previewSource();
    final exportRevision = home.assetRevision + 1;
    home.refreshNoteAssets(exportSource, force: true);
    try {
      await home.assetLoadFuture!;
    } catch (error) {
      if (context.mounted) showShareError(context, 'load its files', error);
      return;
    }
    if (!context.mounted ||
        vault != exportVault ||
        note != exportPath ||
        home.assetRevision != exportRevision ||
        home.previewSource() != exportSource) {
      home.magicFeedback('Page changed before PDF export');
      return;
    }
    final exportFiles = home.typstFiles();
    home.magicFeedback('Building PDF…');
    final Uint8List pdf;
    try {
      pdf = await home.compilePdf(
        source: exportSource,
        files: exportFiles,
        paper: vaultRegistry?.pdfPaper ?? 'a4',
      );
    } catch (error) {
      if (!context.mounted) return;
      // Same escape hatch the preview offers, since the cause is the same: the
      // note does not compile.
      unawaited(home.showTypstHelp(error: error.toString()));
      return;
    }
    if (!context.mounted ||
        vault != exportVault ||
        note != exportPath ||
        home.previewSource() != exportSource) {
      home.magicFeedback('Page changed before PDF export');
      return;
    }
    final name = exportFileStem(
      index?.notesByPath[exportPath]?.title ?? '',
      fallback: exportPath.split('/').last.replaceFirst(RegExp(r'\.typ$'), ''),
    );
    await home.handOutPdf(name, pdf);
  }

  /// Settings > Calendars: own events and dated tasks as one .ics file.
  Future<void> exportCalendar() async {
    try {
      final ics = await workspace.ownCalendar();
      if (ics == null || !context.mounted) return;
      await shareFileBytes(
        'Anthorum calendar',
        utf8.encode(ics),
        extension: 'ics',
        mimeType: 'text/calendar',
      );
    } catch (error) {
      if (context.mounted) showShareError(context, 'save the calendar', error);
    }
  }

  Future<void> sharePdfBytes(String name, Uint8List pdf) =>
      shareFileBytes(name, pdf, extension: 'pdf', mimeType: 'application/pdf');

  /// Whether the file left the app: saved, or given to another app. A failure
  /// is said here: most callers have nothing left to do after it.
  Future<bool> shareFileBytes(
    String name,
    Uint8List bytes, {
    required String extension,
    required String mimeType,
  }) async {
    final safeName = exportFileStem(name);
    final filename = '$safeName.$extension';
    try {
      return await _giveOut(name, filename, bytes, extension, mimeType);
    } catch (error, stack) {
      if (context.mounted) {
        final messenger = ScaffoldMessenger.of(context);
        showError(messenger, 'save $filename', error, stack: stack);
      }
      return false;
    }
  }

  Future<bool> _giveOut(
    String name,
    String filename,
    Uint8List bytes,
    String extension,
    String mimeType,
  ) async {
    // Desktop: a save dialog, since the share sheet there has no "save to file".
    if (isDesktopPlatform) {
      final saved = await FilePicker.saveFile(
        fileName: filename,
        bytes: bytes,
        mimeType: mimeType,
        allowedExtensions: [extension],
        type: FileType.custom,
      );
      if (saved != null && mounted) home.magicFeedback('Saved $filename');
      return saved != null;
    }
    // iPad and macOS anchor the share popover to a rect; without one they throw
    // or place it arbitrarily.
    final box = context.findRenderObject() as RenderBox?;
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            bytes,
            mimeType: mimeType,
            name: filename,
            length: bytes.length,
          ),
        ],
        fileNameOverrides: [filename],
        subject: name,
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
    return result.status == ShareResultStatus.success;
  }

  /// Shares the graph as drawn: its layout, lens colours, edge colours and
  /// dashes. Light colours, since an SVG lands on white paper.
  Future<void> shareGraphSvg(
    NoteGraph graph,
    Map<String, Offset> positions,
  ) async {
    final svg = graphSvg(
      graph,
      positions,
      lens: home.atlas.lens,
      communities: workspace.communities,
    );
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            Uint8List.fromList(utf8.encode(svg)),
            mimeType: 'image/svg+xml',
            name: 'anthorum-graph.svg',
          ),
        ],
        fileNameOverrides: const ['anthorum-graph.svg'],
        subject: 'Anthorum graph',
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }
}
