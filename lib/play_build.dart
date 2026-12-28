import 'package:anthorum_core/anthorum_core.dart'
    show extensionOn, optionalBuiltInExtensions;

import 'extensions.dart';

/// True in the build for Google Play (`--dart-define=ANTHORUM_PLAY=true`,
/// docs/google-play.md). Play forbids an app that updates itself and asks for a
/// declaration for photo access and foreground services, so this build goes
/// without them; `android/app/src/play/AndroidManifest.xml` drops the matching
/// permissions.
const playBuild = bool.fromEnvironment('ANTHORUM_PLAY');

/// Built-in extensions the Google Play build leaves out: `highlights` waits
/// until the first testers are done, `olt` has a staff sign-in with a one-time
/// code, which Google's reviewers can't use.
const _notOnPlay = {'highlights', 'olt'};

/// Whether this build lists the built-in extension [id].
bool extensionOffered(String id, {bool play = playBuild}) =>
    !(play && _notOnPlay.contains(id)) &&
    (!packagedExtensions.contains(id) || appExtensions.any((e) => e.id == id));

/// The extensions that are on in a vault with these [choices] and this
/// content ([used], `extensionsUsed`), of those that this build has. A synced
/// vault can have one on that this build leaves out; the choice itself stays.
Set<String> extensionsOn(
  Map<String, bool> choices, {
  Set<String> used = const {},
  bool play = playBuild,
}) => {
  for (final id in optionalBuiltInExtensions.keys)
    if (extensionOn(choices, id, used: used) &&
        extensionOffered(id, play: play))
      id,
};
