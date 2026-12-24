---
title: OpenLabTwin
description: "Note lab equipment loans in your day and see what is still out."
---

## What it adds

- The `/loan` command.
- **Loans** in the menu of an equipment page.
- **Out now** and lab refusals on the Journal.

![The OpenLabTwin page in Settings](/images/extensions/olt.webp)

## Turn it on

Open More > Settings > Extensions and switch on **OpenLabTwin**.

## How to use it

1. On the same screen, tap **OpenLabTwin** to open its page, then open the **OpenLabTwin** section.
2. Type your email, choose **Send code**, type the 6-digit code and choose **Sign in**.
3. On today's page write who takes what, for example `student Alex 12345678 /loan esp32, ultrasonic sensor`.
4. In Incoming on the Journal, open the lines to review and choose **Track loan**.
5. When it comes back, write `/loan return esp32` and choose **Return loan**.
6. Look at **Out now** under Refs on the Journal, or **Loans** on an equipment page.
7. Bookings from the lab that wait for you appear in Incoming.

## What it reads or sends

It signs in to the lab's OpenLabTwin service with your email and reads lab data from it. A copy is kept on your device. The app does not itself write loans to the service.

## Good to know

- The item names must match equipment pages, or there is no button to track the loan.
- **Refresh OpenLabTwin** fetches the data again. **Sign out** is next to it.
- Refusals appear only if your lab runs a program that sends loans on to OpenLabTwin.
