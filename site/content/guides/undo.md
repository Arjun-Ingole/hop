---
title: Undo and remove
summary: Getting your space back, at any stage.
group: Afterwards
order: 2
---
Open hop. It shows the right button for where you are: **Undo changes**, **Remove the installer** or **Clean up**. Each gives back space without touching Windows or your files.

## Before Linux is installed

Click **Undo changes**, choose **Linux isn't installed yet**, then **Remove**. hop deletes everything it made and gives the space back to the drive it came from.

If Make room set space aside and you haven't installed yet, click **Give the free … GB back to Windows** at the bottom left instead.

## After Linux is installed

Click **Remove the installer**. It deletes only the installer partition. Linux stays.

Rarely, hop has to keep that partition so Linux still starts. It empties it into a drive called **SHARED** instead, and says why. Don't delete it yourself. When you remove that Linux with hop, the empty drive goes too.

## Removing Linux itself

Open hop again. On the main screen, the link at the bottom left offers **Remove (name) (… GB)**. It lists every Linux partition it will delete. Click the button to remove them. If the space is next to Windows, hop then asks: **Use it for Linux** or **Give it to Windows**.

This also works for a Linux you installed some other way. Check it's not one you want first.

> This deletes every Linux partition on that disk, and everything on them. Back up first.

On a second disk, hop only offers this for a Linux it put there. So a disk of your own Linux files is never offered.

## After a failed or stopped install

hop says "**An earlier attempt left something behind**" and lists it. Click **Clean up**.

## If you unplugged a drive

Plug it back in before you undo.

## What stays behind

The ISO hop downloaded. hop offers **Delete downloads** once it has cleaned up. An ISO you chose yourself is yours, so hop never deletes it.

Tried several systems? See [Distro hopping](guides/distro-hopping/).

The full list of what hop leaves on a PC is in [How hop works](guides/how-hop-works/#what-hop-leaves-on-a-pc).

## If Undo can't finish

hop lists what's still there. Click **Try again**, or **Report this on GitHub**. See [Asking for help](guides/get-help/).
