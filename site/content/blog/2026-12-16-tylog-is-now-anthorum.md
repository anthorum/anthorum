---
title: "TyLog is now Anthorum"
date: 2026-12-16
description: "A new name, a new app ID and the anthorum command. Your notes do not change."
---

The app I have been building as **TyLog** has a new name: **Anthorum**. Version 0.42 is the first release under it, and this site at anthorum.org is its new home.

## Why rename

TyLog said "Typst" and "log". The app outgrew both: it is a journal, but also tasks, research with citations, a graph of people and places, family trees, scanned paper archives and a memory for AI agents. *Anthorum* means "of flowers", the root of *anthology*: a collection you gather over time. That is what a vault becomes.

## What changes for you

Your notes and the vault format do not change. The app has a new app ID (`org.anthorum.app`) and the command line is now `anthorum` instead of `tylog`, so install it by hand once on each device:

- **Android:** Anthorum installs beside TyLog. Sync in TyLog first, then install `anthorum-android.apk`, open the same vault folder and sign in to Nextcloud again.
- **macOS, Windows, Linux:** quit TyLog (and turn off Start at login). On its first start Anthorum takes over TyLog's local settings, devices and search index.
- **Command line and editors:** download `anthorum-cli-*` and use `anthorum` where you used `tylog`, for example `anthorum lsp` in your editor.

Full notes are in the [changelog](https://github.com/berlogabob/TypstSeq/blob/main/CHANGELOG.md) and downloads on the [releases page](https://github.com/berlogabob/TypstSeq/releases/latest).

## What came with 0.42

- **Battery mode** on phones: lighter checks while the power saver is on.
- **Offline Typst packages** in the editor and preview.
- **AI setups as packs**: share your AI servers and routing, never your keys.
- **Sync overview**: every vault and every paired device on one screen.

What comes next is on the [roadmap]({{< relref "/roadmap.md" >}}).
