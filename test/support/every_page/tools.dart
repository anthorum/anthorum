// Audio, PDF, scan, pictures, GitHub, settings and the first start.
import 'dart:typed_data';

import 'package:anthorum/github/github_auth.dart';
import 'package:anthorum/github/github_client.dart';
import 'package:anthorum/image_crop.dart';
import 'package:anthorum/scan/scan_screens.dart';
import 'package:anthorum/widgets/settings/github_sign_in.dart';
import 'package:anthorum_scan/anthorum_scan.dart';
import 'package:material_ui/material_ui.dart';
import 'package:anthorum/widgets/anthorum_password_dialog.dart';
import 'package:anthorum/widgets/settings/commands_page.dart';
import 'package:anthorum/widgets/settings/folder_lock_page.dart';
import 'package:anthorum/widgets/settings/p2p_scratch_page.dart';
import 'package:anthorum/widgets/start_page.dart';
import 'package:anthorum/widgets/update_available_dialog.dart';

import 'every_page.dart';

final Map<String, OpenPage> toolPages = {
  'ImageCropPage': (context) => openPage(context, ImageCropPage(
    bytes: _photo(), onDone: (_) async {}, onError: (_) {},
  )),
  'PageCheckScreen': (context) => openPage(context, PageCheckScreen(photo: _photo())),
  'GitHubSignIn': (context) => openPage(context, Scaffold(body: GitHubSignIn(
    auth: _Auth(), resolveToken: () async => null, client: (_) => _Client(),
    openUrl: (_) async => false, onChanged: () {},
  ))),
  'GitHubCodeDialog': (context) => openDialog(context, GitHubCodeDialog(
    code: _code, openUrl: (_) async => false,
  )),
  'CommandsPage': (context) => openPage(context, const CommandsPage()),
  'FolderLockPage': (context) => openPage(context, const FolderLockPage()),
  'AnthorumPasswordDialog': (context) =>
      openDialog(context, setAnthorumPasswordDialog()),
  'P2pScratchPage': (context) => openPage(
    context,
    P2pScratchPage(
      start: (_) async => '',
      receive: (_) async => '',
      startSnapshot: () async => '',
      receiveSnapshot: (_) async => '',
      startDelta: () async => '',
      receiveDelta: (_) async => '',
    ),
  ),
  'StartPage': (context) =>
      openPage(context, StartPage(onChangeFolder: () async => null)),
  'StartExistingSheet': (context) =>
      openSheet(context, const StartExistingSheet()),
  'UpdateAvailableDialog': (context) => openDialog(
    context,
    const UpdateAvailableDialog(version: '1.2.3', notes: 'Improvements', action: 'Update'),
  ),
};

const _code = DeviceCodeResponse(deviceCode: 'device', userCode: 'ABCD',
    verificationUri: 'https://example.test', expiresIn: 60, interval: 1);

class _Auth extends GitHubAuth {
  @override
  Future<String?> token() async => null;
  @override
  Future<void> clear() async {}
  @override
  Future<DeviceCodeResponse> requestDeviceCode() async => _code;
  @override
  Future<String> pollForToken(DeviceCodeResponse code, {bool Function()? isCancelled}) async => 'test';
}

class _Client extends GitHubClient {
  @override
  Future<Map<String, dynamic>> currentUser() async => {'login': 'example'};
}

Uint8List _photo() {
  const w = 120, h = 90;
  final bytes = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final v = x > 25 && x < 95 && y > 10 && y < 80 ? 235 : 40;
      bytes.setAll((y * w + x) * 4, [v, v, v, 255]);
    }
  }
  return encodeJpeg(RgbaImage(bytes, w, h));
}
