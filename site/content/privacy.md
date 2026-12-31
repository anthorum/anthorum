---
title: Privacy
description: "What the Anthorum app does with your notes, and which services it can talk to."
---

Last changed: 31 December 2026. This page covers the Anthorum app on every platform. Anthorum is published by **Sounding Doubts, Unipessoal, Lda**. Questions and requests about your data: [info@anthorum.org](mailto:info@anthorum.org).

**Your notes stay on your own devices.** You need no account, there is no advertising, and we have no server that receives your notes. We can't read them. The app sends us no usage statistics. Only a test version can send us error reports, and only if you agree (see below). Numbers the app shows you about your own writing, such as words in a year, are counted on your device.

## When data leaves your device

- **Sync between your devices:** notes travel encrypted from one device to the other. When the two can't reach each other directly, servers of the iroh network help them connect or pass the encrypted data on. They see technical data such as IP addresses, not your notes. If you turn on Bluetooth sync, two of your Android phones near each other can do this with no internet at all.
- **Nextcloud or another WebDAV server:** notes go to the server you sign in to.
- **Sharing:** what you share goes to the people, devices or apps you choose.
- **Calendar link:** if you switch on the secret link for Google and Outlook, a file with the titles, dates and places of your events and tasks goes to your own Nextcloud. Anyone who has the link can read it, and so can the calendar services you give it to. Switching it off ends the link and deletes the file.
- **AI and transcription:** if you connect an AI service, the text, pictures or recordings you have it work on go to that service, under its own privacy terms. A model on your own computer keeps them there.
- **GitHub:** if you sign in to GitHub, the app exchanges with it what you choose to connect, such as issues.
- **OpenLabTwin:** staff of a connected lab can sign in to its calendar and tasks. Their email address and sign-in code go to that service. The version from Google Play doesn't have this.
- **Downloads:** calendars, articles, extensions and search models are fetched from the web addresses they come from, such as GitHub or Hugging Face. Those servers see your IP address, as with any download.
- **Updates:** a version installed from our website or GitHub asks GitHub for updates, about once a day on Android. You can turn the daily check off. The version from Google Play doesn't do this; Google Play updates it.

Apart from the update check and the technical data from ML Kit described below, this happens only after you turn it on or start it.

## Error reports of a test version

A test version asks once whether it may send error reports. It sends none before you tap **Agree**.

- **What is sent:** crashes, errors, freezes and failed syncs; how long the app took to start; how often it synced, failed to sync or froze in a day; the names of the last screens and buttons you used; the app version; the model of your phone or computer and its system version; memory and free space; the size of your vault, as numbers only; and a random tester code.
- **What is never sent:** your pages, the text you type, file names or sign-ins.
- **Who stores it:** we do, on our own server. No other company gets the reports. We delete them after 90 days.
- **Your IP address:** our server sees it when a report arrives, as with any connection. It is not part of the report.
- **Turning it off:** in Settings > About. This also deletes the reports that still wait on your device.
- **Deleting what was sent:** write to us and give your tester code.

## Permissions on a phone

- **Camera:** scanning a pairing code and photographing pages. Pairing codes are read on the phone with Google's ML Kit. [ML Kit sends Google technical data](https://developers.google.com/ml-kit/android-data-disclosure), such as the phone model, app version, identifiers and speed.
- **Microphone:** recording audio notes, when you start a recording.
- **Notifications:** reminders you set, and sync.
- **Nearby devices (Bluetooth):** finding your own paired phones and syncing with them without internet, only if you turn that on. While it is on and the app is open, the phone sends out a mark that changes every 15 minutes and that only your paired devices can recognise.
- **Location:** only on Android 10 and 11, only for Bluetooth sync, and never in the version from Google Play. These versions of Android ask for it before an app may look for Bluetooth devices. The app does not work out or keep where you are.
- **Photos:** the version from our website or GitHub can send new screenshots to a shared space, only if you turn that on. The version from Google Play has no such function and no access to your photo library; you pick single pictures yourself.

## Deleting your data

Delete notes in the app, or uninstall it: on a phone, that removes the notes stored in the app. Notes in a folder you chose yourself, on your other devices, on your server or with people you shared with stay until you delete them there. We hold no copy.

If you have written to us, you can ask us to delete your message.

## Google Play

If you install from Google Play, Google handles the download and can show us installation numbers and crash statistics, under [Google's privacy policy](https://policies.google.com/privacy).

## Changes

This page changes when the app does something new with data. The date at the top shows the last change.
