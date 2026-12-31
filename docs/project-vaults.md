# A project in its own vault

A project or trip that grew inside your vault can move into a vault of its own, for example to share it with other people. Your vault still finds its pages, and the links to it keep working.

## Move it

Open the project's page and choose **More > Move to its own vault**. A list shows what goes. Nothing changes before you press **Move**.

- **Goes with it**: the project's page, the pages that are part of it (and the pages in those), the boards that show only its pages, and the pictures and files they use. The column types and views of a table file go with it.
- **Tick what should go too**: pages that are also in something else, pages that only link to it or that it links to, and boards that also show other pages.
- **Stays**: journal days, people, places and organizations, tasks written on a page that stays, and pages under `projects/thesis/`. A picture that another page uses too is copied and also stays.

A project cannot move out of a shared vault while other people are in it: the pages would leave everyone's vault, and only you would have the new one. After you left it and kept your copy, or after it was deleted for everyone, it can.

**Keep the original here too** makes a copy. The copy and the original then know nothing of each other.

On a computer the new vault is a folder beside the folder of the vault you left. On a phone it is in the app's storage.

## After it

The project's page stays as a short page that says where the project is, with **Open vault** above it. To change the project, open its vault: it opens on the project's page. Your main vault only reads it: search and links find the pages, but you cannot type in them there.

The project stays one row in the Library of the main vault. It is not in the trip and project filter there, and it has no **Delete project**: add pages in its own vault, and put it back before you delete it.

Sharing works as in any vault ([sharing](sharing.md)): invite people to the project's vault and they see nothing of your main vault.

## Your other devices

- **Offer it to my other devices** offers the new vault to the devices that sync the main vault. Accept it there in Settings > Devices. Until then the short page there says that the vault is not on this device.
- The new vault is not on Nextcloud until you connect it there.

## Put it back

On the project's page choose **More > Put back from its own vault**. The project's pages, boards and files return, also new ones and what was changed since. The project's vault goes to Recently deleted for 30 days.

- A journal day that was written in the project's vault is added at the end of the same day in the main vault.
- When the same page was made or changed in both vaults, nothing is moved and the message names the page. Rename or move one of the two, then try again.
- While other people are in the project's vault, leave it or delete it for everyone. It goes to Recently deleted then: bring it back from there, and put the project back.
- Settings and answers made in the project's vault are added to the main vault: kinds and their fields, table views, favorites, saved searches, references, flashcard answers, and decisions with the old names of renamed pages. What the main vault has already stays as it is there, for example a view or saved search that is in both. A kind or field that you deleted in the main vault after the move stays deleted (a project moved out by 0.54.0 or older brings it back).
- These do not return: reading positions, extension, AI and calendar settings, connected folders, the theme, tag synonyms, waiting suggestions of agents, the history of repairs, and page versions. They stay in the project's vault, which you can bring back from Recently deleted for 30 days.
- When a file of the project is missing in its vault on this device, nothing is put back and the message names it. Let that vault sync first, or put it back on the device that has it. Pages that you deleted, renamed or merged there, and pictures that nothing there uses any more, do not count as missing.
- Anthorum cannot tell a board that you deleted there, or a page deleted outside the app, from one that has not arrived. Put any file with that name in its place, put the project back, and delete the file in the main vault.
- When the project's vault cannot be deleted afterwards, the message says so and it stays in your list of vaults.
- Another device keeps its copy of the project's vault. Delete it there yourself.

## What keeps it safe

Every file is copied aside and into the new vault, each copy is read again and compared, and only then does the original leave. When one copy differs, or a file changes meanwhile, everything stays where it was. When Anthorum closes halfway, the next start puts everything back. The copies stay in `.anthorum/undo/` on the device for 30 days.

## From the command line

Quit the app first; `--write` refuses while it runs. Without `--write` it only prints the list:

```text
anthorum project-move <vault> <project> <own-vault> [--also PATH]… [--without PATH]… [--copy | --back] [--write]
```

`--back` leaves the other vault for you to delete. It refuses while other people are in that vault. The files that hold this are described in [vault format](vault-format.md#a-project-in-its-own-vault).
