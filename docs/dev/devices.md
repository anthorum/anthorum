# Devices and the Mac

Read this before any device work (phone, emulator install, `adb`), and before work on the Mac.

## On-device profiling (Android)
On the P30, use only the isolated `org.anthorum.app.profiletest` package for device builds and measurements. Never install, uninstall, clear, or launch `org.anthorum.app` (the real app) or `org.tylog.tylog` (the old TyLog, until the owner removes it) during development; verify its recorded `firstInstallTime` remains unchanged before and after device work. The `.profiletest` app already has a real-vault copy for measurements.

For integration tests, prefer `flutter test integration_test/<folder>/<test_file>.dart -d <device-id> --no-uninstall`. If the test requires a separately installed APK, build with the `.profiletest` suffix and run it with `adb install -r` plus `adb shell am instrument`; do not use `flutter drive` on phones that have the real app, because it can uninstall the production package. Keep profile measurements release-signed when the matching key is available:
```bash
cd android && ./gradlew :app:assembleProfile -PtylogProfileSuffix=.profiletest && \
  ~/Library/Android/sdk/platform-tools/adb -s <device-id> install -r app/build/outputs/apk/profile/app-profile.apk
```
Use this APK with DevTools or `integration_test/support/editor_frame_metrics.dart` for Flutter frame timings. `dumpsys gfxinfo` measures platform decor and cannot establish Flutter jank. Never use `svc power stayon` or `flutter drive` for device work.

Cold-start measurements: after `adb install -r` Android relaunches the isolated `.profiletest` app if it was in the foreground, so a following `am start` only reaches the running instance ("intent delivered to currently running top-most instance") and its `ANTHORUM_STARTUP` marks are not a cold start. Always `adb shell am force-stop org.anthorum.app.profiletest` and wait a few seconds before `adb shell monkey -p org.anthorum.app.profiletest 1`; enlarge the log buffer first on noisy phones (`adb logcat -G 16M`).

## Copy a phone's vault first

Before a step that could harm the vault on a phone, copy it to the computer. `tool/backup_android_vault.py` pulls the folder, compares the checksums before, after and on the computer, and fails if a file changed in between:
```bash
python3 tool/backup_android_vault.py --serial <device-id> --source /sdcard/<vault folder> --destination ~/<new folder>
```
It stops the real app (`org.anthorum.app`) for the copy, so run it only when the owner asks for it. It never writes to the phone. CI runs its tests (`test/tool/`) with a stand-in for `adb`.

## On the Mac

Machines, releases and the work log: [facts.md](facts.md).

- Work goes to the workers in the order of [workers.md](workers.md). For Codex the owner calls the models "terra" (`gpt-6.1-terra`, the default there) and "luna" (`gpt-6-luna`).
- Do vault work from one session on the Mac. Don't ask for folder access to the vault from every thread.
