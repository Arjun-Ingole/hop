---
title: Using your own ISO
summary: Already downloaded a system? hop can use the file.
group: Start here
order: 6
---
Click the system's name, scroll to the bottom of the list and click **Use an ISO file…**. Pick your file. hop skips the download and works out what's inside.

An ISO is the single file a Linux system comes in, the same one you'd put on a USB stick.

## How to use it

1. Click the system's name in the top line.
2. At the bottom of the list, click **Use an ISO file…**.
3. Choose your `.iso` file.
4. The note under the top line names your file. Pick the size and click **Install** as usual.

## How hop knows what it is

hop looks inside the ISO, not just at its name. So a file you renamed to `mint.iso` still gets Linux Mint's own steps.

It recognises Linux Mint (all three editions), Zorin OS, elementary OS, Pop!_OS, Ubuntu and its flavours, Debian, Fedora Workstation, Fedora KDE, Ultramarine, Arch, CachyOS, Kali Linux, NixOS and Omarchy, as long as the ISO says plainly which it is.

Once it knows, it checks everything it would check for that system: Secure Boot, which disk, the size, and BitLocker. This happens before anything on the disk changes.

## Other Ubuntu-based systems

An ISO hop doesn't recognise is treated as a plain Ubuntu-style system, and gets Ubuntu's steps. Many Ubuntu-based systems work this way.

If it isn't Ubuntu-style, hop says so and stops. Nothing has changed at that point.

## What won't work

- **Kubuntu.** Its ISO holds a file over 4 GB, which the installer partition (FAT32) can't hold.
- **Lubuntu and Ubuntu Unity.** Recognised, but refused for now, as in the list.
- **Replacing Windows.** That's only offered with hop's own download.
- **Other Fedora editions.** hop only knows Fedora Workstation, Fedora KDE and Ultramarine's GNOME edition so far.
- **Kali's live and network ISOs.** hop needs the **installer** one.
- **NixOS's minimal ISO.** hop needs the graphical one.
- **An ISO without the usual startup file.** hop needs `\EFI\BOOT\BOOTX64.EFI` in it, and says so if it isn't there.

## Good to know

- hop can't check your file against an official checksum, as it does for its own downloads. Get your ISO from the project's own website.
- Don't move or delete the file until hop says it's ready. hop never deletes it for you.
- The installer partition is about the size of your ISO, plus a little.
- Omarchy on a second disk only works from your own Omarchy 4.0 ISO, not from hop's download.
