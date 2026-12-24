# Phone test round for 0.48.0: findings

23 December 2026, one Android 10 phone (360 dp wide, normal text size, some parts at large text size). All content was made up. Two vaults: a big one with about 36,700 notes and a small one that grew to about 3,400 notes. Sync ran against a made-up WebDAV server.

**States**

- **Checked**: fixed, and seen working on the phone.
- **Partly**: fixed, and only a part was seen working. The missing part is named.
- **Not checked**: fixed in the code, not seen working on the phone.
- **Next version**: known, not fixed in 0.48.0.
- **Withdrawn**: not a fault in the app.

A check counts for the build it was made on. Later builds of the same evening changed other parts, and not every check was repeated on the last one.

## Lost text, opening and sync

| No. | Where | What happened | State |
|---|---|---|---|
| 18 | Library, boards | Hung in the big vault. A board grouped by a field with very many values closed the app (3 times), and again at the next start | Checked: opens in 3 s, boards by all 6 fields in 2 to 3 s, at most 981 MB of memory |
| 22 | Library table | A changed row was not saved when the app went out of view | Checked |
| 41 | Note | Typing did not work in a page that others link to | Checked in both vaults |
| 42 | Note | Leaving the app could write over what another program had just changed in the page | Checked, 9 of 9 |
| 44 | A person's Details | × and "+ add" wrote an old list back, and links added since were lost | Checked for parents and partners. Not tried: two pictures added in a row |
| 46 | Start | After a stop in the middle of a save, the vault did not open | Checked, 12 of 12 stops, twice |
| 54 | Note | A word typed just before the app was closed was lost during a big sync | Checked: 9 of 9, a long page, and the app swiped away |
| 55 | Digitisation | Opened only after 43 s during a big sync | Checked: 1.1 s |
| 56a | Sync | Stuck for good when the server address had no folder | Checked |
| 56b | Sync | Forgot what it had synced after a stop in the middle of a save | Checked in both forms; a deleted page stayed deleted |
| 57 | Conflicts | The next sync removed a conflict between two programs on the phone, and one text with it | Checked with the page open and closed, and with each choice |
| 58 | A person's Details | Reported as a lost outside change | Withdrawn: the test itself had written no change |
| 59 | Conflicts | A second outside change replaced the first one in an undecided conflict | Checked: one conflict holds both |
| 60 | Conflicts | The conflict button came about 12 s after a start without the server | Checked: about 4 s |
| 61 | Whiteboard | Opened with "Board" in a page's menu: after a failed save, Back left without asking | Checked: Back asks, "Stay" keeps the board and the change |

## Lists, search and tasks

| No. | Where | What happened | State |
|---|---|---|---|
| 1 | Tasks | A new task showed in the list only after about 109 s | Checked: 0.5 to 2 s |
| 2 | Screenshots | Back from an opened screenshot left the app | Checked |
| 4 | Search | Only a spinner for about 15 s after a start | Checked: the field is there at once |
| 5 | Library | Tapped within 2 s of a start: "No notes yet", then a jump to the Journal | Checked, 3 of 3 |
| 7 | Search | A line written just before was not found | Checked: found at once, with a hint while the app still reads |
| 8 | Search | An article ranked below journal days, although the words are in its title | Checked: first result |
| 11 | Tasks | A task made with "Make task" on a page showed only after the next full read | Checked: at once |
| 19 | Library | The add button covered the last row | Checked |
| 20 | Search | An entry of More did nothing while Search was open | Checked, all 9 entries |
| 21 | Library table | Tags were cut off | Checked. A very long tag was not tried |
| 23 | Digitisation | A deleted page left the list of 400 after 9 s; Undo showed for only 4 s | Checked in cards and table |
| 24 | Screenshots | A deleted one stayed in the list for about 80 s | Checked: about 4 s |
| 28 | Tasks | Of two tasks added within 20 s, one disappeared for a while | Checked |
| 31 | Library | The filter stayed on after switching the vault | Checked |
| 35 | Search | From the Library, a saved article was not found | Checked |
| 36 | Tasks | A task due tomorrow stood under "Today" | Checked |
| 37 | Search | A journal result did not show the line that matched | Checked |
| 38 | Search | A result showed a line of code instead of a name | Checked |
| 45 | Screenshots | The picture file stayed after deleting, although the question said nothing could be recovered | Checked: the question now says that the file stays |
| 52 | Tasks | The "Today" count was about 15 s late in the big vault | Partly: right in the small vault. Not tried in the big one |
| 53 | Add to note | A second "Task" on the same line gave a misleading message | Checked |

