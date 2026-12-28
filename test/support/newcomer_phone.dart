// A made-up phone around the app, for the newcomer role: a home screen, a chat
// with a file in it, the phone's list of files and its "Open with" and "Share"
// sheets. Which of these offer Anthorum is read from the real Android manifest.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

/// The file types (`application/pdf`) for which Android offers the app when a
/// file is tapped ([action] VIEW) or shared (SEND).
bool manifestTakes(String manifest, String action, String mime) =>
    RegExp(
      r'<intent-filter>.*?</intent-filter>',
      dotAll: true,
    ).allMatches(manifest).any((filter) {
      final text = filter[0]!;
      return text.contains('android.intent.action.$action"') &&
          RegExp(
            r'android:mimeType="([^"]+)"',
          ).allMatches(text).any((type) => _covers(type[1]!, mime));
    });

bool _covers(String pattern, String mime) =>
    pattern == '*/*' ||
    pattern == mime ||
    pattern.endsWith('/*') &&
        mime.startsWith(pattern.substring(0, pattern.length - 1));

class PhoneFile {
  PhoneFile(this.file, this.mime);
  final File file;
  final String mime;
  String get name => file.uri.pathSegments.last;
}

enum PhonePlace { home, chats, chat, files, viewer, other, app }

class NewcomerPhone extends ChangeNotifier {
  NewcomerPhone({
    required this.manifest,
    required this.downloads,
    required this.sent,
    required this.give,
  });

  final String manifest;

  /// The files in Downloads, and the one that Rosa sent in the chat.
  final List<PhoneFile> downloads;
  final PhoneFile sent;

  /// Hands a file to the app, as Android does after a share or "Open with".
  final Future<void> Function(PhoneFile file) give;

  PhonePlace place = PhonePlace.home;
  String title = '';
  PhoneFile? viewed;

  /// What lies over the place: "Open with", "Share", a file menu, the picker.
  String? sheet;
  PhoneFile? _sheetFile;
  Completer<PhoneFile?>? _pick;
  List<String> _pickTypes = const [];
  Completer<bool>? _sending;
  String _sendingName = '';

  /// What the app handed to other people: file name and to whom.
  final handedOut = <(String, String)>[];

  void go(PhonePlace to, [String name = '']) {
    place = to;
    title = name;
    _close();
  }

  void _close() {
    sheet = null;
    final pick = _pick, sending = _sending;
    _pick = null;
    _sending = null;
    pick?.complete(null);
    sending?.complete(false);
    notifyListeners();
  }

  void open(String sheet, [PhoneFile? file]) {
    this.sheet = sheet;
    _sheetFile = file;
    notifyListeners();
  }

  /// The back button; false when the app itself has to answer it.
  bool back() {
    if (sheet != null) {
      _close();
      return true;
    }
    switch (place) {
      case PhonePlace.app:
        return false;
      case PhonePlace.viewer:
        go(PhonePlace.chat);
      case PhonePlace.chat:
        go(PhonePlace.chats);
      case _:
        go(PhonePlace.home);
    }
    return true;
  }

  Future<PhoneFile?> pick(List<String> types) {
    _pickTypes = types;
    final answer = _pick = Completer();
    open('pick');
    return answer.future;
  }

  Future<bool> send(String name) {
    _sendingName = name;
    final answer = _sending = Completer();
    open('send');
    return answer.future;
  }

  void picked(PhoneFile file) {
    final pick = _pick;
    _pick = null;
    _close();
    pick?.complete(file);
  }

  void sentTo(String who) {
    handedOut.add((_sendingName, who));
    final sending = _sending;
    _sending = null;
    _close();
    sending?.complete(true);
  }

  Future<void> _toApp() async {
    final file = _sheetFile!;
    go(PhonePlace.app);
    await give(file);
  }
}

