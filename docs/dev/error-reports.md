# Error reports of a test version

A tester says yes once, then the app tells us by itself what went wrong. The code is in `lib/diagnostics/`.

| File | What it does |
|---|---|
| `error_reports.dart` | the answer, what is collected, the numbers of the day, putting a report together |
| `report_text.dart` | what may be said about an error and a stack |
| `trail.dart` | the last 40 screens and buttons |
| `report_queue.dart` | the files that wait, and sending them |
| `exits.dart`, `mac_crash.dart`, `ExitReports.kt` | why the system ended the app last time |

## Rules

- **A report is put together from known parts, never cleaned afterwards.** The words of an error stay in the app log on the device: they can hold a file name or a line of a note. A new part needs a case in `test/diagnostics/error_reports_test.dart`, which puts made-up private words everywhere and looks for them in what was sent and in what waits.
- The first word of a log source goes out (`read $path` becomes `read`), so a source never begins with a value. A test holds that.
- A button is named by its class, its icon's number, the class around it and its place in tenths of the window. Its label can be the name of a page.
- Nothing is written or sent before Agree. Off stops everything and deletes what waits.
- **The answer holds for one computer.** It lies in `System/error_reports/<id>/` with the code, the mark and the waiting reports. The id is the command line's `cli-device-id` in the machine folder ([app-folders.md](../app-folders.md)), so it never travels with a copied or synced Anthorum folder. Another computer asks for itself and deletes the reports and marks that came along. A phone has no such folder: a new iPhone set up from a backup of the old one keeps the answer.
- No network is not an error: it is counted.
- The same trouble goes out three times a day, all together 60 reports a day.

## What comes in

| Kind | When |
|---|---|
| `uncaught` | an error nobody caught |
| first word of the source, such as `sync` or `read` | an error the app caught and logged |
| `freeze` | the app did not answer for more than 2 seconds |
| `slow` | opening the vault up to today's page took more than 8 seconds |
| `ended` | the last run crashed, was ended by the system (`fatal`), or stopped without closing (`EndedWithoutClosing`, a `warning`: it can also be a power cut) |
| `daily` | once a day: that it works, and the counts of the day before |

`numbers` holds memory, space, the steps of the start in milliseconds and the counts of the vault. The tag `tester` is the code from Settings > About. Reading the stack of a Mac: [crash-symbols.md](../crash-symbols.md).

Closing the app, an update that restarts it, and on Linux and macOS the signals of a log-out or shutdown (SIGTERM, SIGINT) take the mark away, so they are no `ended`. With reports on, a frozen app does not answer these two signals (Ctrl-C, `kill`), because the app itself handles them: end it with `kill -9`. Android gives the newest five ends since the last look; one that only made room in memory while the app was in the back is left out. Of a Mac crash, a library that is neither Anthorum's nor the system's is sent as `?`, without its name.

Not seen: a crash of the native code on Windows, Linux and iOS says only `EndedWithoutClosing`, with the trail; an error in Android's background sync.

## Where they go

Into one folder of our own Nextcloud, as one JSON file each. No other service is involved. The folder is shared by a link of the type "File request": who has the link can add a file, and can't list, read, change or delete one (tried with Nextcloud 32; it needs 29 or newer).

- The link is the build secret `ANTHORUM_REPORTS_LINK` (GitHub > Settings > Secrets > Actions), which reaches the release builds as a `--dart-define`. Without it a build never asks and never sends. A release built on the Mac needs it in the environment.
- The link stands in the app, so a stranger could find it and add files. What stands in a file is data, never an order. Someone could also fill the storage: a user of its own with a small quota, who shares the folder with us, keeps that away from everything else. After misuse: delete the link, make a new one, change the secret. Older versions then keep their reports for 30 days and drop them.
- The server is off, full or the link is gone: the reports wait on the device, up to 50 and up to 30 days. A report that the server alone refuses (409 or 500) waits too, and the ones behind it still go.

`python3 tool/error_reports.py` on the Mac sums the folder up, `--show 1` prints a report. The roadmap job clears reports of more than 90 days, as the privacy page promises.

## What we took from others

Compared on 31 December 2026; ideas only, no code was copied.

| | Taken | Left out |
|---|---|---|
| Sentry's Flutter library | the trail, a mark that a run did not end well, Android's own list of ends | the library: its reports of native crashes are made outside Dart, where our rules do not reach |
| Hosted Sentry, Bugsink, GlitchTip | | a third party would hold the testers' data |
| Bugsink or GlitchTip on a server of ours | the same trouble as one line, counted by testers | a server to run and update for a few testers; worth another look when there are hundreds |
