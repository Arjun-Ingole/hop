---
title: Before you start
summary: Five minutes of prep that saves a bad afternoon.
group: Start here
order: 2
---
Back up, find your BitLocker key, plug in. hop checks most other things for you.

## Back up what you can't lose

hop is careful, but changing partitions always carries some risk, with any tool. Copy anything you'd cry over to another drive or the cloud.

## Get your BitLocker recovery key

Many PCs have BitLocker (Windows' disk encryption) on without anyone choosing it. Changing how the PC starts can make Windows ask for its key.

Find it at [account.microsoft.com/devices/recoverykey](https://account.microsoft.com/devices/recoverykey), and write it down somewhere that isn't this PC. More in [BitLocker](guides/bitlocker/).

## Plug it in

Losing power while the disk is changing could stop Windows starting. hop warns you if you're on battery.

## Check your PC can run it

- **Windows** 10 (version 1803 or newer) or 11.
- **UEFI**, the modern way PCs start, not "Legacy BIOS".
- **An Intel or AMD processor**, not ARM.
- **A disk inside the PC.** Linux can't go on a USB drive.

Nearly every PC sold with Windows 10 or 11 is fine. hop tells you if yours isn't.

## Have enough space

- **Linux:** at least 25 GB. Omarchy needs 33 GB. 60 to 120 GB is comfortable.
- **The installer:** about 8 GB, until you remove it after the install.
- **The download:** about 8 GB free while it downloads. It goes in your Downloads folder, or on another drive if you choose.

You don't have to do the maths. The size slider only goes as far as there's room for all of it.

## Pause big downloads and backups

Shrinking a drive is quicker when nothing else is writing to it.

## Know your boot menu key

You may never need it. But if the PC goes back to Windows instead of the installer, this key lets you pick the installer by hand. Tap it as the PC powers on.

| Maker | Boot menu key |
| --- | --- |
| MSI | F11 |
| ASUS | F8 |
| HP | F9 |
| Acer, Dell, Lenovo, Gigabyte, Toshiba, Razer | F12 |

## Have the internet handy

Arch, CachyOS and NixOS download parts of themselves during the install, so they need the internet. A network cable is easiest. The others can install without it and update later.
