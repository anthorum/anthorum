/// The Digitisation extension: paper forms and pages, scanned into
/// collections. The files of a scan are in anthorum_core (`scan_archive.dart`),
/// finding the page in a photo is in anthorum_scan.
library;

import 'dart:typed_data';

import 'package:anthorum_ui/ds/app_icons.dart';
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
      pickPhotos: _pickPhotos,
      cameraFactory: scanCameraAvailable ? PluginScanCamera.new : null,
      host: ScanListHost(
        prefs: () => host.listPrefs,
        onPrefsChanged: host.keepListPrefs,
        searchPaths: host.searchPaths,
      ),
    ),
  ),
);

Future<List<Uint8List>> _pickPhotos() async {
  final picked = await FilePicker.pickFiles(type: FileType.image);
  return [for (final file in picked) await file.readAsBytes()];
}