## Family tree and people

| No. | Where | What happened | State |
|---|---|---|---|
| 26 | Family tree | "No family tree yet", although parents were saved as plain names | Checked |
| 27 | Family tree | Tapped while the notes were still loading: nothing happened, without a message | Not checked |
| 32 | Family tree | From a tree on a person's page, no page could be opened | Partly: pages open. Pictures on the cards were not tried |
| 33 | Add parent | Wrote "Part of" instead of a parent | Checked |
| 34 | Add parent | The list started with audio recordings | Checked: people only |
| 39 | A person's page | A new parent showed only after about 100 s | Checked: at once |
| 50 | Family tree | Back from a page opened there went to Search | Checked |
| 51 | More | Family tree and Digitisation were missing in the first seconds after a start | Checked |

## Screen, wording and small buttons

| No. | Where | What happened | State |
|---|---|---|---|
| 3, 29 | Calendar, month over a day | Sunday was cut off | Checked |
| 25 | Screenshots | White titles on light pictures | Checked in light and dark |
| 30 | Add to note | "Task" did nothing on a line of a list | Checked |
| 40 | Timer bar | Covered "Agenda"; "New" and "Import" covered Stop | Partly: "Agenda" and "New". Not looked at: "Import" |
| 43 | Library | The "Queued" notice never went away | Checked: about 3 s |
| 47 | Four places | Notices with a button stayed for good | Not checked |
| 48 | Journal | The title was cut to "Jo…" | Checked |
| 49 | Sync | Said "Nextcloud" with a WebDAV server | Partly: the sync page and the conflict screen say "the server". The title of the connect form was not looked at |
| – | Journal | The task checkbox was very small | Partly: ticking and unticking works. Its size was not measured |
| – | Graph | "Graph is empty" while it was still loading | Checked |
| 9 | Journal | Date hint in two languages | Checked |
| 10 | Source view | "Add to note" was not in the row of symbols | Checked: first button |
| 12 | Tasks | A task's sheet opened from another day showed the wrong date | Checked |
| – | Tasks | The date popup stayed open over the next page | Not checked |
| – | AI settings, Devices, Graph | Words broken in the middle; "1 vaults" | Not checked |

Numbers 13 to 17 are early numbers, not matched. Points without a number are marked with a dash. 6 was a reading of memory to watch, not a fault.

## Other checks on the last builds

| Check | Result |
|---|---|
| Share invite and device code open at the same time | Pass in both orders: a share's guest gets only the share, an own device gets the vault |
| First start | Pass: the first line is there after a restart; "I already use Anthorum" shows its three ways. Those three were not walked to the end on the last builds |
| Google Play version | Pass: start, line, save, search, one sync, privacy link |
| Page changed on the server and on the phone | Pass: different lines are joined; the same line gives a conflict with both texts |

## The round in numbers

| | |
|---|---|
| Own buttons pressed | 975 of 1,096 |
| Own long presses | 45 of 49 |
| Text fields typed into | 24 of 107, plus some by hand that have no name |
| App closed by itself | 3 times, all from the board fault (18); none after the fix |
| Remarks of the reviewing models | 916 in 48 runs, 104 of them marked serious |
| Cold start, big vault | first picture 1.1 s, today's page 2.1 s, all notes 19 to 27 s |
| Memory, 28 minutes without a restart | 231 MB at the start, 442 MB at the end, highest 1,338 MB |

The 121 buttons not pressed: 14 left out on purpose (risky, or they open another app), the others not reached by the tool or only pressed under the same name on another page.

## Known, not fixed in 0.48.0

- The number next to "Agenda" has no word with it.
- After a failed whiteboard save, the message contains programmer's words: "Bad state".
- A share's guest is listed on the "Devices" page as "(shared)" and is counted there, although it has no rights of an own device.
