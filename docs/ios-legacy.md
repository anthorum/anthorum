# Anthorum on iPadOS 15 (legacy iPad build)

Anthorum started as a reader on an iPad mini 4, which stops at iPadOS 15.8.8.
Xcode 27 only deploys to iOS 17 and later, so the Mac can no longer install
a development build on that iPad. Each release therefore ships
`Anthorum-ios15-unsigned.ipa`.

## How it is built

- The `ios` job in `.github/workflows/release.yml` builds iOS with
  Xcode 16.4 (`DEVELOPER_DIR`), which GitHub's `macos-15` runner keeps
  installed. Nothing extra is installed on the Mac. The release does not wait
  for this job: the job `ios-files` adds the file when it is ready.
- `tool/package_ios_legacy.py` wraps `Runner.app` into an `.ipa`, sets the
  bundle id `org.anthorum.app.legacy` and the name "Anthorum 15", and fails the
  release if `Info.plist` or any binary needs an iOS newer than 15.0.
- The project sets iOS 14.0; the built app needs 15.0 because of Flutter and
  its plugins, so no feature is cut. Checked on 0.40.0+217: all 20 binaries have `minos` 15.0
  or lower.

When `macos-15` drops Xcode 16.4, any Xcode 26.x also deploys to iOS 15:
change `DEVELOPER_DIR` to one the runner image lists. Do not move this step
to Xcode 27.

## Installing it on the iPad

The `.ipa` is unsigned. Sign and install it from the Mac or the Windows PC
with [Sideloadly](https://sideloadly.io) and a free Apple ID:

1. Download `Anthorum-ios15-unsigned.ipa` from the release.
2. Connect the iPad by cable, open Sideloadly, drop the `.ipa` in, enter the
   Apple ID, Start.
3. On the iPad: Settings > General > VPN & Device Management > trust the
   Apple ID's developer profile.

A free Apple ID signs for 7 days and allows 3 sideloaded apps at once.
After 7 days the app stops opening; install it again the same way (notes
stay, they live in the app's own storage). Sideloadly's automatic refresh can
do this over Wi-Fi while its app is running on the computer.

Because the bundle id differs, the new app never replaces an older TyLog on
the iPad and starts with its own empty vault. Do not pair it with a vault
you don't want merged.
