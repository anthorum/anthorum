# Devices dashboard: ours compared with Syncthing and others (2026-12-24)

Owner, 2026-12-24: the device dashboard is still not at Syncthing's level; make a full copy of its tools and features, in our way. And: we have an earlier dashboard comparison, use its good ideas.

Read: our code at main 12a335a; Syncthing's [GUI page](https://docs.syncthing.net/intro/gui.html), [configuration](https://docs.syncthing.net/users/config.html), [versioning](https://docs.syncthing.net/users/versioning.html) and [REST interface](https://docs.syncthing.net/dev/rest.html); [2.1 release](https://sourceforge.net/projects/syncthing.mirror/files/v2.1.3/); [Syncthing Tray](https://martchus.github.io/doc/syncthingtray/README.html); the owner's study "Device sync dashboard" of 2026-12-19 (Tailscale, Syncthing, Resilio, Obsidian Sync, ThingsBoard, Signal, Dropbox). Nothing was run, and no code was copied (Syncthing is MPL-2.0).

## What the earlier study adds

| Idea | From | Here |
|---|---|---|
| Three questions: where is my data, is it up to date, does anything need me | study | the order of the page: what needs you, then devices and vaults |
| Connection and data are separate facts | study; Syncthing users saw "Up to Date" beside a device at 99% | two lines on every card, never one mixed line |
| Device list with last seen | Tailscale | connection line |
| A queue per device | Resilio | Waiting list on the device's page |
| Log of changes and history of a file | Obsidian Sync | Activity page, Older versions page |
| Recovery from an error on the spot | Dropbox | each "needs you" row opens its fix |
| Freshness of readings | ThingsBoard | later, with sensors |
| Details only on select | study | IDs, routes and sizes on the device's page |

## Feature by feature

"Now" does not change how sync works. "After" does, so it waits for the notes conversion and the three-day sync test (RC.1).

| Syncthing | Anthorum today | Plan |
|---|---|---|
| Folder and device lists with states | yes | |
| Add, rename, remove, pause a device; pause a folder | yes | |
| Offered folder: accept or decline | yes | |
| Groups (2.1) | yes, as tags | |
| Conflict copies | better: compare and merge in the app | |
| LAN, direct, relay | yes | |
| One true state | no: "Up to date" shows whenever nothing runs, also with changes waiting | now, DD.2 |
| Notices with an action | a failure line only | now, DD.2 |
| Failures of every folder | failures of closed vaults are dropped | now, DD.2 |
| Recent Changes | only a technical log of the open vault | now, DD.1 and DD.3 |
| Out of Sync Items | a number without the files | now, DD.4 |
| Global and local state (files, size) | no | now, DD.4 |
| Show ID, address, last seen | six characters of the ID | now, DD.4 |
| Rescan | Sync now, open vault only | now, DD.4 |
| Versions and restore | copies are kept 30 days, but there is no way to see them | now, DD.5 |
| Remote device's completion | no proof | after, SR.5 |
| Send only, receive only | read-only shares only | after, DD.7 |
| Ignore patterns, selective sync | no | after, DD.8 |
| Pause all, run conditions, speed limits, minimum free space | share updates only | after, DD.9 |
| Introducer, auto accept | no | after, SR.7 and DD.10 |
| Remote's folder names and version | no | after, DD.11 |
| Discovery, listeners and NAT status | no | after, DD.12 |
| Encrypted folder on an untrusted device | encrypted packages only | later, DD.13 |

Left out on purpose: web login, HTTPS, LDAP and themes of the web page (the app is the interface), usage reports, custom discovery servers, file permissions, ownership and extended attributes, block and database tuning.
