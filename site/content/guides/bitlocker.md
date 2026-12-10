---
title: BitLocker
summary: What hop does with it, and where your key is.
group: During the install
order: 6
---
Get your recovery key before you start. hop pauses BitLocker for you, but Windows may still ask for the key once.

BitLocker scrambles a drive so only your PC can read it. Device encryption is the same thing. It's on by default on many PCs, often without anyone choosing it.

## Get your recovery key first

It's at [account.microsoft.com/devices/recoverykey](https://account.microsoft.com/devices/recoverykey). Write it down somewhere that isn't this PC.

## What hop does

hop pauses BitLocker for three restarts, so changing how the PC starts doesn't lock you out. Windows can still ask for the key. Typing it in is safe, and Windows carries on as normal.

## Installing on a drive with BitLocker

- **Unlocked:** hop can shrink it.
- **Locked:** unlock it in File Explorer, then open hop again.

## When it has to be fully off

Pausing isn't always enough:

- **Omarchy.** Its installer refuses a disk with BitLocker on it, even paused. hop checks before the download.
- **hop's shrink tool.** It can't shrink an encrypted drive. See [hop's shrink tool](guides/shrink-tool/).

To turn it off: in Windows Settings, turn off **BitLocker** or **Device encryption**. Wait until the drive has finished decrypting, which can take an hour or more. Then open hop again. hop won't do this for you, because it's your call. You can turn it back on afterwards.

## Ubuntu asks for BitLocker to be off

Ubuntu's installer has been [reported](https://bugs.launchpad.net/ubuntu-desktop-provision/+bug/2068915) to ask for this before offering to install alongside Windows. If yours does, use the **Manual installation** step hop lists instead.

## Reading Windows files from Linux

Linux can't easily read a BitLocker drive. Your Windows files are safe, but you may not see them from Linux.
