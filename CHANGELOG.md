# Changelog

Notable changes per release. Builds before 0.2.0 were all tagged `0.1.0+N`;
their history is in the commit log and the GitHub release notes.

## Unreleased

### Added

- Settings > AI > **Online access** (Mac): one switch lets Claude and ChatGPT on the web read a box and suggest changes, through Tailscale, while Anthorum runs. It is off until you turn it on, for one box at a time, and shows the address and the key to paste into the chat.
- Boxes > **Scan a code** adds a box from another device or person as quickly as it is shared. The first start page has it too, under **I have pages or an invitation**. The box that is open stays as it is, and a device without a camera takes the code as text.

### Changed

- A tap in the list of boxes opens the box at once. Only the very first tap shows its page; later the page is behind the button beside its name.
- One **New box** in the list instead of New box and New shared box: any box can be shared later. **Share with someone** still starts a new shared box.

### Changed

- Incoming says when new screenshots have not been read for more than two hours, since when and why. Before, they were missing without a word.

## 0.56.0+246

In short: the graph shows how two pages connect, and Older versions marks the words that changed. A chat on the web (Claude, ChatGPT) can read your box through a door you open yourself, and only suggests changes. Seven features have one name each. A saved search, star or calendar that you remove stays removed on every device. About forty faults are repaired after a check of the whole app before the first testers.

After the update: nothing to do. Update every device: sync between two devices needs this version on both.

### Added

- Graph: tap a page, then **How it connects**. It lists the pages that are close to it but not linked yet, each with its open tasks and last change, and shows the way to any page you choose, step by step.
- `anthorum explore <box> <page> --to <other>` and `--near` answer the same in the command line, over pages, tags and mapped code; agents have `to` and `near` in `explore`.
- `anthorum mcp <box> --http` lets a chat on the web (Claude, ChatGPT) read your box and suggest changes, through a tunnel of your own. It asks for a key, never writes to a note by itself, and does not show notes with the tag `private` or in the folders you close. How to: docs/mcp.md, Online door.

### Changed

