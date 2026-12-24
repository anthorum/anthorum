# Own events and tasks in Google Calendar and Outlook (ID.40)

Date: 2026-12-24. Question: how can Google Calendar and Outlook show events and dated tasks from a local-first app, without a sign-in and without showing private notes?

## What the two calendars accept

- Google imports `.ics` files on a computer only ([help](https://support.google.com/calendar/answer/37118?hl=en-GB)). A calendar added by link must be public, and is added in a computer's browser ([help](https://support.google.com/calendar/answer/37100?hl=en)). Google gives no refresh time; others report 12 to 24 hours ([example](https://help.nextcloud.com/t/share-a-nextcloud-calendar-with-google-calendar-synchronization-fails/82465)).
- Outlook on the web: an imported file is a snapshot; a subscribed link updates about every 3 hours, sometimes after more than 24 ([help](https://support.microsoft.com/en-us/office/import-or-subscribe-to-a-calendar-in-outlook-com-or-outlook-on-the-web-cff1429c-5af6-41ec-a5b4-74f2c278e98c)).

Both services fetch a link from their own servers, so an address on a home network or between paired devices does not work.

## Ways

| Way | Updates by itself | Who can read it |
|---|---|---|
| `.ics` file, imported by hand | No | Only the person |
| Secret link on the person's own Nextcloud | Yes, hours late | Anyone who has the link |
| Secret GitHub gist | Yes, hours late | Anyone who has the link; GitHub says "Secret gists aren't private" ([docs](https://docs.github.com/en/get-started/writing-on-github/editing-and-sharing-content-with-gists/creating-gists)). Our GitHub sign-in would need one more permission |
| Local calendar on Android ([docs](https://developer.android.com/identity/providers/calendar-provider)) | Yes | Only that phone; not on the web |
| Google or Microsoft sign-in | Yes, at once | The account; skipped by the owner in November |

Not checked: whether Google and Outlook read a file from a Nextcloud public link on a real server.

The owner chose the link on Nextcloud (2026-12-24), with the file kept as the way that puts nothing online.

## Others

| Tool | Took | Left |
|---|---|---|
| [obsidian-to-ical-plugin](https://github.com/andrewbrereton/obsidian-to-ical-plugin) (MIT) | Tasks go out as events; due date first | GitHub gist with a pasted token; one event for each date of a task |
| [Task Calendar Bridge](https://community.obsidian.md/plugins/task-calendar-bridge) (MIT, paid part) | A plain file first, with no network; whole-day repeats | Note paths and vault name in the file |

No code was copied.

## Built

`packages/anthorum_core/lib/src/calendar_export.dart` writes the file; Settings > Calendars saves or shares it. It holds titles, dates and places only. Left out: finished and undated tasks, pages and tasks tagged `private`, consultations (they name a student), events that came from another calendar, and what is more than 30 days old. A repeating task with a time goes out as its next date only, because its times are written in UTC and would move by an hour when the clocks change.

`lib/calendar_link.dart` makes the link: one file with a random name in the folder "Anthorum calendar" (outside the vault), and a read-only public link through the [OCS Share API](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/OCS/ocs-share-api.html). The device that made the link keeps it up to date, 30 seconds after a change and only when the calendar differs. The link is stored on that device, not in the synced settings. Switching it off ends the link first and then deletes the file; if the server does not answer, the switch stays on and says so.
