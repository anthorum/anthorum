# Google Play

The Play build is the release code with one switch on, `ANTHORUM_PLAY` (`lib/play_build.dart`). It keeps the app ID `org.anthorum.app`.

| Left out | Why | Where |
|---|---|---|
| Our own updater, `REQUEST_INSTALL_PACKAGES` | Play forbids apps that update themselves; Play updates this one | `androidSelfUpdatable()` |
| "Send new screenshots" in a shared space, photo access | Play allows broad photo access only when the system picker is not enough for a core function. Picking pictures by hand still works | `ScreenshotsSource.available` |
| The sync service and its notification, `FOREGROUND_SERVICE*` | Play wants a declaration with a video first, also for internal testing. Sync runs with the app open; a long first sync needs the app to stay on screen | `SyncForeground` |
| The extensions OpenLabTwin and Book highlights, also in a vault that has them on | OpenLabTwin has a staff sign-in with a one-time code, and Google's reviewers must reach every function. Book highlights waits until the first testers are done | `extensionOffered()` |

`android/app/src/play/AndroidManifest.xml` removes the permissions, also when a library asks for them.

## Build

`.github/workflows/play.yml` builds and checks the signed bundle. A version tag runs it as a part of `release.yml`: both apps get the same native library, built once, and the GitHub release does not wait for the bundle. It also runs by hand from Actions > Google Play > Run workflow, and on a pull request that changes `android/` or the build steps (not signed, nothing kept). The file is the run's artifact `anthorum-play`; it never goes to the GitHub release, and nothing is sent to Google. `tool/play_bundle.py` fails on a forbidden permission, a wrong app ID, or a library that 16 KB memory pages cannot load.

A test copy for a phone, beside the real app:

```sh
flutter build apk --release --target-platform android-arm64 --dart-define=ANTHORUM_PLAY=true -P tylogProfileSuffix=.profiletest
```

## Upload

By hand in Play Console, with the owner's yes: Test and release > Internal testing > Create new release. The first upload fixes the app ID for good. Play app signing has to use a copy of our own key, set before that upload; otherwise the Play app and the GitHub APK cannot replace each other. A build number can be uploaded only once.
