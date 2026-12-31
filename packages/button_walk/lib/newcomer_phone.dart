/// A made-up phone around an app under test: a home screen, a chat with a file
/// in it, the phone's list of files and its "Open with" and "Share" sheets.
/// Which of these offer the app is read from its real Android manifest.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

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
    this.appName = 'My app',
    this.appIcon = Icons.apps,
    this.sender = 'Nora',
    this.senderLast = 'Here is the file',
    this.friend = 'Ben',
    this.friendLast = 'See you on Friday!',
    this.sentNote = 'Hi! Here is the file.',
    this.sentSize = '1 MB',
    this.viewerText = 'Page 1 of 1',
  });

  final String manifest;

  /// The files in Downloads, and the one that [sender] sent in the chat.
  final List<PhoneFile> downloads;
  final PhoneFile sent;

  /// Hands a file to the app, as Android does after a share or "Open with".
  final Future<void> Function(PhoneFile file) give;

  /// The app under test on the home screen, in "Open with" and in "Share".
  final String appName;
  final IconData appIcon;

  /// The two chats: who sent the file and another person, each with the last
  /// message.
  final String sender, senderLast, friend, friendLast;

  /// The message above the sent file, and the size line of the file.
  final String sentNote, sentSize;

  /// What the file viewer shows.
  final String viewerText;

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
        phone.sender,
        phone.senderLast,
        Icons.person,
        () => phone.go(PhonePlace.chat),
      ),
      (
        phone.friend,
        phone.friendLast,
        Icons.person,
        () => phone.go(PhonePlace.other, phone.friend),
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
      body: Center(child: Text(phone.viewerText)),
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
          icon(phone.appIcon, phone.appName, () => phone.go(PhonePlace.app)),
          icon(Icons.public, 'Internet', () => other('Internet')),
        ],
      ),
    );
  }

  Widget _chat() => Scaffold(
    appBar: AppBar(title: Text(phone.sender)),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(phone.sentNote),
        Card(
          child: ListTile(
            leading: const Icon(Icons.picture_as_pdf),
            title: Text(phone.sent.name),
            subtitle: Text(phone.sentSize),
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
    final own = (
      phone.appName,
      '',
      phone.appIcon,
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
        if (takes('VIEW')) own,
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
        if (takes('SEND')) own,
        ('Bluetooth', '', Icons.bluetooth, phone._close),
      ]),
      'send' => _list('Send ${phone._sendingName}', [
        for (final who in [phone.friend, phone.sender])
          (who, 'Chat', Icons.person, () => phone.sentTo(who)),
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
