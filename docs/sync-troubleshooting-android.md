# Android sync: troubleshooting

The single entry point for "sync is stuck / slow / lost something" reports on
Android. Written for the person holding the phone; no source code needed.
Parent issue: #23. Parts were last checked in full against Anthorum 0.33.0 (2026-12-04).

## Overview: how sync works on the phone

Anthorum syncs the box over WebDAV (Nextcloud or any server) and directly with
paired devices. Much of this page is about the server route.

| When | What runs | Typical delay |
|---|---|---|
| App open, server has notify_push | Server pushes "files changed", Anthorum pulls | ~1-2 s |
| App open, no push | Poll | every 20 s |
| You leave a note | Sync of your change ("note-close") | immediate |
| You keep typing in one note | Throttled save sync | at most every 2 min |
| App in the background | Android WorkManager job | every 15 min (Android's minimum), first after 1 min |
| "Sync now" on the Sync screen | Full sync | immediate |
| No network, Bluetooth on in Settings > Devices | A paired phone near you is found and synced, with both apps open | about half a minute, then as fast as Bluetooth allows |

Settings > Devices > **When to sync** changes these times. For Wi-Fi, mobile data and
roaming each, you choose all the time (the table above), every 30 minutes, once a day, or
only when you ask. Another phone's hotspot counts as mobile data. While sync waits, the
Devices page says for what, such as "Waits: this phone is roaming" or "Next sync at 14:30",
and your other devices can't fetch from this phone either. **Sync now** on this phone always
works, for that one box. Typing in Anthorum is saved on the phone as always.

Android decides when background work really runs. Battery savers (Huawei, Samsung)
can delay or skip the 15-minute job, so "near-realtime" holds only while the app
is open.

Safety rules that look like "nothing happens" but are on purpose:

- **A conflicted file is left alone.** Until you resolve it, Anthorum skips that file
  (the rest keeps syncing) and overwrites neither side.
- **A bot's file never asks.** Files in `notes/records/` that the same bot wrote on both
  sides take the Nextcloud copy; between two devices without a server, the newer one.
  A conflict with a paired device also ends when a newer Nextcloud copy arrives and you
  changed nothing here.
  The same the other way round: a conflict with Nextcloud ends when the paired device the
  page came from has a newer copy. If that copy and Nextcloud's differ, it asks again.
- **A page nobody changed here does not ask.** When the text on this device is one the paired
  device wrote earlier, its later text is taken. The device knows its last 32 texts of a page;
  both devices need a version from 28 December 2026 or later.
- **A page a program wrote does not ask.** A background job and Anthorum's own repairs
  note each page they write (`_system/program-writes/`). When nobody typed one of the
  two copies, the typed one stays, and of two such copies the later one. The other copy
  goes to Older versions, and the message has Undo; later, More > Incoming > Did by
  itself lists these pages with the same Undo. When it is not certain who wrote a
  text, it asks. Both devices need the version after 0.52.0.
- **An older server copy does not win.** When two paired devices both use Nextcloud and one
  of them still holds a text the other has since replaced or deleted there, the pair does not
  send it back: the newer text is taken (the other goes to Older versions), or the page waits
  for the next server pass to remove it. A text you typed or put back yourself travels as
  usual. Both devices need version 0.54.0 or later.
- **A page deleted before the server knew does not come back.** When a paired device still
  has the server's copy of a page you just deleted here, the pair does not send it back. The
  next sync with the server deletes it there and on the other device. A page that was changed
  on the other device meanwhile is kept and sent. Both devices need the newer version.
- **A question can wait for the paired device.** When the page here came from a paired
  device, nobody typed here and Nextcloud has another text, Anthorum asks that device
  first. Until then Sync says "1 page waits for a paired device", not "Up to date". After a
  day without it, or as soon as you type on the page, it asks you.
- **"Your unsaved copy" is your own text.** The app was closed before it saved, and
  the page changed meanwhile. The newer page stays; tick what you want back.
- **"Synced" needs a yes from the other device.** "Not confirmed yet" means that a sync did not
  reach its end: keep both apps open for a moment. "Needs an app update" means that the
  version there can't confirm; the files sync all the same.
- **The other device can be off.** A conflict with a paired device is settled through
  Nextcloud when that device can't be reached. If Nextcloud has another text, Anthorum
  shows it first and asks again. If Nextcloud doesn't have the page, your choice is
  uploaded. Without Nextcloud, turn the other device on.
  After "keep this device's version" the other device may ask once more when it is back.
- **Large files wait over Bluetooth.** Files over 512 KB (20 MB with faster Bluetooth) stay
  where they are until the phones meet on a network. Text goes first. Nothing is lost.
- **Deletions need proof.** A file missing on one side is deleted on the other only
  when the sync history proves it existed and was removed there. Otherwise it is
  restored.
- **Mass-wipe guard.** If the server folder no longer looks like an Anthorum box, or lost
  more than half of the files, Anthorum refuses to mirror the deletions locally and
  restores instead. This is for server incidents such as a wiped folder or a wrong mount.
- **A big sync asks first.** When a sync would delete more than 10 files that nobody
  deleted in the app, or rewrite at least 50 files and half of the box, it stops before it
  moves anything. **Sync → Check this sync** lists what would be added, changed, moved and
  deleted, and on which side. "Keep the files" puts the deleted ones back where they are
  missing, "Delete" lets the sync go on, and until you choose, both sides stay as they are.
  What you write meanwhile is still sent. New files alone never ask.
- **Deleting a trip, project or book is not a mass wipe.** The device writes the files it
  deletes on purpose to `_system/removed/<device>.jsonl` (name and content as hashes). The
  guard does not count exactly those files. A file with other content than the deleted one
  is still protected.

## Symptoms

1. Notes written on the Mac do not show on the phone while the phone is locked.
2. The Sync screen keeps saying "Syncing" for many minutes, the Library is empty.
3. A sync never finishes after a change; nothing new arrives.
4. "Resolve N conflicts" appears, e.g. "This device deleted; Nextcloud changed".
5. A deleted note comes back.
6. After reinstalling, the app opens the box picker instead of the box.
7. Errors appear while typing (red snack or Sync screen error).

## Root causes

| Symptom | Usual cause |
|---|---|
| 1 | Background job delayed by Android/battery saver; push only works while the app is open |
| 2 | First index of a large box. Thousands of notes take minutes of CPU and look identical to a hang. It is not a hang while the CPU is busy. |
| 3 | The note is in conflict (skipped until resolved) or the server is offline (HTTP 530/1033 = the server host is down) |
| 4 | Both sides changed the same file since the last sync. A machine rewrite on another device counts too. |
| 5 | The deletion could not be proven (file never synced from this device), or the mass-wipe guard fired |
| 6 | Reinstall clears the app's box list; the files are still there |
| 7 | Network drop during a save sync; the next sync retries |

## Repro steps (for a bug report)

1. Note the time, the note's path, and what you did (edit, delete, rename).
2. Sync screen → **Share diagnostics**. It shares one text file holding the sync trace,
   the app error log and the live sync state.
3. Say whether the app was open, in the background, or locked at the time.

## Recovery steps

1. **Open the app and tap Sync now** on the Sync screen. Most "late" notes arrive here.
2. **Resolve conflicts first.** Sync screen → Resolve. For a page, one tap keeps
   the newer copy and the other one stays under Older versions, with Undo; "Show the
   differences" lets you choose place by place. For other files choose which side to keep. "Delete the page" is right when you meant to delete. The file syncs again
   afterwards.
3. **Check Problems.** More → Incoming has a card with the number of problems when there
   are any. Since 0.33.x a sync error or a failed index refresh is listed there with
   **Open Sync** / **Re-index**.
4. **Long first index:** leave the app open and charging. The Library fills when it
   finishes. Do not force-stop it; it resumes from checkpoints but restarts the slow part.
5. **Index looks wrong** (missing notes that are on disk): turn on
   Settings → Extensions → Developer, then Maintenance → **Rebuild index**.
6. **After a reinstall:** pick the same box folder again. Nothing was lost, and the
   Nextcloud account must be entered again.
7. **A deleted note came back:** delete it again after a successful sync. If it keeps
   returning, share diagnostics. That is a bug.
8. **Server down** (530/1033): nothing to do on the phone; sync resumes when the server
   is back. Local edits are kept.
9. **Two pages share a name.** Open **More → Incoming** and look under **Duplicates**.
   Select the page to keep and tap **Merge 2 pages** to check the files before
   confirming. Choose **Not duplicates** to hide a match in this box.
10. **A note is gone after a sync.** Another device deleted it. Open **Settings →
    Sync**, then the box, then **Older versions**, and restore it.
    Copies of files up to 10 MB stay 30 days on this device.
