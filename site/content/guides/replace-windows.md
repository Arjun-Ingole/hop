---
title: Replacing Windows
summary: Erasing the whole disk and keeping only Linux.
group: Start here
order: 7
---
> This erases the disk Windows is on, and every drive on that disk. Copy off everything you want to keep first.

It's the last choice in the drive list, **Replace Windows**. You type ERASE to confirm. hop only prepares the installer: the Linux installer does the erasing, and only when you tell it to.

## Which systems can do this

Only those hop has seen erase a disk and start afterwards: Ubuntu, Xubuntu, Ubuntu Budgie, Ubuntu Cinnamon, Edubuntu, Ubuntu Studio, Zorin OS, Fedora Workstation, Ultramarine, elementary OS, Debian, Arch and Omarchy.

It's not offered for your own ISO file, only for hop's own download.

## Step by step

1. Pick the system.
2. Click the drive's name and choose **Replace Windows**, the last row. It's never chosen for you.
3. hop checks the PC. Then it shows the disk, its size and every drive on it that would go. Click **Continue**.
4. Type **ERASE** and click **Prepare the installer**.
5. When it's ready, copy the steps and click **Restart now**.
6. The installer copies itself into memory, so it can erase the disk it started from.
7. In the Linux installer, follow hop's steps to erase the disk and install.

Until step 7, Windows is untouched and **Undo changes** in hop still works.

## You need enough memory

The whole installer has to fit in memory (RAM), with 4 GB to spare. That's the ISO's size plus 4 GB, roughly:

- **About 6 GB:** Arch.
- **About 7 to 8 GB:** Fedora, Ultramarine, elementary OS, Debian, Zorin OS, Ubuntu Budgie.
- **About 9 to 10 GB:** Xubuntu, Ubuntu, Ubuntu Cinnamon, Omarchy.
- **About 11 to 12 GB:** Ubuntu Studio, Edubuntu.

hop checks before the download, and again before anything changes. If there isn't enough, install next to Windows instead.

## If something's off

**"This PC has more than one disk called…"** The Linux installer would show two disks with the same name. Unplug the other one, or install next to Windows.

**The warning says another system will stop starting.** It keeps its startup files on the disk being erased. It won't start until you repair it with its own tools.

**The Linux installer says the disk is in use, or won't erase it.** Don't force it. Turn the PC off and on. Windows is still there, and Undo still works.

**You came back to Windows without erasing.** Nothing has changed. Try again, or undo.

## Before you erase

- Copy off your files, and check the copies open.
- Save your software licences and browser passwords.
- If you might want Windows back one day, Microsoft offers its installer free. You'd need a USB stick for that one.
