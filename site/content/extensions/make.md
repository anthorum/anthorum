---
title: Make your own extension
description: "How to make an Anthorum pack, check it and get it into the market."
---

An extension you make is a pack: one file with notes, pictures, sound and a short description of itself. You write notes, not code. Nothing in a pack runs.

## Two kinds

| Kind | Good for | What happens when someone installs it |
|---|---|---|
| Pack | a course, a word list, a set of templates | its notes are added to the open vault as a project |
| Vault | a tutorial, an example project | it opens as a vault of its own, beside theirs |

## Steps

1. **Write it.** Make the notes in Anthorum, in a vault of their own. Leave out personal data.
2. **Pack it.** For a vault, use the [command line tool](../../commands/):

   `anthorum pack-vault my-folder my-tutorial "My tutorial" 1.0.0 my-tutorial.anthorumpack`

   For a pack of notes, follow the [step by step guide](https://github.com/anthorum/anthorum/blob/main/docs/modules/AUTHORING.md).
3. **Check it.** `anthorum pack-validate my-tutorial.anthorumpack` names anything that is wrong.
4. **Try it.** In the app, open Settings > Maintenance > Extension packs > Install from file…. Use a test vault for a pack; a vault opens on its own.
5. **Publish it.** Attach the file to a release of your own public GitHub repository.
6. **Send it in.** Add a few lines about it to the list in the [market repository](https://github.com/anthorum/market#add-your-extension) and open a pull request.

An automatic check downloads your pack and compares it with your lines. Then a person looks at it and accepts it. After that it is in the app and on this website.

## A new version

Publish a new release and open a pull request that changes the version in the list. Your files stay in your repository, and you choose their licence.
