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
- No network is not an error: it is counted.
- The same trouble goes out three times a day, all together 60 reports a day.

## What comes in

| Kind | When |
|---|---|
| `uncaught` | an error nobody caught |
| first word of the source, such as `sync` or `read` | an error the app caught and logged |
| `freeze` | the app did not answer for more than 2 seconds |
| `slow` | opening the vault up to today's page took more than 8 seconds |
| `ended` | the last run crashed, was ended by the system, or stopped without closing |
| `daily` | once a day: that it works, and the counts of the day before |

`numbers` holds memory, space, the steps of the start in milliseconds and the counts of the vault. The tag `tester` is the code from Settings > About. Reading the stack of a Mac: [crash-symbols.md](../crash-symbols.md).

Not seen: a crash of the native code on Windows, Linux and iOS says only `EndedWithoutClosing`, with the trail; an error in Android's background sync.

## The address

The build secret `ANTHORUM_REPORTS_DSN` (GitHub > Settings > Secrets > Actions) reaches the release builds as a `--dart-define`. Without it a build never asks and never sends. To try it: `flutter run --dart-define=ANTHORUM_REPORTS_DSN=http://key@127.0.0.1:8000/1` with a small server of your own.

The key inside only allows to send. Limits against misuse are set on the server.

## Why our own sender

Compared on 31 December 2026.

| | Taken | Left out |
|---|---|---|
| `sentry_flutter` (MIT) | the format of a report, the marks of a session, Android's own list of ends, the trail | the package: its reports of native crashes are made outside Dart, where our rules do not reach, and an error's words go along unless each case is stripped |
| Sentry | the server, EU region: free for 5,000 errors a month, one person | |
| Bugsink, GlitchTip | both take the same reports, so a change is one secret | the smaller free plan of GlitchTip (1,000); Bugsink has more (15,000) but no connection for an assistant that we found |
