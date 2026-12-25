---
title: Distro hopping
summary: Try one Linux after another without leaving a mess.
group: Afterwards
order: 3
---
Remove the old Linux with hop before you install the next one. Then nothing piles up.

## The clean way to switch

1. Back up anything you want from the old Linux.
2. Start Windows and open hop.
3. If hop offers **Remove the installer**, click it first.
4. Click **Remove (name)** at the bottom left, check the list and confirm.
5. Choose **Use it for Linux**, pick the next system and click **Install**.

> Removing a Linux deletes everything stored in it. Back up first.

## What gets left behind otherwise

| What | Where | How big |
| --- | --- | --- |
| **ISO files** | Your Downloads folder, or `\hop` on another drive | 2 to 7 GB each |
| **hop's installer** | Its own partition | About 8 GB |
| **Old startup files** | Windows' small EFI partition, where every system starts from | Up to all of it |
| **Old startup entries** | Your PC's boot menu | Nothing, just clutter |

The third one matters most. That partition is often only 100 to 200 MB. If it fills up, no new system can install.

## Clearing it up

Open hop. If there's something to clear, a link at the bottom of the first screen says so:

- **Clear old startup files** lists the files and boot menu entries of a Linux that's gone. Click **Clear**.
- **Delete old downloads** lists the ISOs hop downloaded, finished or not. Click **Delete**.

If you also see **Remove (name)**, that Linux is still installed. Remove it first if you don't want it.

## What hop won't touch

- Windows' own startup files, and your PC maker's.
- Anything it can't be sure about. With another Linux installed, hop only clears files that name a Linux that's gone.
- An ISO you downloaded yourself.

If Windows was started through a Linux boot menu, hop clears nothing. That menu may be what starts Windows.

If you keep a Linux on a drive that isn't plugged in, plug it in before you clear anything. If you forget, hop keeps a copy of the files for 30 days. Plug the drive in, open hop, and click **Put startup files back**.

## Don't let it fill again

If an installer asks where to mount the EFI partition, choose **/boot/efi**, not **/boot**. With **/boot**, Linux keeps its whole kernel there, and a few of those fill it. hop's steps say the right one for each system.
