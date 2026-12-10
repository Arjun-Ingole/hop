---
title: Your first install
summary: From download to a Linux desktop, in seven steps.
group: Start here
order: 1
---
Pick a system, pick how much space it gets, click **Install**, restart. That's it. It takes about half an hour, and most of that is the download and the Linux installer.

If it's a laptop, plug in the charger before you start.

## 1. Get hop

1. [Download hop.exe](https://github.com/Arjun-Ingole/hop/releases/latest/download/hop.exe).
2. Open it. There's nothing to install.
3. Click **Yes** when Windows asks for administrator access. hop needs it to change your disk.

Windows may say it "protected your PC", because hop isn't code-signed yet. Click **More info**, then **Run anyway**.

## 2. Pick a system

The top line reads something like "Install **elementary OS**". Click the name to see the list, and pick one.

Not sure which? See [Which system should I pick?](guides/choose-a-system/) Already have an ISO file? See [Using your own ISO](guides/own-iso/).

## 3. Pick where, and how much

hop starts with drive C: if it has room. If your PC has other drives, click the drive's name in the second line to pick another. See [Which drive should I pick?](guides/which-drive/)

Drag the handle on the bar to choose Linux's size. 25 GB is the least. 60 to 120 GB is comfortable.

If part of the bar is striped, Windows needs help to free that bit. The button changes to **Make room**. See [Make room](guides/make-room/).

## 4. Click Install, then Start

hop may show a short list of things to check first, such as plugging in the charger. Then it shows what it's about to do. Click **Start**.

hop downloads the system, checks it, makes room, and copies the installer onto a small partition (a slice of your disk). You can keep using your PC meanwhile.

> Nothing on your disk changes until you click **Start**. Before that, you can close hop and nothing has happened.

## 5. Save the steps, then restart

When it's done, hop says the system **is ready** and lists exactly what to click in the Linux installer.

1. Click **Copy steps** and paste them somewhere you can see, such as your phone. hop won't be open during the install.
2. Click **Restart now**.

The steps are also saved as `HOP-STEPS.txt` on hop's installer partition. More in [What to click](guides/what-to-click/).

## 6. Install Linux

The PC starts the Linux installer. Follow the steps hop gave you.

The one rule: don't choose anything that says **Erase disk**, unless you chose to replace Windows.

If the PC goes straight back to Windows, nothing is broken. [Here's what to do](guides/back-to-windows/).

## 7. Tidy up

Back in Windows, open hop. It sees Linux is installed and offers **Remove the installer**. Click it to get the installer's space back. Linux stays.

See [Living with two systems](guides/after-install/) for what comes next.
