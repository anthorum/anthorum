# Save to Anthorum: the browser button

Press the button and the article on the open page becomes a note in Anthorum, with its text, pictures and links, without menus and adverts. It works on pages you are signed in to, because the page is taken as your browser shows it.

## Before you start

In Anthorum on the same computer: Settings > Extensions, switch on **Save from the web**. Anthorum has to be open when you press the button.

## Add the button

The add-on is not in the browser stores yet, so it is added from this folder. Download the repository (Code > Download ZIP on its GitHub page) and unpack it.

- **Chrome, Edge, Brave**: open `chrome://extensions`, switch on Developer mode, press **Load unpacked** and choose the `browser` folder. Pin "Save to Anthorum" from the puzzle icon.
- **Firefox** (121 or later): open `about:debugging#/runtime/this-firefox`, press **Load Temporary Add-on** and choose `browser/manifest.json`. Firefox removes it when it closes; it stays only once the add-on is signed by Mozilla.

Safari is not covered: it takes add-ons only inside a Mac app.

## What the button shows

| Mark | Meaning |
| --- | --- |
| ✓ | Saved, or saved already. Rest the mouse on the button to read the title. |
| ! | Not saved. Rest the mouse on the button to read why. |

The note is in `articles/`, and in Incoming on today's page.

## What it can see

The add-on reads a page only when you press the button (`activeTab`), and sends it only to `127.0.0.1`, your own computer. Anthorum accepts pages there from browser add-ons and refuses web sites. Other add-ons in your browser could send it a page too; none can read your notes through it.

## For developers

No build step: `background.js` is the whole add-on. The app's side is `lib/web_clip_server.dart`; `test/web/web_clip_server_test.dart` checks that both name the same port.