/// The phone's own file list answers when the app asks for a file, and its
/// share sheet when the app hands one out.
class PhoneFilePicker extends FilePickerPlatform {
  PhoneFilePicker(this.phone, this.folder);
  final NewcomerPhone phone;
  final Directory folder;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    final file = await phone.pick(switch (type) {
      FileType.image => const ['jpg', 'png'],
      FileType.audio => const ['m4a', 'mp3'],
      _ => allowedExtensions ?? const [],
    });
    return [if (file != null) _Picked(file.file)];
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => await phone.send(fileName)
      ? folder.uri.resolve(Uri.encodeComponent(fileName))
      : null;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => null;
}

final class _Picked extends PlatformFile {
  _Picked(this.file);
  final File file;
  @override
  String get name => file.uri.pathSegments.last;
  @override
  Uri get uri => file.uri;
  @override
  XFile get xFile => XFile(file.path);
  @override
  int? lengthSync() => file.lengthSync();
  @override
  Future<int> length() => file.length();
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() =>
      file.openRead().map(Uint8List.fromList);
}

class NewcomerPhoneView extends StatelessWidget {
  const NewcomerPhoneView({super.key, required this.phone, required this.app});

  final NewcomerPhone phone;
  final Widget app;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ListenableBuilder(
      listenable: phone,
      builder: (context, _) => IndexedStack(
        index: phone.place == PhonePlace.app && phone.sheet == null ? 1 : 0,
        children: [
          MaterialApp(
            debugShowCheckedModeBanner: false,
            // Its own listener: a route keeps the first `home` it was given.
            home: ListenableBuilder(
              listenable: phone,
              builder: (_, _) => phone.sheet == null ? _place() : _sheet(),
            ),
          ),
          app,
        ],
      ),
    ),
  );

  Widget _place() => switch (phone.place) {
    PhonePlace.home => _home(),
    PhonePlace.chats => _list('Chat', [
      (
        'Rosa',
        'Here is the manual',
        Icons.person,
        () => phone.go(PhonePlace.chat),
      ),
      (
        'Oskar',
        'See you on Tuesday!',
        Icons.person,
        () => phone.go(PhonePlace.other, 'Oskar'),
      ),
    ]),
    PhonePlace.chat => _chat(),
    PhonePlace.files => _list('Files', [
      for (final file in phone.downloads)
        (
          file.name,
          'Downloads',
          Icons.insert_drive_file,
          () => phone.open('open', file),
        ),
    ]),
    PhonePlace.viewer => Scaffold(
      appBar: AppBar(
        title: Text(phone.viewed!.name),
        actions: [
          IconButton(
            tooltip: 'Share',
            onPressed: () => phone.open('share', phone.viewed),
            icon: const Icon(Icons.share),
          ),
        ],
      ),
      body: const Center(child: Text('Boiler manual\n\nPage 1 of 12')),
    ),
    PhonePlace.other || PhonePlace.app => Scaffold(
      appBar: AppBar(title: Text(phone.title)),
      // What was sent to this person shows in their chat, as it would.
      body: Center(
        child: Text(
          [
            for (final (name, who) in phone.handedOut)
              if (phone.title.contains(who)) 'You sent: $name',
          ].join('\n').ifEmpty('Nothing new here'),
        ),
      ),
    ),
  };

  Widget _home() {
    Widget icon(IconData icon, String name, VoidCallback open) => InkWell(
      onTap: open,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [Icon(icon, size: 48), Text(name)],
      ),
    );
    void other(String name) => phone.go(PhonePlace.other, name);
    return Scaffold(
      body: GridView.count(
        crossAxisCount: 3,
        padding: const EdgeInsets.only(top: 160),
        children: [
          icon(Icons.call, 'Phone', () => other('Phone')),
          icon(Icons.chat, 'Chat', () => phone.go(PhonePlace.chats)),
          icon(Icons.photo_camera, 'Camera', () => other('Camera')),
          icon(Icons.folder, 'Files', () => phone.go(PhonePlace.files)),
          icon(Icons.edit_note, 'Anthorum', () => phone.go(PhonePlace.app)),
          icon(Icons.public, 'Internet', () => other('Internet')),
        ],
      ),
    );
  }

  Widget _chat() => Scaffold(
    appBar: AppBar(title: const Text('Rosa')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Hi! I found the manual of your boiler.'),
        Card(
          child: ListTile(
            leading: const Icon(Icons.picture_as_pdf),
            title: Text(phone.sent.name),
            subtitle: const Text('PDF, 2 MB'),
            onTap: () => phone.open('open', phone.sent),
            onLongPress: () => phone.open('menu', phone.sent),
            trailing: IconButton(
              tooltip: 'More',
              onPressed: () => phone.open('menu', phone.sent),
              icon: const Icon(Icons.more_vert),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _sheet() {
    final file = phone._sheetFile;
    final name = file?.name ?? '';
    bool takes(String action) =>
        manifestTakes(phone.manifest, action, file!.mime);
    final pdf = file?.mime == 'application/pdf';
    final anthorum = (
      'Anthorum',
      '',
      Icons.edit_note,
      () => unawaited(phone._toApp()),
    );
    return switch (phone.sheet) {
      'open' => _list('Open $name with', [
        if (pdf)
          (
            'PDF viewer',
            '',
            Icons.picture_as_pdf,
            () {
              phone.viewed = file;
              phone.go(PhonePlace.viewer);
            },
          ),
        if (takes('VIEW')) anthorum,
        if (!pdf && !takes('VIEW'))
          ('No app can open this file', '', Icons.info_outline, null),
      ]),
      'menu' => _list(name, [
        ('Share', '', Icons.share, () => phone.open('share', file)),
        (
          'Save to Downloads',
          '',
          Icons.download,
          () {
            if (!phone.downloads.contains(file)) phone.downloads.add(file!);
            phone._close();
          },
        ),
        ('Delete', '', Icons.delete, phone._close),
      ]),
      'share' => _list('Share $name', [
        ('Chat', '', Icons.chat, phone._close),
        ('Mail', '', Icons.mail, phone._close),
        if (takes('SEND')) anthorum,
        ('Bluetooth', '', Icons.bluetooth, phone._close),
      ]),
      'send' => _list('Send ${phone._sendingName}', [
        ('Oskar', 'Chat', Icons.person, () => phone.sentTo('Oskar')),
        ('Rosa', 'Chat', Icons.person, () => phone.sentTo('Rosa')),
        ('Mail', '', Icons.mail, () => phone.sentTo('Mail')),
      ]),
      _ => _list('Choose a file', [
        for (final file in phone.downloads)
          (
            file.name,
            'Downloads',
            Icons.insert_drive_file,
            phone._pickTypes.isEmpty ||
                    phone._pickTypes.any(file.name.toLowerCase().endsWith)
                ? () => phone.picked(file)
                : null,
          ),
      ]),
    };
  }

  Widget _list(
    String title,
    List<(String, String, IconData, VoidCallback?)> rows,
  ) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ListView(
      children: [
        for (final (name, more, icon, open) in rows)
          ListTile(
            leading: Icon(icon),
            title: Text(name),
            subtitle: more.isEmpty ? null : Text(more),
            enabled: open != null,
            onTap: open,
          ),
      ],
    ),
  );
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// The phone's share sheet, for every file the app gives to another app.
class PhoneShare extends SharePlatform {
  /// The phone of the test that runs now: the app keeps the first [PhoneShare].
  static late NewcomerPhone phone;

  @override
  Future<ShareResult> share(ShareParams params) async =>
      await phone.send(
        params.fileNameOverrides?.first ?? params.files!.first.name,
      )
      ? const ShareResult('phone', ShareResultStatus.success)
      : const ShareResult('', ShareResultStatus.dismissed);
}