- **Older versions** of a page shows which words of a line changed, in bold, and says when lines only moved to another place. What comes back is as before.
- **Kept copies** is the new name of the list of copies that sync keeps before it replaces or deletes a file (box page > Files and sync). **Older versions** now only means the versions of one page, in its ⋮ menu.
- One name for seven features that had two: **Pages that link here** (was Backlinks), **Scans** (was Digitisation), **Recordings** in Library (was Audio), **Search by meaning** (was Semantic search), **Make part of another page** (was Convert namespace) and **Packs** (was Extension packs). **Review** now only means comments on a text: for two versions after a sync you **Choose one by one**, a scan is **Checked**, and Incoming says **Decide**. Only the words changed.
- Graph: on a computer Timeline is a list of days and Structure an outline, as on a phone; before, both shrank to one thin row. On Network seen from afar, no topic lies on another.
- The tutorial follows today's app: Library > Pages, the filters Type and Shelf, **Send this page as PDF**, and how to delete the tutorial.
- One name where there were two: **Send this page as PDF** also in Search, **Details** on a recording, **Person or place** when you mark text, and shared box instead of shared space.
- Tap a person in a box card or on the box's page to see their right and, for the owner of the box, change it: **Can edit**, **Can comment** or **Reads only**. It works on a box that is not open. It replaces the "can edit" switch.
- A third right in a shared box, **Can comment**: the person reads every page, highlights and comments, and no page changes through them. Their comments reach the others by a sync between connected devices, or as a file (**Send changes** on the box's page). A device with an older version treats them as someone who only reads.
- Repair questions of one kind show five cards and "and N more". **Never ask this here** in the menu of such a card ends that kind for the box, and Settings > Repairs turns it on again.
- "Last repair run" says when pages were last repaired and whether the app or the background job did it. A later try that was refused is named after it.
- Claude Code and Codex change pages only as suggestions, which wait in Incoming. Their work log, tasks and the roadmap are still written at once. A box whose own setting lets agents write keeps it.
- `anthorum learn-report` counts a yes from **Accept all** apart from a yes on one card, and names the words that get another first suggestion because of your answers.

### Fixed

- A shared box that two people sync through one shared Nextcloud folder no longer takes the second person for the first. Who you are stays on your device; on a second device of your own, the box's page asks once. When someone in the box only reads, it asks as soon as the box opens, and pages can't be changed before that. The last changes you sent stay on their device too, so two devices no longer ask which copy to keep.
- Incoming: a task, title or date heard in a recording, and a Fill info draft, can be added after the page was renamed. A suggestion for a deleted page can be rejected.
- **Fill info** says that it may find nothing, instead of promising a draft.
- Topics: when one splits, accepting it keeps both parts; before, the smaller or larger one could disappear. The name you gave a topic stays with it when its main tag changes, and topics and names from another device show after the sync, not only when the box opens again.
- Library > Pages > Favorites lists everything with a star, also articles, recordings and chapters of a book.
- Moving a project to its own box takes along the cited sources when the list of sources is written in braces, `{key: {…}}`.
- The manual's Typst example works when you copy it: it named two functions that do not exist.
- PDF: the list after **Passage saved** closes with **Done**. It said Cancel, as if the passage would go away again.
- **Older versions**: the first change to a page that came by an import, a sync or another program keeps its text from before. Until now that text was in no version.
- Graph: on Network the dots of a small box keep apart; before, pages without links lay on each other in a heap.
- Graph: when the open page has no links, Nearby says so and has a button for all pages. It said that the graph is empty, also when other pages are linked.
- Graph on a phone: the title of a page with a suggested link is readable again beside Accept and Reject; before, the buttons took its whole room.
- Online door: a chat can no longer suggest a new section for a page that names a closed note; the name it never saw would have been gone once you accepted. It can still add text to such a page.
- After you say yes to a big sync with a connected device, it starts at once, also while sync waits for Wi-Fi or its time.
- A single deleted page now asks for a sync to Nextcloud right away, as an edit does.
- Two devices that each saved a search under one name keep both: the second shows as "name (2)", and deleting one no longer deletes the other.
- A saved search, a star or a calendar that you remove on one device stays removed after a sync; before, it often came back from another device. A calendar renamed on one device no longer shows twice, and two devices that change different settings both keep their change.
- A star, a saved search or a calendar that you set again after removing it stays. Pairing again with a device that has a new box no longer removes them here, and a settings file that is no text no longer stops at every sync.
- A link on today's page becomes a link to its saved page only when you asked for it there or choose **Save links as articles**.
- Settings > Calendars: a change no longer undoes what another device changed while the page was open, and that change shows on the page.
- Ticking a task that is an item of a list keeps the bullet and the indent.
- A star set on another device shows at once after a sync, and a tap on a star that was not shown yet no longer removes it. Journal days with a star are under Library > Pages > Favorites.
- A theme, a Typst package or a list of sources that arrives by sync is used at once, not only when the box is opened again.
- A shared box synced over Nextcloud between your own devices no longer asks which copy of its internal lists to keep, and a kept copy is no longer sent to the whole group because of that choice.
- Habits shows repeating tasks written in a list item, as Preview does.
- A link saved before says so when you share or save it again; one that failed is tried again. **Save links as articles** also links pages that another note asked for.
- A translation that you removed from a screenshot's page can be asked for again.
- Help says how to write Habits and a Diagram; it pointed to the plus, which has neither. They are written in Read or edit > Source.
- Graph: the Network map no longer fails to draw when every page with one tag also has a bigger tag of another topic.
- Online door: a chat can no longer suggest text with `[closed]` in it, which would have replaced the name of a closed note in your page once you accepted.
- Decisions made before the repository moved to anthorum/anthorum count for it under both names: `recall` and `facts export` found only 12 of 32 with the new name.
- Graph: on Territory a topic's name no longer lies over page names. On Timeline each day counts the pages listed beside it, and a day whose pages are all listed under a later day is left out; its date still stands on the page's line.
- Repo map on a phone draws the eight main folders and groups the rest, so that dots and names no longer cover each other.
- Graph: every dot and its name are inside the screen when a map opens, dots no longer lie on each other, no dot covers a name, and the bar of the chosen page no longer hides dots. The line buttons above the map show their line's colour again.
- Repo map: Layers opens on its top folder instead of an empty corner, and long folder names show their end, so that two folders no longer read the same.
- A wide whiteboard or diagram opens on the card where it starts, not half off the screen.
- **Put back** of a project no longer refuses because you deleted a board in its box.
- Removing a tag in page details no longer changes a `tags::` line inside a code block.
- Two lines that hold only `|` stay text, not a table that can't be drawn.

## 0.55.0+244

In short: a vault is now called a box, and one screen shows all boxes and devices, with one Add page for a device or a person. You choose when to sync for Wi-Fi, mobile data and roaming. "Synced" means that the other device confirmed it, and a big sync asks before it deletes. Search finds the page for a whole question. About a hundred faults are repaired.

After the update: nothing to do. Update every device: sync between two devices needs this version on both.

### Added

- **When to sync**, in Settings > Sync > My other devices. On Android you choose for Wi-Fi, mobile data and roaming each: all the time, every 30 minutes, once a day, or only when you ask. A computer or iPhone has one choice. It counts for Nextcloud and for your devices, in all boxes. Sync now always works, and nothing changes until you choose.
- **Boxes and devices**, one screen from the list of boxes and from Settings > Sync > My other devices. Boxes shows each box with its state, the devices it is on and the people it is with; Devices shows each device with its boxes and the ones it does not have. What needs you stays on top.
- **One Add page** for any box, from its card, its page or **Give it a box** on a device: a device of yours or a person, and whether they can edit or only read. **Give a box** on a device's page and **Add a person** under Share with someone open it too. The box you have open stays open.
- **Add a person** on a box of your own shares that same box: it says how many pages they get, asks once, and shows the invitation. No new box is made, and when the other people have left it says **Only you** again.
- Edit details says at once when a page takes no changes (the page a moved project left behind), instead of taking what is filled in and dropping it.
- A big sync asks first. When it would delete more than 10 files, or rewrite at least 50 files and half of the box, it stops before anything moves and shows what would be added, changed, moved and deleted, and where. You can put the deleted files back, go on, or decide later. Things you delete in the app itself don't ask again, and new files never do.
- Search finds the page for a whole question, such as "who did we meet at the harbour". Before, a page had to hold every word. Pages with only some of the words come after the others and say so, and a page found by its meaning says "similar meaning". A word also finds its other endings. Agents get the same with `search`, where such a page is marked `some_words`.
- Extensions for VS Code and Zed: Typst errors as you type, completion and help, and in a box links between notes with repairs for dead ones. In VS Code also live preview, PDF export, colours, today's page and a new note. Both download the Anthorum server themselves when it is not there. They are not in the stores yet; the guide for editors says how to add them.
- A test version asks once whether it may send error reports. After Agree it sends crashes, errors, freezes, failed syncs and slow starts by itself, with the last screens and buttons as names from the code, versions, memory, space and the number of pages. Never pages, typed text, file names or sign-ins. Settings > About has the switch, the time of the last report and a short tester code; switching it off deletes what still waits. A build from the source has no address and never asks.

### Changed

- A vault is now called a box: a folder with your pages, tasks, photos and recordings. Only the word changed. Your files, folders, commands and file formats stay as they are, and a search for "vault" in Settings still finds its place.
- "Synced" between two devices now means that the other device confirmed it. Until then the app says what is missing: "2 changes waiting", "Not confirmed by Pixel 8", or that the other device needs an app update. A device that was only reached for a moment, or stopped halfway, no longer counts as synced. A box that only uses Nextcloud says "Saved to Nextcloud". Update every device: an older version can't confirm.
- A decision that waits in Incoming says all of it: what was decided, why, your own words or the paragraph of your page it comes from, the day and who wrote it down, and what Accept and Reject lead to. Before, it was one line that was cut off. Agents can pass your words along with `remember` (`said`).

### Fixed

- Leaving or ending a shared box in an Android folder outside the app no longer deletes its files. The box only leaves the list.
- Add page: two people with the same name stay two, and a name that is already taken no longer makes that person a reader. "Reads only" is offered only in boxes where it works.
- A device of someone else gets a box at once from **Give it a box**.
- A paused box no longer syncs while you pair a new device, and Sync now says when the boxes of a device are paused.
- Where you can only read a box, New document says so, the app no longer claims that changes stay on your device, and nobody is offered an invitation they can't make.
- Who may edit a shared box is right again after a failed sync, and something you shared to the app is offered as soon as you may write.
- "You left" has Keep it beside Remove from this device. A box that everyone else left is deleted like a box of your own.
- A project can't move out of a shared box whose list of people is damaged. "Open this box here" is no longer offered on pages of an extension.
- The question about error reports now names everything that is sent. After a crash on a Mac they no longer name other programs' libraries, Android making room in the background no longer counts as a crash, and one report the server refuses does not hold back the others. Your tester code stays in Settings > About after you turn them off.
- An answer you give to a big sync while another sync runs is no longer lost. Removing a device also removes its waiting big sync, and the notice about one comes only once.
- When someone who only reads leaves a shared box, you see it at once.
- Undo of a sync choice says when the page could not be saved, and two copies that differ only in quotes or signs no longer look the same.
- A detail you empty to paste a new value from another app is no longer deleted when you switch apps. Changing a detail no longer overwrites a line in the text that says something else, and a date you picked is no longer dropped without a word.
- A detail with a line break stays one value. A GitHub address that is not complete yet stays when Details closes.
- Renaming a page while its folder is slow no longer brings the old page back at the next start, and a failed rename leaves no page name in the app log.
- Show older audio and Show older OCR keep the newer suggestions on the screen. "Make a page" cards no longer promise an Undo that is not there. Undo takes out the new link also beside an older one.
- An agent's suggestion for several pages is no longer half undone when the open page saves late.
- Search finds a page by some of its words right after you edit it.
- A box no longer ends with two opening pages, or none, when a save fails.
- Shares you already answered are not offered again after you close the app during a long copy.
- While a deletion is only half done, the box does not sync. The open page takes the text that Recently deleted put back, and a put back that stopped half way lists the box again.
- Put back of a project also brings a page that was just arriving and remembers which book highlights were imported. Its short page can't be changed in a table meanwhile, and a new project box no longer takes the place of a deleted one.
- Undo of a removed calendar no longer puts its link into another box. Missing pages are made only in the box they were chosen in.
- A book or PDF is no longer spread over two boxes when you switch while it is kept; the app says it was not kept.
- Bluetooth says when it does not work, instead of Ready.
- iPhone and iPad: a file from another app that can't be opened says so.
- AI settings that could not be saved say so, and two devices can change different fields of one AI server. A scan whose page could not be updated says so.
- A ticked value in a list stays ticked when other values become more common. A tag removed in Edit details stays removed, also in another spelling.
- A new empty list keeps the caret in its line. Undo reaches the family tree while another view is open. A picture removal that failed is not saved by the next one.
- The tray of tasks without a date in the timeline opens about six times faster with a thousand tasks.
- Continue follows a finished book that you read again. Two articles whose addresses differ only after a `#` are kept apart. On a computer a page shared as PDF says Saved, not Sent.
- Help no longer says "Nothing here has that name" after one letter, a second tap on Put back does nothing, and the question before deleting a project names pages with their own box.
- Agents no longer see a repeated or reopened task as already built. The session log keeps commits that `git pull --rebase` moved and leaves out those of others. A failed `project-move` leaves no folder, and earlier refusals are shown also when a flag comes first.
- VS Code: Download starts the downloaded server, and two windows no longer disturb each other's download.
- A search in Citations that finds nothing says "No matches", not that there are no entries. Search in an empty box says "Nothing to search yet" instead of "No matches".
- On a wide window Help, Repairs, Recently deleted, the missing pages and the problems in Search are as wide as a list, so a switch or button stays near its text.
- Two connected phones find each other sooner after Anthorum starts. A first call that began before the other phone was there hung for up to half a minute, and sync gave up before that; now it calls again after 5 seconds, and Sync now and closed boxes wait for it.
- On Android, sync between devices picks up sooner when the phone changes to another Wi-Fi or to mobile data while Anthorum is open.
- When device sync could not start, such as while the phone's password store was locked, it tries again by itself. Before, it stayed off until Anthorum was closed.
- Two phones that share a box no longer look connected while nothing syncs. "Connected" appears only after a first sync, both pages say "not synced yet" until then, and Sync now says why it failed: the other device can't be reached, it does not let this one in, or syncing is paused. Connecting a device you had paused ends the pause, and leaving the Share page early no longer saves the connection on one device only.
- Files that wait on Sync, and pages with a problem in Knowledge, are named by their title or day instead of a file path. A suggestion in Incoming says the page and the day in words.
- When connecting devices does not start, the message says what to do, in plain words.
- Files that wait on Sync have their title in the table too, not only as cards.
- Where two versions of a page differ, each row says which one is kept: "From this device · kept".
- When a job you set up by hand already reads the screenshots of this Mac, the message says what to move and from where.
- Joining another box says on the button which box you join.
- A board without a GitHub repository says where to choose one. The fields for a GitHub address keep their example in view. The field a board asks with says "GitHub address" and shows an example too.
- A board without a task has the button **Add task** above its columns, with one line on how tasks get there. Before, the line stood small in one column.
- A photo you take of a page has **Save page** as a wide button at the bottom, instead of a small tick in the top bar.
- Choosing a day opens a month over the whole width of the phone, with larger days and the buttons **Cancel** and **Choose** at the bottom. Before, it was a small dialog. Tap the month to jump to another year.
- A scan you check has **Mark reviewed** as a wide button at the bottom of the screen, instead of a small tick in the top bar.
- A second whiteboard is called "Whiteboard 2", so the two can be told apart when you delete one.
- New document in a box without templates has **Add a template**, which puts a simple one in the box. Before, it named a folder and a file to make by hand.
- A screen reader says the name and the day of a milestone on the timeline, "1 problem" in the graph, and "2 generations up" in the family tree.
- On the Topics, Network and Neighbourhood maps, dots and names keep their size on the screen when you zoom out, so they can be seen and tapped. A line above the map says what a red ring means: this page has a problem.
- When a part of the app did not start, or a page could only be read in a simpler way, the message says so in plain words. The AI settings name the program that has to run on the computer.
- A project or an area says "4 inside" for the pages that belong to it, short enough to be read whole beside its neighbour. Before, it said "Contains · 4" and was cut on a narrow phone.
- In VS Code and Zed, links, repairs, completion and errors also work in a box that is opened through a linked folder. Before, the editor showed nothing there.
- A page that Typst can't compile becomes a card in Incoming also while Anthorum stays open, on the computer that repairs pages. Before, that look ran only with the app closed.
- A task time without a time zone counts in the zone of the task, also when it repeats. A date that does not exist, such as 30 February, no longer counts as a date and is not moved.
- A Markdown table that an agent writes becomes a table, and an agent can remove one field of a record without touching the others.
- On a phone, a family tree shows both "generations up" and "generations down" at once; the name of the person in the middle stands after them.
- Two books without an author that share a title each get their own page. A web page you save again is recognised also when its address has other tracking codes. A picture over 50 MB in a book is left out and named, and the book is still added.
- On a phone, the sheet that edits a task says "Edit task" and has a handle: tap it or swipe it down to close the sheet.
- The file of a whiteboard with pen strokes is smaller. In a family tree, a word such as "mother" or a first name alone is usually no longer taken for a surname.
- The page of a paired device shows changes at once after Pause, Resume, Sync now and a finished sync. The time of the last sync is kept when Anthorum restarts.
- When two pages can't be joined, Anthorum names the line in the way.
- A table cell with bold words or a link opens as "Edit as code" and says that it is saved exactly as you type it. Before, the title named Typst, which a new user does not know.
- A sync in the background that fails leaves a line in the log (Android). Where you agreed to error reports, it is reported at the next start.
- About says since when this version is on the device.
- The filter of a board or a table closes with **Use this filter**, a button of its own below the values. Before, "Done" stood beside the status that is also called Done.
- A second detail, task field or link you set while a slow folder still saves the first is on the page at once, and is still there when the phone ends Anthorum before the folder answered.
- The details of a page that takes no changes, such as the short page of a project that has its own box or a page its owner shared with you, can no longer be typed in. Before, what you typed there was dropped without a word.
- In a shared box, when a person who may only read leaves or adds a device, an editor's device now hears it also when that person's device already knows other news, such as a new person, that the editor's does not. Before, the whole list was refused. Such a device can also no longer change the names of other people, of their devices or of the box.
- Words you type on a page while a slow folder still saves a detail no longer undo that detail, and a detail you were typing is still there when the phone ends Anthorum in the background before the folder answered. When only the save failed, Anthorum no longer says that the box changed. A web link typed over another link with the same text is written.
- A file you attach while another page opens is no longer linked from that page: Anthorum says that it was not attached.
- A task that an agent or the command line finishes keeps its field `left`, which can be your own. A finished task no longer shows it to agents.
- Deleting a page or an article has Undo, and the question before it says how long the page stays in Recently deleted.
- A page that is deleted, renamed or joined while a sync sends it no longer makes that sync end with an error.
- Typing `#` in a page offers your most used tags at once, the most used first. Before, it offered nothing until you typed a letter, and then in the order of the alphabet.
- Crop on a whiteboard shows the picture itself above the sliders, with a frame around the part that stays. Before, there were only numbers.
- With large text on the device, the explanation under a row in Settings is shown whole instead of being cut after two lines.
- The highlight colours no longer offer "Default" and "Yellow", which looked the same: four colours and "Remove highlight". Highlights you already have stay as they are.
- The day view of the calendar lists the day's journal once, not twice. Under a day of the month, a mention is a ring and a journal page a full dot, so they are not told apart by colour alone.
- A page somebody shared with you says "shared by", no longer "extension".
- Anthorum starts on a small Linux that names no Documents folder: it uses Documents in your home folder.
- In a shared box, a device of a person who may only read can no longer add people, add a device to somebody else, say that somebody else left, or end the box for everyone. A file of changes from that person can't either. Which devices they have and that they leave still counts; the rest is taken from the owner's or an editor's device.
- A shared book that could not be kept, because saving failed or you may only read the open box, stays with the phone also when you then close the reader. Before, it was forgotten.
- A share that has just arrived is no longer lost when Anthorum ends before it asked you about it (Android).
- A file you attach while another box opens is no longer linked from a page there without the file: Anthorum says that it was not attached, and a shared file is kept.
- Deleting a trip or project leaves the page of a project inside it that has its own box: only that page can put the project back.
- The diagnostics you can share no longer name the pages of a rename or a join, asked for from the command line, that Anthorum refused.
- When other people are in a project's own box, "Put back" says all it takes: leave the box or delete it for everyone, then bring it back from Recently deleted.
- In a shared box, a device of a person who may only read can no longer change who may edit when this device fetches its list of people, nor delete that list here. When the list is missing or broken here, the last known rights also decide what this device fetches, and the list comes back from the other device.
- "Delete page…" in the menu of an open page is no longer offered on the short page of a project that has its own box: only that page can put the project back.
- A web link between other words of a line such as `contact::` stays a link when you change that line in Details, and a link to a title such as `C#` there no longer stops the page from showing. Changing a detail of a page saved from the web is now always shown.
- A file shared to Anthorum that waits to be saved is no longer lost when Android clears the app's cache because storage is low.
- Details of a page keep what you write. A detail you typed and did not confirm is saved when you hide Details or open another page, and always on the page you typed it on, also when that page is renamed meanwhile. It is saved when the app goes to the background too, and when it can't be saved, because the page was deleted or another box opened, the app says so. Changing a line such as `team:: [[Ada]] (lead), [[Bo]]` keeps its links, and taking away the last tag of a `tags::` line leaves the other words of that line. A table cell whose value stands in the text of a page can be changed twice in a row without "changed on disk".
- In a shared box that you may only read, Delete on a trip, project or book in the Library says so and deletes nothing.
- A page in a project's own box is found from the main box also when a different page there has the same file name.
- What you share to Anthorum is safer. A share the app keeps for later, because the open box is one you only read or because saving failed, is now also there after you close the app from the recent apps (Android). A shared book is no longer written into a box you may only read: the app says so and keeps it.
- Attaching a file again after its copy failed now starts the copy again, and in another box the file gets there too, not only a link to it. Copying a book's text to your pages no longer says "Could not import" when you closed the reader meanwhile, and another file you open during the copy stays open instead of the progress window.
- In a shared box, a paired device of a person who may only read can no longer send this one a changed list of who may edit, delete that list or move it, and when the list is missing here, the last known rights decide what is taken from that device. What is typed on such a device while you type together no longer reaches your page. A pairing code that is refused no longer makes the app forget which deletions the other device still has to fetch.
- In the Library, a project with a box of its own no longer offers "Delete project", which left its box behind with no way to put it back, and is no longer offered as a place for a new page, which was made in the wrong box. A new page, trip or project with a title that is taken says that the existing page was opened, and that it was not added to the trip. "Import highlights" in Help and Search opens the page that has its switch.
- A project in its own box: "Put back" also brings the kinds, table views, favorites, saved searches, flashcard answers and decisions you made there, and a table file keeps its column types. It always finds the right box when two projects have the same title, puts nothing back while a file has not arrived in that box and names it, leaves away a kind or field you deleted meanwhile, and says when the emptied box could not be deleted. A project can no longer be moved out of a box you share with other people, also not with `anthorum project-move`; once you left it or it was deleted for everyone, your own copy lets it go.
- Files you choose to keep after a big sync stay remembered until they are really back, also when one is too large for a Bluetooth line or another long list comes in between. A text shared with the app while a box that you may only read is opening is kept, and no longer counted as saved. A person who may only read stops being able to type also when they typed at that very moment, and those words are saved. Picking another date in a detail with several dates changes no other date when a sync moved them, and a page renamed while the app saves does not come back under its old name.
- Seven faults of the editor: letters you type while a page is renamed stay, and no second copy of the page appears. Enter after a whole detail name such as `date::` is a new line, not a longer name. When two people type together, a word your keyboard finishes late no longer deletes a letter of the other person, and on a long page the cursor stays on its line when a change arrives. A copied link or formula stays one when you paste it beside a table or over two paragraphs. In "Edit details" a tag written in the text can be taken away, and a changed detail no longer overwrites a line with another value.
- In a shared box that you may only read, Anthorum says so before you write: New page, Record, the details of a page and the time button no longer take what can't be saved, and a text shared from another app is kept until you open a box of your own. A changed right to edit counts as soon as it arrives. In Incoming, a repair or an Undo that could not be saved can be tried again, a repair that no longer fits its page says so and leaves, and Undo of Add to page keeps what came in from another device meanwhile. `anthorum join-pages` no longer reports a finished join as failed after a restart.
- Sync no longer says "Saved to Nextcloud" or "Up to date" while a page here differs from the server. It says "1 page waits for a paired device". "Keep the files" after a big sync now puts them back also when both devices use Nextcloud, a paired device that only restarted no longer causes a list of files that are the same, two devices no longer say "Synced" while they hold different texts, and a line of a day page corrected on both sides asks you instead of standing there twice.
- Three gaps around sync are closed. When you choose between two copies of a settings file, such as the bibliography, the other copy now stays in Older versions too. A trip or book you put back is no longer deleted again when another device had already told the server of the deletion. Deleting a box first stops its sync, so Undo always finds its place free; when the sync does not stop, the box stays and the app says so.
- Repairs after a reading of everything changed since 27 December: a save into a slow folder can no longer write older text over newer, a detail with several values keeps them all, tags are no longer taken off pages of another box after a switch, a recording renamed on the open page keeps the word the keyboard still holds, a read-only paired device can no longer make folders, an invitation file opened while Anthorum is closed is taken on Windows and Linux, a table with no columns no longer freezes Incoming, and `facts add --said` keeps the quotation.
- `[[` in an editor that closes brackets itself no longer leaves `]]` behind the link.
- Pages repair themselves also while Anthorum stays open in the background. Before, that happened only after you wrote something in the app yourself, and the background job stood back because the app was open.
- A page you delete no longer comes back from a paired device that syncs before Nextcloud knows of the deletion. A page changed on the other device meanwhile is still kept. Update every device: both sides need this version.
- Leaving or deleting a shared box, or changing who may edit it, is told to a connected device at once, also when nothing else has changed.
- The work note that is written when an agent's session ends names only the work of that session, not what others added meanwhile.
- A repair you accept on the open page while the disk refuses the save counts as made, and Undo works at once. Before, it was listed as failed, but the app wrote it a moment later.
- Command line and agents: `project-move --back` leaves a project in a box that other people are in, as the app does, and `project-move --write` waits until the app is closed. When Anthorum can't carry out a rename or a join asked for with `--later`, the next such command says why; when you switch boxes meanwhile, the request waits for its own box. A slow `rename_page` is no longer called failed, all pages of a health report belong together.

## 0.54.0+243

In short: a page shows all its details, also the ones you typed anywhere on it, and a book remembers its chapter and the place in it. Each vault is one row, with one page for its people, devices and backup. Incoming asks less, and a repair shows your lines before and after. Paired devices that also use Nextcloud no longer swap two texts of a note, and what you put back stays. On a phone, selecting text no longer opens the keyboard; on a Mac, quitting no longer hangs.

After the update: nothing to do. Update every device: the sync repairs need this version on both sides.

### Added

- `anthorum rename-page` and `anthorum join-pages` rename a page or join two pages from the command line. The open app does it, so links, ids and words you are typing are kept; join-pages copies both pages to the app's backup folder first.
- Agents see at once what is left of a task that is built already: `list_tasks` and `anthorum tasks` show it with every open task, and `update_task` and `anthorum task --left` set it.
- Agents can rename a page for you with the new tool `rename_page`, with Anthorum open. Where agents only suggest changes they can't.
- Reading progress for a whole book or converted PDF. Its page says "Chapter 7 of 40", and one button, Continue, opens the chapter you were in at the place where you stopped. Tap the line for the list of chapters: finished ones have a tick. At the end of a chapter, Next chapter goes on, and Continue reading under today's page shows books too.
- Details of a page shows every detail the page has, also names of your own and lines `name:: value` typed anywhere on it, each with a copy button. Empty fields have no row; + Add detail adds one. Imported pages and saved articles keep reading only their top lines, and a line named like a secret (login, password, pin) is never a detail. Other names show under the title, and typing `::` after a word offers the names you already use.
- A name that Incoming wants to make a page of can go to a page you have: Add to page, beside Create page. The likely page is on top of the list. The name becomes another name of that page and is linked where it was found, also in pages that changed since. Undo takes all of it back.

### Changed

- The list of vaults says for each one on which of your devices it is and with whom. A tap opens the page of that vault with everything about it: its people and who may edit, your devices and when each was last seen, its backup, and Leave or Delete. Open on that page switches to it. Settings > Sync no longer has rows of its own for other people and backup.
- Incoming asks only what you can answer. Tags found in your days, articles and recordings are no longer listed there and not counted. Tags that your computer adds to a day are under Did by itself, one line for each tag, with Undo.
- A line that Anthorum wants to file under a page such as "fixit" is shown whole, not cut after a few words.
- A repair card shows the lines of your page now and after the repair, as the page shows them. A line that goes away is crossed out, and a repaired link says which page it opens. The same repair in many places is one question with one answer; Show all lists the places, each with its own Apply and Reject.

### Fixed

- Undo after you leave or delete a shared vault always puts it back. Now and then it said that there was already a folder in its place.
- A detail with several values that have a comma, such as two addresses, keeps each value whole when you add or take one away.
- "Take off this list" on a vault's page asks with the same words. The question said "Disconnect this vault?".
- Enter adds a new value to a detail with several values; before, only the button Add did.
- Lines such as `wifi pass::`, `card pin::` or `api key::` are treated as secrets and are not shown as details.
- A date typed as `01.02.1990` opens the calendar on that day, not on today.
- Undo of a repair that took out a line with a dead link works when other repairs or edits changed the page since, in any order. It says that the page changed only when the lines around it are gone.
- A page renamed or joined in the app while a sync ran came back as a sync question about its old name, and answering it could leave the page twice.
- Phone: selecting text in a note no longer opens the keyboard. It came up when you moved a selection handle, and with a long press after Back had closed it, and the page jumped away from the selection. A tap still opens it. Very long pages of plain text do the same.
- Phone: the idea hub above today's text stays when the keyboard opens, so the text does not jump up under your finger.
- Two paired devices that also both use Nextcloud no longer swap two texts of one note back and forth, and a page deleted there does not come back. Update both devices.
- The place where you stopped reading is kept when the phone closes the app, and for every chapter of a long book. Before, only the last 30 pages you opened kept their place.
- Pause syncing on a paired device now works at once, and so does Resume. Before, the device went on syncing until Anthorum was started again.
- Typing together keeps every letter when both of you type on one page at the same moment. Before, letters and words of both could go away. Update both devices.
- Page code such as `#anthorum.ref-note` is no longer offered as a new page.
- Mac: Anthorum no longer hangs when you quit it while a folder doesn't answer, for example while macOS asks for permission. It ends within a few seconds, and what you typed is kept.
- The example under a new name is the line that has the name now. After an edit it could be any other line, or a lone dash.
- A text you put back by hand after it was synced stays put back. A paired device could bring the later text again. Update both devices.
- `anthorum join-pages` takes a page whose header stands right below the import line.
- A folder that the Nextcloud app of the computer keeps in sync no longer says "Only on this device".
- The page of a vault that syncs only with Nextcloud says when it last synced. It said "not synced yet".

## 0.53.0+240

In short: two phones side by side sync over Bluetooth with no internet. A shared vault has roles, and you can leave it or end it for everyone. A project or trip can move to a vault of its own. Incoming in More is the one place for questions, what Anthorum did by itself and what it remembers, and it opens fast. Extensions appear when you use them.

After the update: nothing to do. Update every device: roles in a shared vault, Bluetooth and fewer sync questions need this version on both sides.

### Added

- Move a project or trip to its own vault, for example to share it: on its page, More > Move to its own vault. A list shows which pages, boards and files go, and you can tick more or fewer, or keep the original too. The new vault opens on its page. Links to it keep working, your vault still finds its pages, and Put back from its own vault brings everything back, with what changed since. Also in the terminal: `anthorum project-move`.
- Sync over Bluetooth: two paired Android phones next to each other keep your notes in step with no internet and no router, while Anthorum is open on both. Turn on Bluetooth in Settings > Devices on both phones. Files over 512 KB wait for a network; "Use faster Bluetooth" on the device's page raises that to 20 MB. The page also shows the measured speed. Both phones need this version; from Google Play it takes Android 12 or later, else Android 10.
- Leave a shared vault, or delete it for everyone when it is yours: tap its name in the Library, then People and devices. The others are told when a device of theirs is connected; nobody's copy is deleted without asking them.
- In a shared vault of yours you choose for each person whether they can edit or only read, with a switch beside their name. Who only reads sees that on every page, and what they change stays on their device. Everyone needs this version for it.
- The list of people in a shared vault says who owns it, which devices each person has and when they were last seen. Joining with your second phone or a computer, tap your name and you stay one person.

### Changed

- More > Incoming is the one place where Anthorum talks to you: what it asks, what it did by itself (with Undo) and what it remembers (with Forget). A number shows how much waits. Review and Processing in More are there now, and so are Problems, Repairs, What Anthorum learned, Duplicates and Clean up imported pages from Settings > Maintenance.
- The first screen says when something waits for your answer: "3 questions in Incoming" at the bottom of the Journal, one tap from the questions. It counts the whole vault, not only today.
- A repair that Anthorum asks about says in plain words what will change, with your own words from the page, and that you can undo it. Page code no longer shows; only a repair suggested by an AI model has "Show the code".
- Learning and repair are simpler: only your yes and no teach Anthorum, not what you leave alone or delete from a page. The health report is gone; what it found is now a repair or a card in Incoming that opens the page. Your earlier answers and old files stay.
- Extensions appear by themselves when you use them: Flashcards with the first page tagged `flashcards`, Family tree with a person's parents, Articles with the first link you save, and so on. Settings > Extensions is there to switch one off, and what you switched off stays off. Developer and OpenLabTwin still need their switch.
- Sync: no question about a page where nobody typed one of the two copies, such as a plan that a background job keeps up to date. The typed copy stays, or the later one of two such copies; a message and More > Incoming > Did by itself say where it came from, with Undo, and the other copy is in Older versions. A page that came from a paired device waits up to a day for that device instead of asking you. All your devices need this version.

### Fixed

- Incoming opens much faster in a vault with years of days: the questions show first, and the search for repairs reads only the pages that changed since the last time. Names that could become pages no longer make it read every page that has them.
- Windows: switching off "Start at login" no longer shows an error for a new Windows user who has no such programs yet.
- Two versions of a page: after "Keep everything from both" a row no longer shows one of the texts struck through, and the button says "Keep the one from the server" without a capital in the middle.
- A first start that was closed while Anthorum made the vault no longer ends in "This folder contains other files": the next start finishes it.
- Incoming: merging two duplicates no longer refuses a page whose header has an empty `properties: (:)`.

## 0.52.0+239

In short: Anthorum is easier to start with. The first screen, sharing, the Library and Help use plain words and fewer steps, a trip, project or book is one row, filters are drop-downs with ticks, and a question about two versions of a page needs one tap. A computer left open for days no longer runs into "Too many open files".

After the update: nothing to do. If you skipped 0.51.0, read its list "After the update" below.

### Added

- Library: a trip, a project or a book is one row with its number of pages. Its chip shows only what belongs to it, and New > Trip or project makes one.
- Library: delete a whole trip, project or book after one question, and one Undo puts every file back. It stays in Settings > Sync > Recently deleted for 30 days, and when the app closes halfway, all of it is back at the next start. Devices that share the vault delete it too.
- Library: a row Pages, Tasks, Calendar and More replaces the list menu, and the title is the name of your vault or shared space, with Share and Delete behind it.

### Fixed

- Undo after deleting a vault works also when its search list was still being written.
- Sync: a page you did not change on the phone no longer keeps asking when it came from your computer and there is a later version on the computer or on Nextcloud. The phone asks the computer which text is later and takes it. Both need this version.
- On a Mac, the app's start no longer moves the files of a background job, such as the roadmap sync, out of its folder. The job stopped after an update.
- A page that another device renames while it is open here stays open under its new name.
- Put in a trip says that it worked, and the Contains list of a trip can add a page.
- The question about syncing in the background waits until the last message is gone.
- Shared vault: two connected devices no longer ask about files you never made, and each keeps its own person. A device that does not know who you are asks for your name.
- Sync with no internet over a phone's hotspot: connected devices now find each other there after both apps were closed and opened. Before, only a fresh Add device on the hotspot worked.
- "Too many open files" on a computer left open for a day or two, when a paired phone was away: calls to it piled up until the app could open no more files. Direct sync with that phone then stayed off until the next start; it no longer does.
- Put back and Undo keep both texts when a deleted page was written again meanwhile.
- Tasks timeline: the bar of a short done task no longer spills over its edge when you zoom out to a quarter.

### Changed

- Sync: when two devices changed one page, the question is two cards (which device, when, what differs) and one tap keeps the newer copy. The other copy stays in Older versions and the message has Undo. The differences open only when you ask, in plain words instead of page code.
- A shared vault or a share opens on its first page, not on an empty journal: the page you choose (page menu > Open this vault here), or the list of its pages.
- Shared trip: one scan of its code connects only the trip, whatever is open on the other phone. If the trip is not there yet, the phone asks for a name and adds it. Your other pages stay yours.
- A shared vault says that everyone in it can edit, and a share says that others can only read it.
- A PDF or e-book from your files, mail or a messenger can be opened with Anthorum and read at once. Keep it (in the vault you choose) or turn it into pages only if you want to.
- Filters above a list are drop-downs where several values can be ticked; the row no longer scrolls sideways.
- The filter row above a list also fits a phone when every drop-down is ticked and the text is large: the drop-downs shorten their words.
- A ticked filter keeps its name and shows the number of ticks in place of the arrow, so ticking moves nothing in the row.
- Library > New has Book or PDF in every vault; it switches Books and PDFs on by itself. A highlights file from Kindle, KOReader or Readwise goes through it too.
- Settings > Extensions lists the everyday ones first, those for a lab or a newsroom under their own heading, and Browse and Extension packs under Get more.
- Sharing: the page is now called Share. It shows the code, names the other device once it is connected, and says when the two were last up to date. A code stops working when its page closes, and the other phone says so.
- A shared vault's Share page sends the invitation and says in plain words that it was sent, or where it was saved, and what the other person does next. The files are called Invitation and Changes.
- The Vaults list says New vault, New shared vault and Open an invitation or a file someone sent.
- Deleting a vault or shared space asks you to type `delete`, not its whole name. It says what leaves this device and what your other device keeps, and it waits in Recently deleted (Settings > Sync) for 30 days, where you can put it back.
- The first screen's second choice also takes an invitation someone sent you.
- The Share page says when to scan the code and when to send the invitation, and an invitation saved on a computer says that it still has to be sent.
- Share with someone asks what to share also when your vault is already on another device of yours.
- After you open an invitation you land in the Library of the shared vault, and the question for your name says which one it is.
- After an invitation is given to another app, Anthorum says so and no longer claims that it was sent.
- "Keep Anthorum syncing" waits until no other question or page is open.
- Deleting a trip whose page was open leaves you in the Library, where Undo shows it again.
- Add to page: "Put in a trip" (was Part of…).
- A new journal has "New here? See how it works", which opens Help.
- Plainer words: "Copy text to my pages" for a book or PDF (was Turn into pages), "Pages that link here" (was Linked references), "All pages" in the Library (was Everything), "Show me how it works" on the first screen and "Learn it step by step" in Help for the tutorial.
- Settings > Sync is arranged by what you want to do: my other devices, other people, backup, vaults.
- "Insert formatting" moved from About to General; "Clean up imported pages" shows only after an import.
- The top bar shows a sync mark only when something is shared or synced or has a problem.
- Plainer words: Schedule (was Agenda), Nearby (was Neighbourhood), and no more "paper page" questions.
- More has Help: the usual jobs, each opening its place, and a searchable list of where everything is. Search finds actions and settings too: try share, calendar, dark or delete.
- A task has a box to tick: New in the Library has Task, the empty Tasks list offers New task, and while you write a line, Make this a task turns it into one.
- A shared file ends in Saved to today's page or an error, and the same file added twice stays one file.
- Send this page as PDF says afterwards that only one page was sent, with Share with someone beside it.
- Add to page shows Photo, File, Task, Link to a page, Table, Heading and List first; the rest are under More for writing, each with a line on what it does.
- On a phone the menus of a page and of an item open from the bottom.
- Share: a code that was used no longer says it expired.
- Share: when the other device does not answer, you hear it in 10 seconds with what to do, and a code that failed no longer stays in the field.
- A first sync no longer asks which day page to keep: what was typed on both devices stays. A choice that waits on the other device says so and opens nothing here.
- A page that is open shows what your other device wrote, and the cursor stays.
- Android: a PDF or e-book shared to Anthorum is offered again when the app closes before you keep it or close it. One that can't be opened, or is too large, can still be attached to today.
- A tap on an Invitation or on Changes that someone sent opens them, also a double click on a computer. Anthorum no longer offers to attach the file to today.
- After Undo of a deleted vault the app says that it is back.
- Before a book or PDF becomes pages, the question names the vault they go to.

## 0.51.0+238

In short: your text is safer. Sync joins changes on long pages, a page has older versions you can go back to, encrypted backups keep every file and can be restored in the app, and text is kept when the disk is full or the app is closed. Search is faster, and a page that is too heavy to draw no longer closes the app.

After the update:

- Make a new encrypted backup. Backups made by 0.50.1 or earlier can have cut names, or miss files, when a page has a long name.
- On a Mac with background workers, install them once more.
- On phones and PCs, enter the key of each AI server once more.

### Added

- Older versions of a page: ⋮ > Older versions lists them by day, shows what changed since, and brings back a whole version or only the lines you tick. The page as it was stays in the list, and Undo takes it back.
- Settings > Maintenance > What Anthorum learned: one list of the names it links for you, what you said no to, the decisions agents use, and the repairs of the last 30 days. Each has Forget or Undo. A forgotten name or answer no longer counts on any of your devices once they all have this version; links already in your pages stay.
- Settings > Maintenance > Repairs: choose the device that repairs notes by itself, or turn automatic repairs off. No command line is needed any more. When nobody was chosen, a phone takes the job and does the checks that read one note at a time.
- Formatting mistakes on daily pages are now repairs like broken links. Sure ones (Markdown headings, bold, links, * bullets) are fixed by the repair device and can be undone in Incoming; tables, tasks and guessed links ask first, one card per page. Code blocks, math, comments and addresses are left as they are.
- A repair check that you reject three times in a row stops asking. Settings > Maintenance > Repairs shows it and turns it on again.
- The weekly report counts accepted and rejected repairs per check, and what was dismissed in Incoming per source.
- When you change or delete text that a decision rests on, agents no longer get that decision, on any of your devices. It waits in Incoming, with what your page says now: keep it ("Still holds") or drop it.
- `anthorum corrections check` lists what still uses a page you deleted. Problems shows it too.
- Settings > AI > "Agents only suggest changes": what a connected agent wants to add or change waits in Incoming until you accept it. Also in the terminal: `anthorum proposals`.
- A read-only weekly learning and repair report is available through the command line and MCP.
- `anthorum add-note` makes a page from a Typst or Markdown file, and `daily_append` can end its line with a link to a page.
- Anthorum learns from what you don't accept: an offer that stood on the screen for a week without an answer moves down, and a link you took out of a page is asked about again, never made again by itself. Silence is not a no: the offer stays.
- The weekly report shows ignored offers, removed links and where suggestions came from. When more than 90% of the answers in four weeks were a yes, it names ten accepted links to look at again.

- Problems and the health report show when the vault was last repaired automatically and with what result, and name the healer computer when it has not run for two days.
- Sharing: one device can be taken off a share (its name in the share's sheet), the others keep it.
- Sharing: people you share with can send recordings as well as pictures to be read by your AI, and the note that comes back shows the picture or recording. The sheet says that you can see what they send. File names in any alphabet work. Both sides need this version for recordings.

### Fixed

- A vault that has another of your vaults inside its folder is not deleted: the app names the other one and says what to do first. Before, both were deleted.
- A page deleted on another device while it is open here closes with a message. It stayed as an empty page, and words typed there became a new page of the same name. Going to another page while a sync ends no longer puts the first page's text there.
- Android: a tap on a page or on the day log opens the keyboard again. Before, only "Add a line with the time" opened it.
- Typing on the empty line between two paragraphs, or right above or below a table, works: the letters were refused and nothing appeared.
- Add to page with the cursor beside a table or another special block: a task, a table, a formula or a quote put in just before it no longer deletes it, and what you put in after it is no longer lost or refused.
- A word you stop in the middle of is saved after a second, also while the keyboard still underlines it. A change of the same page from another device joins with it instead of asking. Opening another page, and the first words of a day, no longer drop a word that the keyboard still underlines.
- A folder that answers late no longer puts an old sync write over newer text after you left the vault and opened it again. Saving a page in which nothing was typed no longer replaces what another program wrote there.
- When a full folder refused a page twice, over two starts of the app, both texts come back: the second no longer takes the place of the first.
- PDF as text: the page number and Save highlight stay on the screen of a phone with large text.
- A file whose copy into the vault failed keeps its name until the copy is there: another file of the same name can't take it. A file shared from another app is asked for again until it is in the vault.
- Moving a card inside Todo keeps the column it has on another page's board.
- Two changes of the AI servers made one right after the other both stay.
- A task added on a board while the vault's folder is slow is no longer reported as failed, so it is not added twice.
- Undo in a message still works, or says why not, after its page was closed: on a whiteboard, in Calendars, in Older versions and for an extension.
- A very old page with a generated Mentions block keeps the blank lines between the paragraphs below it when it is healed.
- A vault that is deleted or disconnected while another one is open is not filled again by a paired device, and the open vault goes on syncing.
- Closing the question "Choose template" makes no page. Back returns to the place a table was opened from, and to the table before it.
- Pasting over several paragraphs replaces all of them. On a page that is only read, tasks can't be ticked for the look only.
- Boards: a task in a column of another page's board stands in Todo instead of nowhere, an issue can only be dropped where GitHub has a place for it, and a card can be reordered during a sync.
- Undo brings back a removed calendar after its page is closed, a card after another view of the board is opened, and a colour without dropping the ones picked meanwhile.
- A GitHub address typed in a project is saved also when its field is closed at once. Settings > AI keep what another device changed meanwhile, and a server's own `model`.
- Incoming on a past day, the pages of a Territory cell and the zones of the graph follow changes at once. A saved graph view replaces the one with its name. Export of the graph works on an iPad.
- Screenshots imported on a phone get the day in their name or from the camera, not today.
- Book import keeps numbered section headings and the first word of footnotes without a number. `anthorum preview` on Linux follows pages in folders. A proposed change is not made on another line that reads the same.
- A task added to the open page while the folder is slow says that it is added, so it is not added twice. A folder that does not answer within ten seconds is said on the status line; the text is kept and saved later.
- Text that was kept when the app closed comes back before its page can be opened, so an old copy of the page no longer takes its place. Pages of a connected repository get their kept text back too.
- A folder that does not answer no longer holds back the vault you open next. When neither the vault nor this device takes your text, for example on a full disk, the page stays open.
- A view of a family tree that is not the whole tree takes no new cards or frames any more and says so: they were gone when you left the view. What you change on the tree just before you open such a view is saved.
- A correction of a news story typed beside the table is there again when you open the story, also when you went to another place without saving it.
- Words typed under Transcript without a time are kept in a copy before a new transcript takes their place. Pauses and doubt marks of a recording no longer end up in a phrase note, and a phrase tag that gets "-audio" later gets its clip.
- Text shared to today goes on the new line, also when the day has a Reading section. "Add a line with the time" right after typing on a long day keeps its line, and moving out of a selection after Enter puts the cursor in the right line.
- Citations after an inch mark or a web address are found again.
- Opening another table from More works while a table is open. The pages list of the Territory map opens articles and days.
- A cropped or resized picture on a whiteboard is no longer stretched, a colour brings back an outline that was taken away, and Undo of a removed card or view works after you left the board.
- An import no longer stops at a page whose name differs only in capitals from one you have.
- Suggestions you answered stay answered: a topic change, and a proposed page that is also written in the other alphabet.
- "Update automatically" and "Send my screenshots" show their real position when their page is opened again. Reading screenshots that was switched off stays off when you choose another server.
- The IADE calendar asks for a group, a programme or a degree: without any of them it added every class of the school. The answer of OpenLabTwin on a task opens the page of the loan.
- The list of pages to link stays inside a low window, and a task's form on a phone stays above the keyboard.
- Switching the vault while something still runs no longer puts text, new pages or a cloud connection into the other vault. Words typed while the other vault opens are saved in the page they were typed on, also when it does not open; after that "Opening your pages..." shows until today's page is there.
- When a family tree changes on another device while you look at one of its views, the whole tree under it is the new one.
- PDF page size and the screenshot folder show what you chose when their page is opened again, and a server is saved also when you leave its page while the key is being kept, beside what you changed since.
- A photo that can't be read no longer stops the import of the photos after it. Android: a shared file that waits longer than a day is kept.
- Words you wrote on a recording's page stay when the recording is put back into it, and words typed on a screenshot's page stay when the same picture is imported twice.
- Undo of a version you brought back does nothing in another vault, and a book import never writes over a page that arrived meanwhile.
- A box for a name or a task keeps its button grey until there is a word in it; Indent and Outdent are grey on a heading; a PDF you can only read no longer offers Save highlight in its text.
- A page opens although you still typed in the one before it, a paste goes only where you asked for it, and a picture that could not be removed is shown again.
- More failures are told: a skipped suggestion that was not saved, an older version that can't be read, references of a project, shares lost at a restart. An AI server's new address asks for its key when the saved one can't be read.
- Calendars: a refresh that began before you changed the list no longer brings the old list back, and Undo after a removal that could not be saved adds nothing twice.
- A due date stays when you type words that are no date and press Enter in the editor's date box.
- Before new summary, scene and reference lines replace old ones in a recording's note, a copy of the note is kept, and your own section with such a name stays.
- When this device can only keep its connection key until it closes, it says so. A pause or a new device name that could not be saved is taken back.
- Importing the same Logseq journal again no longer repeats a day with a picture on a task. "Copied" is shown only when the text was copied.
- Merging two pages again after it stopped half way looks at the kept page once more before the other one is deleted. A new page for a person or a place, and a decision you keep, take in what a sync wrote meanwhile.
- A recording whose microphone did not stop says that its end may be missing. A recording that gets another name no longer changes the player of an older one.
- Text beside old generated tags, and your own words in a summary section of a recording, stay. The audio of a phrase says what you corrected in its note.
- Scans: a stored scan that can't be read is not made anew, and corrections that could not be read are shown before you mark a scan as reviewed.
- PDF highlights moved from the device to the page: the same words marked twice near each other stay two marks.
- Tasks made from several lines no longer replace other text you selected meanwhile. A task form on a board stays open with your text when it was not saved.
- Calendars, folded pictures and device tags show what was really saved.
- Android: a share that was lost because the app closed says so, and an answered file of it is not offered again.
- A calendar added while its server did not answer loads later, a new address of a calendar no longer marks the events of the old one as cancelled, and a synced list that was damaged for a moment is read again before a change is saved.
- Two files of one name attached at once stay two files, and two diagrams made at once two diagrams.
- A server address changed right after its form opened takes the saved key along. The size graph shows what is in a folder you open. The list of what a whiteboard's PDF leaves out comes after the save dialog.
- Pages that are only read offer no Cut and Paste; Copy, Cut and Paste, opening a page and Typing together say when they failed.
- Buttons that did nothing now say why or are grey: a missing parent page, a wrong pairing code, an unknown date, Paste with nothing to paste, actions for locked cards, an empty name, and Next while a scan is saved.
- A whiteboard with a picture that can't be read is printed and exported again. Settings > Calendars reads the list again when it was not read yet, and an import from Logseq keeps a day of another graph that only differs in its picture.
- A record edited in a table is saved also when the table is left at that moment, and Retry works after that.
- Fields typed in a scan stay when its kept draft could not be read once. Calendars, the look of a page and recent senders also survive a file that can't be read for a moment.
- Devices keep their identity when the password store is locked, also when only paused or closed vaults have paired devices. A key that was locked at the start is read again when it is needed.
- Signing out of OpenLabTwin works on a computer without a password store.
- Details of a message works after its sheet closed. A whiteboard's PDF says which pictures are missing. Phone numbers in a link property open the phone.
- Ticking a task just made from marked words no longer freezes the app.
- A file that is there but can't be read for a moment no longer counts as empty: suggestions, a scan's draft, transcription jobs, skipped lines, recent senders and your extension choices are not written over, and lists say when something is missing.
- "Add device" says that it is starting, and tells you after 20 seconds when it could not. When the password store doesn't open, this device keeps its identity, so paired devices still know it.
- Nothing you save is lost in the moment of a delete: a page deleted while newer text arrives, Undo of a restored version, a review, a module or a group file taken away, a GitHub push, and settings switched to shared.
- Cut on a long page keeps the text when the clipboard did not take it.
- A page that has the same words marked twice in a PDF keeps both marks. A line written twice on one device stays twice after a sync.
- An imported book or article never takes the name of a picture you already have.
- When another program and you change a page at the same moment and the app closes before it is saved, your text stays in the question about the two versions.
- Importing the same vault again tries the notes that failed the last time.
- Days that have only article tags to suggest show them in Incoming.
- Buttons that did nothing now say why: "Make task" after you left the page, "Check for updates" without a connection, Undo of a repaired link, an empty name or password.
- Android: a file shared to Anthorum waits safely while another one is copied, and one whose first copy was lost is read again.
- Signing out of OpenLabTwin really forgets the sign-in, also when the device refuses to delete it.
- Text you save while something else writes the same page stays: a group file being applied, a suggestion of an agent, a repair, a fetched result, an imported journal day, and a sync that closes with the page open.
- Recordings: a shared recording that could not be saved stays with the phone and can be shared again; one unreadable unfinished recording no longer holds back the others, and it says so.
- Deleting: a page or a found event that changed since you saw it is not deleted, and merging two pages stops when the kept one changed before the other was removed. A picture put on a page while unused pictures are cleaned up stays.
- Imports: pictures of an article imported again no longer replace those of the page that is there; book chapters and vault pages get another name when a sync brought a page with theirs; a failed screenshot import leaves what another device wrote.
- Tags with a bracket or a backslash stay when tags of the page are changed, a Markdown table pasted with longer rows keeps every cell, and a list of done days that code works out is no longer replaced.
- Scans: a list opened earlier puts no older text back, scans that can't be read are counted, and it says when typed corrections could not be kept.
- Calendars: an event every second week in some months only, with weeks that start on Sunday, is on its right dates.
- AI servers: keys from before are found again when the keychain was locked at the start, and the old key goes only once the new address is saved.
- PDF marks: each change of a mark reaches the other devices with its own text, and a mark removed and made again at once stays.
- A damaged index is set aside together with its journal, also when the app stops in between.
- Undo of a removed field on a board keeps what was changed since; an undated task can be dropped on an empty timeline; two diagrams turned into whiteboards at once are two whiteboards.
- Several failures that were silent now say so: boards that could not be read again, a passage not added to its page, the choice to send new screenshots, an answer given after its sheet was closed.
- CSV tables: a cell saved while the file is being read again no longer shows its old text, which the next edit of that row would have written back.
- Sync: when two devices added the same line at different places of a page, joining the copies no longer drops the line between them. An app that is closed while it removes an answered conflict no longer leaves a question without its second text.
- A setting, saved search, mark on a document or kind that you change at the moment a sync brings the same file no longer replaces what the sync brought.
- A record typed in a table that can't be read any more, when you left the screen before it was saved: your text is on the clipboard.
- Logseq import: two graphs in folders of the same name both add their days.
- Lab: signing out during a refresh leaves no rows on the device, and answers given one right after the other all stay.
- A changed password says so when an older copy of it could still be read later.
- Recordings and phrases: a note you edit while the computer works on it is not written over; the older transcript with your edit is kept.
- Undo of a repair changes a page only when it is sure of the place: never a part of a longer word or a line that only looks like the repaired one; and one of two repairs on a line can be undone alone whatever the other link points to.
- A page can have a title of any length. Before, a title of more than about 125 Cyrillic letters (250 Latin ones) could not be used for a new page or a rename. The title stays whole in the page; only the file name is cut, and two long titles never share a file.
- The first task or line of a day, and a new page, no longer replace a page that a sync brings at the same moment. A text that another program wrote, found while a sync runs, keeps its question.
- Importing a Markdown article again: when the page changes while you decide, Anthorum shows it to you again and keeps the combined text you typed, instead of replacing it.
- A new title that keeps the file name, or a save while a sync looks at the conflicts, no longer loses what another program wrote in that page. When a joined page could not be checked, the screen says so and you can try again.
- AI servers and repairs, small faults: the Mac's workers never send a server key over the internet without https; changing a server's address no longer loses its key when the new one could not be saved, and saving an address that ended in a slash keeps it; of two repairs on one line each can be undone alone; an agent's change to the second of two equal lines is a suggestion of its own.
- Adding a field to a kind of page is refused while a file of kinds can't be read, so it can't drop your own fields.
- Sync, conflicts and backup, small faults: text you type or another program writes while you answer a conflict or rename a page is never replaced; a page with the new name that arrives during a rename stays; a joined text that could not be checked is not saved. A device paired again starts fresh. More files come back from a damaged backup made up to 0.50.1, with their full names. A screenshot copied only halfway is copied again.
- Tables: text you are still typing is kept when the row disappears, the table changes outside Anthorum, or you leave the screen. "Keep editing" and "Keep both" keep every edit that waited, and a refused save asks again.
- Tables: when another device changed the same cell while you typed in it, the table says so and shows both values before yours is saved. "Keep both" leaves the first table as the other device has it, also with a record open. Edits after a table could not be read again are saved, or refused with a message; before, they stayed on screen only.
- Tables, saved views and whiteboards: a sync that brings the same file at the moment of a save waits for it, so neither replaces the other's changes. A table's settings file that is damaged or from a newer version stays as it is and the app says so; settings that came by sync are kept.
- Tables in a page: taking only the formatting out of a cell (same words) is saved. Before, the window closed as saved and the formatting stayed.
- Tables: a cell saved while a large CSV file loads stays on screen, and row counts of CSV files follow changes made outside Anthorum.
- Boards, Timeline and Linked from: they show the new state after a scan. Before, a moved card could jump back to its old column.
- Timeline: when some of the moved tasks could not be saved, a message says how many were moved, and Undo takes back those.
- Tables in a page: the buttons no longer cover the header of a narrow column.
- Pages and headers: adding a tag works when the list has no last comma, and removing a property next to a comment no longer breaks the page. Property names in other alphabets work. A header or task whose properties are made by code is refused instead of cut.
- A page that takes a header value from another Typst file shows the new value after that file changed.
- Save links as articles leaves code blocks alone and keeps addresses with brackets whole.
- The calendar link keeps repeating tasks such as "last weekday of the month", and is ready sooner.
- Smaller faults: bold around code or math is repaired, a one-line code block no longer hides loans typed below it, a chapter with a quote in its name previews, arrow labels in diagrams keep `:::word`, a huge column span is refused, a kinds folder that can't be read no longer stops the index, and commands accept a vault path that ends with a slash.
- Whiteboard: opening a linked page waits until the board is saved, and asks when it can't be. An open board, the small picture of a board in a note and Library > Boards follow a sync or a scan at once. A board opened from a table has your pens and keeps new ones, and the small picture names web links.
- Converting a Mermaid diagram to a whiteboard no longer drops what you type meanwhile.
- A web address with `_`, `~`, `@` or a second `//` stays a working link in the title, label or heading it stands in.
- PDF reader: a comment that can not be saved stays open with what you typed and says so, also after you left the reader.
- Renaming a whiteboard, moving a card or changing a view keeps what a sync brought to that whiteboard or board meanwhile.
- A command from the "/" menu that fails says so.
- A web address with an open bracket, or at the end of a bold table cell, no longer stops the page from showing. In transcripts, scans, highlights and books a web address is plain text.
- A pasted list and link titles keep `~` and `//` as typed; before, `//` could hide the rest of the line.
- PDF: "Actions" on "Passage saved" also works after you left the PDF.
- Search by meaning: the text of the last page you delete goes too, PDF text is no longer prepared for nothing, and a broken download of its model goes on where it stopped.
- Import from Logseq: a page that holds only values (an address, other names, tags) comes along, `std::vector` and `$((count))` in code stay as they are, a picture on a task line is copied and shown below the task, and a list inside a list keeps the number it starts with. In the terminal, a second graph adds its own days.
- Import from Logseq: a picture or file with brackets in its name (`image_(1).png`) comes along whole. In the terminal, a second graph's day is added even when half of its lines are on the page already, and a graph whose folder has another name brings no day twice.
- Reviews: a mark you settled stays settled when the reviewer's app gives its file another name.
- Group spaces: "Take theirs" keeps your file in Older versions first, and changes that were cut short while they were opened no longer leave a second copy that nobody asks about.
- Extensions: a new start date keeps what a sync wrote in a note at the same moment.
- Books: a very long list, such as an index, goes over several pages.
- Group spaces: two people who join at the same time are both in the member list, "Take theirs" on that list no longer removes you from it, and two names in Cyrillic are two members. Your search index no longer goes out with your changes, and a file saved while you make an invite no longer breaks it.
- Extension packs: a reschedule that was stopped halfway no longer shifts notes twice, a damaged record no longer keeps the list from opening (install the pack again to repair it), and Uninstall always asks first.
- Calendars: a repeating event from Google or Outlook whose week starts on Sunday shows on all its dates, not only on the first. One event with a broken rule no longer takes the whole calendar away.
- Calendars: adding one after the other works while a server does not answer, and closing the app at once loses none. A changed event whose page could not be saved is marked at the next refresh.
- Settings > General > Task reminders says "enabled" only where reminders work and Anthorum may show them.
- Add GitHub repo keeps what you typed when the address is wrong or there is no network.
- Android: something you shared and answered no longer comes back when you open the app again from the recent apps, and a recording no longer starts by itself. A share you had not answered yet comes back once.
- Windows: turning "Start at login" off says so when Windows refused it.
- Passwords and keys: when this device can't keep one, the app says so instead of showing it as saved.
- Devices: when this device can't keep the key of a connection, the connection works until the app closes and the app says so. A device that offers a vault hears when the offer could not be saved.
- A review that could not be added can be tried again from the message, and joining live updates says why it failed.
- A shared package that could not be opened can be tried again from the message.
- The app log keeps only the site of a web address, never the rest of it.
- OpenLabTwin: signing out during a refresh leaves no rows on the device.
- New document, the graph and highlights say what is wrong when a file is damaged; the lists say when the text of the pages could not be searched.
- Adding any calendar tells where its link is kept.
- Reviews: a mark you resolved stays resolved when the reviewer sends a newer review, unless they changed it. Marks on `C++` and `C#` go into two notes.
- Sync: "Keep both" on a conflict of a long page (over about 2,000 lines) no longer writes nearly the whole page twice, and the screen shows the changed lines instead of two big blocks.
- Linux: when a PDF or another file can't be saved because the desktop has no file window, a message says so and what to install. Before, nothing happened.
- A WebDAV server that is not Nextcloud is no longer called Nextcloud when a sign-in or a sync fails, and the Sync page no longer says "Syncing…" behind the set-up window.
- Sync with `rclone serve webdav --baseurl` no longer crashes that server: Anthorum asks for the folder first and makes it only when it is missing.
- Typing without a pause is saved every 2 seconds. Before, only a pause saved, so a killed app could lose everything since the last one.
- Large text with the keyboard open: every field of the Anthorum password window, and of the windows for a share's passphrase or code, a device code and a GitHub repo, can be reached by scrolling.
- The file names on the Missing pages page, and the days of a page's timeline, change colour when the phone turns dark or light.
- Whiteboard: a selected card offers Lock or Unlock, whichever does something. Skipped files say what in the name Windows does not allow. Password texts say "this device", also on a phone.
- Sync: changes on two devices also merge when the page last came from the other device and another program changed it here, and on pages over 256 KB (up to 2 MB). Before, both stopped on "both copies changed".
- Encrypted backup: pages with long names (over 100 bytes with the folder, about 45 Cyrillic letters) are kept. Before, a restore lost them and often everything after the first one, without a word. Backups made earlier stay damaged: make a new one after this update. Restoring from Settings works again (it always said "Could not restore the backup") and says when files are missing.
- A restored backup, or an Anthorum folder copied to another place or computer, opens the vault inside it. Before, it looked for the vault in the old place and offered a new, empty one.
- Settings > Calendars: a calendar you just added stays in the list when you leave the page and open it again, and adding another no longer removes it.
- Tables: adding or removing a link keeps the words behind the other links, such as a partner's marriage and divorce dates.
- Reviews from readers whose names are in Cyrillic or another alphabet no longer replace each other. The next review of such a reader goes into a new folder; the old one stays.
- Sync: a long page (over about 2,000 lines, such as a big board) that two devices changed in different places is merged like a short one, instead of stopping on "both copies changed". One that already waits settles by itself.
- A selection dragged to the upper or lower edge of a page scrolls it and goes on, with the mouse and with the handles on a phone. Very long pages of plain text still select one line at a time.
- On a very long page of plain text a selection goes over several lines: with the mouse, with Shift and the arrows, with the handles on a phone, and with "Select all" for the whole page. Copy, cut, paste, delete and typing work on it, each as one step of Undo. Before, every line could only be selected by itself.
- A selection dragged to the upper or lower edge of a page scrolls it and goes on, with the mouse and with the handles on a phone.
- A very long page with links or formulas no longer freezes for a moment when a menu opens or closes, and while its formulas are drawn it stops far less often.
- Sharing a very long page as PDF no longer lays the whole page out again first, which froze the app, and the Mac no longer slows the work down when the window is covered.
- Preview no longer starts drawing again when something else on the screen changes, such as the index being ready. A slow page shows sooner, and so does the message that it takes too long.
- Search says what it waits for while your pages are read for the first time.
- Search answers sooner: it no longer waits until its own file is written after each change, a phone keeps the search index for 5 minutes instead of one, and opening Search or typing one letter is about twice as fast.
- A change to one page is in the lists and in Search sooner in a large vault: the pass after it no longer reads every line of every page again (2.9 s became 0.9 s on 15,000 made-up pages), and a search asked meanwhile waits 0.4 s instead of 2.
- In a large vault Search answers while the list of pages is saved; it waited until the whole file was packed. Another device's copy of that list is read again only when it helps, so a pass after an edit does less work.
- Text on a page that can't be saved (a read-only folder, a full disk) is kept on the device while you type. Before, it was gone when the app was stopped without a normal quit.
- Ctrl or Cmd with Z, B, I or U and the arrow keys in the `/` and `@` lists work on every page you open. After the first page, Cmd+Z put the cursor at the end of the page, and the others could do nothing.
- On a very long page of plain text, Enter splits the line at the cursor again; it added an empty line at the very end of the page and closed the keyboard. Undo brings back a line that was joined, and the keyboard stays open. Letters typed on an empty line between two paragraphs are kept; they were refused with "That edit couldn't be applied". Ctrl+Z or Cmd+Z undoes the last change of the page, not only of one line.
- Linux: a fault while a page is drawn, or a page over the drawing limit, shows its message. It closed the app.
- A page that needs too much memory or time to draw (a very long loop, a huge formula) no longer slows the computer or closes the app: Preview and PDF stop and say so, and the text stays editable. The limit is 1 GB on phones, 2 GB on computers, and one minute.
- The Library finds everything that Search finds, also a page saved a moment ago. Lists for choosing a page open complete at once.
- Search by meaning no longer shows pages that a sync removed, and a start reads only the pages that changed.
- Search by meaning lists the closest passages first, and a passage shows its words, not the code at the top of the page.
- Search finds й by и: "иога" finds "Йога".
- Devices: while a paired device sends or takes a big file, the page says so. Before, it could say "Synced just now" or "Not reachable".
- Screen readers: code, a recording and its translated lines, ticks among the properties and the open list of kinds have a name. The empty room below a page is no longer read as a button.
- Agents (MCP `search`) find the same pages as the app, best one first. A query in quotes finds that exact text.
- Lists for choosing a page, `@` and `[[` put matching pages in one order, and all find a name without its accents or in the other script.
- Search and the Library find words with or without accents: "acao" finds "Ação". They also find a page by its file name.
- Search puts a short page about a word before a long day that mentions it often.
- Sync with a WebDAV server that has no folder in its address works with `rclone serve webdav` again; the first listing crashed it.
- Sync: two devices whose Nextcloud address differs only by a "/" at the end no longer send one small settings file back and forth at every sync.
- A crash, a stopped app or a full disk no longer leaves half a file: settings, passwords, backups and files from the command line are written whole or stay as they were. A write that found no room also leaves no half copy behind.
- When the list of extensions, calendars, page kinds or cluster names in a vault is damaged, a change is refused and says so. Before, the change could replace the whole list on all your devices. A change also keeps what a sync brought in a moment earlier.
- Devices: Add device opens again after you left its page without pairing. Before, it did nothing until the app was restarted, and sync with a paired device could stop the same way after going to another vault and back.
- Shared spaces: after the first check for updates, sending pictures and further checks did nothing until the app was restarted, and then only once. The connection between devices now switches off and on again as it should.
- Shared spaces: the notes your sender's AI wrote for you show in Library and Search. A share of one note opens on that note. When a computer is off or no longer takes your files, the app says so.
- On the Mac, the question about devices on your local network says why Anthorum asks: with a yes, your devices talk directly, not over the internet.
- On a computer, when the last change can't be saved in the vault (a full disk, a lost folder), Anthorum asks before it quits. The text is kept on the device either way.
- A numbered list that starts at another number, such as 7, shows that number in the page, and an edit keeps it.
- When the saved views of a list are damaged, the list says so when it opens and offers "Start again", which keeps the old file as a copy.
- A vault that a newer version changed says that this device needs the update, not only that it can't be opened.
- When a computer can't keep a saved password, the Anthorum password stays on and the message names the server or sign-in, not a code.
- Cancel in the recorder asks before it throws the recording away, as Back does.
- A chapter with the normal page header builds in the PDF of its project.
- New cards on a whiteboard no longer lie exactly on top of each other, and older versions of a whiteboard show its title.
- Paired devices: a big file goes on where it stopped when the connection breaks, instead of starting again. Both devices need this version. Removing a device also removes the part that had arrived.
- Devices: while a big file is on its way, the page names that file, not a small one that is done. A removed device is no longer counted as online.
- Android: when a shared file can't be read, the text shared with it still arrives. Many big screenshots taken in the same second are all sent.
- Importing a Logseq or Obsidian vault: a `#tag` in the text becomes a tag. Pages with the same name and text in two folders are both imported. The report counts right: files that were here already are not "left out", a second import of the same files says "Unchanged", and a link counts as having a page only when it really finds one.
- News desk: a choice that could not be sent says so in the record, and closing or leaving a record with a correction you have not saved asks first.
- A whiteboard removed while its last change is still being saved stays removed, and Undo and Older versions have that last change.
- A search database that is damaged somewhere in the middle is made anew at the next start. Before, only one that could not be opened was.
- `anthorum dedupe`: pages it leaves for you to merge keep their ID. Before, the next index gave one of them a new one.
- Shared spaces: a big recording is no longer cut off after a minute on a slow connection, and the app says when the connection is too slow.
- Shared spaces: messages name the person who shares, not their computer. A check for updates says at once that it asks. A phone that was taken off a share says so.
- Shared spaces: joining no longer shows an error at first. A check for updates no longer stops a sending that still runs. The app says that it is sending, how many files arrived when the sending stops halfway, and when the notes could not be fetched. HEIC pictures are sent as PNG. A returned note you deleted stays deleted. A file that could not be read can be sent again.
- The download of the search model stops with an error when the server goes silent, instead of waiting for ever. A screenshot sent over a slow line is no longer cut off after ten minutes.
- Sharing: a picture you show with a plain `image` call now goes along with the page, and a file name written in a comment or in raw text no longer adds that file. The preview lists what is sent.
- Text saved in the same instant in which a sync writes, moves or deletes the page is no longer replaced, and a save no longer replaces what the sync just wrote. Both are kept, or you are asked.
- Calendars you follow refresh every hour again; the first typed letter used to stop it.
- Notes, Articles, Screenshots, Tasks, Calendar and Today go through all pages only when something changed, not each time the screen is drawn.
- `anthorum dedupe` compares the text above a page's header too, and leaves the pages it reports as skipped exactly as they were, so they are listed again.
- A page that is too heavy to read no longer stops the app at every start: after two times it is read as plain text, named in Problems, with Try again.
- After you delete a page, the app and its agents no longer read every page of the vault again to look for it.
- The open page now shows a table, code block, formula or other block that was changed outside the editor, and keeps that change while you go on typing.
- A table cell, code block, formula or draft note open for editing while the page changes outside now keeps what you type; if both changed the same text, both go to the conflict screen.
- When indexing crashes, the next change or search starts it again. Before, new notes stayed out of lists and search until the vault was opened again.
- A title can change only in upper and lower case ("idea" to "Idea"); it was refused as a name already taken. Renaming a page that belongs to an extension is refused before anything is written, so no second copy is left.
- A table opened while notes are still being indexed fills when that ends, instead of staying at 0.
- Sharing: Send file checks the list again first, and shows you a changed list before anything is sent.
- Sharing: an update of a shared space that was stopped halfway is finished by the next one; pages no longer stay at an old version.
- `anthorum share-build` leaves out spaces at the ends of a passphrase, so the app can open the file.
- Sharing: a field set to be removed now also leaves the page header in every spelling of its name, as in the text.
- After switching vaults on a computer the second vault gets its topics grouped too, and shows nothing of the first.
- Sync messages about a paired device no longer speak of Nextcloud.
- A page file renamed only in upper and lower case ("Page" to "page") gets the new name on your other devices too. Before, such a rename could stop the sync between two paired devices.
- Text that was not saved when the app closed no longer replaces a page that changed since: the newer page stays, and your unsaved copy waits on the conflict screen.
- A page rename that was cut off when the app closed is finished at the next start, so every link gets the new title.
- Renaming a page that a read-only extension page links to no longer stops with an error before all your links have the new title.
- Decisions recorded at the same moment, by several agents or commands, now each keep their own record and their accepted state.
- Android: when a shared file cannot be read, the app says so. The launcher's Record audio shortcut of a test build opens that build, not the real app. A long list of new screenshots is sent in parts, so a small phone does not run out of memory.
- Android: many screenshots added in the same second all reach the device that reads them, for example after pictures were copied to the phone.
- `anthorum heal` on a folder that is missing or is no vault now says so, ends with an error and creates nothing.
- Incoming: an answer that the vault cannot take yet waits on this device and is written later, and the sheet says so; when a page was changed and only the decision could not be recorded, the sheet says that.
- Mac: the space-bar preview and the file icons read only the files a note uses, not the whole vault, and leave no copy of the note behind. Double-clicking a `.typ` file no longer opens Anthorum only to refuse it.
- iPhone and iPad: the camera question names page scanning too, the app asks for the local network with a reason, and a background sync that failed is no longer reported as done.
- Windows: two shared files opened at the same moment both arrive.
- Renaming a page keeps text that another program or a sync adds to it meanwhile, and links keep opening if the rename stops half way.
- A paired device in the same home shows "on this network" also when both use public IPv6 addresses; it showed "direct" before.
- A news bot's decision list that was cut off by a crash takes new decisions again.
- Tables: typing in a value with several lines keeps its line breaks.
- `anthorum dedupe --apply` no longer throws away what you wrote: imported articles are removed only when their text is the same, a second page of a day keeps its tags, properties and the text above its title, and every changed page is copied to the app's backup folder first. Like `migrate-mentions --apply`, it asks you to quit Anthorum first.
- Try again saves a recording after you have been to another vault and back, and says where the recording belongs meanwhile.
- `anthorum share-build` refuses `--recipient` and `--passphrase` for a share that is set to go without a password, and both together. `--passphrase -` reads the passphrase from standard input.
- Removing the Anthorum password keeps a password that was changed on this computer while the folder was locked.
- A vault whose folder is not there now asks before anything is made, also when you choose it from Vaults, as at start.
- One damaged page no longer stops search, reading, memory and writing for connected agents; the answer names the page.
- When an agent starts the clock of a new task, the running task is stopped only after the new one is saved.
- At start, a page that cannot be written yet no longer holds back the text kept for other pages; a message names the page that waits.
- `anthorum preview` follows changes in a project that lies in a hidden folder.
- A page that names a picture your vault does not hold is shown in Preview and shared as PDF again; only the picture is left empty.
- Connected agents get answers faster in a big vault: pages that did not change are not read again for each question.
- A page that never finishes compiling no longer hangs the health report, `anthorum export` or `repair-merges`; it is stopped after a minute and named.
- What is typed in an open record, a table row or a scan form is now written when you quit the app.
- Two slashes typed in a table cell or a field stay text, and the page compiles.
- The health report looks for written passwords in every project folder.
- Two computers with the same name no longer overwrite each other's shared index.
- Import from Logseq or Obsidian: a link written as `[text](Page.md)` to a page that comes along opens that page.
- Import from Logseq or Obsidian: a name or tag written in quotes stays one, also with a comma in it.
- `anthorum facts add` says when the cited note has several paragraphs and none is named.
- Joining lines at a list no longer writes the bullet or number into the text, and cutting the first line of a page works from the keyboard.
- `anthorum export` and the editors' PDF export never leave a broken or outdated PDF: when the note has an error, or writing fails, the last good file stays as it was.
- The page preview always shows the newest text: a slow older version no longer replaces it.
- `datetime.today()` in a note gives today's date where you are, also around midnight.
- Mac: previews and file icons follow a link inside the vault only to files a note may read, and a note that is in no vault is previewed with the files beside it.
- A fault inside the Typst engine shows as an error on the page and no longer closes the app.
- A scanned or imported page is kept from the moment you press Save page, and comes back if the app closes before it is stored.
- The last moment of a voice recording is kept, and a damaged sound file no longer breaks its page.
- Removing a paired device ends its connection at once, also one in the middle of a transfer.
- Windows: starting a new version no longer takes files from an older one that still runs, and two starts at once don't get in each other's way. The preview pane in Explorer says in plain words when it can't show a note.
- On a Mac, indexing, sync, saving and export keep their full speed while the Anthorum window is hidden.
- Workers on a computer (transcripts, screenshots, AI suggestions, drafts, feeds, readings, contact book): what you type while a model works stays, a stopped worker never leaves half a file, one broken file no longer stops the others, and an older worker stops for a vault of a newer version. After the update run `tool/install_worker.sh`, and `tool/install_lab.sh` for the lab.
- "Fill info" writes in the language of the page, and a request waits for a page that sync has not brought yet.
- The browser button says so when the app does not answer within a minute.
- A table inside a page says Saved only once the page is written, and offers Retry when it is not.
- Search: the app now makes its search database again from your notes when the database file cannot be read.
- Arduino library: `millis()` can be added as it is, and a number that is too long is refused instead of cut.
- Graph: a deleted saved view has Undo, and tags that name no topic (journal, inbox, a number) are no longer hubs.
- Settings > Extensions says when the installed packs could not be read or the update check failed, and Allow editing comes back by itself after a moment without a network.
- Screen readers: the text of a page, saved views, empty table cells, ticks, the switch in Repairs and every text field now have a name, also when there is text in the field.
- Vaults: when the list of vaults cannot be read, the first start now opens the default folder at once and says how to add your other vaults again.
- Errors of extensions, GitHub sources, repo maps and OpenLabTwin are said in plain words.
- An issue sent to GitHub no longer names the page it came from.
- A GitHub source says how many files over 20 MB it left out.
- When the list of documents is damaged, the app says so instead of hiding the Document menu.
- When something fails with a vault, a page or an extension, the status line says why and what to try, instead of a program error. The full error is in the app log.
- Inserting a table never changes the table above it any more. The same goes for two equal chips or formulas on a page: a tap edits the one you tapped.
- Undo goes on working after the clock button, after Convert to board and while another device types in the same note. It takes back only what you did on this device.
- `//` and `~` that you type are printed. Before, everything after `//` was missing in Preview and PDF. A comment in a page's source stays as it is when you edit around it.
- A table with a quote mark in a cell, such as 5", is shown as a table.
- After a search result opens, the caret stays where you put it.
- The next article opens at its own place, and the place in the one before is kept.
- Linked references show the text a page has now, not the text it had when the list was opened first.
- Backspace at the start of a line and Delete at its end join two lines on very long pages.
- Highlights and comments on pages whose names are in other letters, such as Cyrillic, no longer end up in one review note. Marks saved before are still found.
- A PDF gets highlights again after an update that reads its text differently, and its text no longer takes places in the search by meaning, where it was never shown.
- Enter makes a new line while the names after `@` are still looked up. When a name can't be added or a page can't be made, the app says so.
- Undo in the date field of a task takes back what you typed there, not the note.
- Formulas are drawn again after the drawing engine failed or hung once, without a restart.
- A PDF with some bytes before its mark can be highlighted, and its passages no longer say "quote not found" while the text is still being read. Opening a big PDF no longer stops the screen.
- The preview of a big project opens faster: only files its sources use are read. Very long pages use less memory for Undo, and long pages with many formulas or footnotes are quicker to type in.
- A block the editor can't show is called "Special block (code)", and the picture size buttons say what they do.
- Search says that it failed instead of "nothing found" when indexing has stopped. After an edit only the changed pages are compared with search, so a large vault stays quick; so does the page picker, the tree in Library and the jump from a search result into a long page.
- Merging two pages reads only the pages that name the removed one, explains in plain words what is in the way, and does not add the text twice when a merge that stopped is repeated.
- On Linux one folder that can't be read no longer stops the app from noticing changes in the rest of the vault.
- A page you deleted is named to your other devices also when the first try to write that down fails. "Fill info" for two pages with names in another script keeps both requests.
- Incoming: when an answer could not be saved, the card stays and the sheet says so. A tap during a save no longer disappears without a word, and an answer for one day no longer gets lost while another day is being saved.
- Incoming: a formatting problem without a repair card (rejected, put off, or not loaded) is listed under Vault health again. A repair card shows the text before and after once.
- One answer log that cannot be read no longer brings back everything you decided on your other devices.
- What Anthorum learned names the decisions that agents do not get now, because the text under them changed.
- Search: a tag is found whatever its capitals, a passage shows its text instead of character numbers, and the line under a result belongs to the results shown, not to what you are still typing. A search that failed is tried again next time.
- Search by meaning: a broken model download goes on with the files that are already here, Cancel works while the server is silent, and notes changed during preparation are included. Anthorum's own developer documents no longer turn up in the results.
- Incoming: a health report that arrived only half, or one page that can't be read, no longer hides the rest. A suggestion that changes several pages changes all of them or none.
- Incoming: "Regroup topics" replaces "Recluster now", and "Still holds" says so when the page changed again meanwhile.
- The day's incoming items also open their actions with a right click, and a tap on a GitHub conflict asks which text to keep.
- A repair that can't be written in the repair log is not made, and undoing one never changes another line with the same words. A phone that was lost gives up the repair job after a week.
- Settings > AI: a server on the internet needs an https address. Settings that a newer version added stay in the file.
- Renaming a topic no longer drops the other names when the file with names is damaged.
- Error messages in search, Incoming, news and AI settings say in plain words what went wrong.
- Settings > AI: Save no longer removes a server's stored key that was not loaded yet, and Test model waits up to two minutes for a model that has to load first.
- A setup pack that brings a server with a name you already use adds it as a server of its own.
- Search by meaning goes past text it cannot read instead of stopping there, and says how many passages it left out.
- An open news story shows the new draft when the bot writes it again.
- The small models card in Incoming says that an answer is only noted: nothing switches.
- A new vault after the last one was deleted goes into the Anthorum folder you chose.
- Audio notes and screenshots offer the languages you chose, and Translate and Retry are full buttons that a screen reader names.
- Importing a Logseq or Obsidian vault again no longer adds the same journal to a day twice. Pictures and files with the same name in different folders each keep their own place, and what could not be found is listed.
- Importing Markdown keeps line breaks and the number a list starts with, and leaves code as it was. Files that a Logseq or Obsidian page links to come along, and an alias with a comma in quotes stays one name.
- Importing Markdown articles shows its progress until the last file is written, stays in the vault it began in, and keeps a copy of a page before it replaces it. Relink goes on after a page that fails and says how many it could not change.
- The reports after an import say in plain words what was not imported and why. A shared link loses the bracket or full stop of the sentence around it, and Retry on a link that could not be saved says when it fails.
- A picture whose page could not be written can be imported again. A web page that never finishes loading no longer holds back the next one.
- A web link inside code is no longer turned into a link to an article.
- Highlights go to the page of a book with the same title only when the author fits, not when one name is the same.
- Imported books: a damaged photo is left out, and one endless paragraph is cut into pages.
- Markdown that an agent writes: lists with * or + and code between ~~~ lines arrive as lists and code.
- A contact whose page could not be written is made by the next import.
- Sync works with a cloud folder whose name has a space or an accent ("My Vault"), and notes in a new folder with `#`, `?` or `:` in its name reach the server.
- When two agents or commands change one page at the same moment, the second one is told and changes nothing; work logs saved at the same moment each keep their line on the day page.
- Class packs now also carry pictures that a page shows with a plain `#image`.
- Scans: what you type while checking a page is kept after a short pause, not only when you leave the screen.
- The health report also finds a password written after the Russian word for it.
- `anthorum share-build --dry-run` writes nothing into the vault any more.
- When a page could not be saved, Anthorum tries again every 20 seconds without another edit, and sync goes on after that.
- Settings > Devices: a vault's page follows a running sync, and a device you removed, renamed or paused is right there when you go back.
- Older versions, Activity and the Sync page say when they cannot be read, instead of "none" or an old state.
- A voice recording is written to the device while you speak and stays there until its note is in the vault. When saving fails, the app says so and offers Try again; after a crash the recording is saved at the next start. Back while recording asks before it throws the sound away.
- A field you open and leave without typing no longer puts its old value back over one that another device changed meanwhile.
- A family tree with something you added (a frame, a drawing, a colour) is never drawn over when the family changes: the new drawing is saved next to it.
- Reading mode shows the marks of the page you read, also after you change the vault, and marks that arrive with a sync appear.
- Back no longer closes the download window of an update and then the screen under it. A computer whose download does not match the release says so and keeps the version you have.
- When earlier settings cannot be moved into the Anthorum folder, the app says so and where they are, instead of starting as if new.
- The number of rows on a table's chip follows changes from other devices, and "Contains" on a person or place counts new pages at once.
- Pages made from titles like "A/B" get file names that every system can store.
- "Update old kinds", "Clean up imported notes" and the page title change show how far they are, and name the page when one cannot be read. Nothing is changed then.
- Something shared to the app from a phone waits until it is saved: a failed save offers Try again, and another vault opened meanwhile does not lose it.
- When something fails, the message says what did not work and why in plain words. The technical text is behind Details.
- A web page that cannot be read is no longer tried every five minutes for ever: after three times only its link is kept, and the app says so. Without a connection it still waits.
- When typing together in a note stops because the two texts differ, the app says so.
- "This device only" off asks first, because the settings of this device then replace the shared ones on all devices.
- One damaged family tree file no longer keeps the other trees from opening.
- The GitHub address of a project is also saved when you leave the field, and one that is not an address says so.
- Portrait pictures of people are no longer squashed in the circle.
- A choice with more than 40 values has "Find...".
- Processing lists the other jobs when a sync removes one meanwhile, and Repairs says when it cannot be read.
- A scanned page stays on the phone until it is stored, also when storing fails or the app closes, and corrections you typed in a form are still there when you open it again.
- A value typed in a table or a record stays on screen when it could not be saved, also when you close the record or another device changed the table. It goes only when you choose Discard.
- A table takes your next edit while the last one is still being saved, and a value typed while the table was read again is no longer dropped.
- Add field takes any name: "Número", a name in Cyrillic or one that starts with a digit.
- A page that could not be saved from a table no longer says that another device changed it.
- On a phone the "Pin header and first column" switch shows what the table really does.
- A table with a huge span or column number opens as source and says why.
- A PDF highlight that moved to its paper page also goes from your other devices, not only from the one that moved it.
- A CSV with many rows opens and saves without holding up the screen, and its row count is right after an edit that keeps the file's size.
- The timeline of a large task board follows a dragged bar without stutter.
- The timeline of a large task board opens and scrolls faster: it draws only the rows near the screen.
- Files of an installed pack stay read-only also when the pack's record is damaged.
- A saved view menu opens with a right click too. A view setting that could not be saved, or a diagram that could not be made, says why in plain words.
- Change type and Add field use the same words, and a link field offers the kinds of notes you have.
- A PDF highlight changed twice on another device arrives in its last state, also when the files come in another order.
- Changing the alias or a tag of an audio note no longer removes its project, date, other names or what another device added.
- A comment on a recording stays in the field until it is saved, and a deleted comment has Undo.
- A suggestion or an item of Incoming leaves the list only when your page really took it.
- A computer sends its own screenshots to Nextcloud only after you said yes on that computer. It asks once, also where it sent them before; Settings > AI > Screenshots changes the answer. When reading screenshots is off, nothing is sent.
- The PC that reads screenshots downloads pictures only. It asks before it runs the scripts in its folder, and again when one of them changed.
- An AI server you add by its address is listed as cloud when that address is on the internet, and no task picks it by itself. Servers added earlier are sorted anew too.
- A share holds only the photos its notes still show after fields and texts were taken out. A removed field also goes from the lines at the top of a page.
- Send file and Live updates wait until "What leaves" shows the tags and switches you chose last.
- Open as page on a recording leaves a page of yours with the same name alone and makes its own.
- A recording card you left while its sound was loading no longer starts to play.
- The audio settings say when their file can't be read, with Retry or Start again, and a choice that could not be saved goes back.
- "9 V battery" in the items of a scanned form is one battery: a number is a quantity only with × or x after it.
- Removing a scan always offers Undo, also when its empty folder could not be tidied up.
- Reading and sending screenshots goes on by itself after a server stopped answering, and a picture replaced on the server is fetched again.
- The Mac's screenshot jobs use the settings of the open vault. A job you set up by hand is left alone, and Process now writes what goes wrong to the log.
- New tag synonyms, and a folder that becomes a document or stops being one, reach pages that did not change.
- Link to a part of a page: marks stand in the right place in the list, and headings in comments or raw text are not offered.
- Text in square brackets that holds an escaped bracket or code is read to its end.
- A page whose helper import stands in a comment gets a real one when it needs it.
- A photo taken to scan a page is no longer left behind in the cache of the app, and a scan screen closed at once leaves the camera off.
- The corners of a scanned page can be moved with the arrow keys and with a screen reader.
- A recording's card reads the sound only when you play it. A card without a stored wave is drawn flat until then.
- Recordings: Try again saves every recording that could not be saved, not only the last one, and a part in which no sound came in is named while you record.
- Recordings: two recordings with the same file name get a page each, a page left without its recording or its text gets it, and a page of yours whose name differs only in capitals is left alone.
- Incoming no longer asks for an item of a bot vault that you answered on the bot's page, also after a restart.
- New person or place: Create waits for a name and a kind instead of closing without a page.
- The graph says when your answer to a suggested link could not be saved.
- Recordings: Try again saves an old recording quietly and offers to open it, and tapping a new sound file twice makes one page.
- Suggestions: when a page was made from the graph and only your answer could not be noted, the app says that.
- Text you type into a recording's page while the computer works out its language stays there.
- Incoming: Undo of a removed event leaves a page that is there again alone, a line you skipped stays skipped after you edit the day, and the app says when a suggested page or a link in it could not be written.
- Scanning: a form field called Notes keeps what you type, a collection can have a name in any alphabet, and a photo that could not be deleted goes with the next one.
- An open recording or screenshot reads its page again only while your computer works on it, which saves battery.
- The waveform tells a screen reader where it stands and can be moved in steps; the text and translation signs on a card are easier to hit.
- A comment you wrote into a recording's page by hand can be deleted on its screen.
- A screenshot whose picture syncs after its page shows it without opening the page again.
- A conflict in Incoming opens its choices with a tap, and a right click does what holding does.
- Deleting a screenshot in a big vault no longer makes the app stutter.
- Scan, recording, screenshot and AI settings screens say in plain words what failed, with the details behind a button.
- A damaged settings file no longer costs you what is in it. AI servers, saved views, saved searches, the list of documents and the extension choices are not saved over any more when their file can't be read. The app says so and offers Start again, which keeps the damaged file as a copy.
- One odd value in the list of vaults no longer empties the whole list, and with every vault forgotten this device keeps its name for paired devices, its theme and its other settings.
- Removing the Anthorum password keeps every saved password. When this computer can't keep one, the Anthorum password stays on and the app says why. Two passwords saved at the same moment are both kept.
- Search follows a page's name, other names, tags and fields when they are read anew without a change to its text. Tasks with the same id on two pages are both found.
- A Document named in Cyrillic or another script gets a folder of that name, so a second one can be made. Citations after a web address on the same line are checked too.
- A photo that differs on the server in its orientation, date or colours is no longer skipped as the same picture: the app asks which one to keep.
- When this computer can't remember the Anthorum folder you chose, the app says so. Moving old app files to another disk never leaves half a file.
- Adding the `anthorum` command on Windows keeps entries such as `%USERPROFILE%` in your Path as they are.
- A link you took out of a page, or a name you told Anthorum to forget, no longer reaches agents as a mention.
- A link shown as an example in code is not repaired. Agents replace the right section of a page that has code blocks of one line or with longer fences.
- An editor preview shows a message when Typst stops or gives no answer for two minutes, instead of waiting for ever.
- A coding session is written to the work log when the agent's own entry failed.
- The word count of a Document leaves out tag names, picture paths and sizes. `anthorum show` prints when a task is due.
- Importing many pages with names such as `A/B/C` no longer stops the app for seconds. An update of the `anthorum` command that fails keeps the old one.
- A vault that does not open, or whose folder is not there, is no longer replaced by an empty one without a word: the app says what is wrong and asks before it makes a new vault.
- An older version of Anthorum, from this one on, no longer writes to a vault that a newer version has converted. It leaves everything as it is and asks you to update, also when it syncs, on the command line and for agents.
- Deleting an AI server also removes its saved key. Signing out of OpenLabTwin also ends the session on its server and removes the rows kept on this device.
- An update or an OpenLabTwin call gives up after 30 seconds without an answer, instead of waiting for ever.
- An edit no longer drops characters from the line: `_` and `*` inside a word (`file_name`, `2*3`) or a web address, `~`, `//`, a forced line break and codes like `\u{2014}` stay as they were written.
- Renaming a page or saving Edit details changes only what you changed. Computed values, fields and names the app doesn't know, and values of several lines stay. Edit details names what it can't show, and asks you to correct a line that is not `name:: value` instead of dropping it.
- What you typed in the last moment is kept when a newer text of the page arrives from a sync, another program or the app itself.
- An agent that updates a record keeps your tags, other names, project and text. An agent no longer writes over a note that changed since it read it.
- Closing the app on a computer keeps the last typing also when the vault is slow: the next start brings it back.
- Delete board says what goes with it (text cards, pictures, pen strokes) and has Undo. Older versions keeps a copy of the deleted board.
- When a board changed on another device while you drew on it, your version stands in Library > Boards as "(conflict copy)", also for the board of a page and for a family tree. Before, such a copy could not be found, and Delete board took it along.
- Every change to a board is marked for sync, so a card moved in the same second as a sync is not missed.
- When a paired device replaces a file on this one, the file it replaces (up to 10 MB) stays in Older versions. A paired device can no longer delete a note by moving it onto itself.
- A review someone sends back installs whole or not at all: when a file can't be saved, the earlier review stays. The same reader's reviews of two shares no longer get the same note id.
- A link to a page that is not in a share or a class pack becomes its title as plain text, also when the title has signs like # or [.
- A new password that the computer's password store refused is used at once, not the old one it still held. Setting the Anthorum password says when that store did not answer, and changing it shows progress and says when it failed.
- Locking or opening a share or setting the Anthorum password no longer freezes the app for a moment.
- Live updates: a damaged answer from the other device is told instead of nothing happening, and new screenshots that the other device could not store are sent again at the next check.
- "What leaves" says when it could not be worked out and has Try again. Failures in Shares, Lock and backup and group spaces are told in plain words, with Details for the rest.
- Group space: starting a space, opening a file or settling a copy says what went wrong, and a space that could not be made leaves no half-made vault behind.
- Group space: changes count as sent only when the file was saved or handed to another app, so closing that window loses nothing. Shares has "Send last changes again" for a member who did not get the file.
- Calendars: a repeating event is on each of its dates (three months back, one year ahead), with its moved, skipped and cancelled dates. Before, only its first date showed. Outlook calendars with Windows time zone names work, an alarm no longer replaces the text of its event, and one broken event no longer stops the whole calendar.
- Settings > Calendars saves each change at once, so leaving with Back loses nothing. A calendar needs a link, and the form says what is missing.
- A repeating task reminder keeps its hour when summer or winter time starts.
- Edit task: Due takes words such as "tomorrow" or "+3d" and says when the text is no date.
- "Check for updates" of extension packs asks GitHub each time, not at most once a week.
- The offer to make a task of a line with a deadline also comes when the page starts with an empty line.
- Your year: sharing the picture works on an iPad.
- Making a task of a line that starts with a time keeps that time, as the task's `captured` property.
- Calendar: a tap on a day answers at once (two quick taps still open the day), and a screen reader says what a day holds.
- Task reminders no longer take away sync notices, and a reminder you have not read stays while its task is open.
- "Save events and tasks as a file" and the secret link: a timed repeat with an end, a count or a day of the month goes out as its next date.
- Status, priority and repeat are written the same way in the task popup and in Edit task.
- A task whose properties are computed by your own code is no longer changed in a wrong way: the change is refused.
- Group space: an edit that you make, take back and make again now reaches the others. A member with 0.50.1 or older cannot open a file with such an edit: update all devices of the group.
- The app's log lines about suggestions hold counts and error types only, never a page's path.
- A long sync no longer says "Server unreachable" after 30 seconds. The app says so only when Nextcloud gives no first answer for that long.
- Sync goes on after a dropped connection, also during sign-in, and gives up on a server that stops answering instead of waiting for ever. A sign-in page in front of the server no longer counts as a saved file.
- After a big upload the check no longer reads every file back one after another, which could take hours. The app shows how far it is, and closing it then loses nothing.
- One paired device that fails no longer keeps the others from their sync. Two devices that save the same file at the same moment no longer write over each other.
- Accepting a vault that another device offers keeps the offer when something goes wrong, so you can try again. An offer that no longer works says so.
- Removing a paired device also removes what this device remembered about its sync.
- Closing a conflict with an edited text asks first. "Review one by one" opens the conflicts one after the other.
- One damaged pack record no longer empties the list of installed extensions: that pack is listed by its id and the others stay.
- Notes from GitHub and the lab's rows are written whole or not at all, so a stop in the middle no longer blocks their next update. A damaged lab file is fetched again.
- A vault from before extensions that has a page tagged `flashcards` starts with Flashcards on.
- Topics group again when the file of the last grouping is damaged.
- A date that does not exist, like 2026-02-31, is reported in fields of type date, and a field-definition file that can't be opened is reported instead of stopping the check. The Turtle export holds the links of fields that belong to one kind.
- Whiteboards: moving around or zooming no longer changes the board's file, so two devices that only look at a board get no conflict copies. Each device keeps its own view of a board.
- Whiteboards: a task card is found, printed, exported and read aloud by its words, not by an internal id. A board saved as a picture shows the rows of a record, and the birth lines, signs and years of a family tree; the small picture of a board in a note names its pages.
- Whiteboards opened from Library > Boards have your saved pens, and save new ones.
- Task boards: a card moved up or down inside Backlog, Review or a column of your own stays where you drop it, and its task is no longer given a status that does not exist. Two tasks with the same id in two notes both show.
- A board that can't be opened says so and has Retry, instead of loading for ever. A save that failed is tried again when you change the view or leave.
- Boards: one wrong value in a board file no longer keeps the whole board from opening.
- Diagrams in a page: an indented diagram in a list prints where it stands, the words `:::name` inside a label stay, times like 12:99 are refused, and codes such as `#quot;` read the same in every kind of diagram.
- Family trees: a birth parent and an adoptive parent are not shown as partners, and names with an approximate year ("c. 1980") come in the right order on a life line.
- Library > Boards: a board whose file is damaged keeps a row that says so, instead of being gone, and the list follows a change in the vault at once.
- Whiteboards with many cards and pen strokes move more smoothly. Words you add at the moment a board comes in from another device go into the saved copy too.
- A picture on the clipboard that cannot be read, a link that does not open and a board that cannot be made now say so, in plain words with the technical text behind Details. The same goes for every message of the boards.
- GitHub task boards: one issue that cannot be read no longer stops the others, and a card of a GitHub project moves from its own menu, without dragging. In a database shown as a board, a screen reader can move a card to another column. The menu of a saved view also opens with a right click or from a screen reader.
- `anthorum lsp` follows notes made, moved or deleted outside the editor without a restart.
- An API key belongs to one server address. When a server gets another address on another device, enter the key again. After the update, open a server in Settings > AI to enter its key again; on a Mac the keys move by themselves. Install the Mac's background workers again after this update.
- Settings > AI: a saved key that can't be read says so, and stays.
- Agents' changes: accepting a change twice adds its text once, a line is never changed inside a longer one you wrote, and the same change asked for again waits once.
- Undoing a repair on a page that changed since finds the repaired line, never the same words elsewhere.
- A vault that can't be moved to another disk stays whole where it is, and opens there.
- Reading a PDF: the same words marked at two places of a page are two marks.
- Sharing diagnostics and exporting the graph work on Linux: a window asks where to save the file. Diagnostics can be shared before a vault is open.
- Closing a page while its / menu is open makes no error.
- A message about a button in a sheet shows above the sheet, not hidden behind it: suggestions asked for, topics regrouped, and everything that could not be done.
- Buttons that did nothing now act or say why: devices, sync, extensions, calendars, a column name that is taken, a card whose page is gone, a folder or link that can't be opened, a table that can't be read again, Undo on a record.
- A link typed without https:// opens, also from a whiteboard card and a table.
- "Remove" beside the page this one is part of also removes it when the text says `part of::`.
- A calendar from another app keeps its kind when you edit it. The legend of a small graph hides lines again, and Open in the graph of a new page closes the graph first.
- Settings > AI: the form of a server fits a narrow phone.
- Photos to digitise: one that can't be read does not stop the others.
- A device that was never paired can be paired while the password store does not answer.
- Windows: an Anthorum folder with letters of any alphabet in its path is found again.
- Command line: `--csv /dev/stdout >> file` adds to the file, repairs stop while the app runs on Linux and Windows too, two computers never share a name, and a page that couldn't be written leaves no empty one. Searching decisions reads only pages that changed.

### Changed

- The app's database gets smaller: pages are no longer kept twice for search. The room is given back after the first index of each vault.
- One word for each thing, everywhere: Page (was also Note), Add to page, Sync (was Devices and sync), Extension (was also Module), Line and Whiteboard for drawings, Board for tasks, Group on the graph (was also cluster, community and topic). Your files, folders and formats are the same.
- Settings > Maintenance shows only what everybody needs. Disk space, Rebuild index, Relink vault, the two updates of old pages and the health report are there when the Developer extension is on. Extension packs moved to Settings > Extensions, Semantic search to Settings > AI. The handbook has a table of every feature, its name and its place.
- Task boards, GitHub project boards and the board view of a table are the same Kanban now: columns on a ground with the number of their cards, cards that tilt while you hold them, and a screen reader can move a card to another column. On a computer a card of a table's board moves at once when you drag it.
- The picture of a whiteboard, and its small preview in a note, show the cards as the board does: the same size, shadow, icon and words, with the first lines of a page, the state of a task, the address of a link and the picture of a person. Frames have the same colours.
- The handbook starts with **First steps**: seven short steps for a new person. What the files look like stands at the end now. Developers find new guides on the database, search, sync between paired devices, the packages, the tools and which Mermaid text is understood in `docs/`.
- Settings > "Devices and backup" is now "Devices and sync". The Sync page says things in plain words and keeps the log under "Technical details".
- A new Nextcloud setup uses the folder `Anthorum`. When the server already has your vault in `TyLogVault`, that folder stays in use.
- Nothing is linked, tagged or added to the calendar by itself from text of other people: in a shared or group space and in added folders, suggestions wait for your yes.
- A suggested link counts as shown only when it is really on screen, not when its page is loaded. Earlier shown counts are too high.
- The version from Google Play no longer has the OpenLabTwin extension. Lab staff use the version from GitHub.
- With the OpenLabTwin extension off, nothing of it shows or runs: not in a whiteboard's Add menu, not in Add calendar (IADE), not on tasks, and nothing asks its server. Signing out of OpenLabTwin now signs out the whole app.
- The GitHub buttons of a task board, and New GitHub project board, show only with the Developer extension on, or on a board that already works with GitHub.
- Whiteboard words: "Page, person or place", "Delete selected" and "Delete line". Tidy by name and by order added are under Tidy. A board in Library > Boards shows its number of cards. An exported picture of a board can be shared from the message, like a PDF.
- Settings > About > Licences shows the licences of the app, its libraries and its fonts.
- Settings > Maintenance: "Migrate entity types" is now "Update old kinds", and "Migrate namespace titles" is "Turn titles like A/B into parts of a page".
- A new Nextcloud connection offers the folder "Anthorum". Connections you have keep their folder.
- Dates are in English like the rest of the app, also on a phone in another language.
- The repo map finds more unused code: scripts that nothing runs, or only a test runs. It follows calls in Python and Rust, so a name that is also used elsewhere no longer hides an unused function. Data tables and test fixtures no longer count as unused code. Update a map to see this.

## 0.50.1+237

### Fixed

- A sync conflict with a paired device that is switched off can be settled: through Nextcloud, when this device uses it. This also works for a page that Nextcloud doesn't have, or has with this device's own text. Before, "Keep both" did nothing until the other device was on, and the reason stood at the top of the page, out of sight. When a conflict can't be settled, the reason now shows right away.
- When a sync with Nextcloud ends such a conflict, the other device's text is kept in Older versions until that device is back.
- "Resolve all" goes on when one conflict needs a look, and says why that one stays.
- When Nextcloud can't be reached, settling a conflict says so within seconds.
- After a choice that failed, the Sync page offers "Review" instead of a grey "Retry".
- The conflicts on the Sync page keep their place while a sync runs.
- A page deleted on a paired device is shown as deleted on that device, not on the server.
- A PDF's printed list of contents no longer becomes an empty "Contents" page.
- A damaged PDF is refused with a message, and no page is made for it.

## 0.50.0+236

In short: safer sync between your devices with a page that shows what it does, books and PDFs as pages, a much bigger whiteboard, flashcards, habits, your year in numbers, articles saved from the web, and your calendar in Google and Outlook. Update every device: sync in 0.49.1 and older could lose text when two devices changed the same note.

### Added

- Devices (Settings > Devices and backup): the card on top now says what is true, for example "2 changes waiting", "Synced 4 min ago" or "2 things need you", and lists what needs you with the way to fix it: conflicts, a vault that did not sync, a vault offered to you, a device not seen for a long time. Tapping a line opens its fix. A device card shows its connection and its sync state on two lines.
- Devices > Activity (the clock at the top): every file that sync received, sent, renamed or deleted, when, and with which device or Nextcloud. It lists what happens from this version on.
- A device's page shows the files that wait for it, its Activity, its ID to copy, how it is connected, when it was last seen and since when it is paired. Sync now works for every vault, not only the open one.
- A vault's page shows how many files it has and their size, the files that wait, Sync now, Activity, Open folder on a computer, and files skipped because of their name.
- Older versions, on a vault's page: see and restore the copy that sync kept on this device. It keeps one when another device deletes a file (up to 10 MB), and when it replaces text that was changed here. Copies stay 30 days; Restore can be undone.
- Choosing one side of a sync conflict, or a mix of both, keeps the dropped text in Older versions for 30 days. Before, it was gone.
- Typing together: when two paired devices have the same note open, what you type on one shows on the other as you type, and two people typing in one line both keep their words. It works on one router with the internet off. It is off until you turn it on on both devices: Sync, Typing together.
- Flashcards, an extension: give a page the tag `flashcards` and write lines such as `obrigado :: thank you`. More > Flashcards shows today's cards one by one; a card you knew comes back after a longer time, a forgotten one the same day. `:::` makes a card for each direction. Answers are kept in the vault, so all your devices follow one schedule. The tutorial has a page to try it.
- Settings > Calendars: "Secret link for Google and Outlook" puts your own events and tasks with a date in a file on your Nextcloud and makes a link that both calendars can subscribe to. They then update by themselves, often hours later. Off by default. Anyone with the link can read the titles, dates and places; switching it off ends the link and deletes the file.
- Settings > Calendars: "Save events and tasks as a file" writes your own events and tasks with a date as an .ics file that Google Calendar and Outlook import. It holds titles, dates and places only. Finished tasks, pages tagged `private` and events that came from another calendar stay out.
- Readings from small boards: `tool/readings_worker.py` takes numbers that an ESP32 or ESP8266 sends over the home network and keeps a page per device (latest values, today's range, last readings) in a vault of its own. The board side is the Arduino library in `arduino/AnthorumLog`: `add` a value, `send`. No cloud and no account ([contract](docs/modules/workers/readings.md)).
- Save from the web, a new extension that is off until you switch it on (Settings > Extensions). Sharing a page from the phone and **Save as article** keeps the whole text, with its pictures and links and without menus and adverts, and the note waits in Incoming. On a computer a button for Chrome, Edge, Brave and Firefox does the same with the page you have open (`browser/README.md`).
- More > **Your year**: your year in numbers, with words written, days with a note, the longest run, your fullest month, tasks done and more, and one picture of them to share. It is counted on your device when you open it, from your own notes, and nothing is sent; the picture has numbers only. A page with more than 10,000 words is left out, as usually pasted or made by a program. Letters typed and the distance you scroll are counted from this version on, on each device. In January it shows the year that just ended.
- Habits: a page with repeating tasks can show them as a year of days. Write a code block named `habits` (three backticks and the word, then three backticks) and each repeating task of the page gets a box for today and a square for every day of the last year, with the days in a row. Tap the year to tick a day you missed. Preview and the PDF draw it too.
- Books and PDFs, a new extension that is off until you switch it on (Settings > Extensions). **Import book or PDF** in Library > New turns an EPUB, FB2, MOBI or AZW3 book into a page per chapter, with its pictures, tables and footnotes, that fits any screen and can be edited, linked and searched like your other notes. A PDF opens as it is and the reader offers **Convert**; the PDF stays beside the new pages. Highlights of the same book go on the same page.
- A footnote reads as a small raised number; tap it for the note. Before, its words stood in the middle of the sentence.
- Book highlights, a new extension: choose a Kindle's `My Clippings.txt`, a KOReader export or a Readwise file, and every book gets a page with its marked passages and your notes on them. Importing the file again adds only what is new; what you rewrote or deleted, and every word of your own on the page, stays that way. Off until you switch it on in Settings > Extensions.
- Whiteboard: select several cards (Shift or Ctrl click, a mouse drag over empty board, a long press and Select more, or Select all) and move, delete, duplicate, copy and paste them together. Undo and redo for every change of the board (Ctrl or Cmd+Z, and Ctrl or Cmd+Y or Shift+Z to redo).
- Whiteboard: one bar for the selection aligns, spreads, sizes, tidies, groups, orders, locks and colours it. Select all takes frames and pen lines too. A mouse drag on empty board moves the board again; hold Shift to draw a selection box, which takes the pen lines it touches. A tap on a pen line selects it; it can then be dragged, coloured, copied, grouped and deleted like a card. A locked card or pen line stays as it is until it is unlocked. What is selected has a clear outline, a locked card shows a small lock, and a selected group has one box around it.
- Whiteboard: pen, highlighter and eraser (whole stroke or a part), colours, three widths, dashes, three saved pens, Shift or a long hold for a straight line. A stylus draws while a finger moves the board; with a finger as the pen, two fingers still move and zoom the board. Strokes undo and print. The pen's bar shows the tool, colour and width in use, with the eraser one tap away; a highlighter keeps its colour on a dark board.
- Whiteboard: shapes (rectangle, ellipse, triangle, diamond) with text inside, the card colours and an outline chosen by hand; arrows start and end at their edge, also in print.
- Whiteboard: tap a frame's title to rename, colour or delete it (its cards stay), and drag its corner to resize it. A card dropped into a frame joins it and moves with it, as do the pen lines inside it; one dragged out leaves.
- Whiteboard: "Image from file" takes several pictures at once and lays them side by side, each in its own proportions. A new Picture menu on the selection makes a picture grey, flips it or crops it; the picture file stays whole. "Tidy by name" and "Tidy by order added" sort the selected cards.
- Whiteboard: Paste (Ctrl or Cmd+V, or the Paste button) takes a copied picture or copied picture files. On a computer, picture files dragged from another app land where they are dropped, several at once, side by side. One Undo takes them away.
- Whiteboard: Find on the board, Fit to screen, Zoom to selection and Export as picture (PNG, with pen lines, and with pictures, shapes and colour cards as the board shows them). A board link on its own line in a note shows a small picture that opens the board, with its largest pictures. A screen reader hears a picture's file name and never a card's number, and a link between two cards is easier to tap.
- Whiteboard: Pick colour (the droplet, next to Draw) reads the colour under a tap from anything on the board, pictures too, shows its hex value and keeps it in the board's palette (newest first, at most 24, saved with the board). A palette colour can be copied, given to the selection or the pen, or removed.
- Whiteboard: Picture > Palette… makes 3, 4, 5, 6 or 8 colours from a picture and adds them to the board's palette or puts them on the board as a row of colour cards with their hex values. Each is a colour the picture really has.

### Changed

- Sync page: one place to set up or change Nextcloud, the Nextcloud card. The gear at the top and the Set up button did the same.

### Fixed

- The word count of a Document no longer adds a word for every comment line.
- A person's or thing's page with Details open keeps room for its text when the keyboard is up; Details scroll. Before, they ran off the screen.
- Two versions of a page: while you edit the text yourself, the page says that the text below is what is kept. It spoke of unticking lines, which are not shown there.
- GitHub sign-in without a connection says so in plain words.
- Timeline without dates speaks of the tray of tasks only when there is one, and the help lines in Connect Nextcloud are no longer cut on a phone.
- Whiteboard: when a board can't be printed, the message is short and always on the screen, as every long message now is.
- Tasks in lists (Search, Journal, Calendar): a due or start date chosen in the calendar is saved. Before, a small panel stayed on top of the calendar and the chosen day was lost.
- A book or web page with a chapter named "1. Something" no longer shows "1\. Something" in links and lists.
- A PDF that can't be opened says so in plain words. Before, it filled the screen with a developer's error text.
- Settings > Extensions > Browse says when the market can't be reached and when a search finds nothing. Before, the packs were missing without a word.
- Installing a pack first shows what it brings, and an AI setup names its servers there. Before, that text was cut off after a few words. A start day is asked only when the pack has dates.
- Settings > Calendars points to the right page, Devices and backup.
- Books and PDFs: a broken picture, an odd footnote or slashes in the text no longer stop a page from opening. Importing a book again keeps chapters you have edited, and a short first chapter is no longer left out.
- Your calendar for Google and Outlook: tasks tagged `Private` with a capital, and tasks on a page the app has not read yet, stay out. A repeating task with a time shows its next date, and one odd date or repeat no longer spoils the file.
- Ticking a repeating task whose list of done days was written by hand, without a comma at its end, no longer breaks the page.
- When the app is stopped in the middle of saving, new notes show in the Library and in search again. A half-written helper file could stop every later scan of the vault. No text was lost.
- Your calendar for Google and Outlook: a page or task you tag `private` stays out at once, also before the app has read the page again, and leaves the secret link soon after you save. Switching the link off works when only its file could not be deleted, and a link made with another Nextcloud account can be forgotten on this device.
- Importing a book, a PDF or highlights: a full disk or a file that can't be saved is said in plain words. Importing again goes on where it stopped.
- Extensions from the market offer their updates.
- Save from the web and imported articles: a long title no longer stops a page from being saved, a second press on the button no longer makes a second note, a very long page takes seconds instead of minutes, and a broken picture or a code word with a backtick no longer stops the page from being drawn.
- Feeds and board readings: one broken feed no longer stops the others, and a clock that was set back no longer silences a board.
- Clearer words and fewer dead ends, found by the role tests. Pairing without a camera leads to the field for the code; "Signed out" on an OpenLabTwin page and "No AI server yet" lead to the place where you fix it. Error texts, health checks, loans and empty tables speak in plain words. Text in dialogs is no longer cut with large letters, small icons are easier to hit, and more fields and switches have a name for screen readers.
- Today: a task you tick in the open Agenda sheet leaves the list at once. Before, it was saved as done but stayed there unticked until you closed the sheet.
- A vault whose settings file is damaged, or that was copied without its hidden `.anthorum` folder, opens again with its notes. Before, a computer opened a new empty vault beside it, as if every note was gone. The damaged file is kept as `.anthorum/settings.damaged.json`.
- One note with damaged characters no longer stops the index of the whole vault. The note stays in the list with its readable text, and its file is not changed.
- A vault whose notes were converted to the new name (`anthorum rename-helper`) no longer asks about notes that Nextcloud got newer versions of under the old name: the edit is kept, under one name.
- When two devices added to the same note, the joined note could stay on one device: Nextcloud refused it without a word, and the next edit from the other device replaced it. It is sent now, and notes that 0.49.1 left behind go out with the next sync.
- A note with an open sync conflict that is renamed or moved outside the app keeps both texts. Before, the conflict disappeared and the next edit from the other device replaced the text on this one.
- Sync with a paired device and Nextcloud: when a note was different in all three places and the conflict with the device was still open, a newer copy from Nextcloud could replace the text on this device without asking. Now it asks.
- More > Family tree shows relatives added later. It used to keep a copy from its first opening. Cards you moved or added in that copy are kept: open the person's page and choose Board in its menu.
- The journal's date calendar has a Close button, and a tap on the handle of a sheet closes it.
- A note index that waits to be saved is saved on time. Now and then it waited up to an hour, so the next start read those notes again.

## 0.49.1+235

### Added

- Family tree: a person page can list every name the person has had (`names`: at birth, after a marriage or an adoption, or the same name spelled another way) and their `sex`. The Surname filter finds people by those names too, and puts Cyrillic and all common Latin spellings of one surname together.
- Family tree: cards show the birth name, birth and death years and the sex shape; adopted people stand in square brackets, couples' lines carry a ring sign. Switch these off under Filters, "On the cards". With Years on, dotted year lines cross the tree and the years stay at the edge of the screen. Print shows the same.
- Family tree: Life lines, a bar per life on a year axis whose name changes where the person's name changed, with marriages, divorces, births and adoptions. A new Layout menu holds it with the two directions and By birth year. "How are we related?" names half-brothers, step-sisters and adoptive siblings.
- Sharing with limited living people cuts the dates of their adoption and partnerships to the year.

### Changed

- Notes use the app's name: `#anthorum.ref-note(…)`, `#anthorum.task(…)` and so on. New vaults, imports and the tutorial are written this way from the start. Notes with `tylog.` keep working, also side by side in one vault, and a vault you already have keeps writing `tylog.` until you change it. Update every device to this version first: older versions cannot read the new name.
- Command line: `anthorum rename-helper <vault> --backup <folder>` changes the notes of a vault to the new name and keeps the old ones in the backup folder. Without `--backup` it only counts. `--to tylog` turns it back. Edits made on another device meanwhile are merged by sync.
- Files that Anthorum makes have its name too: `.anthorumpack`, `.anthorumshare`, `.anthorumsync` and `.anthorumreview`. The old `.tylog…` files still open. Someone with an older version needs this one to open a new changes file from a group space.
- The app's home on GitHub is now `anthorum/anthorum`. Updates, Browse extensions and the links on the website use the new address; versions before this one still find updates through the old one.

### Fixed

- Settings > Extensions > Browse: "Open" on the tutorial goes to the tutorial. Before, Settings stayed on top of it, so it looked as if nothing had happened.
- Linux: a vault that has a task with a coming reminder opens without an error. The system there can't schedule reminders, so they stay off.

## 0.49.0+234

### Added

- A page can draw a chart from a table in the vault: `csv("/assets/data/…")` in a page's Typst code now works in Preview and in Share as PDF, and follows changes in the table.
- A tutorial: ten short lessons, one of them for research with formulas, sources, a chart and a diagram, and a small made-up garden project with tasks, a board, a timeline, people, a family tree, pictures, a recording and an article. Open it with "Start with the tutorial" on the first start, or at any time in More > Vaults. It is a vault of its own, so your notes stay as they are.
- Repo map has a third view, Code: the folders, files and functions of a project as a tree or a graph, largest first, with code that nothing uses, or only tests use, highlighted and listed. Tap one to open it on GitHub at its line. Press Update once on a map you already have.
- Command line: `anthorum dead-code <folder>` lists the functions, classes and files that nothing uses, or only tests use. It works on any project in Dart, Rust or Python. The repo map keeps the list too.
- Browse extensions (Settings > Extensions) now reads the Anthorum market on GitHub, so new packs appear without an app update. A pack can be a whole vault, such as the newest tutorial: "Open" makes it a vault of its own, beside yours. Extensions for a lab, a news desk or developers are listed last.
- The Typst package has the app's name: `@preview/anthorum`, for writing notes, links and tasks outside a vault. The app and the command line read files made with it. Notes in a vault keep their `tylog.` form, and nothing in them changes.
- Disk space (Settings > Maintenance): see what fills your vault, the app's own files or, on a computer, any folder, as a tree or a graph. Trash, caches and build files are highlighted, each with the reason it can go. Nothing is deleted. The first line also says how much is free on the disk. On the command line: `anthorum disk-space <dir>`.
- UML and more diagrams from Mermaid text: class, sequence, state and use case diagrams, gantt plans, timelines, pie charts and xy charts are drawn in Preview, in the note's PDF and in `anthorum export`, each on one page when its text stays readable. All but the charts also open as a board with "Convert to board". A title in the `---` block on top is used. Activity diagrams are written as a flowchart, as Mermaid does.
- Formulas are drawn where you write: inline formulas stand in the line, display formulas get their own block, in the editor and in Read mode, light and dark. A formula that is wider than the phone gets smaller first and then scrolls sideways. A formula with a mistake shows its text.
- Mermaid diagrams in a Typst project (a thesis and its chapters) are drawn in its preview and in the Draft and Final PDF.

### Changed

- Sync reads the server's file list faster in large vaults.
- The app writes less to disk while you work: the note index is saved after a minute without changes, or every five minutes. Quitting stays quick in very large vaults: what is not saved yet is read again at the next start.
- The package that prints boards and Mermaid drawings is now called `anthorum-diagram`. A vault keeps the old folder, so a note that imports `tylog-diagram` still works.
- A Mermaid diagram that can't be drawn now says why under its text: the type is not supported yet, or which line is not clear. Before, it silently stayed text.
- Add to note > Math puts in a formula on its own line (`$ x $`).
- Board: small cards show their whole text, and their resize handle appears when the card is chosen.

### Fixed

- Settings > Maintenance > Problems, opened while Search was open: Library and Journal open at the first tap.
- "Add to today", scheduling an item for a day, a review task, the reading log and a board task's line in the Journal now work when nothing was written on that day yet. Before, they were lost.
- Devices: a screen reader reads the "New tag" field by its own name, and its tap opens the field.
- On a new Mac the first start no longer waits on "Opening your notes…" until you answer whether Anthorum may show notifications.
- Long press on a line of a screenshot's text copies it again when the screenshot fills the screen.
- Closing "Install from GitHub" (Modules) or a merge of an imported article no longer breaks the page below.
- PDF reader: saving or cancelling a comment on a passage no longer breaks the reader's screen.
- A page that cites a source is no longer listed under Problems as "A note's formatting couldn't be read".
- A formula wider than a phone's screen is made smaller in Preview. Before, both ends were cut off.
- `TODO` and a space make a task in a list line too, not only on an empty line.
- A tap on a tag shows the pages with that tag. Before, it opened the tag's code.
- Back from a page opened by a link returns to the page with the link. Before, it went to the Journal.
- Bold or italic switched on before typing shows as on in the toolbar, and no longer carries over to the next page you open.
- Graph, Timeline says what it shows when nothing was read yet, instead of "Graph is empty".
- Problems no longer lists the page that keeps an article's highlights and comments.
- Graph: a page that cites a paper is joined to that paper's page. Before, the paper's page stood alone and the citation was a second dot.
- In the editor, a full stop or colon after a citation is no longer part of it, and a figure shows its caption instead of a piece of its code.
- After a note changes, the app reads again only the templates, pictures and data files that changed too, not all of them.
- The first change after starting the app shows in lists and links sooner in large vaults: templates and data files are read together, not one by one.
- Digitisation: a collection that did not change opens without reading every scan again. The first opening on a device still reads them all.
- Sync: a file written by a bot (news channels, news items) no longer stops on "both copies changed" between two paired devices; the bot's newest version from Nextcloud settles it, also for conflicts already waiting. A conflict with a paired device no longer keeps a newer Nextcloud copy of that file out.
- Graph: a tag that only repeats what a page is, such as `person` on every person, no longer joins all those pages to one big circle in Network and Neighbourhood.
- Search shows every task that matches. Before, it kept one result per page, so a task could be hidden by the page it is written on or by another task there.
- Reading a quote that names its source shows the quoted words again, followed by the source. Before, only the source was shown.
- A page opened from a board that was itself opened with a page's Board button goes Back to that board.
- More shows Family tree and the other extensions as soon as the notes are open, also when More was opened before that.
- Deleting a screenshot also deletes its picture, unless a page or a whiteboard still shows it.
- Saving a page no longer fails when something else removes the temporary file it is written through.
- Browse extensions names today's menus: Build PDF is in a page's menu, and the Idea hub and lab lines are on the Journal.
- A new task that is still empty shows one note in Problems, "This task has no text". Before, it showed two red errors.
- Search shows the words of a table row under a result, not the table's code.
- A Note, Tip or Warning box shows its words without `*` marks while you edit the page.
- Command line: a page that cites a source no longer gives "Typst metadata query failed".
- A task that is ticked in Search or in an earlier day of the Journal shows it at once. Before, it could look open until the screen was opened again.
- Command line: `anthorum repo-map` leaves out other checkouts inside the folder, such as git work trees. With many of them it ran for minutes and counted their files too.
- Writing beside a formula no longer damages it. Before, `$a_1 + b_1$` could be saved with its indices turned into italic text, and a line of a long formula that starts with `=`, `+` or `-` became a heading or a list.
- A long page title is readable on a phone: it takes a second line, and the star is in the page's ⋮ menu. On a long page Undo shows up in the bar with your first edit; when Redo is possible too, it is in the ⋮ menu, and so is Processing meanwhile. No word of a title breaks in two.
- Linking or searching for a page or person lists the ones you have first; "Create" stands last. Enter takes the first match.
- Reading a page with a drawn figure, such as a chart, shows the figure's caption. Before, it could show a piece of its code.
- A finished or cancelled task no longer shows its date in red, also not on the Timeline.
- A page shared as PDF has the page's title as its file name.
- One of a thing reads right: "1 missing page", "1 calendar", "1 note".

## 0.48.0+233

### Added

- One list for everything in the Library: screenshots, audio, articles, notes, people and other pages, and tasks now work the same way. Each has cards and a table, one row with a view menu, search, filter chips and "Filter and group", saved views, and a small picture. The chosen view is kept per device, saved views sync. Hold a card or a row for its actions (right click on a computer).
- Digitisation: collections and their scans use the same list as the Library. Scans show as cards, a table or a board, with chips such as "To check" and "Reviewed", search, "Filter and group" and saved views; the fields of the form are columns. The table opens inside the collection, so you no longer leave the archive.
- Screenshots: a table next to the picture cards, with status, date and month as columns; sort, group and save views.
- Audio: cards and a table, grouped by month, with date, length in minutes, recording app and tags as columns.
- Search in any list also finds words written in the other alphabet.
- Command line: `anthorum facts export` copies the accepted decisions about one repository to a folder, never those tagged `private`, for agents that can't reach the vault; `anthorum facts import` brings their proposals back to Incoming.
- Events found in screenshots go to the calendar by themselves, without a notification. The Incoming of the day the screenshot was taken lists them: hold one to keep it or to remove it from the calendar, with Undo. Only what was still ahead when the screenshot was taken is added; anything less sure stays under "Tasks and dates" in Incoming. A date without a year means the next one, and the same event in two screenshots is one entry. A computer with the vault open does this.
- Command line: `anthorum --version` says which app version the tool belongs to, and the MCP server reports the same version.
- Agents and the terminal filter tasks like the boards do: `list_tasks` and the new `anthorum tasks` take words, status, parent, priority, dates, tags, people, own fields, a board and its saved views, sort, and return only the columns asked for.
- Agents and the terminal change a task in one step: the tool `update_task` and `anthorum task` set status, dates, priority, parent, people and own fields; `add_task` takes them too. The running clock is left alone unless the change asks for it.
- Website: a page with every command of the command-line tool.
- Settings, About links to the privacy policy.

### Changed

- Source view: "Add to note" is the first button in the row of signs instead of floating over it.
- In Library, tap the current list name to switch lists. The floating button now adds the kind of item you’re viewing.
- The first start is one page: "Start writing" opens today's page, "I already use Anthorum" brings your notes from another device, Nextcloud or a folder. No more questions about what a vault is for; extensions wait in Settings. A computer still lets you change where everything is saved.
- Add to note shows every choice at once: small tiles on a phone, a list with search next to the button on a large window.
- On a computer a short choice opens next to the button you pressed instead of at the bottom of the window, and no sheet is wider than 640.
- "Filter and group" and "Display": a filter is made inside the sheet, with menus for the field and the condition and chips for the values, and the list behind changes at once. Tap a filter to change it. Sort and group are menus too, with one button for the direction.
- News desk: a story now shows its source and date, the text and one row: Publish, Edit and ⋮ (Already posted, Report a mistake, Skip this story, Open page), with a line saying when Publish posts.
- Add device shows its QR code at once, with one button to scan the other device's code and "Type or paste a code" for the rest ("Copy my code" is there too).
- Whiteboard: a tapped arrow shows a small bar at the line (Start, End, Line, Label, bin) with drawn arrow ends and lines, instead of a sheet of twenty word buttons.
- Record lists such as People show one short row per record (picture, name, two facts), so about nine fit on a phone. Cards, Table and Board are chosen with the layout icon in the app bar, and a wide window keeps the list to a readable width.
- Edit tasks using board columns in a phone sheet or a wide-window dialog.
- Choose which duplicate page to keep, preview all affected files, or hide a false match.
- Command line: on a Mac or Linux computer the app now replaces a separate, older copy of `anthorum` with a link to its own, after a backup in `System/bin-replaced`, so the terminal and agents always use the version of the app.
- `anthorum --help` is in groups, with every command explained.
- The app opens on the Journal: today's page is at the top, ready to write, and the older days follow below it. Tap a day's arrow to read it there, or its title to open its page. Today is no longer a button of its own, and Search has one: the four main places are Journal, Library, Search and More. ⌘K (Ctrl+K on Windows and Linux) opens Search.
- More is short: Graph, Review, Processing and your extensions, then Vaults and Settings. The star for favorites, Linked pages (it was called Context), Share as PDF and Delete page… are now at the top of the page itself, behind the star and the ⋮ button. New page, New person or place and New document are under New in the Library.
- Library lists: one quick chip is on at a time; combine filters in "Filter and group". Sorting and grouping moved there too, and earlier sort choices start fresh.
- Tasks are grouped by when: Overdue, Today, Next 14 days, Later, No date, From journal, Done and Cancelled.
- Audio: Import and Record are under the + button.
- Sync conflicts: when a page changed in two places, one screen shows it in order with the lines only one copy has. Everything is kept unless you untick it, and "Keep both" saves the lines of both; of two different titles, dates or copies of one task, the other side's stays as a comment, so the page still opens. When one side was deleted, or the file is not text, each choice says what is lost.
- Sync conflicts: "Resolve all" lists the files it covers and offers "Review one by one" first.
- Tables: when the file changed on another device, the choices are "Keep both", "Keep editing" and "Discard my edits".
- A screenshot suggestion with a date but no time becomes an all-day event in the calendar instead of a task in the screenshot's page.

### Fixed

- Graph, News desk and Channels under More open from Search too. Back returns to Search.
- Large vaults: a board, a filter and the choice of a value no longer freeze or crash the app when a field has thousands of different values. A filter with many values has a search field.
- Large vaults: a new task shows in the list at once and stays there when you add the next one, also one made from a line on a page, Search shows its field right after a start, and going to the Library while the app still opens no longer jumps back to the Journal or says "No notes yet".
- Search finds what you just wrote at once, also in a very large vault, and says when new changes are still being read. Pages with the searched words in their name come before long journal days.
- The sheet under a Journal page carries the date of that page, not always "Today". While the app still opens, the graph shows loading instead of "Graph is empty", and the sync icon no longer says "Folder access unavailable".
- A task's date popup closes when another page opens, and no longer stands over its calendar.
- Labels in the graph's territory map and the audio quality buttons no longer break inside a word; "1 vault" instead of "1 vaults".
- A task on today's page with a later date stands under that date in the task list, not under Today.
- "Add to note", Task also works on a line of a list, such as a line made with the time button. The month over a day's title shows all seven days on a phone.
- Right after a start, going to the Library no longer says "No notes yet" or jumps back to the Journal. The family tree also opens when parents are written as plain names, and says when your notes are still loading. A person in a tree opened from a page opens their own page again, and cards show their pictures. "Add parent" on a person's page links a mother or father; it wrote "Part of" before. Search from the Library also finds articles when they are listed under Notes. A page found by its text always shows the line that matched.
- A deleted screenshot, article or page leaves its list at once, also in a very large vault. Titles on light screenshots stay readable.
- Android: Back on an opened screenshot goes back to the list instead of leaving the app.
- Library lists use the whole width of a phone, so the calendar shows Sunday completely.
- First start: Back from "On my other device" or "In Nextcloud" shows the choices again, instead of leaving you in an empty vault.
- Digitisation: in a large collection a deleted page leaves the list at once and comes back at once with Undo, which stays for 10 seconds.
- Phone: a tap into a page that other pages link to brings the cursor and the keyboard. The list of linked references took them away again.
- Undo: after a change in a table it still works when the app has read the list again. On a whiteboard it puts back only what you removed. A removed event comes back also after you switched to another vault, and a task never goes back into the wrong vault.
- Digitisation: when a page can't be deleted or put back completely, its photo is kept, and you can try again.
- A page that was changed by a sync or another app while Anthorum was in the background shows the new text when you come back. The last word typed just before you quit is saved. Leaving the app saves the page once, so a change that arrives right after stays.
- A whiteboard opened from a page asks before you leave when its last change could not be saved.
- Sync conflicts with a WebDAV server name "the server" instead of Nextcloud.
- Sync conflicts: when the other copy changes while you choose, the app asks you to look again instead of saving over it.
- Android: "Move to app storage" keeps the paired devices of the vault.
- Saving a task on a board no longer waits for the vault to be read. Two changes in a table always go to the row you changed. An event with a badly written date no longer breaks the Journal.
- Linked pages: tapping a link closes the list, so you see the page. "Add parent" keeps a name written next to a link. Changing links, lists or pictures in a page's details keeps what was added a moment before, also in a very large vault.
- Android: when the system stops the app in the middle of a save, the vault opens at the next start, and a note caught in that moment comes back before a sync can take it for deleted. The sync keeps its memory too, so deleted pages don't come back.
- Sync with a WebDAV server whose address has no folder no longer stops with an error.
- When another program changes the page you are typing on, both texts are kept and shown as a conflict. A sync leaves that conflict alone until you decide. When the page is changed again before that, the conflict keeps both changes. The conflict button shows at once, not only after the running sync.
- An invite for live updates and an Add device code can be open at the same time.
- Messages with a button, such as "Queued", go away by themselves. The Journal's title is never cut. The box of a task on a page is easier to hit.
- Sync: WebDAV is called WebDAV when you connect it.
- Phone: what you typed just before leaving the app is kept, also when you close it at once while a big sync runs. The next start puts it into the page. Digitisation opens without waiting for the sync.
- The Library starts without the filters of the vault you came from. "+ add" at Parents offers people, and a new one shows its name at once. Back from a page opened in the family tree returns to the tree, and Family tree is in More right after the start.
- The bar of a running timer no longer covers a button. The number of today's tasks is right at once in a very large vault, and a large collection of scans opens faster.
- A whiteboard that can't be saved can be left after a question. The question before deleting a screenshot says that its picture file stays in the vault folder.
- Lists: a changed record is saved as soon as the app goes out of view, not only when its sheet closes.
- Tables: a longer tag is no longer cut next to a short one while there is room.
- Large vaults: the list of all files is kept in small blocks instead of one very large one, and the server's file list is handed over as text. The Mac app crashed several times in December because parts of that list got damaged in memory. A test copy with this change ran 8.5 hours without a crash; without it, the copy crashed after 2 h 47 min.
- Today's agenda shows events kept as notes, such as those from screenshots. It listed only events from calendar feeds; the calendar itself showed both.
- Family tree: opening it from a person's page opens the saved tree again instead of saving a new copy each time. When the family has changed, the tree is drawn again in place; a tree you rearranged stays as it is and the new drawing is saved next to it. Copies saved earlier are not removed, and the one changed last opens.
- Boards: the search field for choosing a task's parent says "Filter tasks".
- Agent memory: asked about a repository, `recall` also returns accepted decisions that cite only notes; before it left them out. Among equal matches, whole words count before parts of words.

## 0.47.0+232

### Added

- Repo maps follow their repository: on a computer with the Developer extension on and GitHub signed in, a saved map is checked at most every 6 hours and updated when the default branch has a new commit. A repository is never mapped for the first time this way. The map page says how old the map is, such as "Updated 3 days ago".
- Boards: "Filter and group" in Kanban and Gantt. Find tasks by words, filter by status, parent, priority, dates, tags or people, sort them, and group them, for example under their goal. The filter holds in both views and is kept per board on this device; each active filter is a chip with its own remove button.
- Boards: levels in Gantt, to any depth (milestone, phase, wave, task). Parents fold, run from the first start to the last end below them unless they have dates of their own, and show how much is done, such as 3/8. A red line shows a task that ends after its parent. Moving a parent moves its open tasks, with one Undo. A Kanban card names its parent, and an opened task has a Parent field.
- Boards: a Table view, one row per task with levels that fold. Tap a cell to change status, priority, dates or parent; tap the name to open the task. The filter and the open parents are shared with the other views. On a phone the views are in one menu button.
- Boards: saved views. "Save as view" in Filter and group keeps the filter, sorting, group, search and view (Kanban, Gantt or table) under a name; one tap opens it again. Saved views sync with the board.
- Boards: your own columns. The + after the last column of the table adds a field (text, number, date, checkbox or choice). It can be filled in from the table or the opened task, and filtered, sorted and grouped like the others. Hold its name to remove it; the values stay in the tasks.
- Boards: pictures on tasks, such as a person's face or screenshots of a problem. "Add picture" in the opened task takes them from the gallery or a file. The first one shows on the Kanban card, and the table gets a Pictures column once a task has one. Tap to see them full screen, zoom or remove them (with Undo). They are kept in the vault under `assets/boards/` and sync with it.
- Family tree: people's pictures. A person's card shows their face beside the name. Add or change it from the menu of the person's page, or hold their card in the tree. A picture already on the page is used by itself; tap the round picture on the page to see it full screen. Pictures go along when pages are shared.
- Family tree: a table of its people. The table button in the tree lists everyone with birth and death year, generation, side, surname, decade, parents and partners. Search, filter, sort, group and save views as in other tables; chips show who has no birth year or no parents. Going back to the tree keeps the slice: the others fade, and a chip such as "12 people" shows everyone again.
- Choosing "is any of" in a filter takes several values at once, in tables too.

### Fixed

- Boards: a Kanban card with a picture and a running timer shows the timer under its text, so the text is no longer squeezed to a few letters per line on a phone.
- Family tree: the people table and the surname chips find each person's surname whether the name is written surname first or last (a name written first name first was listed under its first name): a surname ending counts first (a mother and daughter can share a first name), then the word shared with a parent or child, then the one shared most in the tree; possessives such as "Anna's" are not taken as surnames.
- Boards: a task added in one view is there after switching to another view before the note index has caught up.
- Family tree: the line from a couple to their only child is straight; for a person with two partners it had a small step. The line also starts below the marriage years instead of running through them, on screen and in print. Trees saved earlier are drawn this way too.

## 0.46.1+230

### Fixed

- Sync: a pass that changed nothing no longer rewrites the sync record (10 MB on a vault of 28,000 files), and a saved record is kept in memory instead of being read back; Nextcloud and paired devices each keep their own copy. The Mac app was reading this record when it crashed on 22 Dec; the cause of that crash is still open (SR.3).
- Mac: on a new install, the first start no longer moves the saved passwords file (`secrets.json`) out of the machine folder; the Nextcloud login was lost and the file ended up in the Anthorum folder.
- Large vaults: the app no longer keeps a processor core busy while notes arrive from sync, a paired device or another program. Index passes for such changes now rest four times as long as the last pass took (at most 2 minutes), so new notes can show up to 2 minutes later in lists on a very large vault; your own edits are indexed at once, and small vaults behave as before. One pass is also shorter: it no longer compares every note with every problem.
- Sync: the app's own files in `_system/` (settings, reading lists, status reports, decision logs, favorites, saved searches) no longer stop on "both copies changed". Settings merge key by key, logs keep the rows of both copies, a status report keeps the newer one. Conflicts already waiting on these files are settled on the next full sync. Notes and templates still ask.
- Sync: two devices signed in to the same Nextcloud no longer keep rewriting each other's device name in the shared `_system/settings/nextcloud.json`.

## 0.46.0+229

### Added

- The graph screen (Neighbourhood, Network and the Scope filter) draws links, citation and repository hubs from the notes' claims, the same data `anthorum graph claims` and `explore` read; links to a missing page or to several notes are never drawn as edges (graph format GF.3b).
- The indexer makes the notes' link claims and keeps them per note, so a save resolves only the notes it changed; backlinks lists and the graph read them without resolving the vault on the UI thread (graph format GF.3c).
- A note copied with another note's id (a Finder copy, a sync keep-both copy, an import) gets its own id at the next index and shows in Incoming; the note that had the id first keeps it. Notes that still share an id are listed by `anthorum vault-health` (GF.3c).
- Repo claim files name the map commit and rules they were made from; links to repository files read them while they match the saved map (GF.3c).
- Agent memory decisions have a valid time (`valid_from`, `valid_until`; `anthorum facts add --from/--until`), `anthorum facts supersede <old> --by <new>` links the successor and ends the old one today, and `recall` answers as of a day (`--as-of`, MCP `as_of`); ended decisions are one line, not memory. MCP `remember` (and `anthorum facts propose`) is back as a proposal only: it shows in Incoming and is not memory until accepted; it needs a source and citations that resolve, and refuses duplicates and more than 20 waiting (graph format GF.4b, ADR 0009).
- `explore` shows a caller at the line of its call, not at the start of the declaration that holds it (GF.7).
- `recall` (CLI and MCP) returns decisions that share at least one content word with the query, most matching words first and ties newest first; it used to require every word, so a natural question with one word the decision lacks returned nothing (memory pilot stage 3).
- `explore` knows top-level constants and variables, functions that return records, and where a type is used (`uses type` / `type used by`); when no name matches it lists up to 5 word matches, and from the CLI and MCP its first line says whether the map is stale against the checkout on disk (GF.7b).
- `tool/explore.sh <name>` answers code questions from any checkout with only the Dart SDK: it maps the files on disk into the git-ignored `.anthorum-explore/` and rebuilds when HEAD or tracked files change. Agents use it instead of graphify, which left AGENTS.md and the session-end step.
- Graph exports: the graph screen's Views menu has Export as Mermaid and Export as GraphML for the notes on screen; `anthorum graph export` and MCP `explore` with `format` write the same (extracted solid, inferred dashed, unsure claims only when asked) (graph format GF.6).
- Problems: a link that fits several notes has Pick, which lists the notes and writes the chosen id into the link, with Undo; model claims that are held or unsure are listed with who made them and the quote. Incoming decision tiles show the proposal's source and when it holds (GF.6).
- `explore` (CLI `anthorum explore`, MCP tool): a note, repository, file or function with what it connects to, grouped by relation (calls, called by, imports, links, ...), with a marker on everything guessed and the accepted decisions citing it, in a token budget; ids inside one repository are printed without `owner/name:` and outside imports in one line. The MCP server keeps what it read between calls until something changes: a repeated call takes a few milliseconds instead of about 0.1 s (graph format GF.4a, MCP.7).
- `anthorum graph claims <vault>`: lists the vault's graph claims, the notes' own links, accepted mentions, entity fields, citations and repositories read as claims from the index (never written), together with the claim files (graph format GF.3a).
- Repo map writes graph claims: saving a map (app "Update", `anthorum repo-map --out` into a vault's `_system/derived/repo-map@1/`) writes `declares`, `imports` and `part_of` claims, one file per repository area, only the files that changed. The claim folder `_system/derived/graph@1/` does not sync; each device rebuilds it (graph format GF.2a).
- Repo map call edges for Dart: the map records which top-level declarations call which, and writes them as `calls` claims (`extracted` within a library, `inferred` through one import, `ambiguous` with the candidates). Measured against the Dart analyzer on this repository: precision 99.9%, recall 96.0%. Maps from older rules rebuild on Update (graph format GF.2b).
- `anthorum repo-map` and the MCP `repo_map` tool start with a freshness line: which commit and date the map shows. Saved maps carry their date (`at`).
- `anthorum graph check <vault>`: checks the graph claim files (`_system/derived/graph@1/`, `_system/graph/model/`) for format, schema and evidence problems (graph format GF.1).

### Changed

- Search and Library: List/Tree is one button instead of two. Its icon shows the current view and each tap switches to the other, so the search field and the filters get the space.
- Mac menu bar: the Anthorum icon is a plain white (or black) mark like the other menu bar icons, instead of the coloured app tile.
- Android: sync and reminder notifications show the Anthorum mark in the status bar (sync showed a generic upload arrow, reminders a blank shape).

### Fixed

- Adding a vault's old folder again after "Move to app storage" no longer gives both entries one id: the list no longer shows both as selected, and disconnecting one no longer removes the other (with its Nextcloud password). Lists saved by older builds are repaired on start.
- On an extension's page, tapping the On/Off row turns the extension on or off, not only the switch.

## 0.45.2+228

### Fixed

- App icon and website logo: the head sits exactly at the centre again, so the three limbs turn around the middle of the icon (the head was 6% low).

- Library calendar: day targets remain at least 48 dp at larger text sizes.

- Diagnostics: shared logs redact the current user's home directory.

- Scans, tables and reading view: the floating button no longer covers the last row.

- Library: deleting an article or screenshot asks with the shared removal dialog (`Delete <title>?`).

## 0.45.1+227

### Changed

- Releases: each release has `Anthorum-macos-symbols.zip` (Dart symbols and dSYMs of the same build), so a Mac crash report can be read ([docs/crash-symbols.md](docs/crash-symbols.md)). The app itself is unchanged.
- Devices: an offline device reads "Not reachable since 09:14" (its last sync with this device; day and month when older) instead of "Offline", and each device card starts with the first 6 characters of its ID, so a re-installed device with the same name can be told apart.
- Devices: removing a device tells it, when it is reachable, and it drops this device too ("MacBook Air removed this device."), instead of listing it as offline forever. An offline device keeps it until it is removed there.
- Sync: AI enrichment results are kept in one file per note folder (`_system/enrich/by-folder/<folder>/mentions.json`; a journal month is one file instead of 30), so a first sync moves a few hundred files instead of about ten thousand. Desktops and the enrichment worker move the old per-note files into these bundles; the old files are still read until then.
- Devices: an iPhone or iPad pairs under its own device name (iOS 15 and older) or its kind ("iPhone", "iPad"; iOS 16+ hides the name from apps) instead of "iPhone or iPad". Devices paired before keep the old name until renamed or paired again.

### Fixed

- Sync: signing in to Nextcloud again (same server and folder) no longer re-fetches the whole vault. The safe merge keeps what the last sync proved unchanged on both sides and compares only the rest. A first safe merge of a copy compares files by the server's checksum instead of downloading the vault as one archive; only files that differ are fetched.
- Sync: a record an agent keeps (News desk items and channels, any MCP `upsert_record` record with an `owner`) that changed on both sides now takes the Nextcloud copy without asking. The agent's new versions only arrive through Nextcloud, so a copy that came another way (a paired device that had stopped syncing) is the older one; this was 117 of the 120 conflicts of a phone's first sync. A record whose owner differs between the copies still asks. Conflicts already listed: Resolve all > Keep Nextcloud's version.
- Android: the app asks for notifications when a vault syncs (Nextcloud or paired devices). Without them Android hid the sync's progress, so a long first sync showed nothing in the notification shade.

## 0.45.0+226

### Added

- Boards: a Gantt view next to Kanban and Whiteboard. Each task is a bar from its start (`scheduled`) to its due date, grouped by column, with a today line, a Late filter and Week / Month / Quarter zoom. Drag a bar to move it, drag an end to stretch it (long-press on phones); tasks that wait for it are pushed along, and Undo puts every date back. A task with only a due date is a diamond; tasks without dates wait in a tray at the bottom and get dates when dragged onto a day.
- Sync: a vault remembers which Nextcloud server it syncs with (`_system/settings/nextcloud.json`: server, user, folder, which device; never the password). A phone that got the vault from a paired computer shows "Nextcloud on <server>" and the device its edits reach it through, instead of "Nextcloud not configured"; tapping it opens sign-in with the server filled in, so the phone also syncs when the computer is off.

### Changed

- Project board with a GitHub repository: moving a card now moves the issue on GitHub too (Done closes it, Doing reopens it with the `doing` label, Todo reopens it without). Before, the app only said to do it on GitHub. State and labels change in one request; the board re-reads the issue and keeps GitHub's version if it changed meanwhile.

### Fixed

- Mac: Nextcloud stopped syncing after every restart, and paired devices saw the Mac as a new, unknown device. The ad-hoc signed Mac app may not write to the macOS keychain, so the Nextcloud password and the device key were never kept. Saved passwords the keychain refuses now go to an owner-only file on this computer (`secrets.json` in the machine folder, never in the Anthorum folder). After updating, sign in to Nextcloud once more and pair the Mac with your devices again.
- Send to GitHub: the check for an issue already sent from another device or vault works again (GitHub now rejects issue searches without `is:issue`, so a re-send made a duplicate).
- Repo map: an empty repository says it has no commits yet instead of "GitHub HTTP 409".

## 0.44.1+225

### Fixed

- Sync: one file that fails no longer stops the rest of the run; it is retried next time, and only sign-in, a full server or many failures stop a run (a first P2P sync of 33,612 files stopped after 13,059, before notes/).
- Mac/desktop: the app could quit after a sync on a large vault (three crashes on 2026-12-18, a 33k-file vault). The vault listing now crosses to the background worker as one string instead of ~40k objects, which corrupted the worker's memory.
- Resolve sync conflict: a Keep both choice fills Final version with this device's lines followed by the other copy's new ones, to edit and save (before, one side had to be picked first).
- Sync: app-written state (`_system/clusters`, `_system/workers`, `_system/enrich`) merges like settings instead of showing "Both copies changed" (the phone showed 3 such conflicts after a vault move).

### Changed

- Paired devices: a phone shows its own name (the one set in Settings > About phone, else its model) instead of "Android device". Devices paired before keep their old name until you rename them in Settings > Devices.

## 0.44.0+224

### Added

- Settings > Devices is a sync dashboard: an activity card (what syncs now, progress, failures, devices online), device and vault cards (a list on phones, two card grids side by side on wide screens), and a page per device (Sync now, Give a vault, Rename, Pause, Remove, tags) and per vault (its devices, Add device, Pause). Pairing is the + (Add device) button; the pairing page no longer lists devices.

- New vault: an Archive purpose switches on Digitisation alone (scanning paper into collections), without the lab's loans.
- Digitisation: the Scan screen has a Zoom button (1×, 2×, 3×, as far as the camera goes; the title shows the level). On phones with a telephoto lens, such as the Nothing Phone (3), the phone switches to that lens at its optical level, so you can hold the phone higher, out of its own shadow, and still get a sharp page.
- Digitisation: a page on a clipboard or a darker board is found as the page, not the board, and the band under the clip is left out (it was saved as a grey strip).
- Digitisation: auto capture no longer stalls on forms that share one print (loan forms): a hand over the page for about a second, or the sheet moved away, counts as the next sheet. Putting the same sheet back after covering it can take it twice; Skip > Duplicate in review.
- Digitisation: hands-free scanning for a phone on a stand. The capture button at the top now picks By hand, Auto capture, or Hands-free (3 s or 5 s): the page is taken when it holds still, the check screen counts down and saves it by itself while you change the sheet; touch the screen to stop the countdown and adjust. The camera rests while a page is checked and looks for pages 4 times a second instead of 7, so the phone warms up less.
- Digitisation: a collection can be any paper form with its own fields. Scan the empty form first; the PC reader drafts the form's fields from it (`form-ocr scan-fields`), then reads every filled form with them. Review shows one input per field (a list field takes one item per line), and each field is a property of the scan's note. The new Table button opens the collection as a table: one row per form, a column per field, with sort, filter and group.
- Devices: a pairing code now names the vault it adds a device to ("Adds a device to …" under the code). Scanning or pasting it asks first: "Join Family tree?" names both vaults and their note counts, and warns when this device's vault already has notes under another name, so a phone no longer joins the wrong vault by surprise. Both devices need this version for the question; older codes still pair without it.

### Changed

- Computers: the command-line tool (`anthorum`: MCP server, `anthorum show`, maintenance) now comes with the app. On every start the app keeps a copy at its own version in Anthorum › System › bin, so a copy of the Anthorum folder carries it, and makes `anthorum` a terminal command: on macOS and Linux a link in `~/.local/bin` (a file you put there yourself is left alone), on Windows your user Path (open a new terminal). No separate download needed.
- Computers: notes show page 1 as their file icon in Finder, Explorer and Linux file managers (Thunar, Nautilus, Nemo), and Explorer's preview pane (Alt+P) shows the note. Mac Quick Look previews now find the vault again, so notes that include other notes preview correctly.

### Fixed

- Sync: vault settings files (`_system/settings/*.json`: extensions, AI, calendars, kinds and the rest) no longer stop on "both copies changed". They merge key by key: a setting changed on one device keeps that change, a removed one stays removed, list items added on either side stay, and a value both devices changed differently keeps this device's choice. An extension on in either copy stays on, so two vaults made apart and then paired sync their extension choices.
- Devices: closing and quickly reopening Pair a device, or switching vaults, could leave P2P saying "P2P node is not running": a late stop of the previous vault switched off the node the new page had just started, so showing a code failed and the other device could not connect. Starts and stops of P2P now run one at a time.
- Devices: a device can now be removed from Settings › Devices, where you see it, not only from the pairing page. Open the device and choose Remove device; it stops syncing every vault it got. The pairing page now names the vault the device will join, so a device is no longer paired with the wrong vault by mistake.
- Computers: on a wide window the note keeps a comfortable reading width instead of running across the whole screen. Ctrl+B, Ctrl+I and Ctrl+U (⌘ on a Mac) make text bold, italic and underlined, and the toolbar tooltips name these shortcuts. Right-click the highlight button for colours.
- Computers: sheets such as Choose note now have a Close button, since a mouse can't drag them down. Escape and clicking outside still close them too.
- Editor: an edit that can't be applied now says so in plain words and leaves the note as it was. The technical detail goes to the app log, so the cause can be traced.
- Computers: the first start after updating asked "What is this vault for?" about your existing vault, and closing the question switched every extension off (Journal only), on all your synced devices too. Only a vault with no notes and no saved extension choices asks now. If you already closed it, turn your extensions back on in Settings › Extensions, or choose Everything.

## 0.43.2+223

0.43.1 was not published; its fix is in this release.

### Fixed

- Computers: the first start of 0.43.0 opened its database in Documents › Anthorum › System before you chose where the Anthorum folder goes. The old database (search index and saved revisions) then stayed behind, the app started with an empty one, and if it was closed before the choice the next start no longer asked. Now nothing is written before the choice. On a computer where 0.43.0 already made that early database, the next start puts it aside as `tylog-early-<time>.db` (never deleted) and moves the old one in, and a `System` folder that holds only that early database (and its screenshot log) still asks where the folder goes.
- Android: after updating from TyLog or an Anthorum build before 0.43.0, a vault in a phone folder asked for folder access again. Start-up looked for the new `.anthorum` settings before it had moved the old `.tylog` folder, and took the missing file for lost access. It now moves the folder first. If you already saw the request, choosing the same folder again fixes it, and your notes aren't touched.

## 0.43.0+221

Coming from TyLog or Anthorum 0.42.0? Installed TyLog copies do not update by themselves: follow **Moving from TyLog** under 0.42.0 once. On Android, 0.42.0 said "P2P is not included in this build"; this release fixes that, so pair devices again after installing.

### Changed

- Settings > Extensions lists the extensions and packs only. Each row opens that extension's own page with its switch, its settings and its short commands: OpenLabTwin's sign-in, News desk's **Publish posts at once** and bot vaults, Developer's GitHub sign-in, repos and folders. Nothing of one extension sits at the bottom of the shared list any more, and Settings search finds OpenLabTwin, News desk and Developer only while they are on.
- Code names follow the new name: packages `anthorum_core`, `anthorum_engine`, `anthorum_audio`, `anthorum_scan` and `anthorum_import_core`, and the MCP server and language server now call themselves `anthorum`. If you set them by hand, rename `TYLOG_*` environment variables to `ANTHORUM_*` (the old names are not read) and the editor commands `tylog.today`, `tylog.newNote`, `tylog.heal`, `tylog.export` and `tylog.preview` to `anthorum.*`. Notes keep `tylog.*`, and the vault format does not change.
- Plainer words: the capture button is "Add a line with the time", the editor mode menu "Read or edit", a vault with no backup "Only on this device", the More group "This page", and on boards "Add a frame" and "Draw a line between cards".
- Phones: on a family tree or whiteboard only Add and More stay in the top bar (Add a frame, Draw a line between cards and Print are in More), so the title shows. On a person's page "+ add" is More > Add parent.
- Task rows show only the fields that have a value; one "more" button sets due date, scheduled, priority or repeat. Library > Tasks puts the project filter at the end of the filter row instead of on a row of its own.
- Search: Save and the List/Tree switch sit beside the search field; the row under it holds only filters.
- Library: on a phone the List/Tree switch scrolls with the filters instead of covering the last one, and rows of tabs or filters fade at the edge while there is more to scroll.

### Added

- One Anthorum folder on a computer: the first start asks where it goes (Documents › Anthorum by default, another folder, or an existing vault). Settings, the vault list, database, backups and logs live in its `System` folder and the first vault in `Vault`, so copying the folder is a full backup. Nothing goes in AppData, Roaming, Application Support or loose in the home folder any more; the app moves what earlier versions kept there (including old `~/.tylog` files) on its first start, and `anthorum clean-legacy` lists anything left. A vault's hidden `.tylog` folder becomes `.anthorum` the first time each device opens it. Notes are never touched. See [docs/app-folders.md](docs/app-folders.md).
- Lock and backup (Settings › Devices and backup, computers): an Anthorum password locks saved passwords (sync, GitHub, AI keys) inside the Anthorum folder, so a copied folder brings them along and asks the password once per computer. Make encrypted backup writes one password-locked file of the whole folder (standard age format); Restore unpacks it into a new folder and can switch to it. See [docs/app-folders.md](docs/app-folders.md#passwords-and-encrypted-backup).
- A line that ends with a deadline in words, such as "Essay on Bauhaus due tomorrow" or "Pay rent by Friday", offers Make task; the task gets that date.

### Fixed

- Android: peer-to-peer sync works again. In 0.42.0 Settings > Devices said "P2P is not included in this build", because the native library still exported its start-up hook under TyLog's old app ID, so Anthorum could not find it after the rename. A test now checks that every native hook matches the Android class that calls it.
- At large text sizes a task, table or other block inside a page drew its text larger than the text around it.
- A capture tap right after the app starts no longer does nothing: it waits for Today to open.

## 0.42.0+219

### Moving from TyLog

TyLog is now **Anthorum**: a new name, a new app ID (`org.anthorum.app`) and the `anthorum` command instead of `tylog`. Your notes and vault format do not change. Installed TyLog copies do not update to this release by themselves, so install Anthorum by hand once on each device:

1. **Phones (Android):** Anthorum installs beside TyLog as a separate app. Sync in TyLog first, then install `anthorum-android.apk`, open the same vault folder in Anthorum and sign in to Nextcloud again (pair your other devices again if Settings > Devices does not list them). Keep TyLog until you have checked your notes in Anthorum, then remove it. A vault kept inside TyLog's own app storage stays there: move it to a shared folder first.
2. **macOS, Windows and Linux:** in TyLog, turn off Settings > General > Start at login and quit it from the menu bar or tray. On its first start Anthorum takes over TyLog's local data (settings, devices, search index); it never deletes data and does nothing if Anthorum already has data. Then remove TyLog.
3. **CLI and editors:** download `anthorum-cli-*` (it ships `anthorum` and `anthorum-engine`) and use `anthorum` where you used `tylog`, for example `anthorum lsp` in your editor's settings. `make install-indexer` keeps `~/.local/bin/tylog` as a link, so installed jobs and MCP setups keep working.
4. **iPadOS 15:** install `Anthorum-ios15-unsigned.ipa`; it sits beside the older TyLog 15.

### Added

- AI setups as packs: Settings > AI > Share as setup saves your AI servers (by address) and task routing as a pack, with no keys, logins or passwords (a pack holding one is refused). Installing it merges into the vault's AI settings and removing it restores what it replaced; `anthorum ai-pack` does the same from the shell (docs/plans/2026-12-15-ai-setup-packs.md).
- Sharing: a share can let its recipients send screenshots to be read on the owner's AI machine (Read their screenshots, off by default). The recipient taps Send screenshots, or on Android turns on Send new screenshots, and the notes come back with the next update check (`tool/drop_worker.py` on the AI machine).
- Graph: Filters > Scope narrows the map to one Document or one shared space, plus every note one link away, so a thesis graph also shows the papers its chapters cite. Saved views keep the scope.
- Phones: Battery mode (Settings > General) makes the app's checks lighter while the power saver is on or the battery is at 20% or less and unplugged (Automatic), or Always, or Never. Saved notes are read from their text without a Typst compile and compiled once battery mode ends, the split preview waits 2 seconds after typing instead of 0.4, and semantic search catches up later.
- Agents: the `anthorum` agent skill (`skills/anthorum/SKILL.md`, shipped in the CLI downloads) lets an agent log work, recall decisions and read notes through the shell with `anthorum call <vault> <tool> '<json>'`, a new command that runs one MCP tool. Until it is used, the skill costs an agent about 60 tokens instead of the MCP server's 1,600 (docs/mcp.md).
- Editors and CLI: Typst packages work offline. `anthorum lsp` and `anthorum preview` find `@preview`/`@local` imports in the vault's `_system/packages` first (where the app keeps them, so they travel with the vault), then in local package folders, and only then download them; `--offline` never downloads and says which package is missing (docs/editors.md).

### Changed

- Settings > Devices is now a sync overview, like Syncthing's: every vault with the devices it syncs or shares with (or "Only on this device"), and every paired device with its state (synced, changes waiting, last try failed), the vaults it gets and the ones it does not. Devices take tags such as "family", and the tag row filters the overview. Pair a device opens the open vault's pairing page as before.
- MCP server: speaks MCP 2026-07-28 (stateless: `server/discover`, the version and client capabilities in every request's `_meta`) and still answers clients that open with `initialize` (2024-11-05 to 2025-11-25). The work-log and memory instructions moved to the `server/discover` reply, kept in `initialize` for older clients, and are 40% shorter.
- MCP server: long results come in pages. `search`, `list_tasks`, `backlinks` and `incoming_list` return 25 items a page (`limit` up to 100), `get_note` and `health_report` 8,000 characters a page; a last line gives the cursor for the next page. Tasks leave out empty fields and `list_tasks` takes `status`. On a 300-note test vault `list_tasks` went from about 43,000 tokens to 700, `backlinks` from 6,600 to 570, a long note from 8,700 to 2,000 (`tool/mcp_tokens.dart`).

### Fixed

- Vaults: Disconnect now deletes the vault's search index from this device (it held page ids and text); the files stay and the index is rebuilt if the vault is added again.
- Search: a Library tab with no hits says where the hits are ("1 in Articles · 2 in Tasks") and Show all opens them.
- Library > Boards no longer lists a family tree as an empty board named after the person; the tree stays under the person's Family tree.
- Phones: a long press in Edit mode selects text without opening the keyboard, so the page no longer jumps away from the selection. A tap in the text opens the keyboard to type.
- Today: every long note link in a timeline stays on its time's line and wraps there; before, only the first one did and the others dropped below the time.
- Android: web links in notes open in the browser again instead of "Couldn't open https://…" (Android 11 package visibility).

## 0.41.0+218

### Added

- Digitisation: the collection shows how many scans wait, are read, reviewed or skipped, plus the reader's accuracy; Check next walks through the scans to check. Fields you change are marked Corrected and counted. On a wide window the page sits on the left at full height and the fields on the right, like screenshots, and the page zooms with the mouse wheel, pinch or a double click. A button stacks the page above the text, the divider drags, and each device remembers both (screenshots too). Previous and Next (Alt+Left/Right) move between scans without marking them. The page has a Fit menu (page, width, height, 100%, crop to text, center), Rotate, Pin (the next scan keeps the zoom, crop and turn) and a small navigator while zoomed; each scan shows its photo's time.
- Editors: `tylog lsp` commands `tylog.today`, `tylog.newNote`, `tylog.heal` (all sure fixes in a file at once) and `tylog.export` (PDF), with the app's command names (docs/editors.md).
- `tylog lsp --syntax-only` for weak machines (no Typst engine, vault features only); the engine reads fonts from `--font-path`, the vault's `_system/fonts`, and can leave system fonts out (`--no-system-fonts`) for the same output everywhere.
- Editors: dead links offer quick fixes from TyLog's self-healing (the same fixes as `tylog heal`): fix the letter case, point to the renamed note, create the missing note, and more.
- Live preview: `tylog preview <file.typ>` shows a Typst file in the browser and redraws it as files change; click a word on a page to get its place in the source. From an editor, the `tylog.preview` command previews what you type and a click moves the editor to that place (docs/editors.md).
- CLI: `tylog lsp`, a language server for TyLog vaults for Helix, Neovim and Emacs: go to the linked note, backlinks as references, hover preview, dead-link warnings as you type, `[[` link completion, heading outline, find a note by title (docs/editors.md).
- `tylog-engine`, TyLog's own Typst engine (Rust, official Typst 0.15 crates): with it, `tylog lsp` also shows Typst compile errors as you type and offers completion, hover docs and go to definition for Typst code, in any `.typ` file. The CLI downloads ship it next to `tylog`.
- Give a vault to a tag: pick a tag in Settings > Devices, then Give a vault. Every device with that tag that is already paired in some vault gets an offer through that pairing, with no new code; it shows under "Offered to this device" there, and Accept adds the vault in app storage and syncs it.
- Sync status for people: on Android, P2P syncs (open or closed vault) show the sync notification with the vault and a progress bar ("Archive · Syncing 40/113") once files move, and a one-time "Keep TyLog syncing" prompt opens the battery settings, with the App launch steps on Huawei and Honor. On computers, a system notification says when changes arrived in a vault (at most one per vault every 10 minutes) or a sync failed. The notification no longer says "Nextcloud" for every sync.
- P2P works on a router with no internet: the pairing code carries the device's local addresses, paired devices find each other by mDNS (Android now keeps multicast open for this while P2P runs), and Settings > Devices shows how each device was reached: "on this network", "direct" over the internet, or "via relay".
- P2P: vaults that are not open keep syncing with their paired devices while TyLog runs (every 2 minutes on a computer, 5 on a phone or tablet). One P2P node now serves every vault and hands each device's requests to the vault its pairing belongs to.
- Boards and family trees: Print now asks for a layout: one page on A4, one page on A3, one page at full size (a poster that a print dialog scales to any paper), or the readable A4 pages as before.
- News desk: Edit corrects a draft's text, then Save keeps it waiting or Save and publish sends it on. A skipped or Error draft has Reopen and Edit, so good news with a mistake is no longer lost. The bot remembers corrected names and fixes them in its other drafts.
- macOS, Windows and Linux: Print saves the PDF with a save dialog, then offers Share (AirDrop, Mail, Messages, and Telegram when its share extension is on) on macOS and Windows. Phones keep the share sheet.
- iPadOS 15: releases include `TyLog-ios15-unsigned.ipa` for iPads that stop at iPadOS 15 (iPad mini 4, iPad Air 2). It is built with Xcode 16.4, installs next to an older TyLog as "TyLog 15", and the release fails if any part of it needs a newer iOS (docs/ios-legacy.md).
- Digitisation: a Flashlight button on the scanner turns the phone's torch on for dim rooms (it says so when the camera has none).

### Changed

- Digitisation: the black and white page is made in the background in about a second instead of minutes, and the next scan's is ready before you get to it.
- One list of problem names for the app, the CLI and the editor: the health report names every problem in plain words, and `tylog lsp` reports dead links with the same `broken-link` code as the Problems screen.
- Digitisation: the scanner takes photos at 2160p instead of 1080p, so handwriting stays readable on the flat page.
- Digitisation: the scanner finds a white page on a white desk. Detection follows the page's edges and its slight colour difference from the desk instead of the brightest region, runs off the screen's thread (the preview no longer stutters), takes the page after about half a second held still, and does not take the same sheet again after a save (it waits for a sheet with different content, compared on a tiny copy of the page). Save returns to the camera at once: the photo is decoded once by the phone, and the flat page is made in the background while you take the next one.
- Digitisation: the scanner also finds a page whose edge is only a faint shadow on a white desk (it compares the strips on both sides of each edge), and the photo check keeps the outline the live view found when its own search does a worse job, so the bottom of the page is no longer cut off. One jumpy frame no longer counts as a new sheet: the same sheet is not taken again.
- Windows and Linux: TyLog keeps running in the background like on macOS. Closing the window hides it to the tray (Windows notification area; Linux trays such as Xfce's status tray), so sync, the vault watcher and AI processing go on; click the icon to bring the window back, or right-click it for Open TyLog and Quit TyLog. On Linux desktops with no tray (GNOME, Wayland), closing still quits. Linux now runs one copy per session: a second start brings the running window forward.
- Windows: after a crash TyLog starts again by itself, in the tray if it was there, so sync goes on. A quit from the tray stays a quit, and a crash within the first minute does not restart it.
- macOS: the menu bar icon is the TyLog app icon instead of the generic book.
- macOS, Windows and Linux: Settings > General > **Start at login** starts TyLog at login hidden in the tray or menu bar, so sync and AI processing run without opening it (macOS login agent, Windows Run key, Linux XDG autostart).
- A new vault shows only the core: Today, Journal, Library (Notes, Screenshots, Tasks, Calendar, Audio, Boards) and More. Seven extensions switch on in Settings > Extensions: OpenLabTwin, Digitisation, News desk, Family tree, Research, AI helpers and Developer. Their menus, tabs, Today blocks and commands stay hidden while they are off; search still covers every note. An existing vault turns on, once, the extensions its notes already use (decision 0057, docs/plans/2026-12-15-core-extensions-plan.md).
- News desk opens on To decide and Channels on To review, whose chip is scrolled into view. Opening a draft shows its text above the decision buttons, so you no longer need Open page to read it.
- A family tree too big to read on the screen opens on its own person (three generations up, two down) at a readable size. The × on the person's chip shows the whole tree. A tree you left at a readable zoom opens where you left it.
- Records a bot keeps have no New button and no automatic "No ..." chips, and their databases are titled News items and Channels.
- Settings > Extensions shows one Installed list: the seven extensions as switches, then every installed pack. A pack can name the extensions it needs (`requires.builtin`, for example a family-tree share needs Family tree): installing it switches them on, and removing the last pack that needs one switches it off again, unless you had it on before (docs/extension-packs.md).
- A new vault asks what it is for: Journal only (the default), Family, Research, Lab or Everything, and switches on the matching extensions. A shared family tree asks for Family tree, which opening it switches on in the shared space (`requires` in the share manifest, docs/sharing.md).
- Settings > Extensions > Browse: every extension by category, with search and a detail page (what it adds, what it may touch, Install or Remove). Built-in extensions install by switching on; packs listed in `registry/index.json` install from their GitHub release. The app ships the list and refreshes it from GitHub when Browse opens.
- Extension developer guide: one entry page (docs/modules/README.md) with the three kinds of extension, what a pack can add and where, the UI budget, check, publish and test steps; the worker contract (docs/modules/WORKERS.md, News desk contract moved beside it); the manifest schema gains `requires`, `commands`, `category`, `homepage` and `permissions`; `tylog pack-validate` prints what a pack requires.
- OpenLabTwin's Loans on equipment pages, "Out now" and lab refusals now show only with OpenLabTwin on; `/bug`, `/featurerequest` and the GitHub `/done` only with Developer on.
- Plainer menus for family members (persona audit, 2026-12-15): More drops Problems (it stays in Settings > Maintenance) and lists Review and Processing only with AI helpers on, so a fresh vault's More has 8 entries instead of 11. "New entity" is now "New person or place", "Sync and storage" is "Devices and backup", "Sync not connected" is "Backup not set up". Settings > Maintenance groups its tools under Import and Advanced, each with a line on when to use it; Semantic search shows only with AI helpers on. The Extensions row counts the extensions that are on instead of saying None.
- With Research off, the Library has no Articles tab, so articles now list under Notes (with their own Articles chip) instead of being reachable only from search.
- With Family tree on, More > Views has **Family tree**: it opens the tree you changed last, or on first use draws the tree of the person with the most family links, so the tree is two taps from anywhere instead of three (person, More, Family tree).

### Fixed

- Library > Problems: a year or a month alone (`1863`, `1863-05`) is accepted as a date, so family pages with only a birth year are no longer reported.
- Library > Problems: a note whose header says `properties: ()` is read normally, no longer "legacy parsing".
- Library > Problems: notes another device failed to read are read again on this one, instead of staying "legacy parsing" on every device.
- Notes made from calendar classes (`events/`) are indexed and synced: links to them open and are no longer reported as broken.
- Self-healing no longer "fixes" a link that is already exact when two pages share one id.
- Digitisation: the text notes of scans and collections (`scans/`, `collections/`) were left out of the index and of sync. They now show in Library and search, and sync with the photos and records. New ones also carry the TyLog import they need to render.
- Digitisation: Check page (after a scan or Import photos) could fail before it showed the page or its black-and-white view. Both work again.
- Search was slow while typing: the first letter matched thousands of words and the query took 9 to 14 seconds on a 14,000-note vault, holding up every later keystroke. It now takes 0.1 to 0.2 s with the same results. After the index changes, the answer no longer waits for the 16 MB search cache to be written (about 2 s), and desktops keep the search index in memory for 10 minutes instead of reloading it after one idle minute.
- Saved views were sometimes missing when a database was opened again, until the layout was switched.
- Search: an empty search lists recently opened notes first again, marked "Recent", instead of starting with every item in alphabetical order.

## 0.40.0+217

### Added

- Sharing as packages: share part of a vault (the family tree, a board, class materials) as one `.tylogshare` file. Settings > Sync & storage > Shares lists shares, with a "Share the family tree" preset and a Share editor that previews what leaves (links outside the share become plain labels; living people can be limited; an optional passphrase is shown once). Send the file with the share sheet. Vaults > Open shared file installs it as its own read-only space ("Shared by X · read-only · version N"); your own notes in it go under `mine/`. CLI: `tylog share-build`, `tylog share-open` (docs/sharing.md).
- Live updates for shares over P2P: the Share editor's Live updates gives a one-time code; a recipient pastes it in the shared space (Shares > Get live updates) and gets newer versions with Check for updates, and once each time the space opens. Recipients reach only their own packages, read-only.
- Double-click a `.tylogshare` to open it in TyLog on macOS, Windows (registered for the current user by the single-file app) and Linux (AppImage MIME type).
- CLI: `tylog show <note>` prints a note in the terminal, like `glow` for Markdown (title and tags, headings, wrapped paragraphs, lists, tasks, code, tables, links). Works on any Typst file, not only vault notes. Give a file, a note id or a title; colours turn off when piped or with `NO_COLOR`.
- The command-line tool now ships for Linux x64 (`tylog-cli-linux-x64.tar.gz`) and Windows x64 (`tylog-cli-windows-x64.zip`) as well as Apple Silicon (docs/mcp.md).

### Changed

- TyLog is now licensed under the GNU AGPL-3.0. The `tylog` Typst package stays MIT, so other tools can use the note format.

### Fixed

- Linux (X11): TyLog filled only the bottom-left quarter of its window on MX Linux (Xfce), also with Skia, so 0.38.9's switch away from Impeller did not help. On X11 TyLog now draws with Flutter's software renderer, which fills the window; `FLUTTER_LINUX_RENDERER=opengl` switches the OpenGL renderer back on for testing, and `TYLOG_IMPELLER=1` only applies there (the software renderer crashes with Impeller). A stock Flutter 3.50 app shows the same quarter window, so the bug is Flutter's. Wayland is unchanged. Desktop builds print the view size GTK gives (`TYLOG_GTK` lines) and the size and pixel ratio Dart sees (`TYLOG_STARTUP view-metrics`) to stdout.

## 0.39.0+216

### Added

- Android updates itself from GitHub releases. About once a day (and in Settings > About > Check for updates) TyLog looks for a newer release; "Install" downloads the APK, checks it against the release's SHA-256 and that it is TyLog signed with the same key, then Android shows its own install prompt (the first time it asks to allow installs from TyLog). Android never lets a sideloaded app update without that one tap. Turn the daily check off with Settings > About > Update automatically. Debug and `.profiletest` builds never offer it. Releases now publish `tylog-android.apk.sha256`.
- News desk (Settings > Extensions > Built in, off by default): decide a news bot's drafts in TyLog. More > News desk opens its news items (By status board, To decide, All), More > Channels every channel the bot found (To review, By status, Sources, Monitored, Archive, Trial, By platform). Records a bot keeps are read-only; a record's peek has Publish, Queue, Skip, Duplicate and Error (typo, wrong place, other) for a draft, and status and roles (source, monitor, archive, competitor) for a channel. Each choice goes to the bot's outbox in the vault and shows "Waiting for the bot" until the bot applies it. Publish puts the draft in the bot's queue unless "Publish posts at once" is on.
- Family tree views: a slim toolbar on a family tree board switches between oldest at the top or on the left, and Years (couples at their birth year, with a ruler). Long-press a person for "Focus here" (their ancestors and descendants, with generation steppers) or "How are we related to …?" (the steps between two people, everyone else faded). Filters fade people by side of the family, surname (male and female forms count as one), unsure entries and birth years. These views are drawn from the vault and never saved over the board.

### Changed

- The "Update available" dialog is one framed dialog on every platform (Later, then Install or Update & restart); the release notes are shown in it.
- Linked references (and a paper's "Thoughts elsewhere") under a page start collapsed, showing only the header and count, so the page's own content keeps the screen. Tap the header to open them; the choice holds for the rest of the session. The references sheets you open yourself (the daily dock's References, an entity's Mentioned chip) still open expanded.

### Fixed

- Search shows one loading bar under the filter chips while a query runs, not a second one above the keyboard.

## 0.38.9+215

### Fixed

- Linux: the app filled only the bottom-left quarter of its window on MX Linux (Xfce, X11), with NVIDIA and with software rendering. TyLog now draws with Skia on Linux instead of Impeller's OpenGL backend; `TYLOG_IMPELLER=1` switches Impeller back on for testing.
- Linux: the window shows the TyLog icon and the title "TyLog" (it was "tylog" with no icon). The AppImage carries a desktop entry and icons named after the app ID, so docks and menus match the window.
- Linux screenshots: the folder set in xfce4-screenshooter is watched too, also when it is saved as `file:~/Pictures` or a `file:///…` URI.

## 0.38.8+214

### Fixed

- Linux: TyLog no longer quits half a second after start when the system keyring is locked, missing (no default keyring, as on a fresh MX Linux Xfce session) or holds a stale entry. The keyring plugin is updated (flutter_secure_storage_linux 3.0.3), and a keyring error now only means saved logins (Nextcloud, GitHub, AI keys, P2P pairing) are not available: the app starts and asks for them again.

## 0.38.7+213

### Added

- Digitisation (Settings > Extensions > Built in, off by default): scan paper into collections. On a phone the camera finds the page and outlines it live, takes it when it holds still, and flattens it; drag the corners if the outline is wrong. Desktops import photos. Each scan keeps the photo as taken and the flat colour page; a black-and-white view (contrast and gamma) helps reading faint pencil. Loan-form collections are read on the lab PC (tylog-form-ocr `scan-watch`) and checked in TyLog's Review screen; reviewed scans go to the lab archive as text only. Use it in its own vault (an Archive vault synced to the PC by P2P), so photos stay off the cloud.
- Screenshots from every device go to one inbox (Nextcloud `InstantUpload/Screenshots/<yyyy>/<MM>/`). Each desktop TyLog (macOS, Windows, Linux) checks the OS's own screenshot folder every 2 minutes and sends new shots there; OS screenshot settings are not changed. The PC set as screenshots host in `ai.json` pulls the inbox with the vault's Nextcloud login and processes it, so the Mac no longer has to be awake.
- Notes written into the vault by other tools (agent work logs, the screenshot pipeline, a file manager) show up about 1.5 s later while the desktop app is open. The open note reloads if it has no unsaved edits. Android vaults in shared storage rescan when the app comes back to the front.
- Incoming lists agent memory decisions that wait for you, with accept and retract buttons.
- Mermaid: `subgraph` (drawn as titled frames on the board) and `A & B --> C`.

### Changed

- New app icon, Three muses: a round head with three curved limbs (Mneme remembers, Melete reflects, Aoide creates). Thicker limbs and a ring around the head keep it readable at small sizes; the Android adaptive and themed icons now fit inside the launcher's safe zone instead of being cut at the edges. The story behind the name and logo: `docs/brand/name-and-logo.md`.
- Entity pages are compact: title and kind in the app bar, one scrolling chip row (Details, Part of, Contains, Mentioned, Timeline, menu), and linked references open from the Mentioned chip, so the page text gets most of the screen.
- Settings > Extensions lists every installed pack (also personal ones such as Meu português), and OpenLabTwin is an optional built-in extension. The `/pt` commands show only in vaults that have Meu português.

### Fixed

- GitHub sign-in in Extensions: the code dialog stays open until GitHub accepts the code, and "Copy and open GitHub" copies the code before the browser opens.
- The Connect Nextcloud menu no longer overflows its dialog on a phone.

## 0.38.6+212

### Changed

- Repo map always draws a graph, also for a big repository (it showed only a list before). The biggest and best-connected areas are drawn one by one and the rest fold into one node per top folder; Open on a group shows its areas, Open on an area adds its most imported files. A second Layers diagram puts entry points on top and foundations at the bottom.
- The repository is a hub in the knowledge graph: notes about it link to it, and the note the map was opened from links to the files it names. Repos named in a `github` property or clipped twice become `repo:` hubs in the vault graph.

### Fixed

- Table view shows the first column's name again when the header row and first column are pinned. Only new "+" tables start with an empty corner.

- Family tree shows the spouse and parents again. 0.38.4 read `spouse`, `parents` and `partners` only when written as `[[id]]` links, so a Logseq import's plain ids (`spouse: "lsq-…"`) were dropped and ⋮ > Family tree drew one person while the People chip still showed the spouse. The tree now reads ids, `[[Title]]`, titles and aliases, like the People chip.
- ⋮ > Family tree no longer saves a tree with fewer people than one already saved for that person: it opens the saved one instead.
- Logseq `key:: value` lines whose key the import turned into a link (`фамилия::Value` shown with a page chip) are read as the page's fields, also below `- [[Card]]` tag lines. `in relation with::` (with `relation to me:: husband/wife`) counts as a partner in the family tree.

## 0.38.5+211

### Added

- Agent memory, read only (ADR 0009). Connected agents get a `recall` tool: before working on a repository they see the decisions you accepted, each with its reason and its sources checked against the saved repo map (`same` when the cited code is byte-identical to when you decided, `changed` when it needs re-checking, `missing` when a cited file, declaration or note is gone), the repository's decision records (ADRs), matching notes and the repo overview.
- `tylog facts <vault> add "<decision>" --reason … --cite owner/name:path#declaration` records a decision; `tylog facts <vault> accept|retract|supersede <id>` decides on one, and `tylog recall` answers like the agent tool. Every decision is stored with a hash of its exact text and sources, so an edit takes it out of memory until you accept it again. Agents cannot write or accept decisions, and nothing expires by age.

### Fixed

- The GitHub push outbox no longer fails when a push finishes while the queue is being read.

### Changed

- Repo maps store a content hash per file, so "Since <commit>" also counts files whose code changed without changing their size, names or imports. Maps rebuild once on the next Update.

## 0.38.4+210

### Changed

- Search is part of Library. The bottom bar has four items (Today, Journal, Library, More); the search icon in the top bar of Today, Journal and Library opens Search, Library stays highlighted, and Back returns to where you were. Results narrow by shelf with Notes, Articles, Screenshots, Tasks and Audio chips. Problems moved to More → Views.

### Added

- Family tree boards read as a family tree: one row per generation, couples side by side, square connectors from parents to children, and the tree fits the screen. Second marriages, divorces with years, and adoptive parents are supported (`partners` and `adoptive_parents` in a person's data; `spouse` still works). Family boards made before keep their saved layout: use ⋮ > Family tree again to draw a new one.
- Vault health flags pages that contain a plaintext password without showing the password.
- `tylog repair-merges <vault>` cleans up pages that an old bulk duplicate merge (2026-11-13) left messy: it removes the `// merged from …` metadata lines and the repeated `= Title` headings, moves tags and titles into the page header, keeps dates as date links, turns url and source lines into a short list and drops import bookkeeping (status, processed, …). Dry run by default; `--apply` needs TyLog closed, backs every page up and puts back a page that stops compiling. Only merged sections are touched; a line that may hold a password or other secret is never moved, and a value with links or markup never becomes a tag or alias.
- Vault health reports such pages as "Leftovers from an old merge".
- A family tree in a note: a ```` ```family ```` block with a person link (`[[ana]]`) draws that person's family tree in Preview, in the note's PDF and in `tylog export`.
- User journey diagrams: a Mermaid `journey` (a title, sections, and steps written `Task: score: people`) draws as a board with one box per section and each step placed as high as its score, from red (1) to green (5), with a line through the steps. It works on the board, in notes, in the PDF and in `tylog export`, and a long journey splits between sections when printed.
- Software is a page kind, for apps, programs and online services such as Nextcloud, TikTok or Ollama. New pages? can suggest it, and Change type, New entity and missing-page creation offer it. The local model learns the type on its next run; until then, pick Software with Change type.

### Fixed

- Automatic link repairs in the open Mac app are undone as a whole when they leave more broken links, or a new problem on a page they changed, like the command-line `tylog heal --apply` already did.
- Links: a name inside `lisbon.pike` or `amadora.pt` (or followed by `(` or `[`) is no longer turned into a link. Such a link made the page stop compiling.
- Vault health compiles the pages changed since its last run (up to 200) every run, besides the slow walk through the whole vault, so a page that just broke is reported the same day.
- The duplicate-merge script (`tool/vault_dedupe.py`) puts the merged page's tags, aliases and title in the kept page's header instead of pasting its metadata into the text, and drops its repeated title heading.
- Incoming no longer suggests merging graph topics that have nothing in common (like `unsloth` with `ошибка`). Two tags now group only when they share a real part of their notes, not just three notes by chance, and a single tag joining a topic no longer asks for a decision. Topic cards are two short lines with accept and reject icons. The first cluster run after the update regroups once without cards.
- Search keeps its controls on one row under the field: Save, tag suggestions, saved searches and the List/Tree switch (now two small icons) no longer stack into rows of their own, so results start right under the field. Library Notes puts List/Tree and Open database at the end of the filter chips, and a Board's Kanban/Whiteboard switch moved into the top bar.
- A long note link after a time on the Today page ("• 01:44 Automatic work logging…") stays on the time's line and wraps in place, title under title, instead of dropping below the time and taking three lines. In the Journal and reading views a link wraps like ordinary words.
- Mermaid diagrams turned into boards look the way they read. A flowchart starts at its first node (it could start at a later one, picked alphabetically), branches keep the order they were written in, children sit under their parent, and lines that skip rows bend around the boxes instead of running through them. A loop-back line runs beside the forward one. `flowchart BT` and `RL` draw bottom-up and right-to-left. Mind maps keep their branches in order and each branch's children together. Moving a box gives its lines a straight path again.
- Flowchart decisions `{}` are drawn as diamonds and start/end `([ ])` as rounded stadiums, on the board and in print. The two arrows of a loop (`A --> B`, `B --> A`) run side by side with their labels apart.
- A Mermaid diagram in a note shows as a drawing in Preview, in the note's PDF and in `tylog export`, instead of as code. The note keeps the Mermaid text.
- A diagram too big for one page no longer prints with unreadable tiny text. It is cut into blocks at its natural breaks and packed onto as few pages as possible, like a cheat sheet, with numbered blocks and "→ N" tags where a line continues elsewhere. A long flowchart now runs straight down instead of drifting sideways.
- Printed boards (Print on a board) bend their lines around boxes like the board does.
- Search no longer freezes or looks stuck on a big vault. Note and task matches show as soon as they are found (tens of milliseconds); related passages from semantic search join a moment later. While a search runs, the screen says "Searching…" or shows a thin bar over the previous results instead of going blank. Semantic search ranks its 127k passages in a background thread instead of the screen's own, and no longer rebuilds that ranking copy from scratch every time the vault is re-checked. A semantic search error no longer hides the ordinary matches. Typing waits a quarter second before searching, and one- and two-letter queries skip the semantic model.

## 0.38.3+209

### Added

- New app icon, Swirl: a hub of notes with three threads bending the same way. Same icon on Android (including themed icons), iOS, macOS, Windows and Linux.
- Repo map: Update on a newer commit shows what changed since the last pin ("Since <commit>": files added, removed and changed, areas added and removed). The MCP `repo_map` and `tylog repo-map` overview print it too.
- Repo map: a note that names files of a mapped repository (a path with a folder) shows "Names N files in owner/name". The map then opens with "Files this note names" first, each opening on GitHub at the pinned commit and line.
- Agents: `save_conversation` takes a `date` and a `project`. The note is dated that day, linked from that day's daily page, and belongs to the project. Used to keep a work log of past days.
- Agents log their work on their own. The MCP server tells every agent that connects to it to save a short work-log entry with `save_conversation` (what was done, why, the decision, the pull request, with the day and the project) and to leave personal names out.
- `save_conversation` creates the day's daily page when it does not exist yet, so an agent can log before TyLog opens the day.
- Agents: MCP `edit_note` edits an existing note by its ID: append text, or replace one section by its heading. Agents no longer need to edit vault files directly.
- `tylog session-log`, and a Claude Code session-end hook in this repo that runs it: when an agent did not log its session, a short entry is written from the session's commits, decision trailers and pull requests.

### Fixed

- Sync conflicts with a paired device can be resolved on a vault that has no Nextcloud. Before, tapping such a conflict did nothing. The conflict screen names the device ("Keep Pixel 8's version"), and resolving needs that device to have TyLog open.
- The conflict screen's final version starts with the copy it preselects, so it shows what Save keeps.
- Repo map reads more code correctly: Rust `use` groups and workspace crates, TypeScript path aliases, multi-line C/C++ signatures, C++ `Class::method`, Dart arrow functions and `extension type`. Build output (minified JS, `*.g.dart`) no longer counts as code. Update rebuilds a map made with older rules, even on the same commit.
- OpenLabTwin places named like a lab (Tech Lab, Fábrica) are labs, not rooms, so they show under Labs in the IADE Contains list.

## 0.38.2+208

(0.38.2+206 was tagged but not published: the iOS build did not link the network frameworks P2P needs. +207 was not tagged.)

### Added

- Typed loans read lines as you write them: `- 17:38 student Petya 20262033 /loan esp32, ultrasonic sensor`. `/loan` can be anywhere in the line, the person can be written before it, and several items are separated by commas. Items that aren't in the inventory are shown as a warning on the card. `/loan out … to …` and `/loan return …` still work.
- `/loan` is in the slash menu.
- Loans reach OpenLabTwin on their own: on the Mac, `tool/install_lab.sh --staff-id N` installs a job that every 30 minutes refreshes the lab catalogue in the vault and records accepted loan tasks as OLT movements.
- A student number written with the borrower (`student Petya 20262033 /loan …`) is kept on the loan. OpenLabTwin finds the student by that number, and adds a student it doesn't know yet to its people list; students are not added to your TyLog people.
- Extensions list their short commands. The slash menu shows each with a line of help, and Settings > Extensions > Short commands lists them all. Built in: OpenLabTwin `/loan`, and Meu português `/pt`, `/pt-audio`, `/pt-ask`, `/pt-ask-audio` (they write the `#pt` tags). A pack can add its own in its manifest's `commands`; a command only writes text, it never runs anything.
- GitHub issues from a line: `TyLog /bug crash when saving` writes `@fixit`, `/featurerequest` (or `/feature`) writes `@featurerequest`. The line becomes an issue of the project it names at once, and Send to GitHub labels it `bug` or `enhancement` (a `github_label` in kinds still wins). Your `@TyLog @fixit` lines work as before.
- `/done` on an issue line writes `@done` and marks the issue done. If it was sent to GitHub, long-press the line and pick Close on GitHub; TyLog closes it only while GitHub still shows it open.
- Repo map: a note about a GitHub repository (a clipped GitHub page, or a project with a GitHub repository) shows Repo map. It pins the latest commit, reads the repository's folders, declarations and imports, and shows its areas, what each uses, and the most imported files; files open on GitHub at that commit. The map is saved in the vault, so other devices read it without downloading.
- Agents: MCP `repo_map` and `tylog repo-map <dir>` give a short overview of a mapped repository (or a local checkout) within a size budget.
- Devices page (Settings): pair two devices with a code and sync a vault directly between them, without Nextcloud. Nothing runs until a device is paired.
- When two devices add lines to the same note between syncs (two entries in one daily, say), sync keeps both instead of stopping for a choice or letting one copy replace the other. Timed entries (`- 17:38 …`) are put in time order. A line changed differently on both sides is still a conflict. A line one device deleted or rewrote since the last sync stays deleted, when this device kept that last synced text (notes saved or uploaded by the app).

### Fixed

- The Linux AppImage and tar.gz start on Debian 12 based distros such as MX Linux 23. 0.38.1 was built on a newer Ubuntu and needed glibc 2.43, so it would not start there. Release builds now check that every bundled library runs on glibc 2.35.
- Notes synced in from other devices are recorded in the right order. A version that arrived before the one it was based on was set aside as a separate branch, so the next save named an old version as its parent.
- Screen readers keep the name of a search field after you type in it, and read Add to note tiles once.
- Note link, mention and parent pickers open at once; the list fills in when the database answers.
- Back while the reader's Reading settings menu is open closes the menu instead of leaving the article.
- A sync conflict where the two copies differ only in Windows and Unix line endings settles on its own on the Unix copy.
- A desktop catching up after days without sync no longer writes "Added: N articles" into today's daily for articles that were added on other days.

## 0.38.1+205

(0.38.1+204 was tagged but not published: the Windows build machine lacked unzip.)

### Added

- More › Delete page… removes the open page after a confirm that says how many pages link to it. Daily pages and the thesis folder are not offered.
- Tables inside notes can be edited in place: tap a cell to change its text. A lock icon on each table turns this on or off. Tables in daily notes start unlocked; tables in other notes start locked.
- Table cells that hold a link (often the first column) show the link's title and can be edited in place; the link is kept.

### Changed

- Mac, Windows, Linux: when the window regains focus, the vault is rescanned for changed files (at most once a minute), so notes written by other tools appear without Rebuild index.
- Export as PDF on desktop opens a Save dialog instead of the share sheet.
- Tables in `projects/` notes are editable; only tool data (CSV files) there stays read-only.

### Fixed

- Long pages in preview are sharp: Typst pages with many glyphs fell back to a low-resolution bitmap.
- Notes whose title or table cells use `#text("...")` show the text instead of raw source.
- Converted notes take their title from `#set document(title:)` before the first heading.
- Linked references stay collapsed when the window is resized past the sidebar breakpoint.
- The caret is no longer drawn in the middle of an inline table.
- Windows: starting TyLog while it is already open brings the open window forward instead of running a second copy that syncs the same vault.
- Windows: bundled system files (theme, tylog package) are written with the same line endings as on other devices, so updating no longer raises sync conflicts on them.
- Settings › Maintenance › Latest health report opens as a readable list grouped by kind, instead of freezing the app and opening raw JSON behind Settings.
- Back from Semantic search, Modules or Vaults opened in Settings returns to Settings instead of closing it; All tasks closes the Agenda sheet before opening the task list.
- New page keeps Create off until a title is typed; the Nextcloud form says when the server address needs `https://` and no longer overlaps its labels; Maintenance and Problems show the same count.
- Windows: task reminders no longer log "Flutter Local Notifications must be initialized" on every index scan.
- Sync no longer replaces another device's newer text with this device's older copy. When a note changed both here and on the server, the server version was taken for an earlier version of this device whenever its saved revision had already synced in, and this device's text was uploaded over it. That case is now a conflict to review on the Sync screen.
- Windows: parallel sync transfers no longer share one temporary file, and a file that is briefly open elsewhere no longer fails the sync run.

## 0.38.0+203

### Added

- Review › "New pages? · this week": names seen in several notes or sources but with no page yet, ten a week. Each card shows a real line from a note and where the name came from. Create page links every mention; Not an entity hides the name for good; Change type and Open in graph are in ⋮.
- Graph: proposed pages appear as dashed "Name?" nodes (top ten by default, "All proposals (N)" under Show). Tap one to create or dismiss it.
- `tool/proposal_metrics.py <vault>`: proposals shown, accepted and rejected per week, with pages created and sources.

### Changed

- Daily notes print without heading numbers (Quick Look, PDF, preview); other notes keep 1, 1.1. Unedited vault themes upgrade by themselves.
- Mac, Windows, Linux: kanban cards drag with a plain mouse drag; touch keeps the long press.
- Create page hides its card at once, shows "Linking n of N" and refreshes the index once at the end.
- Vault health accepts a one-line `#metadata(...) <tylog-note>` header, so thesis chapters that keep their own template no longer show as missing a header.
- Releases: `make release` skips the local test run when the suite already passed on the same commit, and the platform builds run beside the tests (publishing still waits for them).

### Fixed

- A mention picked at the end of a line now gets a space after it, so the next @ opens the list.
- Proposal cards no longer bold a name inside an account or web address, and show plain text instead of Typst escapes.

## 0.37.0+201

### Added

- Proposed entities core (Wave 65): unlinked names seen in 2+ notes or sources are grouped and ranked into a weekly top 10; a first name next to another alias of a page counts as that page. No UI yet.
- Mac: press space on a `.typ` file in Finder to preview it (Quick Look). Notes inside a vault render with the vault's own files.
- `tylog` command-line tool as a download (`tylog-cli-macos-arm64.tar.gz`): runs `tylog mcp <vault>` for Claude and other MCP clients without the source code. Install steps in docs/mcp.md.
- MCP tool `upsert_record`: an agent or bot can create and update its own records (`notes/records/<kind>/<id>.typ`, any kind and properties); it can change only notes whose `owner` matches, never yours. See docs/mcp.md.

(0.37.0+200 was tagged but not published: a test failed before release.)

## 0.36.0+199

### Added

- Select lines like `drill;2` or `a | b`, then right-click › Make table (phone: Magic › Table): the separator is detected, a preview shows the table, and a switch makes the first line the header.
- A task added with + on a kanban also adds a line to today's page: "Added task" with a link to the project.
- Page headers show "Mentioned in N" beside Contains; Contains and Linked references rows show kind and date.

### Changed

- Person and entity headers keep Timeline, Board and Fill info; Loans, Family tree, Edit details and Calendar moved into ⋮.
- Review cards have one main button; Skip line and Not a loan are in ⋮ beside it.
- Long-press on an article or screenshot row opens its menu instead of deleting it; the list leaves room under the New button.
- A picked chip gets a space after it.
- Shared voice messages: "From whom?" opens with a one-tap button for the person you last picked from that app (Telegram, WhatsApp), and lists up to 5 recent senders. Telegram does not tell apps who sent a message, so the pick stays yours.
- @ suggestions rank real pages first; screenshot rows show the screenshot icon, kind and date.

### Fixed

- A link pasted in Today turns into the article link on the same day, even when the article finished before the app noticed.
- Review taps are no longer dropped while a save runs; Skip line works at once.
- "Attach to today" on a shared voice message records the app it came from, like "Save as audio note".

## 0.35.0+198

### Added

- Insert › Blocks: a palette of divider, page break, columns, outline, note/tip/warning callouts, quote, footnote, citation, figure and math blocks.
- Test builds show their own launcher name ("TyLog Test", "TyLog Debug").

### Fixed

- Sharing a Telegram voice message opens the "From whom?" sheet and saves it as an audio note; the sending app is recorded even behind Huawei's share menu.
- Editing a note while its tab switches no longer loses the last change.
- Folded images show as a 64 px thumbnail and keep the toolbar tappable.
- Settings › AI shows only the current, online worker and its models.
- Private entities are filled from the vault only; mark one public to search the web.
- Article re-fetch keeps the original metadata and summary.

## 0.34.2+197

### Fixed

- Kanban: every drag sticks, not only the first (a save made while the index was refreshing was dropped); moving a card to Doing shows the previous Doing card back in Todo at once, with no flash back.
- Switching a place board to Whiteboard no longer creates an empty board file.
- Note tables and CSV files open as a table on phones; an empty first cell shows "Untitled row".
- Settings › AI shows which device last saved the AI settings.

- Library tab search finds names across Cyrillic and Latin (W64.65).
- Library Articles, Screenshots and Audio tabs search note text (OCR, translations) like global Search (W64.66).
- Opening or panning a board no longer creates an empty board file (W64.61).

## 0.34.1+196

### Fixed

- Inserted table header row is editable (W64.54).
- AI settings: a failed read (storage busy) no longer loads empty defaults that a later save would write over your stored settings; the page shows Retry instead (W64.60b).
- Search finds a name written in the other script: Cyrillic queries also match the Latin spelling and the reverse (W64.55).
- Screenshot language bar says Original until the language is known, guesses it from the OCR text, and never offers translating into the source language (W64.56).
- Table on a phone: the pinned first column takes at most 40 % of the screen, so the other columns stay visible.
- Kanban: dragging a card shows it in its new column at once and further drags work while the save runs (W64.58).
- Library Boards: each row has a menu to rename a board or delete its board file; entity-only rows say why they cannot be removed (W64.59).
- Saving AI settings from a device that never saw a task's mode or time no longer deletes the stored one, and removing a server keeps it; the Articles dropdown reads "Off (only when I ask)" (W64.60).

## 0.34.0+195

### New

- Diagrams on the whiteboard, printable. Print turns any board into a PDF and opens the share sheet (about 1 s for 300 cards on a phone). Printing uses a bundled pure-Typst package, `tylog-diagram`, that works offline.
- Edges have styles: tap an edge to set its head and tail (arrow, open, inherit, compose, aggregate, crow's feet), a solid, dashed or dotted line, and a label. Labels never cover a card.
- Database -> Diagram draws the schema (one record card per kind, with relation and inheritance edges) or these rows (one card per row, at most 300) as a new board.
- Family tree on a person page: parents, spouses and children as a pinned board, with generations in rows and couples side by side.
- Convert to board on a ```mermaid block in a note: flowchart, ER and mindmap diagrams become an editable board, and a `Board:` link is added under the block (the block itself stays). Blocks inside list items, as Logseq imports write them, work too.
- Record cards (ER entities, UML classes) and person cards on the canvas; generated boards open fitted to their cards.

### Fixed

- Whiteboard previews no longer show a raw `= Title` heading line.
- On a phone the whiteboard toolbar keeps More on screen; Add contained pages moved into More.

### Changed

- The large editor and workspace files were split into smaller parts, with no change in behaviour.

## 0.33.0+193

### Fixed

- Library -> Boards no longer freezes the app on a large vault: the board list is built in one pass (6-12 s -> 1.5 s on a phone, 6 s -> 1.3 s on the Mac with 11,000 notes).
- Deleting an article right after rating it no longer shows "Could not update that note: PathNotFoundException"; a change to a note that is gone is dropped quietly and the list refreshes.
- Sync no longer turns a deletion into a "This device deleted; Nextcloud changed" conflict when a new file in another folder looks like a rename; only a new file in the same folder counts as a possible rename.
- A short article (shorter than the screen) can be rated again: two pulls at the end open "Rate this article".
- The heal job on the Mac re-indexes only the files it changed (22 min -> 9 s) and keeps its healer name when the network host name changes.
- `tylog loans` reads the stored index instead of compiling every note (hours -> 1.4 s).

### Changed

- The link evaluation report shows the top-1 hit rate on mentions with two or more candidate pages.

## 0.32.0+192

### New

- The graph has a Structure map: the notes that are part of something, drawn as a tree. On a phone it is an outline, one note per line.
- The Structure map has a caption under the map with the number of notes in part-of relations.
- The Network map shows the best-connected notes, with the topics that join at least two of them.
- The Timeline map has a window of 7, 30, 45 or 90 days in the Filters sheet.
- The Neighbourhood map has a depth of 1 to 3 hops in the Filters sheet.
- The links panel shows where each link came from: the source, the machine, you, or outdated. A badge marks the link, and "Undo" removes it again.
- The AI Servers page has a connection order for each task, so you choose which connection a task tries first.
- The graph has a Recency lens that colours each note by when it was last changed and fades the older ones.
- The graph bar has a views menu: save the current view, then apply or delete it later.
- The link picker offers OpenLabTwin entities as notes, so a link can point to one of them.
- When a daily note has a compile error with no scripted fix, a model can propose one, opt-in. The proposal is listed in the health findings for review; nothing changes until you accept it.
- Every table in a note opens in the table view and can be edited, including tables with header and footer rows, merged cells, and table options such as stroke and fill.
- Add and delete rows and columns in those tables. Merged cells and the other table options stay as written.
- A cell with bold, links or maths is edited as its Typst text in a monospace field. Text with unbalanced brackets or quotes is refused, and the editor says why.
- The Incoming sheet has a Repairs section: each broken link comes with a proposed fix, and you accept, decline, postpone or undo it. More > Review opens the sheet on any day.
- Repairs cover empty links, names that differ only in case, `.md` paths, heading anchors, redirects, same-name notes, journal dates, links written as code, missing pages that can be created, notes still to import, and links to deleted notes.
- On a device set as the healer, the app fixes the safe broken links by itself, checking at most every 15 minutes after the index refreshes. The other broken links wait in Repairs.
- `tylog heal` on the Mac lists the broken links without changing anything; `tylog heal --apply` fixes them after saving a backup, and `tylog heal --undo ID` reverts one fix.
- `tylog heal --claim` names the machine that applies the fixes; `--apply` refuses until a machine is claimed.
- Repairs never change notes in the thesis folder.
- The Review queue has a Small models card: a class moves to a small model only when that model matches the general model on held-out decisions.
- `tylog pack-build` builds a class pack from imported notes: one pack per class, with all its languages inside.
- A database can show a Board: its records sit in columns, grouped by any field you choose with "Group by…". Each column shows how many records it holds, and a tap on a card opens the record.
- Hold a card and drag it to another column to change its field. The columns scroll sideways, and the board scrolls when the card reaches an edge.
- In a database you cannot edit, the Board shows a line that says why cards cannot move, and "New" is left out.
- Quick filters sit before the saved views: "Recent" shows the records changed in the last 7 days, and "No <field>" shows the records that have no value in that field. Each chip shows its count. "Quick filters" in the Display sheet chooses which chips show.
- A link field can be filtered with "links to": pick the record, and the chip shows its title and can be removed.
- On a wide window the header holds the layout switch, "Row height" and "New". On a phone "New" stays a floating button.
- The Display sheet offers three layouts: Table, Cards and Board.

### Changed

- Part of is now written as `[[id|Title]]` links; update every device to this version (older versions show such a value as a raw id).
- Searching for a date or a number ranks the notes that contain that exact sequence first.
- On the Territory view the lens menu works, and the cells take the lens colours.
- Graph search dims the notes and links that do not match instead of hiding them.
- The graph's filter chips use the Library's chip style.
- Link pills, fields and grid cells that point to OpenLabTwin show a lab icon.
- The table view draws merged cells as one box and keeps header rows pinned at the top; a footer row stays the table's last row.
- On a card, a header or footer row carries a "Header" or "Footer" label.
- A table with a merged cell down a body row is shown in file order, and the notice says why "Sort" and "Filter" are off.
- The notice about why "Sort" and "Filter" are off sits below the table grid.
- The lock line names the locked field by its title.
- The first start after this update refreshes the search index once.
- The Display sheet has a new look: a "Layout" label, dividers, grey section labels, an icon on each row and a full-width switch.
- In the Table layout, rows are grouped under their own header lines. "Group by" does not offer the title column.
- When a view is narrowed, the header count reads "<shown> of <total>".
- A condition with one value reads "Role is Engineer".
- The Library's kind chips use plural names: "People", "Organizations".
- A link picker row says what the record is part of under its name, and the incoming-link sheet shows the role.
- The "Part of" row on a note page uses plain pills and "+ add", and a part is removed by a long press.
- The side panel has no previous and next arrows.
- On the Board a card shows each label above its value, and the columns end under their last card. A card being dragged tilts and lifts, and a faded copy stays where it came from.
- The table on a wide window has cell borders and a filled header row; a column the app fills in shows a lock.
- Dates show as "2 Feb 2026" in the table, the side panel, the record sheet and on cards. The note keeps the date as it was written.
- A select value has the same colour in the table as in the side panel and on cards.
- On a note's page the link chips start with "Contains", then the kinds with the most links, and read "Contains · 3" like the others.
- The view chips have no check mark, the database menu is the vertical "⋮", and the layout switch spans the screen.
- A device still on 0.31.0 or older rewrites a plain table in its old way when it edits one; update every device to keep table layout and options.
- Tables in `articles/`, `projects/` and `screenshots/` stay read-only.
- Update every device: a device still on 0.30.0 does not know the Board layout or the quick filters.

### Fixed

- Appending to a daily note keeps the trailing spaces of its last line.
- An OpenLabTwin link is no longer reported as a broken link.
- A search index rebuild that finds problems keeps the last good index instead of replacing it.
- In a record, tapping "+ add" on a second field while another is being edited now moves the keyboard there; before, the typing landed in the first field.
- Tapping the chip of the view already shown keeps the layout you chose, so "All" on a Board with a quick filter no longer switches to Cards.
- The quick-filter chips start at the left edge of the screen instead of being centred.

## 0.30.0+189

### New

- Link records to each other. A field that links to another record (for example a person's Organization, or Part of) shows each linked record as a pill. In the record sheet or the side panel, "+ add" opens a picker with the records the field may point to; the x on a pill removes the link. On a wide window a mouse click on a link cell opens the picker at that cell.
- The picker can create a missing record: type a name that does not exist and choose "Create 'Name'". The new record gets the right kind, is linked at once, and you stay where you are.
- Part of can be changed from a database, the record sheet and the side panel, through the same picker. A parent that comes from a note's old project line is shown but cannot be removed there.
- A record's own page shows who links to it: beside "Contains" there is one chip per kind and field, for example "People · 12". A tap lists those records, and "Open database" opens that kind's database filtered to them.
- Add field: "Link to" with "Several" for a field that holds more than one link.
- A database opened from that list shows its filter as a chip ("Organization: Northwind Labs") that you can remove.
- A CSV cell of the kind "Name (link)" can be edited as text.

### Changed

- A kind's database is titled in the plural: "People", "Organizations", "Papers".
- A link is written into the note as the linked note's id with its title beside it, so it keeps working when that note is renamed, and when two notes share a title. The title beside the id may lag behind a rename until the field is next saved; the app always shows the current title.
- Renaming a note also updates links to it that were written by title, in the text and in the fields of other notes, and a parent given by title. Links written with an alias stay as written.
- Merging two notes points every link and parent of the removed note at the note that is kept.

### Fixed

- Android: a saved change could stay out of the index until a later scan, so a database showed the old value again after a reload and refused the next edit of that field as "changed on another device". The note itself was always saved correctly.
- Fields added with "Add field" lost their kind when the database was opened again or the app restarted (a link field showed as plain text); the note's own page did not list them.
- After "Add field", field names showed in lower case.
- "Open database" from "Contains" listed fewer records than the chip counted when a parent was given by title.

### Notes

- Update every device before you use link fields: a device still on 0.29.x shows a link as its raw id and cannot change it, and a merge done there does not update links.

## 0.29.1+188

### Fixed

- Databases: "Part of" showed the parent's internal id (16 letters and digits) instead of its title when the parent was stored by id. It now shows the title in the table, the cards and the record sheet.

## 0.29.0+187

### New

- Databases: every kind of note (people, organizations, places, papers, articles, screenshots, notes) opens as a database. In Library > Notes pick a kind chip, then "Open database"; an entity page offers the same from "Contains". Cards on a phone, a table on a desktop, with search, filters, sort, grouping (cards) and saved views.
- Record peek: tap a card or a row to see and edit its fields in a sheet: text, number, date, checkbox, select and multi-select. Changes save when the sheet closes, with Undo. Links and emails open from the sheet.
- Wide windows: a record opens in a panel beside the records instead of the sheet, and each field change saves at once. A mouse click on a table cell edits it in place (text, number, link, select, date, checkbox); a click on the name opens the record. Empty cells you can fill show "+ add".
- Table rows can show 1, 2 or 3 lines (Display > Row height); the choice is saved with a view.
- Fields come from the ontology. "Add field" adds one to a kind; it is stored in the vault (`_system/settings/ontology/user.json`). Fields written by the app or a pipeline (source link, author, processed and the like) show a lock; your own fields (status, relevance, rating and any field you add) are editable, also on articles and screenshots. Imported files, installed packs and lab records stay locked.
- CSV files and tables inside a note open on the same screen, with the same cards, table and peek. The old row list and the Edit switch are gone.
- Today: the panels above and below the note are replaced by a dock at the bottom (Agenda, Reading, Incoming, Refs), so the note keeps the screen.
- One look for the main pages: Library, Journal, Search, the More sheet and entity pages share the same header, rows and chips. Search keeps the bottom bar. An entity page edits its typed fields in Details.
- A table inside a note wraps its text instead of scrolling sideways, and a column is never narrower than its longest word. In the Journal a tap on a table opens that day.
- Reading log: a deleted article gets a "Deleted" line; on a desktop a newly arrived article gets an "Added" line (more than ten at once give one line with the count).
- Contact fields `email` and `link` are typed: mail and link icons, the matching keyboard, an open button.

### Fixed

- Saving a table inside a note no longer turns bold or other inline formatting into literal characters in cells you did not change.
- Numbers, checkboxes and lists edited in a table keep their type in the note; they were written as text.
- A row is saved in one write: a conflict no longer leaves part of it saved. List fields no longer report "changed on another device" by mistake.
- Renaming, adding or deleting a CSV column changes only that column; the rest of the file keeps its line endings, quotes and blank lines. A leading byte-order mark is kept on every save.
- Adding a field value and taking it out again leaves the note exactly as it was.
- A save that changes nothing no longer rewrites the note, so it starts no sync.
- Sheets stop below the status bar, and the field being edited stays above the keyboard.
- The timestamp button reuses an empty bullet instead of adding another line. Text typed after the Reading list stays where it was when a reading line is added, and a rating replaces its own line only.
- Converting an old `type` property to a kind changes only those two values; other properties keep their text.
- Two notes that share an id are both listed in the Library and in the note pickers; one of them was hidden.

### Notes

- The index format changed (version 27): each device rebuilds its index once after the update. A device still on 0.28.1 keeps working next to updated ones.
- CSV files have no saved views yet: 0.28.1 would drop a file's column types when it meets the newer settings format, so that waits until every device is updated.

## 0.28.1+186

### Fixed

- PT lesson tables are drawn as tables inside the note instead of a chip. They stay read-only; tap one to open the table view.

## 0.28.0+185

### New

- Lists: Enter keeps the level, an empty item steps out of the list, `- ` starts a list, Indent/Outdent are shown, indentation caps at one level below the line above, an indented text line becomes a sub-bullet, a tag at the start of a bullet works, and pasting a list with the keyboard makes a list.
- `#` opens tag suggestions.
- Entity tables: see every person, organization or place as a table; edit fields, add entities.
- Table view: CSV attachments and note tables open full screen, as a list or grid, with search, filters, sort and copy. Tap a row to open its page and edit it there: dropdowns, tags, dates and checkboxes. Add and delete rows and columns. Saving rewrites only the rows you changed and asks you to choose when the file changed elsewhere.
- New table: "Data table" creates a CSV file.
- PT lesson tables open in the table view, read-only.
- Agent chats: save a chat with a local agent as a note. Hermes and Unsloth Studio call the `save_conversation` tool of `tylog mcp`. Save the whole dialog or a summary; the note is linked from the daily page. Mac for now; Windows later.
- Favorites and Recent: star a note from More > This note. Library > Notes shows Favorites and Recent chips.

### Fixed

- Windows sync skips files whose names Windows can't store instead of stopping.
- New notes never get `: * ? " < > |` in their file names.
- A picture in the middle of a text line now gets its own line.
- A line starting with an escaped bullet (`\-`) turns back into a bullet.
- Library kind chips count every note of that kind.

## 0.27.0+184

### New

- Graph: one bar for every map. **Map** picks Territory (the old Voronoi), Topics (Overview), Network (All files), Neighbourhood (Focused) or Timeline. **Colour** shows topic, note kind or origin. **Filters** hide notes by origin (typed, extracted, institutional, imported) or kind, hide suggested links, or show only unlinked notes; the filters also apply to Territory. Edge kinds are still hidden from the legend.
- Graph: Export SVG keeps the layout, node colours, edge colours and dashes you see.
- Thesis in the vault: a Typst project folder (`_system/settings/typst-projects.json`) keeps its own files. Chapters are listed as **Chapter**, are never flagged or "fixed", and the editor never adds TyLog code to them. Sync skips `.git`, `.rag` and `build` folders.
- Paper pages: one page per bibliography entry (kind **Paper**) with the PDF attached, **My thoughts** and **Marked passages**. Notes that link to a paper show above it as **Thoughts elsewhere**.
- Links to part of a page: **Note link** offers the chosen page's sections and marked passages, and opening such a link scrolls to that section or passage. A page's linked references are grouped by the section or passage they point at.
- Citations: tapping `@key` or `#cite(<key>)` opens the paper page with that citekey, or offers to create one from the bibliography entry. Paper pages list the notes that cite them under **Cited in**. The thesis `references.bib` appears in the citation picker, and a note that cites it previews with its bibliography.
- Daily pages: the nightly vault check finds Markdown and Logseq leftovers (tables, `DONE`/`TODO` and `- [ ]` tasks, `#` headings, `*` bullets, Markdown links and bold, `[[links]]`, dead links that match one page, a link glued to the next item). **Incoming → Vault health** and the day page show each fix before and after; **Fix all** changes only those lines.
- Reader: a highlight is saved as a passage on the paper page, so it syncs, compiles and can be linked. A **Text** view shows a page's text at phone width with page buttons. Highlights kept only on a device move onto the paper page once. **Comment** and **New note from passage** follow each save.
- Thesis build: in a chapter or the main file, **More → Build PDF** builds the whole thesis, **Draft** (draft notes shown) or **Final** (hidden), into `outputs/thesis/` and opens it. A chapter's Preview uses the thesis template and bibliography.
- Draft notes: **Add to note → Draft note** in a chapter inserts `#draft[...]` and the template import it needs. It shows as a chip; tap it to edit the text.
- Links: typing `[[Page#` lists that page's sections and marked passages; picking one links to that part.

### Fixed

- Search: a note found through an exact alias says so (`alias “Light”`) even when its title also contains the words.
- Creating a page whose name already exists, ignoring case, accents and spacing (`lighting` for **Lighting**, or one of its aliases), opens the existing page with "Opened existing page …" instead of making a near-duplicate. Picking such a name in a link, a mention or **New entity** uses the existing page too.
- Creating a paper page from a citation, a PDF, an audio recording or an OLT item never overwrites a page that already has that name; the new page gets `(2)`.
- Logseq and Obsidian import: `[[…]]` in code, inline code and comments stays text; `[[]]` and damaged links stay text; a title written as `[[X]]` imports as `X`; links to journal titles (`[[2023-01-12 Thursday]]`, `[[2023_08_24]]`, `[[20220812]]`, `[[Jan 12th, 2023]]`) become dates; `[[#Page 1]]` and `[[Note#Section]]` open that section; `[[folder/Note.md]]` links to **Note**.
- Pages written by the app no longer differ in whether their header lists the kind as a tag.
- Merging, renaming and deleting a page, and `tylog dedupe`, record where old links should now point, for link repair.
- Merging duplicates refused a page the app itself wrote before kinds became tags (a person page with `tags: ()`): "The page header could not be separated safely from its body." Such pages now merge.
- Namespace migration no longer splits a title that ends in a unit, such as `avg speed km/h`, into a page `h` under a new page `avg speed km`.
- Vault check no longer reports links to missing pages for `[[…]]` inside code blocks, comments, a note's title or its import file name, such as `if [[ "$STATUS" == "1" ]]` in a bash snippet. Links in Logseq properties (`author:: [[X]]`) still count. The index rebuilds once on first start.
- Linked references: a link to a section whose heading contains parentheses showed raw Typst source as its excerpt; it now shows the link text.
- Typst on the phone and the Mac failed with "Content hash … out-of-sync" in every locally built app since early November: the native library was older than the app. Builds now refuse that.
- PDFs built in the app used one regular face for bold and italic text; they now use Libertinus bold and italic, as `typst compile` does.
- Search: a page whose title matches exactly is listed first.
- Search: a page whose title starts with or contains the query is listed above pages that only mention it in the text, however often.
- Thesis files in search: a project file is titled from `#set document(title:)` or its template's `title:` (the main file was listed as "main"), headings like `= #text("…")` show their text, and the main file lists its chapters under **Contains**.
- Links: `[[Page#` also finds the page by the start of its title (`[[Agriculture in Alentejo#`).
- Typing into a new, never-saved daily while a sync ran could file a conflict "Nextcloud deleted; this device changed" although nothing was deleted.
- A thesis PDF built in the app now syncs within seconds instead of waiting for the next full sync.
- Launch: a vault with an extension (mount) indexed twice on every start, and the check showed a "Rebuilding index" bar; it now runs one quiet check. Built PDFs upload without pressing Sync now.
- Opening a PDF that has no paper page offers **Just read**; Cancel used to close it unopened.
- Preview: a citation key in both the thesis bibliography and `zotero.bib` no longer stops the preview.
- Tapping a PDF or file attachment opens it; only audio attachments did.
- Reader: a long-press in a PDF shows Copy and Select all; on phones it greyed the whole page. Passages in a note show their page and quote instead of an id, and the Text view reads as paragraphs instead of the PDF's broken lines.
- Reader: the Passage saved message leaves on its own instead of covering the page buttons; saving the same words twice keeps one passage; a note made from a passage opens on top with a short title.
- The `tylog index` LaunchAgent ran an October build and overwrote the app's index every 15 minutes with an older format.
- A pasted Markdown list with `+` bullets becomes a bulleted list. It stayed plain text and showed as a numbered list.
- A Markdown table copied from a web page or chat app, with an empty line between rows, now pastes as a table. It stayed as raw `|` text.
- Link review: a word inside Typst code (such as `#tylog` in an attachment line) is no longer offered as a link.
- Graph, Network: when only part of the vault fits, the banner says how many notes are shown out of how many.
- Graph: changing a filter keeps the current picture until the new layout is ready, instead of a spinner.
- Graph, Voronoi map: the selected note is outlined at once, the bar names the note's cluster instead of its tag, a topic keeps the same colour as in All files, Uncategorized is grey, and a refresh of the notes no longer resets the zoom. If the map cannot be drawn it now says so and offers **Retry** instead of loading forever.
- Graph: a tap picks the nearest node, so a note next to a large tag circle can be selected.
- Graph: Focused with no note open shows the same 40 topics as Overview.
- Graph: two notes that link to each other are joined by one line, and the bar says **Linked both ways**.
- Graph, Timeline: the line from the day a note was added is now called **Added on**, not Links.
- Graph, Overview: lines between topics are called **Shared notes**, not Same tag, and are thicker when the topics share more notes.
- Search: a page found by both keyword and meaning search is listed once, not twice.
- Search: each result says why it matched, e.g. **Person · alias “Алешандрэ”** or **Article · text, 3 hits**. Different pages with the same title show their folder (or file name) so they can be told apart. Tasks with the same text show their day or page.
- Search, Tree view: a parent shown only to place a match is greyed and says **contains N matches**.
- Search: a page whose title or alias is exactly what you typed comes first (the page **Lighting** was fifth for "Lighting", under longer titles). A result found through a longer word ("lights" in "lightstrip") now says **text, N hits** too.
- Search, Tree view: results keep the search order instead of A–Z, and each match shows why it matched.
- Editor: a ``` code block stays one block. A line inside it that starts with `=` or `-` is code, not a heading or a list, and Enter, Backspace or typing next to a code block is no longer undone. Backspace at the start of a code block no longer turns its first word into the code language, which hid that word in the PDF.
- Editor: typing or pressing Enter just before a table or other code chip that sits right under another code block is no longer undone.
- Phrase notes: names written in Cyrillic keep their usual spelling (Алешандрэ → Alexandre), speaker names are translated too, the reasons under **Changes** are in Russian, and a phrase or clip that failed is tried again at the next nightly run (up to 3 times).
- A link after a web address on the same line (`#link("https://…")[…] #tylog.ref-note(…)`) was invisible to merge, rename and task edits, as were links and tasks inside `#table` cells.
- Merging duplicates: a kept page with the short header of bulk-created pages, or two pages imported from different sources, no longer stops the merge.
- Namespaces: Logseq pages named `a___b` are treated as `a/b`, both by **Namespaces** and by new Logseq imports, also when a part has a dot or is long (`bbc___block4.1`).
- Vault check: pages of kind **Paper**, chapters, Typst files, audio notes and kinds from your own ontology are no longer reported as unknown kinds.

## 0.26.4+183

### New

- Pasting a Markdown table into a note turns it into a Typst table, and selecting one in the editor offers **Make table**. Plain tables now show as a table in the note instead of a "Table" chip.

## 0.26.2+181

### Fixed

- Windows: "Update & restart" installs the new version. The updater could not see the app close and never swapped the file. Versions before this one still need a one-time manual install.

## 0.26.1+180

### New

- Questions about Portuguese. Tag a question with `#pt-ask` (or `#pt-ask-audio` to hear the replies) and the Mac worker answers it in a note in "Meu português": what it means, a table of replies with pronunciation and translation, and the one to use. The day page links to it.


### Fixed

- Every bottom sheet has a title, and its rows and search field line up with it.
- One search field everywhere: Library, Search, Settings, "From whom?", the note picker and Citations. It has a clear button.
- When something fails to load, the screen says in plain words what went wrong and what to try, with a Retry button where one exists. The technical message is behind "Details".
- Dialogs put Cancel first and name the main button after what it does. The timer that ran too long asks "Discard" or "Stop and keep".
- "Which text?" marks the text on screen. "From whom?" shows recent people under "Recent". The tag sheet reads "Add to this day" and "Remove tag".
- Empty and error screens have a larger icon, and the title no longer moves when loading ends.

## 0.26.0+178

### New

- Personal Portuguese phrases. End a logbook line with `#pt`, or `#pt-audio` for a spoken version, and the Mac worker writes a practice note with the text in Russian, English and European Portuguese. A line written in Portuguese gets a corrected version and the list of changes. A dialogue (one line per speaker, `Name: text`) is read with two voices, and a tagged voice recording uses what was said. The notes collect in the module "Meu português".
- AI connections in order of preference. A task can list several connections; the worker asks the first and moves to the next only when one fails. A ChatGPT or Claude subscription can be a connection through its command-line client, with no API key. Set in `ai.json` (`priority`); there is no settings screen for it yet.

### Fixed

- Pasting a list makes a list. It used to become a paragraph with the dashes kept as text.
- Audio note summaries are written in the language of the recording. Short Russian recordings got an English summary under "Summary ru".
- Saving AI settings in the app keeps the connection order of the translate task.
- The Mac workers run from `~/.tylog/worker` (`tool/install_worker.sh`). Started from the repository they waited for a macOS folder permission after every `uv` upgrade and stopped working.

## 0.25.0+177

### New

- Ontology. Kinds can extend one another (`is_a`) and properties can have a type, range and limit. A field of application adds one file under `_system/settings/ontology/`, or ships in a module pack. Violations appear in Problems.
- Domain kinds are link targets: a `lab` that is a `place` is offered and linked like a place, and the New entity dialog shows its inherited fields.

### Fixed

- A page named exactly as you wrote it now links instead of going to review when other notes merely contain the word.
- Duplicate merge keeps the words you wrote in links, keeps every alias of the kept page, and works on pages created in bulk.

## 0.24.1+176

### New

- Links that could not be saved are visible. Processing lists them with the reason (and the HTTP status and a short message when the site gave one) and a Retry button. The journal and the Today page show a muted "couldn't save <site>: <reason>" line with Retry under the link.
- Reddit posts can be saved: the title, text, link and top comments are read from the post. If Reddit blocks the request the job says so instead of failing silently.

### Fixed

- Task lines no longer show a gap when the text wraps onto a second line.

### Changed

- Vault maintenance scripts for finding and cleaning junk articles.

## 0.24.0+175

### New

- Lab loans in plain sentences. Write "student 20239876 took QUEST 3 [2] home until Friday" in the day note and the review shows one card per line. "Track as loan" turns the line into a task with a running clock, shown as "out 1 h" with its due date, and "Returned" closes it.
- Return dates come from phrases ("until Friday", "weekend" means next Monday) in English, Portuguese and Russian.
- A warning appears before you lend something that is already out.
- Each piece of equipment keeps a loan history with totals: hours out, loans by purpose and who borrowed it. `tylog loans` prints the same from the command line without touching the vault.
- Unit numbers need no brackets: write "Quest 3 unit 1", "Quest 3 1" or "first Quest 3" (also "#1", "№1", "no. 1", Portuguese and Russian ordinals). The printed label form "QUEST 3 [1]" still works.
- Equipment is found by name, alias and colour, so "the yellow Quest 3" finds the right unit. When two units fit, a "Which one?" chooser asks.
- Review: "Skip line" hides a line you do not want suggestions for. "Accept all" counts only the cards you can see.

Loans need an equipment catalogue in the vault: notes of kind `equipment`. The app does not create them.

### Changed

- The review sheet opens at full height and scrolls as one page, with no empty day headers.
- Enrichment prompts are smaller and cached, so reviews are faster.
- A loan is not a work timer: the work-timer bar ignores loans, and a loan and a task can run at the same time.

### Fixed

- A nickname you choose once for a person ("Зак", also "Заку", "Заком") is remembered, and a hand-written alias works the same.
- Names match whole words only: a note called "Закупка на 2019" is no longer offered for "Заку". Real inflections ("Андрея" for "Андрей") still match.
- Task cards show clean task text and add the person as an assignee without changing the task.
- Loan start times are stored in UTC like every other clock, so durations are right outside the UTC timezone.

## 0.23.3+174

### Changed

- Built with Flutter 3.50 (Material imports moved to `material_ui`), file_picker 12.3, Gradle 9.3.1 and Android Gradle Plugin 9.1.1.
- CI pins the Flutter version so a new stable cannot break builds unreviewed.

## 0.23.2+173

### Fixed

- A link saved as an article is replaced by a link to the new article as soon as the article is ready, on every device and in today's note. An article with no title links with the site name instead of empty text.
- YouTube articles get their title from the video page instead of an empty one.
- A corrupt vault list is reported at startup instead of silently starting empty.
- Enrich feedback that could not be written is kept and retried.
- Update downloads are also checked against the digest published with the release.
- A file too large to read on Android shows an error instead of crashing.

## 0.23.1+172

### New

- Graph map: rename a top-level cluster. Select a note on the map and use the
  pencil in the bottom panel; names are kept in `_system/clusters/names.json`
  and an empty name restores the automatic one.

### Fixed

- Graph map no longer shows a "journal" cluster or names clusters after
  structural tags (journal, daily, inbox, years); a map drawn from an older
  cluster snapshot no longer stays grey.
- Obsidian import of `key:: value` frontmatter no longer leaves `: ` in titles
  and tags; `tool/repair_obsidian_headers.py` repairs notes imported earlier.
- AI and audio settings are no longer rewritten from empty when reading the
  settings file fails; calendar settings writes no longer overwrite each other.
- The reading log is added to the day note's current text, so an edit made in
  between is kept.
- A corrupt `vaults.json` no longer stops the app from starting (the file is
  kept as `vaults.json.corrupt`).
- GitHub requests, the Nextcloud login poll, article image downloads and the
  Typst check in note merge now time out instead of hanging.
- A failed vault-move rollback and a failed enrich-feedback save are reported
  instead of ignored.
- Long notes: comparing the editor with a saved or synced copy is about seven
  times faster; images are not re-read on every keystroke.
- Android: the sync service stops cleanly at the system time limit; a
  cancelled background sync is no longer retried as a failure.

### Internal

- CI also runs the Typst plugin's Rust tests and the Python tool tests;
  `make release` commits only the version files.

## 0.23.0+170

### New

- Entity kinds define their own fields in `_system/settings/kinds.json`
  (`fields`); new built-in kind `equipment` (location, serial, status).
- Logseq-style `key:: value` lines at the top of a page become aliases,
  part of and properties (index v18, cheap re-derivation).
- One details editor: "Edit details" (header pencil, More > metadata) edits
  title, kind and `key:: value` lines; parents keep their page id.
- Entity header is collapsed by default (title, kind, Part of / Contains,
  Details); phone header actions are one icon row.
- Fill info: entity pages ask the enrich worker for a draft from Wikipedia
  (pt/en/ru) using the kind's template; drafts are reviewed in Incoming and
  only add missing properties and new sections, with sources.
- Screenshots with an explicit date become "Tasks and dates" in Incoming; a
  dated item with a time becomes an event page in Calendar.
- Event pages: "Add to Google Calendar" (prefilled link, no sign-in).
- Kanban: + in TODO adds a task to the page (shown at once); an empty board
  explains how tasks arrive. Boards drop the Tree view; the whiteboard has
  "Add contained pages".
- Incoming: cluster changes read as topics with sample tags; suggested tags
  can be added, not only removed, and show whether they are applied.

### Fixed

- Page text stays visible when Linked references is open (it shrank to
  nothing on phones).
- Search keeps working after an index update (it was empty for minutes on a
  phone while every note was re-read).
- The inline linker never links inside Typst code (a `#tylog.task(` call was
  broken on one day); marker suggestions skip code lines.
- Adding or removing a tag keeps the day's other suggestions.
- Duplicate merge accepts pages with labelled links and tasks, drops the
  removed page's title heading and skips empty sections.
- Board card previews no longer show the raw header.

## 0.22.0+169

### New

- Graph opens Focused on the current note (2 hops, busy hubs not expanded);
  Overview, All files, Timeline and Voronoi sit in the mode menu.
- Graph explains why a selected note is connected (link, backlink, same tag,
  suggested link). Suggested links show dashed, with Accept/Reject in the
  graph; the decision goes to the enrich feedback ledger.
- Voronoi and graph share the selected note.
- Knowledge states (ADR 0002): feedback rows carry `proposed_by` and
  `confidence`; desktop auto-writes are logged as `auto`.
- Incoming: "Run suggestions now" and "Recluster now"; cluster
  rename/merge/split proposals with Accept/Reject.
- `tylog cluster <vault>`: stable cluster labels (Jaccard matching), writes
  `_system/clusters/snapshot.json` and `proposals.json`; changes apply only
  after an accepted decision. The app reads the snapshot. LaunchAgent template
  `tool/launchd/org.tylog.cluster.plist` (not installed by default).

### Fixed

- Graph no longer jumps on filter changes; Fit animates; zoom clamped
  0.3-3x; plain-language legend; Hubs chip removed.

## 0.21.1+168

### New

- Bot vaults: a bot folder (schema 1) mounts read-only under Extensions,
  its drafts appear in Incoming, decisions go to the bot outbox
  (docs/plans/2026-11-05-bot-vaults/contract-v1.md; bot side behind
  BOT_VAULT_ENABLED in Amadora-News-Bot).
- P2P harness (debug, test builds only): streamed, resumable, hash-verified
  folder transfer; full 2.46 GB vault Mac -> P30 in about 6 minutes.

### Fixed

- Incoming opens with far less memory (+138 MB -> +8 MB on 10k notes).
- Namespace convert ignores articles, screenshots, audio and dailies.
- Old auto-Mentions block writer removed; legacy blocks self-heal on save.
- Note writes refuse revision records and broken metadata at note paths.
- GitHub board moves reconcile from the repository listing.
- Board tests stable under load (CI).

## 0.21.0+167

### New

- Entities: every page can be a person, place, project or custom kind with an
  icon; "Part of" links (many parents, Logseq namespaces convert to them);
  entity pages show Contains, a Timeline and one Board with Kanban,
  Whiteboard and Tree views.
- Boards: drag tasks between columns; free whiteboard with text, notes,
  images, links and frames; GitHub repository issues on the Kanban (moving a
  card updates the issue); OpenLabTwin rooms and stock on the whiteboard.
- `@Project @fixit text` lines become issues on the project board.
- Extensions: GitHub sign-in (device flow), read-only extension vaults from
  GitHub or folders, weekly pack update check; OpenLabTwin under
  Extensions > Sources.
- Incoming is the one review place: mention suggestions with a "Who is …?"
  chooser (candidates, search, new page, ignore), audio task and date
  proposals, OCR rows, OpenLabTwin bookings, vault health findings.
- Shared WhatsApp/Telegram audio asks "From whom?" and links the person.
- Settings > Maintenance: duplicate finder and merge, namespace convert,
  vault health report (also nightly on the Mac).
- MCP server (`tylog mcp <vault>`): search, notes, backlinks, tasks,
  Incoming, health, daily append, add task, propose mention.

### Fixed

- Typing on a day page no longer closes the keyboard (links inside task
  text, old auto-mention blocks); a broken line now shows "Open Source".
- Notes can no longer be overwritten with internal revision records.
- Auto "Mentions" blocks are gone: links go on the name, tags to the header.
- People already in the vault are recognised (case forms, Cyrillic/Latin,
  surnames, plain note pages); audio language comes from the text.
- Timestamp button scrolls to the new line; while typing only the text and
  toolbar are shown.
- Startup rescan on a 10k-note vault 46 s -> 15 s (P30); Incoming, Journal,
  boards and mention matching no longer scale with the whole vault.
- Journal tasks: compact rows with plain checkbox icons; OpenLabTwin listed
  in Settings; Incoming lists all pending bookings and new ideas.

## 0.20.8+166

### New

- Processing screen (More > Processing, badge while work runs): queued,
  running and failed jobs with Retry; every add action says "Queued — see
  Processing".
- Audio and screenshot notes share one Text view: Comments · Text ·
  Properties, original and translation side by side, long-press to copy a
  line, Copy all, Export (Markdown or PDF) and Open as page (an editable
  page per language, linked back). Screenshots get ru/en/pt translations of
  their text (last 7 days automatically, older on request).
- Songs: tagged music is transcribed whole (choruses kept), the language is
  detected from the lyrics, the note takes "Artist — Title", and the summary
  explains what the song is about.
- Editor: Tab / Shift-Tab and toolbar buttons indent and outdent lists.

### Fixed

- Search opens the page you tapped, not today; audio notes show as Audio and
  open on the audio screen; text from screenshots is found by search.
- @ autocomplete no longer hangs, keeps its list steady, doesn't cover the
  line, and lists "new page" first.
- Screenshots library defaults to newest first, no grouping, and remembers
  your choice.

## 0.20.7+165

### Changed

- Audio notes: Summary, Scenes and References exist in Portuguese, Russian
  and English and follow the language you pick on the note screen; picking
  the original language (PT) shows the original text alone.
- Scenes and References fold into one line each, so the transcript starts
  right under the header; the side-by-side switch is a chip aligned with the
  language chips. (In 0.20.6 the switch and language chips seemed to do
  nothing because their effect was below the scene list.)

## 0.20.6+164

### New

- Audio notes, new pipeline: recordings are cut at pauses, music and applause
  are marked instead of being transcribed as words, and each line is one
  sentence. Two recognition engines run on the Studio PC; where they disagree,
  a second pass picks the better text and never adds words neither engine
  heard. Lines that stay doubtful are marked "(?)".
- Every recording ends with its text in Russian, English and Portuguese.
  Translation sees the summary, a glossary of names and the previous lines;
  a review pass retranslates weak lines; failed lines are marked instead of
  left in the source language.
- An audio note gets a Summary, Scenes and cultural References (marked AI),
  written in Russian; a Context section you fill in (programme, cast) improves
  names on Re-process.
- Audio note screen: original and translation side by side, one compact row
  for language and view, Summary/Scenes/References that seek on tap, and a
  Re-process action. Your edits to transcript or translation lines are kept on
  re-runs.

### Fixed

- The audio note screen no longer shows "No transcript yet" while a long
  note is still loading.

## 0.20.5+163

### New

- Today has an Incoming strip: new screenshots, voice notes and ideas wait
  there until you add them to today, schedule them for a day or dismiss them.
- The graph filters notes by source (daily, note, screenshot, audio, article,
  event), with a count on each chip.
- Settings pages for AI, Audio processing and Calendars have a "This device
  only" switch: those settings then stay on this device and are not synced.
- On a day page, incoming screenshots and linked references fold under one
  "More" row with counts, so the day's text has the screen; link suggestions
  stay visible.
- OpenLabTwin (staff): sign in with an emailed code; requested bookings and
  new ideas show up in Incoming, approved bookings on the Today agenda.

### Fixed

- A recording started from the power button, the Quick Settings tile or the
  shortcut now lands in today's log as a player card.
- While you type, the Agenda row steps aside too, so the editor has the
  screen.
- Mac: with the window closed TyLog keeps sharing note history with your
  phones (it paused until the window was opened again).
- Memory: indexing a changed note no longer loads every recording, PDF and
  machine file into memory (phone stayed at 650-860 MB after an update or a
  big sync; now settles under 300 MB). The semantic-search model unloads
  after a minute idle.
- Windows: the updater ends a TyLog process that does not quit within 8 s,
  retries the file swap and writes `%TEMP%\tylog-update.log`.

## 0.20.4+162

### New

- Swipe the date in the app bar to step to the next or previous day.
- The calendar outlines the day you have open, so it reads differently from
  today.
- While you type, the screenshot strip, linked references and mentions step
  aside so the editor has the screen; they return when the keyboard closes.

### Fixed

- A journal line that starts with a marker's name as plain text ("fixit ...")
  is now offered for filing, and accepting it turns that word into the link
  instead of writing "fixit fixit". The suggestion reads "Tap to link as fixit".
- TyLog is no longer offered as a speech-recognition app in Android settings.

## 0.20.3+161

### New

- TyLog can be your Android digital assistant: pick it under Settings >
  Apps > Default apps > Digital assistant app, and a long press on the power
  button (or the assistant gesture) opens the recorder and starts an audio
  note. The same action is a Quick Settings tile ("Record audio") and a
  long-press shortcut on the launcher icon.
- An audio note whose transcript came back empty says so and offers
  "Transcribe again".

### Fixed

- Transcribing a raw `.aac` recording produced an empty transcript marked
  done (the decoder read it as 0 seconds and the language was guessed as
  "nn"). The worker now converts through ffmpeg when that happens and fails
  the job with a message if the audio is still unreadable. The worker runs from
  the repository checkout, so each machine that runs it needs a `git pull`.

## 0.20.2+160

### New

- Links in the day log become articles, and each link then points to its
  article.

### Fixed

- Screenshot notes opened in Read mode have a back arrow again (the view had
  no app bar of its own, so there was no way back).
- Audio notes open on the Mac again when the app's cache folder was cleared
  ("Could not load audio: PathNotFoundException"); waveforms too.

## 0.20.1+159

### New

- Markers: Links learns which journal lines you file under a marker page,
  such as `@fixit` for problems to fix. Set `markers` in Settings > AI >
  Links' task (`tasks.enrich.markers`, e.g. `["fixit"]`); the model sees your
  latest filed lines as examples and the ones you rejected as
  counter-examples, and the Mentions strip offers "fixit? <line>". A tap puts
  the link after the dash and time, the way you write it; x teaches it.
- The worker can also read `notes/` (Logseq pages), cuts very long pages to
  fit the model, waits instead of doubling up with a running worker, and
  `tool/enrich_report.py` summarizes what the whole vault mentions.

### Fixed

- Tag chips: tapping the word opens "Remove tag" (the small x was easy to
  miss and the word did nothing).
- The `// tylog:auto-entities` line is drawn small and faint in the editor.
- A page just created from "+ name" no longer comes back as a chip, and a
  double tap records one decision.
- The Mentions strip takes at most a fifth of the screen and scrolls.
- Worker: a model another job swapped out on the server is loaded back;
  markers named by title are kept; failed days retry the next day.

## 0.20.0+158

### New

- Links from your day log: a model on your server reads each day and lists
  the people, places, projects and topics you mention; TyLog decides which of
  your pages each one means and adds the sure ones as links (and tags you
  already use) in a `Mentions` block at the end of the day. A strip under the
  day note confirms ambiguous names ("Катя → katiazhuravlinova?"), unlinks,
  removes tags, and creates pages for new people. Your text changes only when
  you tap. Every decision is remembered: a confirmed first name links by
  itself next time, and who appears with which project or place tells two
  people with the same name apart. Settings > AI > Links picks the server,
  model, a fallback server and when it runs. Needs the Mac worker
  (`tool/enrich_worker.py`); phones only write when you tap.
- New entity: Kind is a list of the standard kinds plus every kind already in
  your vault; type a new one to add it. The fields follow the kind: email for
  people and organizations, address for places and organizations, a link or
  map URL for every kind.
- Graph > Timeline shows the articles you opened or finished, joined to the
  day each was added, last opened and finished (Opened and Finished filters).
  Finishing an article now records the day. On phones the timeline is a list,
  newest day first, each article on its own line with its added / opened /
  finished dates under the title.
- Settings has a search box ("ocr" finds Screenshots), and wide windows show
  the list and the open page side by side.
- Trashing an article keeps its source link in the reading log line, so it can
  still be found.

### Fixed

- The clock button always adds a real `- HH:MM` list item above the
  `== Reading` section (continuing the journal list there). Before, it joined
  the Reading list, or, after plain text, was saved as an escaped `\-` line
  that showed a literal dash.
- Library > Screenshots no longer loads hundreds of thumbnails at once: on the
  P30 opening the tab went from 646 MB to 279 MB, and scrolling stays near
  330 MB instead of climbing past 800 MB.
- Read articles no longer disappear from the timeline behind thousands of
  added ones.

## 0.19.4+156

### New

- Windows: a single `TyLog-windows.exe` with nothing to install. The first
  start of each version unpacks once into your local app data; later
  starts are instant. It updates itself like the Mac app (checks the latest
  release, verifies the download, replaces the file and restarts). Windows
  SmartScreen asks once ("More info" > "Run anyway") because the file is not
  code-signed. Sync uses the built-in Nextcloud/WebDAV sync.
- Screenshot notes open in a picture-first view: on wide screens the picture
  fills the left column and the title, app, tags, Description and Text
  scroll on the right; on phones the picture fills the screen with a
  pull-up panel for the text. Edit opens the normal editor.
- Settings is a short list of groups (General, Calendars, AI, Sync and
  storage, Maintenance, About) with their own pages and AI subpages
  (Servers, Audio, Articles, Screenshots). Device-only settings say
  "This device" or "This Mac".

### Changed

- Screenshots "Right after it is added" also runs the nightly catch-up,
  which retries anything that failed during the day.
- An API key saved for a server in the app is also handed to the Mac's
  background scripts (`~/.tylog/keys.json`).

### Fixed

- Screenshot thumbnails no longer flicker on every sync and index update.
- A calendar list arriving with a sync is shown at once.

## 0.19.3+155

### New

- Today's Agenda is a timeline: events from all calendars in time order
  with start and end time and the room, past events dimmed, events running
  now tinted, and a dot that moves through the day.
- Calendars: add any number (Google Calendar and Microsoft Outlook via
  their ICS links, an IADE preset for classes and/or the lab schedule, or
  any other ICS link). None by default. The calendar list syncs to every
  device; downloaded events stay on each device.
- Screenshot OCR can be set from any device; the Mac applies it within a
  minute and shows what it runs.

### Changed

- The title bar shows only the date (tap it for the calendar); the day
  arrows are gone and the back button's place is always kept, so the date
  no longer jumps or shrinks when switching days.
- Status lines show readable times ("today 03:01").

### Fixed

- The Agenda showed every IADE class of the day (183) on devices where the
  class group had never been saved.
- Screenshot processing on the Mac stopped after a mode change: the agents
  were removed and not reloaded when launchctl reported a spurious error.
- A calendar list arriving with a sync is shown at once, not after a
  restart.

## 0.19.2+154

### New

- Fold list subtrees, Logseq-style, in the editor and reading view: tap a
  bullet to hide everything under it (tasks included); a folded bullet shows
  ▸. Fold state is kept on this device only; the note is never changed.
- Collapse an image to a thin strip (image toolbar in the editor, button in
  the reading view), also per device.
- Search results open scrolled to the match with a 2 s highlight, in the
  editor and the reading view, screenshot notes included. Coming back to
  Search keeps the query and results.
- AI servers: "Add server" offers local servers first (Ollama, Unsloth
  Studio, LM Studio), then cloud ones (OpenAI, Claude, Gemini, Mistral,
  OpenRouter). API keys are kept in the OS secure storage, never in the
  vault; tasks without a chosen server never use a cloud one.
- Sync: "WebDAV (any server)" next to Nextcloud (https; large files in one
  PUT).
- Screenshots (Mac): pick the scripts folder in Settings; uv is found
  automatically; the status line shows the pipeline's health.

### Performance

- Search memory on the P30 (9.8k notes): 570-597 MB right after a search ->
  353-371 MB; ~270-317 MB idle. The index is loaded on the first query,
  stored in packed arrays (540 -> 175 MB loaded) and released after 60 s
  without queries. First search ~3 s instead of up to 57 s.
- Database search covers every note on every device (the Mac had 103 of
  9.8k); the first fill no longer blocks searches.

### Fixed

- Opening a search result no longer shows a black screen (phone) or Today
  (Mac); results from imported notes open the right note.
- Unknown words no longer match every note (false hits for 'пробежка').
- A past year's date in the title bar was squeezed to a few pixels next to
  the back button.
- Calendars have no built-in feeds; a blank URL turns a feed off (existing
  vaults keep theirs).
- WebDAV: edits made on another device were missed on plain WebDAV servers.

## 0.19.1+153

### Performance

- External-folder (SAF) vaults: the vault lock and sync log moved to app storage and
  a few startup reads skip the busy queue (A24: lock write 7.6 s -> 10 ms).
  Moving such a vault to app storage is still the big win (A24 startup sync
  9-10 s -> 1.7 s).
- Startup on the P30 (9.7k notes, app storage): today's note 0.46 s, note list
  1.7 s, startup sync 3 s (was 22 s); A24: 0.22 s / 0.9 s / 1.7 s. The startup
  sync checks the server first and leaves the full local check to the first
  poll, so it no longer competes with the index check.
- An unchanged vault is no longer re-indexed and rewritten on every launch: a
  save killed mid-write left a dirty marker that kept one note re-parsing, and
  12 re-derived notes counted as changed (markers older than 10 min are now
  cleared; notes compared by content).
- Startup sync on a large app-storage vault: 22 s -> 7 s (P30, 19.5k files).
  Local file listing runs as one batch in a background isolate (14 s -> 5 s),
  shared revision files already read are skipped across launches (~4 s), and
  local-history cleanup runs at most every 6 h instead of on every 60 s poll
  (12 s each).

### Fixed

- Journal no longer turns every day into a grey box when a saved scroll
  position collided with the agenda section's open/closed state.
- Mac with Nextcloud Desktop (no in-app account): the app now publishes and
  ingests entity revisions every 60 s; before, it never shared or received them
  (Mac: 99 unpublished revisions shared, 119 phone revisions received).
- Back navigation: Journal, Library (all tabs), Search, Graph, Preview, Source
  and Split view now show a back arrow, and the Android back gesture returns to
  where you came from (a note opened from Library goes back to Library, then
  Today) instead of closing the app.
- Android: if the app opens while a background sync runs, the background run
  stops between files and hands over, instead of blocking the app's sync.
- Android: background sync is re-registered after reboot and app updates, and
  the Sync screen shows a "Background sync may stop" notice with a Battery
  settings button when Android may stop it (with the Huawei steps).
- Search: a note whose title contains the whole query is listed first.
- Sync screen: shows "App storage" instead of an internal path and hides a
  recovery backup that no longer exists.
- Uninstalling a module also removes its now-empty folders.
- Transcription worker: optional speaker labels (`--diarize`, open speechbrain
  model, no account): "- 00:04 [S2] text" when two or more speakers are found.
- Android: the background sync job no longer runs while the app is open; an
  overdue job firing at launch held the vault lock and made every app sync
  fail for ~2 min.
- A recording made from Library > Audio opens at once and shows in the list;
  before, Save waited for a full index refresh (on large folder vaults it
  looked like nothing happened until a restart).
- Machines running the transcription worker stay shown as online for 15 min
  (the worker now refreshes its status every 4 min).

## 0.19.0+152

### Performance

- Opening the app shows today's note in under a second and the full note list,
  agenda and library from the cached index in ~2 s (P30, 9.7k notes: was 36 s).
  The fresh scan runs in the background and no longer waits for the startup sync.
- A running sync no longer shows "Indexing…" in the library and agenda.
- Returning to the app (from a picker, share or another app) polls the server
  instead of running a full sync; switching notes no longer rescans inline;
  uploads of your own edits no longer trigger a whole-vault rescan; worker
  heartbeats from other machines no longer trigger a rescan every minute.
- Android vaults can live in app storage (plain file access instead of the
  Storage Access Framework). New vaults default to it; Settings > Vaults >
  ⋮ > Move to app storage copies an existing folder vault (verified, original
  kept as backup). P30 test vault: cold start to fresh index 1.0 s.

### Changed

- Audio shared into TyLog (voice recorder, call recordings) now offers "Save as audio note"
  as the default: the file is copied natively without loading it into memory and
  becomes an audio note, so it is transcribed like a recording. "Attach to today"
  remains.
- Audio recording uses a speech preset (16 kHz mono, 32 kbps, ~4 kB/s): a 90 min
  call is ~22 MB instead of ~86 MB.
- Recordings can run up to 4 hours. Every 20 minutes the take is cut (gaplessly,
  on an AAC frame boundary) and saved as its own audio note named by its start
  time, so each part syncs as a normal file, transcribes on its own and survives
  a crash.

## 0.18.1+151

### Added

- Module packs can ship waveform peaks next to audio (`<file>.peaks`) so lesson
  audio shows its waveform on first open.
- A pack names its progress unit (Settings > Modules shows "0/72 lessons").
- Reschedule and Uninstall of a module show a progress dialog.

### Fixed

- Search no longer fails with "Search failed" right after launch when semantic
  search is on (the query embedder ran before the native library was ready).
- Reschedule no longer marks a note you edited as untouched, so Uninstall keeps it.
- Vaults list shows a readable path for folders picked through Downloads.

## 0.18.0+150

### Changed

- One design system: shared tile, section and sheet components; one icon per
  meaning; component themes and tokens.
- More drawer fits one screen (Switch, Create, This note, Views). Maintenance
  tools moved to Settings > Tools; Settings has five sections (General, AI and
  processing, Storage and sync, Tools, About).
- Library tabs share one toolbar (search on every tab, one filter-chip row,
  counts on Notes kinds) and one empty-state layout; article rows keep the
  title at full width.
- Sheets share one frame; two-action dialogs say Cancel; deletes use one red
  confirmation; notices go through one snackbar helper.
- The insert sheet is "Add to note", its button is first in the editor dock;
  Split is in the view-mode menu; search results show readable kinds.

### Added

- Light / Best presets for transcription and translation quality.
- Articles and Screenshots can use a server and model chosen in Settings.
- Settings > Modules lists installed course packs with task progress and score
  counts; Reschedule moves open lesson due dates to a new start date. Updating a
  pack removes files it no longer ships (unedited ones only).
- Search also covers the bundled format and module-pack documentation.
- Module authoring guide and manifest JSON schema in `docs/modules/`.
- Vaults list shows a readable folder path instead of a raw content URI.

## 0.17.3+149

### Added

- Share images, audio, PDFs and other files to TyLog from any Android app; the
  share sheet offers "Attach to today". Shared links offer "Save as article"
  (fetch and convert the page) or "Add link to today"; plain text only offers
  "Add to today".
- Settings > Audio > AI: servers (add, edit, test), model pickers for
  translation, and the connection status of your worker.
- Light / Best presets for transcription and translation quality (Settings > Audio).
- The article worker reads its server and models from the synced AI settings.

### Fixed

- Saving AI settings no longer erases other tools' tasks in `ai.json`.
- Settings reads no longer wait behind indexing (audio settings load in ~1 s).

## 0.17.1+147

### Fixed

- `@` mention and `/` command suggestions opened as a one-row strip at the very
  top of the screen. The editor limited the popup to sit above the status pill,
  and since 0.16.0 that pill moves to the top while the keyboard is open.
  Only pills docked at the bottom limit the popup now.

## 0.17.0+146

### Added

- **AI quality settings.** Settings > Audio shows which computer is processing
  ("Anas-MBP online") and a Fast / Balanced / Best choice for transcription
  and translation, with the model it maps to. Stored in
  `_system/settings/ai.json`; the worker obeys it and writes a heartbeat to
  `_system/workers/`.
- **Phone landscape layout.** Navigation moves to a side rail, the app bar is
  slimmer and Agenda opens as a sheet, so the note stays visible.
- Processing mode is one choice (only when I ask / right after it is added /
  on schedule) for audio and screenshots.

### Fixed

- UI stalls during indexing and sync: Unicode normalisation of sync paths got a
  fast path and the sync state is cached instead of being decoded on every
  poll (300-690 ms freezes down to about one per few minutes).
- Translation always uses Ornith (loaded on demand) instead of whatever model
  the server happened to have loaded; the job records which model was used.

## 0.16.0+145

### Added

- **Compact audio chip.** Original name (left), alias (right) and transcript /
  translation status icons on one line, play and waveform on the next.
  Tap the line or long-press to open the full screen; tapping an icon opens
  that tab. Status is read from the note file, so it is correct while the
  index is still building.
- **Audio screen tabs:** Comments, Transcribe, Translate, Properties. Properties
  has an alias, tags and file info (format, size, sample rate, average
  bitrate, waveform samples). The player is one grid-aligned row (time left,
  back / play / forward, speed right).
- **Automatic processing.** Settings > Audio: "Transcribe automatically" and
  "Translate automatically" are separate switches; languages are a short list
  (default ru, en, pt) with an "Add language" menu. Run "right after it is
  added" and/or "on schedule" (daily time); "Process now" forces one pass.
  Screenshot OCR uses the same controls (both modes can be on together).
  A scheduled run stays open until all transcripts and their translations
  are done.
- **Full text in every selected language.** The worker detects the languages
  spoken; a single-language recording is its own version in that language, a
  mixed one gets a clean translation into every selected language.
- Translate tab: one row of language codes (RU, EN, PT), missing ones are
  tappable "+", an icon-only menu for any other language.

### Changed

- Magic > Audio records or imports straight into the open note; the chip
  appears at once and the file/note are written in the background with
  "Saving… / Saved" messages. Images and files attach the same way.
- Audio playback and chip status reads use a separate queue, so they no longer
  wait behind the startup index or sync.

### Fixed

- Sync / index status pills no longer cover the editor tool row while the
  keyboard is open; they move to the top.
- The screen now reloads when a transcript or translation finishes.
- Older audio chips with a leading `/` in the path open again.
- Waveform: always drawn (stretched to 64 bars, decoded from the file when
  no peaks are stored); the playhead no longer jumps.

## 0.15.0+144

### Added

- **Translate transcripts.** After a transcription the audio screen knows the
  detected language and offers chips: the original, finished translations,
  and a Translate menu (ru, en, pt, uk, es, fr, de, it). A translation is a
  `== Translation <lang>` section with the same timestamps. The worker uses
  `large-v3` for transcription and the local Studio model for translation.

### Fixed

- The playhead no longer jumps: position updates come at ~30 fps instead of
  every 200 ms (card and audio screen).

## 0.14.4+143

### Changed

- Attaching an image or file works like audio: the chip (or picture) appears
  as soon as you pick it, the copy into the vault runs in the background, and
  "Saving X…" / "Saved X" (or the error) is shown. The name-collision check
  no longer waits behind the startup index.

## 0.14.3+142

### Fixed

- A recording's player card now appears the moment you stop recording; the
  file and its note are written in the background and the card plays from
  memory until then.
- Audio inserted into a note takes its own line and moves the text after it
  down.
- The waveform is always drawn: any resolution is stretched to 64 bars with
  quiet takes scaled up, and files without stored peaks (older recordings,
  lesson audio) get them decoded when the card appears.
- Recording shows elapsed / maximum time and a scrolling live waveform.

## 0.14.2+141

### Fixed

- Audio would not start while the startup sync and index ran: its file read
  queued behind thousands of index reads and the sync writer. Playback reads
  now use their own queue. The play button shows a spinner while loading.

## 0.14.1+140

### Added

- **Audio in the note.** Magic menu (and `/`) > Audio: record or import, and a
  player card (waveform, play/pause, time) lands in the open note, e.g. today's
  page. The expand button opens the comment/transcript screen.

### Fixed

- Tapping an older audio chip did nothing: its path had a leading `/` that the
  opener rejected.

## 0.14.0+139

### Added

- **Audio section.** Library > Audio (also More > Audio): record or import a
  file. Each recording is a note named by its timestamp
  (`Audio 20261014-153042`). The player has a waveform you can drag, play and
  pause, 10 s skips and 0.75x-1.5x speed.
- **Timestamped comments** on any audio, SoundCloud style: the time is where
  playback was when you started typing. Tap a comment to jump there. Comments
  are plain note text, so they sync and search like any note.
- **Lesson audio gets comments too.** Tapping an audio chip in any note
  (including course lessons) opens that file's player and comments; the first
  open creates a linked audio note.
- **Waveforms for mp3, m4a and other imports** are decoded by the phone's own
  codec on first open and kept in the note.
- **Transcript tab** with a Request transcription button. It queues a job in
  `_system/jobs/transcripts/` for a local worker
  (`tool/transcribe_worker.py`, contract in `docs/audio-transcription.md`);
  results appear as timestamped lines you can tap.

### Changed

- Record audio moved out of the attach menu into the Audio section.

### Fixed

- Tapping an audio chip opened the Typst editor instead of playing.

## 0.13.0+138

### Added

- **Audio notes.** Attach menu: Record audio (up to 25 minutes, saved as
  m4a under `assets/audio/`) or choose an existing audio file. Tap the
  audio chip to play. Needs the microphone permission on first record.
- **Module packs.** Settings > Install module opens a `.tylogpack`
  (data-only zip), asks for a first-lesson date, and installs notes, audio
  and one dated task per lesson into the vault. Reinstall updates only
  unedited files; uninstall removes only unedited files. Spec in
  `docs/modules/PACK-SPEC.md`; `tylog pack-validate` checks a pack.

## 0.12.4+137

### Fixed

- **Opening the app no longer re-scans the whole vault.** Builds after
  0.12.2 preferred an older shared index over the phone's own current one,
  so every launch re-derived every note (about three minutes with empty
  lists on a large vault). Never published.
- **Typing right after launch no longer leaves the vault unindexed.** The
  startup index run cancelled the scan your first save had started and
  nothing restarted it, so Library showed "No notes yet" until the next
  launch. A vault without an index now reads "Indexing…", never empty.
- **Task rows fit one line of chips on narrow phones.** Unset dates and
  normal priority show as icons; set dates show icon and date.
- **Back closes an open task popup** instead of leaving the app.
- **A server outage reads "Nextcloud server is unreachable (530)"**, and the
  sync pill shows plain text ("Uploading changes") instead of engine names.
- **Task chip popups in lists fit their rows** and stay above the bottom bar
  and the keyboard.
- **Long-press on a task checkbox** opens the status menu as a popup beside
  the line and no longer starts a text selection.
- The pill after an index rebuild reads "Index rebuilt"; the check counts
  stay in the vault check.
- "Continue reading" on Today moved inside Agenda, so Today has one header
  row.

## 0.12.3+136

### Fixed

- **Text you were still composing on the keyboard is saved when you leave
  the app,** and a save no longer waits behind a sync.
- **An unreachable server fails a sync at once** (was 50 seconds of retries
  inside one run); the next run retries.
- The status line no longer says "changes saved" while a save is pending.
- Tasks and the Today agenda show "Indexing…" while the index is rebuilt,
  instead of "No matching tasks".
- **A failed save is shown** above the editor with a Retry button, instead
  of failing silently.
- **Typing no longer switches the editor** when a note grows past the
  long-note limit; the editor and focus stay for the session.
- Cancelling vault setup shows "Choose vault" instead of an editor that
  cannot save.
- A journal day that failed to load, and a failed search, offer Retry.
- **A database error no longer deletes a new note.** If saving to the index
  fails, the file on disk is kept, marked for re-indexing, and the error is
  shown.
- **Revision history grows about sixty times slower while typing.** A
  revision less than a minute old that has not been uploaded yet is updated
  in place instead of adding one per autosave. Existing histories are not
  shrunk.
- The record of this device's own uploads is bounded to the newest 32
  versions per file.
- **Changing a chip in a task list no longer clears the task's other
  fields.** Since 0.12.0, setting the priority from Today, Tasks, Journal,
  Calendar or Search erased the due date, scheduled date and repeat; setting
  one date erased the other and the repeat. Editing in the note was not
  affected.
- **Leaving the app saves the page even when a sync is busy.** Before, the
  last keystrokes could be lost if Android closed the app first.
- **Emptying a plain Typst file without a TyLog header no longer deletes it.**
- **A sync that changes only formatting is no longer overwritten** by the next
  edit in the rich editor.
- **"Keep remote" on an open note** now shows the kept text; the next edit no
  longer saves the old version back.
- **Resolving a conflict keeps what you typed** while it waited for the server.
- **The repeat picker belongs to the task it was opened on.** It closes when
  the caret leaves that task or you type something else; it can no longer
  set a repeat on a different task.
- **Repeat, due and scheduled can be cleared:** each picker has a "none" row,
  in the note and in task lists.
- **Editing across two paragraphs keeps the formatting** of the text you did
  not touch.
- **A failed background sync is retried by Android** instead of being
  reported as done.
- **Background sync never asks for a foreground service** after the app has
  left the screen.
- A server file restored to an older date is downloaded (servers without
  ETags).
- Database revision conflicts name the affected note instead of being
  ignored.
- The vault check reports task records with a wrong envelope, missing
  required fields, and impossible dates. The envelope check applies to
  notes as they are next compiled; this update does not recompile the vault.
- Tasks read by the fallback scanner keep their custom properties, and
  attachment paths written with a leading slash are treated as vault paths.

### Removed

- **Rows that took space at the top of screens:** the Tasks search field is
  now an icon that opens the field; the "New note / New entity" row is gone
  from Library lists that have notes (still in More and on an empty list);
  Undo/Redo in long plain notes moved into the app bar; the Idea row shows
  only on idea notes.
- **The "Add task…" field above Today and Tasks.** It took a row of space;
  type `TODO ` on any page instead.

## 0.12.2+135

### Fixed

- **A line typed right after the app starts keeps its state.** In the first
  minute after a cold start, a page reload that finished while you were
  typing could replace the line you had just created: a new task lost its
  checkbox and commands until the next save. A reload now never replaces
  text edited while it was in flight, and creating a task no longer waits
  for indexing.
- **`/due` works on a freshly typed task** and the date field shows its
  suggestions.
- **Backspace removes an empty task again,** with or without a due date.
- A task with chips is followed by normal line spacing.
- Saved pages end with exactly one newline; adding and removing tasks no
  longer leaves blank lines behind.

## 0.12.1+134

### Fixed

- **No false sync conflict while typing.** A second sync run could start
  before the first had saved its state and then report a conflict against
  this device's own upload, leaving the page unsynced until resolved by hand.
  Runs for one vault no longer overlap, and a server copy that matches this
  device's last upload or an earlier local version is never a conflict.
- **Task popups show their rows.** The command list, date suggestions and
  priority list were blank or cut off with the keyboard open; the list now
  sizes to its content and opens above the line when there is no room below.
- The caret stays at the end of the task text after picking a date.
- No blank gap between task lines that have chips, and chips of a
  scrolled-out line no longer paint over the page header.

## 0.12.0+133

### Added

- **A task line shows its state.** Status glyph (☐ todo, ◐ doing, ☑ done,
  ☒ cancelled) and, beside the line, priority, due or scheduled date, repeat
  and time spent. Tap one to change it in the same popup the commands use.
- **One task row everywhere.** Today, Tasks, Journal, Calendar, Search and
  saved queries show the same row: tap to complete, long-press for all four
  statuses, the same chips. Journal, Calendar and Search rows were read-only.
- **Quick add** on Today and Tasks: type a line, it becomes a task on today's
  journal page.

### Changed

- The play/stop button is gone from task rows: Doing runs the timer. Stop on
  the running pill returns the task to Todo.
- The "All" filter shows everything, including cancelled and older done
  tasks.

### Fixed

- A task changed from a list or by sync now updates in the open editor.
- The Typst-help Task chip inserts a unique id each time.

## 0.11.9+132

### Added

- **Tasks are typed, not filled in.** `TODO `, `[] ` or `[ ] ` at the start of
  a line, or `/todo`, turns the line into a task with no dialog. Enter starts
  the next task; Enter on an empty task returns to plain text.
- **Commands on a task line:** `/todo` `/doing` `/done` `/cancel`, priority
  `/a` `/b` `/c` `/urgent`, `/due` and `/scheduled` (`/deadline`), `/repeat`.
- **Typed dates.** `/due` opens a date field in the popup: type `fri`,
  `tomorrow`, `завтра`, `15.10` or `+3d` and pick from the list; the calendar
  icon opens the grid picker.
- **Ctrl/Cmd+Enter** cycles todo → doing → done. Long-press the checkbox for
  all four statuses.
- **Doing runs the timer.** Setting a task to Doing starts its clock; leaving
  Doing stops it. Starting another task returns the previous one to Todo.

### Fixed

- Ticking a repeating task in the editor records one occurrence instead of
  ending the repeat.
- Removing a task's checkbox with Backspace is one undo step that restores
  the task with all its fields.

## 0.11.8+131

### Fixed

- **A journal page is never saved without its header.** Using the timestamp
  shortcut on a day that had no page yet could save only the timestamp line,
  leaving a broken page that later cleanup could treat as empty and delete.
  The page template is now always loaded and saved first.
- **A broken journal page is repaired, not replaced.** An existing page with
  no header gets its header back with the text kept, after an undo copy is
  taken in `.tylog/undo`.
- Writes made right after a sync now go through the normal save queue.

### Internal

- Groundwork for the tasks redesign, not yet visible: one writer for task
  fields, one status transition (Doing runs the timer), and a date-words
  parser for English, Russian and Portuguese.

## 0.11.7+130

### Added

- **Images are blocks you can size and place.** An attached image now splits
  the paragraph at the cursor and sits on its own line. Tap it for a toolbar:
  size (S / M / full width), alignment (left / centre / right), move up or
  down, delete. Size and alignment are stored in the note as plain Typst, so
  the PDF matches. Images already in notes are left as they are until you
  change them; an image inside a list item stays inline.
- **Crop.** The same toolbar opens a crop screen (free, 1:1, 4:3, 16:9). The
  result is saved as a new file beside the original, which is kept.
- **Task timer.** Tasks in Library > Tasks and the Today agenda have a
  start/stop button, the running task shows in a floating pill with its
  elapsed time, and a task's total tracked time appears on its row. One timer
  runs at a time. A session under 30 seconds is dropped (with Undo); stopping
  a timer left running for too long asks whether to stop now or discard it.

## 0.11.6+129

### Fixed

- **A note written just before the server crashed is no longer deleted.** An
  upload the server acknowledged and then lost (a crash or restore) left the
  file missing remotely; the app read that as another device's deletion and
  removed its own copy. An upload now counts as proof only after the server
  lists the file again; until then a missing file is uploaded again.
- A folder listing cut off mid-response is rejected. Files missing from a
  truncated listing could be treated as deleted on the server.
- Before sync deletes or overwrites a local file whose content the server
  never confirmed, it keeps a copy under `.tylog/undo/sync-…` (30 days).
- Typing `@` to mention a note no longer stalls the keyboard on a large
  vault: the lookup scored every note again inside the sort (about 390 ms
  per keystroke at 5,000 notes on a desktop, now about 1 ms).

### Changed

- **Journal lists journal pages only.** The "Coming up" card and the empty
  days created for past events are gone; a day's events sit behind one
  collapsed "Agenda" line.

## 0.11.5+128

### Fixed

- **A sync conflict on a note's revision record no longer sticks forever.**
  When two devices wrote the same record and one then added a newer
  revision, the conflict could never clear, and that device ran a full sync
  every 20 seconds instead of a cheap check. Such conflicts now resolve
  themselves when one side's revision descends from the other; records that
  really diverged still wait for review.
- An upload race on a revision record no longer records a conflict between
  two identical copies.

## 0.11.4+127

### Changed

- **No more periodic full vault walk on Android.** Once a minute TyLog checks
  only the folders that contain subfolders (29 of 1,870 on the test vault)
  instead of re-reading every folder every five minutes: 9.5 s down to about
  1 s on a Huawei P30. A full walk still runs every 30 minutes and whenever
  the app is opened. A file another app rewrites in place while TyLog stays
  open is noticed at that walk.
- Index passes no longer read sync revision records as Typst inputs (7-9 s
  down to 1 s per pass on a Samsung A24).

## 0.11.3+126

### Changed

- **Much faster indexing on Android.** After a change, TyLog re-reads only
  the folders it wrote to instead of the whole vault (index pass: 13 s down
  to 3.5 s on a Huawei P30, 39-64 s down to 10 s on a Samsung A24). A file
  changed by another app while TyLog stays in the foreground is noticed
  within five minutes; changes made while TyLog is in the background are
  noticed when it is opened.

### Fixed

- Closing a vault no longer reports an error when the search cache cannot be
  written.

## 0.11.2+125

### Changed

- **Faster sync.** Changed Nextcloud folders are listed concurrently (about
  7 s down to 5 s per sync on a Huawei P30).
- The sync trace times every stage of the index pass.

## 0.11.1+124

### Changed

- **Faster indexing after a change.** The search index is no longer rewritten
  to disk after every changed note (about 7 s per change on a Huawei P30). It
  is kept in memory and saved at most every five minutes, and when the app
  goes to the background or closes.
- The sync trace records how long each index stage took.

## 0.11.0+123

### Added

- **Live Nextcloud updates.** While TyLog is open, servers with push support
  notify it of changes within a second or two; the sync that follows still
  takes several seconds. Other servers keep the usual 20-second check.

### Changed

- **Smaller Android download.** The APK is 85 MB instead of 204 MB; it now
  contains only the 64-bit ARM build.
- Mac releases also refresh the local note indexer and its Typst package.

### Fixed

- Existing `@` and `[[` matches appear before the new-page option, so Enter
  links the matching note instead of creating a stray page.
- Calendar event links resolve after creation, and long chip titles wrap
  without overlapping lines.

## 0.10.2+122

### Fixed

- **`@` and `[[` ignore accents.** Typing `@eti` now finds "Ética"; before,
  a class or note with an accented name only matched when typed with the
  accent.

## 0.10.1+121

### Fixed

- **Vault images stay out of the Android gallery.** TyLog writes a `.nomedia`
  file at the vault root and asks Android to rescan the folder, so screenshots
  and attachments already listed in the gallery disappear from it. iOS needs
  nothing: the Photos app never reads an app's files.

## 0.10.0+120

### Added

- **Sign in with browser.** The Connect Nextcloud screen can open your
  server's login page and receive an app password by itself (Login Flow v2).
- **Large files upload in pieces.** Files over 10 MB use chunked upload and
  resume after an interruption.

### Changed

- **One revision per editing session.** Repeated saves of a note update a
  single revision file instead of adding one per save.

### Fixed

- Sync bugs found by a new three-device soak test: stale or orphaned
  conflict records, leftovers after renames between Unicode forms, and
  entries for server files that no longer exist.

## 0.9.5+119

### Changed

- **Phones reuse the Mac's index without re-reading notes.** An index pass
  over 6,700 notes takes about 15 s on a P30 (was 42-58 s), and only notes
  edited on the phone are parsed there.
- **Deletes arrive faster** (12 s on a P30, was 31-41 s).

### Fixed

- Search opens while the index is rebuilding.
- Internal revision files no longer raise sync conflicts.

## 0.9.4+118

### Fixed

- Linux and Windows desktops publish the shared index too (0.9.3 limited it
  to macOS, which also broke the release build).

## 0.9.3+117

### Fixed

- **Sync kept working only by accident.** The 20-second check for server
  changes was blocked while the index scan ran (about 150 s on a phone), so
  a change could wait minutes. Indexing now runs separately (measured on a
  Galaxy A24: edits arrive in 0-7 s, deletes in about 40 s).
- Old conflicts on article job files resolve themselves and no longer make
  every check re-list folders.

## 0.9.2+116

### Changed

- **Sync is near-instant between open devices.** A change on the server now
  reaches a phone in seconds (measured on a Galaxy A24: edits 0-9 s, deletes
  11 s; before 44-104 s). Routine checks no longer rescan the whole vault or
  list the whole server.
- **One shared index.** Phones reuse the index the Mac publishes instead of
  computing and uploading their own 8 MB copy; stale index files from old
  installs are removed.

### Fixed

- Conflicts on machine-written article job files resolve by themselves.

## 0.9.1+115

### Changed

- **Faster sync between devices.** A saved note uploads about 3 seconds
  after you stop typing, without scanning the whole server first. While the
  app is open it checks for changes every 20 seconds with one request, and
  only re-lists folders that changed (one request instead of ~12,900 entries
  when nothing changed).

### Fixed

- **Notes lost to an interrupted save on Android are restored** from the
  hidden copy the save left behind.
- The Notes tab no longer has a screenshot filter; screenshots live in the
  Screenshots tab grid.

## 0.9.0+114

### Added

- **Classes and lab on any day.** The Today agenda follows the day you are
  viewing; an empty day shows the next class and jumps there on tap. The
  Journal lists each day's classes, lab sessions and consultations, plus a
  "Coming up" block for the next seven days.
- **Link a note to an upcoming class.** `@` finds classes and lab sessions
  from a week back to two weeks ahead; picking one creates the event note
  once and links it.
- **Screenshot categories.** Screenshots group by category with filter chips.

### Fixed

- **Search finds words inside screenshot text**, including partial words.
- **`@` popup:** "Create page" is first, and the popup sits below the line
  you are typing so the text stays visible.

## 0.8.6+113

### Fixed

- **Sync no longer re-downloads hundreds of files every time.** Compressed
  downloads stored a different version tag than the server listing reports,
  so each sync fetched the same ~350 files again (minutes on slower phones),
  delaying your edits. A repeat sync now transfers nothing.
- **An edit made while the keyboard was mid-word could wait forever to sync.**

### Changed

- **Screenshot cards are square images** with the time and app on a dark
  gradient at the bottom.

## 0.8.5+112

### Fixed

- **No gaps between screenshot rows**, and the Mac shows the same grid.

## 0.8.4+111

### Changed

- **Screenshot cards are square**, so more fit on screen.

## 0.8.3+110

### Fixed

- **Screenshot cards show a real title.** Untitled screenshots use the first
  sentence of their description; the time and app line has no stray dots.

## 0.8.2+109

### Fixed

- **The date in Today and Journal fits.** It reads "Mon 5 Oct" and shrinks
  to fit instead of "Mon, Octob…".
- **Screenshots are a grid of cards.** Image, a readable title, and time
  and app; status and rating are in the card's menu, and the filters sit in
  one scrolling row. Works with large system text.
- **Old sync conflicts on files that are no longer synced disappear.**

## 0.8.1+108

### Changed

- **Today shows one Agenda.** Today's classes, lab slots, consultations and
  tasks, with overdue tasks in a collapsed group and a link to all tasks.
  Agenda and Continue reading start collapsed, so your note comes first.

### Fixed

- **No more "Custom Typst" chip on every daily.** TyLog's own import line is
  hidden like the rest of the note header.
- **Opening the app no longer creates a conflict on today's note.** Today's
  note is written when you first type, and an untouched copy yields to the
  real one from your other device.
- **Finder's `.DS_Store` and similar files no longer sync.**

## 0.8.0+107

### Added

- **Idea hub ideas live in TyLog.** Student ideas from openlabtwin arrive as
  idea notes (AI title, summary, keywords, links to matching ideas) with a
  dated History; the day view shows what happened to ideas that day.
  Approve or archive in TyLog and the hub follows. Mark your own note as an
  Idea and the hub normalizes and matches it, writing the result back.
- **Consultations students book with you** appear in the agenda and the day
  view, each with a note ready for what you discussed.

## 0.7.0+106

### Added

- **Your classes and the lab schedule are in the agenda.** Settings ▸
  Calendars takes the IADE timetable (filtered by your group) and the lab
  calendar. Classes and lab slots show in Today, the journal day and the
  calendar, also offline. Open one, or link it with `@`, and TyLog creates
  a note for it to write what was asked or discussed; it is created once and
  reused, and a changed or cancelled lesson keeps your text.

## 0.6.0+105

### Added

- **Share a link to TyLog.** Android's share sheet offers TyLog: "Save as
  article" queues the link and the Mac worker turns it into an article note
  using the Studio model; it shows as "queued" in Articles until done. "Add
  to today" puts the link in today's note.

### Changed

- **The clock in the top bar always writes into today.** From any screen it
  opens today's note and starts a new "- HH:mm" line.
- **Today opens with Agenda and Tasks collapsed**, so your note comes first.

## 0.5.4+104

### Fixed

- **The Mac app no longer crashes when you quit.** Quitting could free the
  database while background work still held queries, which macOS reported
  as "TyLog quit unexpectedly". The app now saves, stops sync and indexing,
  and closes the database before it exits (at most three seconds).

## 0.5.3+103

### Changed

- **Tasks is an agenda, not a list of everything.** Open tasks are grouped
  into Overdue, Today, Upcoming by day, Later and No date (by project,
  collapsed); recently done tasks sit in a collapsed section. Filter by
  Open, Done or All, by project, or by text. Undated tasks from daily notes
  sit under "From journal", grouped by month, newest first.
- **The Voronoi map opens quickly.** Communities appear first; a cell's
  notes are laid out when you zoom into it, and very large cells show their
  biggest notes plus a "+N more" cell that opens the rest as a list.

## 0.5.1+101

### Fixed

- **Sync no longer stops at a compressed file.** Cloudflare sends small JSON
  files gzip-compressed; the download check compared the unpacked file with
  the compressed size and called it truncated, so every sync failed at the
  same file and never finished. Compressed downloads now pass.

## 0.5.0+100

Screenshot capture, in-app semantic search, a PDF reader, and a quieter sync.
Everything since `v0.4.4+99`, including the move to durable local storage.
No forced note re-index: database schema 9 adds its path index automatically.
Semantic search needs a one-time model download and an initial embedding pass.

### Added

- **Screenshots have their own shelf.** The `screenshot` kind has inbox,
  kept, acted and archived states, plus a rating. Library groups captures by
  source app or month; the day view shows thumbnails in capture-time order,
  and the calendar marks days with screenshots.
- **Screenshot OCR has settings.** Off, Watch, Schedule and Process now
  control the existing Mac OCR producer through a launch agent; Android sends
  a run request through the vault. The settings show the producer's last run,
  pending work, duplicates, sensitive skips and errors.
- **Time is a magic action.** `/time`, `/now` and `/current time` insert
  `HH:mm`; the day page also offers a quick `- HH:mm ` capture line. `/image`,
  `/photo` and `/picture` find the attachment action.
- **Semantic search runs in the app.** Maintenance ▸ Semantic search offers
  the model download, then indexes notes incrementally with visible progress.
  Search combines keyword and meaning-based matches, works while indexing,
  and opens cited notes or the matching passage in a version-checked PDF.
  Interrupted embedding work resumes rather than starting over.
- **PDFs open in a reader.** Text and image-only pages render in the app;
  protected files ask for a password and let you retry or cancel. Highlights
  survive reopening, sync as revisions, and travel in portable exports.
  Replacing or re-indexing a PDF reattaches matching highlights; ambiguous
  anchors are offered for review and reassignment.
- **The graph can be shared as SVG.** Export SVG sends the visible bounded
  graph through the platform share sheet.

### Fixed

- **Sync no longer deletes accented filenames on macOS.** Nextcloud's NFC
  spelling and a local NFD spelling could look like a rename, causing sync to
  write and then delete the same APFS file. Names now compare canonically
  while disk operations keep the real local spelling; ambiguous names stop
  visibly instead of being merged.
- **Server locks and temporary failures are retried.** HTTP 423 and 429,
  common 5xx failures and Cloudflare 520–530 responses get a bounded retry
  window instead of aborting immediately. Concurrent uploads also wait for
  their shared destination folder to finish being created.
- **Edits made outside TyLog are checked before a download.** A same-size,
  same-timestamp change could evade the cached listing and be overwritten.
  Sync now checks the actual bytes and preserves a conflict when needed.
- **Resolving a conflict waits for a running sync.** The row says it is
  waiting instead of refusing the tap while background polls hold the vault.
  Concurrent conflict-record writes no longer overwrite one another.
- **A failed save keeps the editor open.** Opening another note or switching
  vaults requires a successful save. Task, status and rating changes use the
  open buffer, so a later autosave cannot undo them; stale operations from a
  previous vault no longer publish into the newly selected one.
- **Search updates when indexing finishes.** An open search reruns against
  the new index, saved searches no longer overwrite each other or leave stale
  chips, and opening a result deleted since the search fails visibly.
- **Inserted images appear in preview and export immediately.** Asset loads
  belong to the note that requested them, and PDF export waits for its files.
  Reports load their selected notes and dependencies rather than the whole
  vault, and show preparation progress and failures.
- **Stopping indexing no longer strands the worker.** Closing or switching
  vaults completes outstanding work; late-stage cancellation is honoured.
  Failed syncs only refresh the index if local content changed, and startup
  no longer repeats a scan already completed by sync.
- **Long-note editing keeps pending changes and undo.** The editing window
  flushes before navigation, preserves focused undo, and resets its history
  when the source changes. Closing the PDF password dialog no longer crashes
  during its exit animation.

### Changed

- **Autosave sync is calmer.** Typing triggers at most one autosave sync every
  two minutes; closing a note or backgrounding still syncs immediately.
  Brief automatic-sync failures show "Offline — changes saved, will sync";
  repeated failures still surface an error.
- **Preview fits the screen.** Compiled Typst uses a continuous page that
  refits on resize or rotation, including plain daily notes without the TyLog
  template. The view-mode menu gives Edit, Read, Preview and Source their own
  icons.
- **PDF page size is an export setting.** Settings offers A4, Letter, A5 and
  Legal for both note sharing and report PDFs, independently of the preview.
- **Managed themes upgrade to v2.** Unmodified v1 copies upgrade automatically,
  including those missing the final blank line. Customized themes are kept;
  they need to adopt the preview/export inputs to follow the new layout.
- **Semantic indexing spends less time looking up paths.** Schema 9's path
  index replaces repeated full-table JSON scans; a 6,500-note resync fell from
  59 to 10 ms. Pending chunks are recounted every 16 batches, model sessions
  are reused, and a leaner tokenizer reduces memory use on Android.
- **Large vaults do less work on the screen thread.** Startup cache decoding
  moves off it, note lists and pickers use bounded pages, and keyword search
  uses incremental SQLite FTS. Long notes edit through a bounded window;
  graph layout is capped at 200 nodes and 500 edges and cached per mode.
- **Note edits have durable local revisions.** Creation and edits are recorded
  atomically in SQLite, with a persistent publication queue, conflict-aware
  revision receive, resumable imports and portable recovery snapshots.
- **Heading levels and saved-search deletion have tap controls.** Neither
  needs a long-press to be discovered.

## 0.4.3+98

An audit of the 0.4.x batch, several of whose findings were created by that
batch's own fixes interacting. No re-index.

### Fixed

- **"Keep Nextcloud's version" could delete the file it offered to keep.** A
  conflict whose remote was deleted keeps its last known content as evidence,
  and the dialog was showing that as a live side. When it happened to contain
  more than the local file, the dialog preselected it and promised "Keeping it
  loses nothing" — while resolving it deleted the local file. The record is now
  authoritative about which sides exist.
- **A conflict could be deleted while you were still holding an edit.** The
  self-heal that removes spurious conflicts compared two *frozen* copies rather
  than the file as it stands. Edit a note, have another device upload the older
  copy, and the conflict vanished with your edit never reaching the server.
- **Background sync stopped for the whole vault over one conflict.** The
  foreground stopped doing this in 0.4.0; the background service kept it — the
  unattended path, and the one that caused the original four-hour stall. It was
  self-perpetuating, because the repairs that clear such a conflict only run
  inside the sync it was blocking.
- **A bulk resolve could report successes it had not performed**, including
  "Resolved 3" over a vault with no connection configured. It now refuses
  visibly and counts only what actually landed.
- **A failed save is no longer discarded** when you keep typing. The write had
  not reached disk, but the error was dropped and the editor still showed a
  save as pending.
- **A note whose formatting could not be read no longer keeps old metadata
  under the new file's identity** — it described one version of a note while
  claiming to be another, was never re-read, and was shared with your other
  devices in that state.
- **Search stops disagreeing with the index it was built from.** Its documents
  are cached against note content, so a change to how tags are derived never
  reached them.
- Index sharing is more careful about provenance: entries whose origin cannot
  be vouched for no longer travel to other devices as though they were current,
  and stale shared indexes that could never be read are now cleaned up.
- The desktop CLI stopped rewriting both indexes on every run, and `tylog
  dedupe` now reads note metadata properly before deciding what to delete.
- Housekeeping no longer gives up after the first file it cannot touch, and the
  background service cleans up after itself rather than leaving it for the next
  time the app is opened.

## 0.4.2+97

Resolving a sync conflict stops being a guessing game. No re-index.

### Added

- **Resolve all.** A backlog of conflicts takes one choice applied to every
  file, reindexing once at the end rather than once per record. Nothing is
  preselected and the confirmation says plainly what is lost — a bulk
  keep-local can discard whatever the other side added to every file at once.
  Offered only for more than one conflict; a single conflict is a decision, not
  a chore. A batch that fails partway stops and reports what actually resolved.

### Fixed

- **A resolve says it is working.** It is a network write plus an index
  refresh, and for all of it the row stayed identical to one nobody had tapped.
  The row now shows its own progress, and the resolve reports as soon as the
  remote write and cleanup land instead of waiting on a full rescan plus a
  queued repeat — the ten minutes that made a working resolve look broken.
- **A moved remote is re-decided, not refused.** A conflict record freezes the
  remote ETag, so on a vault with a live producer it goes stale constantly, and
  every resolve threw "Nextcloud changed again". It now refreshes and compares
  the bytes you were actually shown: a file re-uploaded with identical content
  proceeds, and only genuinely different content stops — saying so, rather than
  telling you to go run a sync.
- **A failure is never invisible.** Two separate mechanisms hid sync errors:
  the status ranked "Syncing…" above them, and any pending conflict discarded
  them outright. Errors now have their own place on the Sync screen.
- **Conflict rows are keyed by file**, so a list that refreshes under your
  finger can no longer move a different record under the tap.
- **The search index is no longer rewritten when nothing changed** — ~43 MB
  encoded and ~12 MB written on every no-op scan, on two of the four paths that
  save it.

## 0.4.1+96

Three fixes for a class of problem 0.4.0's own schema bump exposed on the
device an hour after release: index donors are shared files, and the code that
prunes them and the code that syncs them disagreed about what a deleted one
means.

### Fixed

- **A device no longer deletes another device's index donor.** The P30 dropped
  its unusable local replica seconds after the desktop had replaced it with a
  readable one, and the next sync read that absence as a user deletion and
  removed the desktop's donor from Nextcloud — the one file the whole fleet
  needed to skip the version-10 recompile. Sync now refetches an absent cache
  file instead of propagating it, and pruning someone else's donor requires it
  to have sat untouched for seven days.
- **A shared cache file is never a conflict.** A prune racing its own
  republication, or two devices simply holding different derived indexes,
  produced a conflict over a file nothing user-authored ever touches.
- **A conflict already recorded on a donor clears itself**, rather than
  outliving the fix that stops new ones being made — the sync loop skips a
  conflicted path before reaching anything that knows a donor is regenerable.

## 0.4.0+95

Sync stops freezing over conflicts nobody made, an index bump stops costing the
whole fleet a recompile, and the numbers behind both are measured rather than
guessed.

**This release forces one re-index** (index version 10) — the last one that
will. Run `tylog index` on the desktop first and the phones pick the result up
from its donor instead of recompiling.

### Added

- **Sync records where its time goes.** Every terminal trace event now carries
  a per-stage profile. First real numbers, P30 / 11,610 files / a pass that
  transferred nothing: `scan-local` 9.3 s, `list-remote` 5.6 s,
  `prepare-remote-folder` 1.2 s, and the entire per-file loop over all 11,610
  files **96 ms**. That retired two planned optimisations before they were
  written — both targeted half a percent of the cost.

### Fixed

- **One conflict no longer suspends the whole vault's sync.** Five conflicts,
  none of them files the user had edited, left the A24 695 articles behind for
  four hours. The sync loop already skipped conflicted paths individually; only
  the poll gate was vault-wide.
- **A conflict whose remote was deleted can be resolved.** It compared the
  record against a missing remote and threw on every attempt, while the only
  code that could repair the record ran solely when the remote still existed.
  The escape was deleting the record by hand over adb.
- **Append-only conflicts resolve themselves.** When one copy is the other plus
  an appended block, the longer side wins — lossless by definition, counted as
  repaired and named in the trace. A genuine two-sided edit still stops for
  review.
- **The resolve dialog no longer defaults to destroying the newer side.** It
  preselected keep-local unconditionally; on one real daily note that would
  have silently deleted an appended line. A default is offered only where it is
  provably lossless, and each side is described against the other rather than
  in raw byte counts.
- **A not-yet-synced image no longer costs a note its metadata.** A note whose
  `#image()` target had not arrived could not compile, so it fell back to the
  source parser — 432 of 4,225 notes (10%) on the mid-sync A24 against 18 on
  the fully-synced P30.
- **A stray keystroke no longer strands a daily note.** Removing the character
  failed forever, leaving a 2-byte file nothing could clean up and the editor
  permanently dirty — which also disabled idle maintenance and the midnight
  rollover.
- **Temp files from interrupted writes are swept**, after an hour untouched so
  an in-flight write is never disturbed.
- **The vault is no longer walked twice per sync**, and the root folder is no
  longer re-created on every run to be told it already exists. The no-change
  pass fell from 21–25 s to 5.9–9.8 s.

### Changed

- **A derive-only index bump costs a re-derivation, not a recompile.** Versions
  6, 7, 8 and 9 were every bump this index has ever had and none changed the
  Typst query, yet each made every device recompile the whole vault — 14.2
  minutes for 5,086 notes on the P30. The query version and the index version
  now move independently, and entries carry the queried half they need to be
  re-derived from. Donors (schema 4) survive such a bump instead of being
  deleted.

## 0.3.0+94

Indexing gets cheaper, the journal shows today again, and the desktop starts
pulling its weight. No re-index is forced by this release.

### Fixed

- **Journal opens on today.** Five daily notes have no `date:` in their header,
  and the feed sorted on `date ?? path` — so their key became
  `daily/2026/08/…`, and `d` sorts above `2`. Every undated note outranked every
  dated one, which is why the journal sat on 08-17 with today six entries down
  in a list that loads one day at a time. The same five were missing from the
  calendar entirely. The day is now derived from the path, on both the scanner
  and the read paths, so it needs no re-index.
- **The day arrows respond immediately.** Each `<` / `>` press did five storage
  round-trips (save, mkdir, exists, write, read) queued behind any running sync,
  with the date frozen until they finished — so people pressed again — and every
  day merely passed through left an empty daily note behind. The label now moves
  on the tap, presses coalesce, and only the day you land on is created.

### Changed

- **Rebuilds stop repeating work.** A rebuild re-read and re-decoded the whole
  index (1.65 MB gz → 8.82 MB plain, ~13k objects) even though the worker
  already held it, then re-encoded and re-hashed all of it just to decide
  whether to write. Both are now skipped when nothing changed. The search index
  also stops re-tokenising every task and attachment document on rebuilds where
  no note changed.
- **WebP images are no longer read during indexing.** The placeholder trick
  shipped in +93 covered png/jpg/gif/svg but missed webp — 598 files, 38.6 MB of
  the 50.4 MB still pulled through storage on any changed note. The inspect
  payload is now 11.3 MB across 35 files. Measured on a real device: a
  donor-seeded rebuild of 6,214 notes fell from 211 s to **172 s**, with
  metadata quality unchanged (20 fallbacks).
- **The desktop can publish an index for the phones.** `tylog index` now writes
  a donor under a stable per-machine id, and prunes donors this build can never
  read — `_system/index/` syncs, so those were downloaded by every device
  forever (5.7 MB of dead weight on the real vault). A scan also reports what it
  reused from other devices, so the feature can no longer fail silently.

## 0.3.0+93

Performance floor, linking that just works, and kinds-as-tags. One forced full
re-index on first open (index schema v9) — with the indexing fix below it takes
minutes, not hours. No note file is rewritten by anything in this release.

### Fixed

- **Cold indexing is orders of magnitude faster on the native path.** Every
  note inspection re-serialised the entire vault's support files — 854 MB of
  `assets/` — across the FFI boundary. Three stacked fixes: the file set now
  crosses once per scan instead of once per note (measured on the real vault:
  15.6 → 3,600–5,100 notes/min per-note inspect cost, A/B in
  `integration_test/vfs_base_files_bench_test.dart`; issue #54's ~25 notes/min
  ≈ 2.2 h cold rebuild becomes minutes); the handoff is streamed in 48 MB
  chunks (one message carrying the whole vault was a single contiguous
  allocation that aborted the app on the P30); and images travel as valid
  1×1 same-format placeholders — a metadata query only needs `#image()` to
  resolve, and its records are layout-independent, so the vault's real
  image bytes are never read or shipped at all. The placeholders are
  compile-verified against the typst CLI in tests (broken bytes would
  silently degrade notes to the fallback parser). Measured on the Huawei P30
  (release build, real vault): the full forced re-index of 5,086 notes took
  14.2 min with the app usable throughout and native heap ≤360 MB — the
  pre-fix build OOM-crashed twice on the same scan — and metadata quality
  ended at 5,068/5,086 typst-query (18 fallback, 0.35%).
- **Warm rebuilds skip the search-index round trip.** The worker re-decoded
  (8.4 MB gz → 31 MB JSON), rebuilt 107k posting sets twice, and re-encoded the
  search index even when nothing changed. It now reuses the in-memory index and
  skips the save when the document set is unchanged.
- **`_index/index.json` is gzipped** (~4:1 on the real vault) and identical
  bytes are not rewritten. Older plain-JSON files still open; the CLI reads and
  writes the same format.
- **Typing a mention no longer has a corruption window.** The popup replaced
  `[[query` with the reference in two separate editor writes; a round-trip
  failure between them could mangle the paragraph. It is now one atomic edit
  with one validation and a clean rollback.
- **`@` completes non-ASCII names.** `@Илья` never matched (ASCII-only word
  class); the trigger now accepts any Unicode letter or digit. New `@`
  insertions also emit the same reference shape as `[[` instead of a second
  `[@Title]` spelling.
- **A fully-typed `[[Page]]` is a real link.** It used to be dead text —
  displayed as a link in excerpts but invisible to backlinks, the graph, and
  triage. Literal wikilinks are now indexed as outgoing links (the note's text
  keeps its brackets; nothing rewrites it).

### Added

- **Enter creates the page.** Selecting the "New page" row in the `[[` popup
  creates the note immediately and links it — no dangling chip, no confirm
  dialog. Bare `[[` or `@` now shows recently-opened notes instead of "No
  matches", and matching is substring-based ("assistant" finds
  "Home Assistant").
- **Kinds are tags now.** `kind: article/person/place/…` also surfaces as a
  tag (`#article`, `#person`), so the existing tag filters slice by kind
  everywhere — search, saved searches, reports. Index-only: headers and the
  article-pipeline contract are untouched; the plain `note` kind is not
  aliased; kind tags are excluded from the concept map and community
  detection so `#article` doesn't swallow the graph.
- **One Notes list instead of three tabs.** Notes, Projects and Entities
  merged into a single list with kind filter chips; Articles keep their
  reading shelf, Journal/Calendar unchanged.
- **The magic-menu note/entity choosers have a filter field** — they were
  unsearchable full-vault lists.

## 0.3.0+92

A design audit of the whole interface, and the fixes for what it found. Nothing
here touches your vault, your notes, or how anything is stored.

### Fixed

- **Tapping a task in Library ▸ Tasks no longer completes it.** The row toggled
  the task done, while the identical-looking row on Today opened its note — so
  whichever screen you learned first taught you the wrong thing about the other,
  and the cost of the mistake was a task disappearing under your finger. Both
  lists now open the note; the checkbox is the only thing that changes status.
- **The warning icon in Problems is legible.** It was drawn in a yellow that
  scored 1.56:1 against the app background, below even the 3:1 floor icons are
  held to — effectively invisible in daylight.
- **Graph edges are legible in light mode.** Link, citation and tag edges sat
  between 2.3:1 and 3.3:1 against the background. All four kinds now clear 3:1.
  Dark mode was already fine and is unchanged.
- **The status and relevance chips on an article row can be hit.** They drew
  about 26px tall, immediately next to each other — well under the 48px minimum
  and the easiest mis-tap in the app. They look exactly the same; the touch
  area is now full size.

### Added

- **Highlight colours without a long-press.** The four colours were reachable
  only by long-pressing the toolbar button — a gesture nothing announces and
  nobody finds on a phone. Magic ▸ Highlight and `/highlight` now offer the
  palette directly, including "Remove highlight".
- **The Voronoi map is usable with a screen reader.** Every visible cell is now
  a labelled, activatable target that does what tapping it does. Before, the
  entire view was invisible to assistive tech.
- **Deleting an article no longer requires a long-press** — it is in the row's
  ⋮ menu, styled as the destructive action it is. Long-press still works.
- **The timeline graph's "Read" edges have a legend entry** and can be toggled
  like the other three kinds. They were drawn, but unexplained and unfilterable.

### Changed

- **Today is capture-first.** The agenda and reading shelf could take 60% of the
  screen, pushing the editor — the reason Today opens on Today — into whatever
  was left. They are capped at 45% now, and when nothing is due and nothing is
  part-read they take no space at all, instead of spending a row to say so.
- The rating sheet's "Shit" button is now **"Discard article…"**, which is what
  it always did: it deletes the article. Stars fill in as you press them.
- One icon per concept. A note, a person, a place, a project now look the same
  in every list, picker and chip.
- Dialog text fields are styled alike — the metadata editor's were invisible
  while the identical new-entity dialog's were outlined.
- "More" separates everyday actions from maintenance, so "Rebuild index" and
  "Relink vault" no longer sit flush against "New page".

### Guarded

- **Colour contrast is now a test.** Every colour the UI hardcodes is checked
  against the WCAG 3:1 floor on both themes, reading the real values the app
  draws with rather than a copy of them. The three failures above cannot come
  back silently.
- **The design tokens are now a test.** The brand seed, the corner-radius scale,
  the palette rule and the one-icon-per-kind rule are enforced by a source scan.
  The seed had drifted into three files and seven unrelated corner radii were in
  use; that is the class of rot this stops.

## 0.3.0+91

Everything here came out of running 0.2.0 against a real phone and a real
3,351-note vault for the first time. Four defects, all of which you would have
hit; none were introduced by 0.2.0 — they had been there and nothing looked.

### Fixed

- **Resolving a sync conflict no longer blocks the app.** It used to allow
  exactly one resolve, then silently refuse every tap until you force-quit.
  Cause: resolving awaits a full index rescan, and the dashboard held its "busy"
  flag for that entire window — hours on a large vault. Resolution now runs on
  its own path; it contends with nothing. Anything still refused says so.
- **Geotagged photos stop conflicting forever.** Android hands the app a
  GPS-redacted copy of a photo whose bytes on disk are intact, so the sync saw a
  difference that did not exist. Resolving never helped, and "keep this device
  version" would have destroyed the coordinates on the server. Sync now compares
  the image data and ignores metadata segments.
- **Concurrent writes can no longer fork a file.** The two Flutter engines in
  this app each held their own storage lock, so both could write the same path
  and the Android provider would silently rename the loser to `name (1)` — found
  on a real device as `.tylog/vault (1).lock`, a lock nothing could release. The
  lock is now process-wide, and a rename that lands under the wrong name is
  rejected rather than accepted. Old forked locks are swept on vault open.
- A note whose bytes are unchanged is no longer re-indexed for search just
  because its timestamp moved. A sync that touched only mtimes used to
  re-tokenise the entire vault.

### Guarded

- **TyLog can no longer write a field the Typst package does not declare.** That
  is what cost 167 notes: `clocked:` was written as an argument the package had
  never declared, so every note carrying one stopped compiling, and the fallback
  parser read them back as fine. A test now derives the package's side from the
  package itself.
- `SafBridge.writeAtomic` — the one path that can lose a note — has tests for
  the first time, against a provider that reproduces Android's rename
  de-duplication. Reverting the fix reproduces the real-world artifact by name.
- The integration suite is globbed rather than listed by hand. Six of twelve
  tests were in no target at all; four had rotted, one of them failing inside
  `make verify` since a commit already on main.

### Known

- A cold index rebuild is ~25 notes/min (~2.2 hours for this vault). Tracked in
  #54 with the measurement needed to fix it properly.
- Credentials stored in note properties still reach the local search index by
  design. They no longer leave the device in the index donor.

## 0.2.0+90

First release with a version that carries a signal. It contains a fix that
needs action from you, and a cross-device format change.

### Action required

**Rotate any credentials stored in note properties.** Before this release the
index donor TyLog publishes to `_system/index/<deviceId>.json` carried every
note property verbatim, and `_system/` is inside the sync allowlist — so those
values were uploaded to the server and handed to every other device. On the
author's vault, two donor files carried `pswrd` five times each.

The donor no longer publishes properties TyLog did not write, but the files
already uploaded are still there. See issue #49 for the purge checklist.

Separately: the search index tokenises whole note bodies, so note text —
including those values — sat in `_index/`. TyLog never synced `_index/`, but a
vault inside `~/Nextcloud` is uploaded by the desktop client regardless. New
vaults now get a `.sync-exclude.lst` that keeps `_index/` and `.tylog/` local.

### Compatibility

- **Index donor schema 2 → 3.** A device on 0.2.0 ignores donors written by an
  older build, and vice versa. Nothing breaks — each device re-parses the notes
  it cannot take from a peer — but the cross-device cache only helps again once
  every device is upgraded. A first scan on a not-yet-upgraded pair is slower.

### Fixed — data safety

- "Migrate entity types" and "Clean up imported notes" were one-tap tiles that
  rewrote every note with no confirmation and no undo. Both now say how many
  notes will change and copy each one to `.tylog/undo/<timestamp>/` first.
- "Relink vault" now says that it replaces the Related section, rather than
  asking only whether to "rescan and refresh".
- Relinking no longer truncates a note at the auto-related marker, so anything
  written below a Related section survives.
- The macOS updater verifies the download against a published SHA-256 before
  applying it, and no longer deletes the running app before the replacement is
  in place — a failed swap used to leave no app at all.

### Fixed — notes that would not compile

- A page title containing `"`, `\`, `#` or `[` produced Typst that could not
  compile, and the note silently never regained real metadata.
- Time tracking (`clocked`) moved into `properties`, so notes carrying it still
  open on an older Typst package.
- Several task writers produced malformed calls when a task was written on one
  line; a quote or backtick in prose could hide every task after it.
- Chip labels containing escaped or nested brackets no longer truncate.

### Added

- Logseq `:LOGBOOK:`/`CLOCK:` time tracking is captured on import, and tasks
  read and write `clocked` sessions.
- A fresh device now gets tasks from a peer's index donor instead of an empty
  Tasks view.
- `writer_compiles_test.dart` compiles the output of each writer, rather than
  parsing it — the fallback parser accepts malformed Typst, which is how a
  167-note breakage once passed CI.
