# Google Play

The Play build is the release code with one switch on, `ANTHORUM_PLAY` (`lib/play_build.dart`). It keeps the app ID `org.anthorum.app`.

| Left out | Why | Where |
|---|---|---|
| Our own updater, `REQUEST_INSTALL_PACKAGES` | Play forbids apps that update themselves; Play updates this one | `androidSelfUpdatable()` |
| "Send new screenshots" in a shared space, photo access | Play allows broad photo access only when the system picker is not enough for a core function. Picking pictures by hand still works | `ScreenshotsSource.available` |
| The sync service and its notification, `FOREGROUND_SERVICE*` | Play wants a declaration with a video first, also for internal testing. Sync runs with the app open; a long first sync needs the app to stay on screen | `SyncForeground` |
| Location, and with it Bluetooth sync on Android 10 and 11 | From 27 January 2027 Play wants a declaration from every app that asks for precise location. Android 12 and later find Bluetooth phones without it, so there sync over Bluetooth works in the Play app too | `BluetoothBridge.supported` |
| The extensions OpenLabTwin and Book highlights, also in a vault that has them on | OpenLabTwin has a staff sign-in with a one-time code, and Google's reviewers must reach every function. Book highlights waits until the first testers are done | `extensionOffered()` |

`android/app/src/play/AndroidManifest.xml` removes the permissions, also when a library asks for them.

## Bluetooth: what Play asks

Checked in Google's help on 28 December 2026.

- `BLUETOOTH_SCAN` (with `neverForLocation`), `BLUETOOTH_CONNECT` and `BLUETOOTH_ADVERTISE` are asked for when the person turns the switch on. We found no declaration for them in the [permission policy](https://support.google.com/googleplay/android-developer/answer/16558241).
- `BLUETOOTH` and `BLUETOOTH_ADMIN` count up to Android 11 only and ask nobody anything. Bluetooth is not required (`uses-feature`), so no phone is shut out.
- [Data safety](https://support.google.com/googleplay/android-developer/answer/10787469): no new answer. Notes go encrypted from one phone of the person to another, and nobody in between, us included, can read them.
- With the app closed it would need a foreground service of the type `connectedDevice`, use case "Continuous Data Transfer to an External Device": [a text, what happens when it is interrupted, and a video](https://support.google.com/googleplay/android-developer/answer/13392821) that shows pairing in the app. The Play build has no such service, so Bluetooth sync runs with the app open.

Text for the store page: "Two Android phones next to each other keep your notes in step over Bluetooth, with no internet."

Text for the first review, if Google asks what Bluetooth is for: "The user pairs two of their own phones in the app with a code. When there is no internet, the phones find each other over Bluetooth and exchange the user's notes, end-to-end encrypted. It is off by default (Settings > Devices > Bluetooth). The app does not derive location from Bluetooth."

## Error reports: Data safety

A release build can send error reports once the person agreed (`lib/diagnostics/error_reports.dart`, [privacy](../site/content/privacy.md)). Change these answers in Play Console > App content > [Data safety](https://support.google.com/googleplay/android-developer/answer/10787469) before such a build goes to Play.

| Category | Data type | What it is here |
|---|---|---|
| App info and performance | Crash logs | crashes and errors |
| App info and performance | Diagnostics | freezes, failed syncs, start times, memory, free space |
| App info and performance | Other app performance data | the size of the vault, as numbers |
| App activity | App interactions | names of the last screens and buttons |
| Device or other IDs | Device or other IDs | the random tester code |

The same answers for each:

- Collected: yes. Shared: no (Sentry stores it for us, as a service provider).
- Processed ephemerally: no (kept up to 90 days).
- Optional: the person chooses.
- Purposes: App functionality, Analytics.

For the whole form: data is encrypted in transit, and the person can ask for deletion (with the tester code).

## Build

`.github/workflows/play.yml` builds and checks the signed bundle. A version tag runs it as a part of `release.yml`: both apps get the same native library, built once, and the GitHub release does not wait for the bundle. It also runs by hand from Actions > Google Play > Run workflow, and on a pull request that changes `android/` or the build steps (not signed, nothing kept). The file is the run's artifact `anthorum-play`; it never goes to the GitHub release, and nothing is sent to Google. `tool/play_bundle.py` fails on a forbidden permission, a wrong app ID, or a library that 16 KB memory pages cannot load.

A test copy for a phone, beside the real app:

```sh
flutter build apk --release --target-platform android-arm64 --dart-define=ANTHORUM_PLAY=true -P tylogProfileSuffix=.profiletest
```

## Upload

By hand in Play Console, with the owner's yes: Test and release > Internal testing > Create new release. The first upload fixes the app ID for good. Play app signing has to use a copy of our own key, set before that upload; otherwise the Play app and the GitHub APK cannot replace each other. A build number can be uploaded only once.
