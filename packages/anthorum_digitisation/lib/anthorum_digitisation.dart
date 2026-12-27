/// The Digitisation extension: paper forms and pages, scanned into
/// collections. The files of a scan are in anthorum_core (`scan_archive.dart`),
/// finding the page in a photo is in anthorum_scan.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:anthorum_ui/diagnostics/app_log.dart';
import 'package:anthorum_ui/ds/app_icons.dart';
import 'package:anthorum_ui/ds/snack.dart';
import 'package:anthorum_ui/extension.dart';
import 'package:anthorum_ui/surfaces.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'src/scan_camera.dart';
import 'src/scan_screens.dart';

class DigitisationExtension extends AppExtension {
  const DigitisationExtension();

  @override
  String get id => 'scan';

  @override
  List<ExtensionEntry> get more => const [
    ExtensionEntry(Surface.moreDigitisation, AppIcons.scan, _open),
  ];
}

Future<void> _open(ExtensionHost host) => Navigator.push<void>(
  host.context,
  MaterialPageRoute(
    builder: (_) => DigitisationScreen(
      storage: host.storage,
      pickPhotos: () => _pickPhotos(host.context),
      cameraFactory: scanCameraAvailable ? PluginScanCamera.new : null,
      host: ScanListHost(
        prefs: () => host.listPrefs,
        onPrefsChanged: host.keepListPrefs,
        searchPaths: host.searchPaths,
      ),
    ),
  ),
);

Future<List<Uint8List>> _pickPhotos(BuildContext context) async {
  final picked = await FilePicker.pickFiles(type: FileType.image);
  final photos = <Uint8List>[];
  final unread = <String>[];
  for (final file in picked) {
    try {
      photos.add(await file.readAsBytes());
    } catch (error, stack) {
      unawaited(AppLog.instance?.record('read a photo', error, stack));
      unread.add(file.name);
    }
  }
  if (unread.isNotEmpty && context.mounted) {
    showSnack(context, 'Could not read ${unread.join(', ')}.');
  }
  return photos;
}
