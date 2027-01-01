# Changelog of button_walk

An app pins a commit in its `pubspec.yaml`. To update: set `ref` to the new commit, `flutter pub get`, then run the walk with `--against` the last run of the old version.

## Unreleased

- **Five more questions for the roles:** a search without a hit that calls the place empty, a number that does not fit its list, a state shown by colour alone, a button named OK or Submit, a line that only repeats its title.
- **Two more measurements, without a model:** "No matches" before anything was searched (`M-UNASKED`), and a switch far from its words in a wide window (`M-FAR`).

## 0.2.0 (31 December 2026)

Nothing has to change in an app that used 0.1.0: `WalkApp`, `button_walk.json` and the commands stay. New is what an app can add.

### New

- **The newcomer:** a model tries one job on the running app and sees only the screen. The 21 kinds of people come with the package; the app brings its jobs.
- **A made-up phone around the app** (`package:button_walk/newcomer_phone.dart`): a chat with a file in it, a file list, "Open with" and Share.
- **Three more roles that review pictures:** the first day (`beta_first_day`), one month in (`beta_month`) and years of use (`beta_power`). 11 roles in all.
- **The people of your app:** a shared role that names people your app doesn't have asks for your own (`personas` in `button_walk.json`).
- **Feature maps** (`package:button_walk/feature_maps.dart`): what a person expects to do with each feature, checked in a plain `flutter test`.
- `--desktop`: the walk in the window of a computer.
- `example/`: a small app with every part connected, to copy from.

### Better

- After Back the walk presses a button again: one that works only once is a problem in the report.
- `--against` finds a button again on another page by its words, counts only the app's own controls, and no longer takes an error for new because of an id, an address, a time or a temporary folder in it.
- Fewer false findings: a calendar, a message over a button, loose rows.
- The model client comes with the package, so nothing else of this repository is needed.

## 0.1.0 (24 December 2026)

The walk with and without a phone, pictures and measurements of every page, the review by roles, the trial of the reviewer, `daily`.
