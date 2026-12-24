// Audio, PDF, scan, pictures, GitHub, settings and the first start.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anthorum/github/github_auth.dart';
import 'package:anthorum/github/github_client.dart';
import 'package:anthorum/image_crop.dart';
import 'package:anthorum/scan/scan_screens.dart';
import 'package:anthorum/vault.dart';
import 'package:anthorum/widgets/audio_note_screen.dart';
import 'package:anthorum/widgets/audio_sheets.dart';
import 'package:anthorum/widgets/github_project_board.dart';
import 'package:anthorum/widgets/settings/github_sign_in.dart';
import 'package:anthorum/widgets/settings/maintenance_page.dart';
import 'package:anthorum_core/anthorum_core.dart' show Board, NoteRef;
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
  'AudioNoteScreen': (context) => openPage(
    context,
    AudioNoteScreen(
      note: const NoteRef(
        id: 'walk',
        path: 'notes/walk.typ',
        title: 'Garden walk',
        kind: 'audio',
        outgoingLinks: [],
      ),
      readSource: (_) async => _audioNote,
      readBytes: (_) async => _silence(),
      writeBytes: (_, _) async {},
      mutate: (_, _) async => true,
      transcriptStatus: (_) async => 'done',
      requestTranscript: (_, _) async {},
      transcriptLang: (_) async => 'en',
      transcriptLangs: (_) async => ['en'],
      selectedLanguages: const ['en', 'pt'],
      translationStatus: (_, _) async => null,
      requestTranslation: (_, _, _, _, _) async {},
      onChanged: () {},
      waveformAvailable: true,
      onOpenProcessing: () {},
      onExport: (_, _, _) async {},
      onOpenAsPage: (_, _) async {},
    ),
  ),
  // Not awaited: the recorder's future ends when the sheet closes.
  '_RecorderSheet': (context) async {
    unawaited(showAudioRecorder(context, onPart: (_) async {}));
  },
  'GitHubProjectBoard': (context) async {
    final dir = await Directory.systemTemp.createTemp('every-page-board');
    if (!context.mounted) return;
    await openPage(
      context,
      GitHubProjectBoard(
        board: const Board(
          id: 'garden',
          title: 'Garden',
          scopeExtra: {
            'github_project': {'owner': 'example', 'number': 1},
          },
        ),
        storage: Vault(dir).storage,
        client: () async => _Client(),
        deviceId: 'test',
      ),
    );
  },
  'HealthReportPage': (context) async {
    final dir = await Directory.systemTemp.createTemp('every-page-health');
    final storage = Vault(dir).storage;
    const path = '_system/health/2026-12-10.json';
    await storage.writeText(path, jsonEncode(_health));
    if (!context.mounted) return;
    await openPage(
      context,
      HealthReportPage(storage: storage, path: path, onOpenPath: (_) {}),
    );
  },
  'ImageCropPage': (context) => openPage(
    context,
    ImageCropPage(bytes: _photo(), onDone: (_) async {}, onError: (_) {}),
  ),
  'PageCheckScreen': (context) =>
      openPage(context, PageCheckScreen(photo: _photo())),
  'GitHubSignIn': (context) => openPage(
    context,
    Scaffold(
      body: GitHubSignIn(
        auth: _Auth(),
        resolveToken: () async => null,
        client: (_) => _Client(),
        openUrl: (_) async => false,
        onChanged: () {},
      ),
    ),
  ),
  'GitHubCodeDialog': (context) => openDialog(
    context,
    GitHubCodeDialog(code: _code, openUrl: (_) async => false),
  ),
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
    const UpdateAvailableDialog(
      version: '1.2.3',
      notes: 'Improvements',
      action: 'Update',
    ),
  ),
};

const _code = DeviceCodeResponse(
  deviceCode: 'device',
  userCode: 'ABCD',
  verificationUri: 'https://example.test',
  expiresIn: 60,
  interval: 1,
);

class _Auth extends GitHubAuth {
  @override
  Future<String?> token() async => null;
  @override
  Future<void> clear() async {}
  @override
  Future<DeviceCodeResponse> requestDeviceCode() async => _code;
  @override
  Future<String> pollForToken(
    DeviceCodeResponse code, {
    bool Function()? isCancelled,
  }) async => 'test';
}

class _Client extends GitHubClient {
  @override
  Future<Map<String, dynamic>> currentUser() async => {'login': 'example'};

  /// One project with a card to drag; a move (mutation) succeeds.
  @override
  Future<Map<String, dynamic>> graphQL(
    String query,
    Map<String, dynamic> variables,
  ) async => query.contains('mutation')
      ? {}
      : {
          'viewer': {'login': 'example'},
          'repositoryOwner': {
            'projectV2': {
              'id': 'project',
              'viewerCanUpdate': true,
              'fields': {
                'nodes': [
                  {
                    '__typename': 'ProjectV2SingleSelectField',
                    'id': 'field',
                    'name': 'Status',
                    'options': [
                      {'id': 'todo', 'name': 'Todo'},
                      {'id': 'done', 'name': 'Done'},
                    ],
                  },
                ],
              },
              'items': {
                'nodes': [
                  {
                    'id': 'one',
                    'fieldValues': {
                      'nodes': [
                        {
                          'optionId': 'todo',
                          'field': {'id': 'field'},
                        },
                      ],
                    },
                    'content': {'title': 'Water the plants'},
                  },
                ],
                'pageInfo': {'hasNextPage': false, 'endCursor': null},
              },
            },
          },
        };
}

const _audioNote =
    '#tylog.attachment("/assets/audio/walk.wav", kind: "audio")[Walk]\n'
    '== Summary\n- 00:00 A short walk.\n'
    '== Scenes\n- 00:00 By the gate\n'
    '== References\n- 00:00 Seed list\n'
    '== Comments\n- 00:00 Check the roses\n'
    '== Transcript\n- 00:00 Hello from the garden.\n';

const _health = {
  'date': '2026-12-10',
  'scanned': 12,
  'typstCompile': {'checked': 10},
  'issues': [
    {
      'code': 'broken-link',
      'path': 'notes/garden.typ',
      'line': 3,
      'message': 'No page called Shed',
    },
    {'code': 'broken-link', 'path': 'notes/walk.typ', 'line': 7},
    {'code': 'missing-title', 'path': 'daily/2026-12-10.typ'},
  ],
};

/// One second of silence as a WAV file.
Uint8List _silence() {
  const rate = 8000, size = rate * 2;
  final data = ByteData(44 + size);
  void text(int at, String s) =>
      Uint8List.sublistView(data).setAll(at, ascii.encode(s));
  text(0, 'RIFF');
  data.setUint32(4, 36 + size, Endian.little);
  text(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 1, Endian.little); // mono
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, size, Endian.little);
  return data.buffer.asUint8List();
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
