// lib/mobile_share_intake.dart
import 'package:anthorum_core/anthorum_core.dart';

import 'widgets/audio_sheets.dart' show isAudioPath;

String? shareSourceApp(String? referrer) {
  if (referrer == null ||
      referrer.isEmpty ||
      referrer == 'org.anthorum.app' ||
      referrer.startsWith('org.anthorum.app.')) {
    return null;
  }
  if (referrer.startsWith('org.telegram')) return 'Telegram';
  if (referrer.startsWith('com.whatsapp')) return 'WhatsApp';
  // A file-provider authority stands in when the chooser hides the sender:
  // `media`/`downloads` name no app, `x.y.provider` names x.y.
  if (!referrer.contains('.') || referrer.startsWith('com.android.'))
    return null;
  return referrer.replaceFirst(RegExp(r'\.(file)?provider$'), '');
}

String addSourceApp(String source, String app) =>
    replaceNoteProperty(source, 'source_app', app);

/// A shared file is audio by extension or by its MIME type: Telegram names a
/// voice message by its bare numeric stem, so the path alone says nothing.
bool isSharedAudio(String path, String mime) =>
    isAudioPath(path) || mime.toLowerCase().startsWith('audio/');
