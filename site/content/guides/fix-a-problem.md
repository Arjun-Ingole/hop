---
title: Fix a problem
summary: The most common snags, each with a one-line fix.
group: Stuck
order: 1
---
First, open hop again. It reads your PC and usually says what's wrong and what to click. If not, find your problem below.

## It restarted straight back into Windows

Nothing is broken. Open hop and follow what it shows, or pick the installer with your boot menu key. [It went back to Windows](guides/back-to-windows/)

## The drive has free space, but hop can't use it

Windows can't move a file near the end of the drive. Drag into the striped part of the bar and click **Make room**. [Make room](guides/make-room/)

## Make room ran, and it's still not enough

Click **Make room** again: hop offers its shrink tool, which works from outside Windows. [hop's shrink tool](guides/shrink-tool/)

## "Moving files out of the way" takes forever

On a slow disk, Windows can give up without freeing anything. After two runs like that, hop offers its shrink tool instead. [Make room](guides/make-room/#if-it-still-falls-short)

## "Doesn't start with Secure Boot on"

That system needs Secure Boot off. Click **Turn off Secure Boot** and hop takes you there. [Secure Boot](guides/secure-boot/)

## Windows asks for a BitLocker recovery key

Type it in. It's safe, and Windows carries on. The key is at [account.microsoft.com/devices/recoverykey](https://account.microsoft.com/devices/recoverykey). [BitLocker](guides/bitlocker/)

## The system is greyed out and says "Not offered yet"

hop hasn't seen it work yet. Pick another system for now. [Which system should I pick?](guides/choose-a-system/#greyed-out-in-the-list)

## hop says it can't use a drive

Pick the drive and hop says why. The fixes are in [Which drive should I pick?](guides/which-drive/#why-hop-refuses-a-drive)

## A black screen when the installer starts

Usually graphics. Restart and choose **safe graphics** or **basic graphics** in the installer's first menu. [Troubleshooting](guides/troubleshooting/#a-black-screen-when-the-installer-or-linux-starts)

## I lost the install steps

They're in `HOP-STEPS.txt` on hop's installer partition, **HOPINSTALL**. This site has them too, for every system. [What to click](guides/what-to-click/)

## "An earlier attempt left something behind"

Click **Clean up**. It removes what hop made, and your files stay. [hop, screen by screen](guides/screens/#clean-up)

## "The EFI system partition is too full"

Files from an earlier Linux usually fill it. Click **Clear old startup files**. [Distro hopping](guides/distro-hopping/)

## "Windows' startup partition needs a repair"

A Linux installer or a partition tool marked it as the wrong kind. Click **Repair**. Nothing on it changes.

## Linux is installed, but the PC only starts Windows

Open hop and click **Start Linux**. [Living with two systems](guides/after-install/#the-pc-only-starts-windows)

## The download keeps stopping

hop waits for the connection and carries on by itself. If it gives up, click **Install** again: it keeps what it has and goes on from there.

## Windows isn't in the Linux menu

Use your boot menu key for now, then fix the menu from Linux. [Living with two systems](guides/after-install/#windows-isnt-in-the-linux-menu)

## Still stuck?

The full list is in [Troubleshooting](guides/troubleshooting/). Or [ask for help](guides/get-help/).
