# Contributing

## Setup

Flutter stable with Dart 3.12 or newer. Build the native Typst library from this repo's source:

```sh
./tool/setup_typst_native.sh
```

Never run `dart run typst_flutter:setup`. It downloads upstream's prebuilt library and drops the local Rust changes, which breaks the bridge ("Content hash Dart vs Rust out of sync").

## Checks

```sh
flutter analyze
make test-core   # Flutter-independent core, import core and Rust tests
make test        # test-core plus the Typst package tests
```

`make verify` runs the full release gates.

## Changes

- Work on a branch, not on `main`.
- One commit per change.
- A bug fix needs a test that fails before the fix and passes after it.

## Versions

`make release KIND=minor` when the release has something new, `KIND=patch` for fixes only, `KIND=major` only when Anthorum is declared ready for people other than the author. Every build also adds 1 to `+N`.
