# Reading a Mac crash report

Release builds ship without debug info. Each release also has
`Anthorum-macos-symbols.zip`, built from the same commit:

- `app.darwin-*.symbols`: Dart symbols (`--split-debug-info`);
- `*.dSYM`: the app's native debug info, where Xcode produced it;
- `BUILD`: version, commit and Flutter engine revision.

## Frames in `App` (Dart code)

A crash report (`~/Library/Logs/DiagnosticReports/Anthorum-*.ips`) shows
`App` frames as offsets into `kDartSnapshotText`. Turn them into a Dart
stack trace text (`#00 abs <address> virt <offset> _kDartIsolateSnapshotInstructions+0x<offset>`)
and run:

```bash
flutter symbolize -d app.darwin-arm64.symbols -i trace.txt
```

Use `app.darwin-x86_64.symbols` on an Intel Mac. The report's
`usedImages` gives each image's load address; an `App` frame's offset is
its address minus that base.

## Reading an error report

A test version's error reports (`lib/diagnostics/error_reports.dart`) name the
app version: take the symbols of that release. Frames of the Mac's Dart code are
offsets, not names, the last call at the end. Write them as the trace text above, the last call
first, and feed it to `flutter symbolize`, as for a crash report. What else a
report holds: [dev/error-reports.md](dev/error-reports.md).

## Frames in `FlutterMacOS`

Download the engine's symbols for the revision in `BUILD`
(`https://storage.googleapis.com/flutter_infra_release/flutter/<engine>/darwin-x64-release/FlutterMacOS.framework.dSYM.zip`)
and use `atos -o FlutterMacOS.framework.dSYM/Contents/Resources/DWARF/FlutterMacOS -l <load address> <frame addresses>`.
