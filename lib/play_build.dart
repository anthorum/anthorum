/// True in the build for Google Play (`--dart-define=ANTHORUM_PLAY=true`,
/// docs/google-play.md). Play forbids an app that updates itself and asks for a
/// declaration for photo access and foreground services, so this build goes
/// without them; `android/app/src/play/AndroidManifest.xml` drops the matching
/// permissions.
const playBuild = bool.fromEnvironment('ANTHORUM_PLAY');
