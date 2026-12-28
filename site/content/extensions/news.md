---
title: News desk
description: "Decide what a news bot publishes and which channels it follows."
---

## What it adds

- **News desk** and **Channels** under More.

![The news desk](/images/extensions/news.webp)

## When it appears

By itself, once a news bot has written its first draft into your vault. You can switch it off, or on before that, in More > Settings > Extensions.

## How to use it

1. Tap **News desk** in Extensions and set **Publish posts at once**. Off (the start setting) puts a draft in the bot's queue.
2. Open More > **News desk**. It opens on **To decide**.
3. Tap an item, read it, then choose **Publish** or **Edit**.
4. The ⋮ menu has **Already posted**, **Report a mistake…**, **Skip this story** and **Open page**, and **Put in the queue** when posting at once is on.
5. The item says **Waiting for the bot** until the bot has applied your choice.
6. Open More > **Channels**. It opens on **To review**.
7. Set a channel's **Status**, and under **Use it as** choose Source, Monitor, Archive or Competitor. **Remove channel** rejects it.

## What it reads or sends

It reads the bot's news and channel notes. Your decision is written as a small file in the vault, under `_system/outbox/`. Your sync carries it to the bot. The app does not contact the bot directly.

## Good to know

- What each choice does in the end depends on your bot.
- On a computer you can also use **Add bot vault** on the extension's page to read another bot's folder and accept, reject or dismiss its items.
- The publish choice is saved in the vault, so it applies to all your devices.
