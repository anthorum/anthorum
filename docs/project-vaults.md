# A project in its own vault

A project or trip that grew inside your vault can move into a vault of its own, for example to share it with other people. Your vault still finds its pages, and the links to it keep working.

## Move it

Open the project's page and choose **More > Move to its own vault**. A list shows what goes. Nothing changes before you press **Move**.

- **Goes with it**: the project's page, the pages that are part of it (and the pages in those), the boards that show only its pages, and the pictures and files they use. The column types and views of a table file go with it.
- **Tick what should go too**: pages that are also in something else, pages that only link to it or that it links to, and boards that also show other pages.
- **Stays**: journal days, people, places and organizations, tasks written on a page that stays, and pages under `projects/thesis/`. A picture that another page uses too is copied and also stays.

A shared vault with other people in it does not offer the move: the pages would leave everyone's vault, and only you would have the new one.

**Keep the original here too** makes a copy. The copy and the original then know nothing of each other.

On a computer the new vault is a folder beside the folder of the vault you left. On a phone it is in the app's storage.

## After it

The project's page stays as a short page that says where the project is, with **Open vault** above it. To change the project, open its vault: it opens on the project's page. Your main vault only reads it: search and links find the pages, but you cannot type in them there.

Sharing works as in any vault ([sharing](sharing.md)): invite people to the project's vault and they see nothing of your main vault.

## Your other devices

- **Offer it to my other devices** offers the new vault to the devices that sync the main vault. Accept it there in Settings > Devices. Until then the short page there says that the vault is not on this device.
- The new vault is not on Nextcloud until you connect it there.

## Put it back

On the project's page choose **More > Put back from its own vault**. The project's pages, boards and files return, also new ones and what was changed since. The project's vault goes to Recently deleted for 30 days.

- A journal day that was written in the project's vault is added at the end of the same day in the main vault.
- When the same page was made or changed in both vaults, nothing is moved and the message names the page. Rename or move one of the two, then try again.
- When other people are in the project's vault, leave it or delete it for everyone first.
- Settings and answers made in the project's vault are added to the main vault: kinds and their fields, table views, favorites, saved searches, references, flashcard answers, and decisions with the old names of renamed pages. What the main vault has already stays as it is there, for example a view or saved search that is in both.
- These do not return: reading positions, extension, AI and calendar settings, connected folders, the theme, tag synonyms, waiting suggestions of agents, the history of repairs, and page versions. They stay in the project's vault, which you can bring back from Recently deleted for 30 days.
- When the project's page and at least half of its files are missing in its vault on this device, nothing is put back. Let that vault sync first, or put it back on the device that has them.
- When the project's vault cannot be deleted afterwards, the message says so and it stays in your list of vaults.
- Another device keeps its copy of the project's vault. Delete it there yourself.

## What keeps it safe

Every file is copied aside and into the new vault, each copy is read again and compared, and only then does the original leave. When one copy differs, or a file changes meanwhile, everything stays where it was. When Anthorum closes halfway, the next start puts everything back. The copies stay in `.anthorum/undo/` on the device for 30 days.

## From the command line

Quit the app first. Without `--write` it only prints the list:

```text
anthorum project-move <vault> <project> <own-vault> [--also PATH]… [--without PATH]… [--copy | --back] [--write]
```

`--back` leaves the other vault for you to delete. The files that hold this are described in [vault format](vault-format.md#a-project-in-its-own-vault).
