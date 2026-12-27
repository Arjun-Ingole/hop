---
title: Which drive should I pick?
summary: C:, D:, free space or a second disk.
group: Start here
order: 4
---
Any drive hop offers works. If you have a second disk with free space, that's the easiest. Otherwise, C: is fine.

Linux always gets its own partition (a separate slice of the disk), wherever it goes. Windows carries on as before.

## The short answer

1. **A second disk with free space.** Nothing else has to shrink, it's the easiest to undo, and Linux survives a Windows reinstall.
2. **Free space that's already there,** on any disk. Nothing has to shrink.
3. **The fastest drive with room.** An SSD is much faster than a hard drive, and you'll feel it every day.

If C: is full, hop suggests a drive that isn't, and the main button switches to it.

## How to choose one

Click the drive's name in the second line of hop's window. The list shows every drive, with how much it can spare. Drives hop can't use are greyed out and say **Can't be used**. Pick one to see why.

## What each choice does

| Where | What happens |
| --- | --- |
| **C:** | hop shrinks it, and Linux goes straight after it |
| **D: or another drive** | hop shrinks that drive instead. Its files stay |
| **Free space** | Nothing shrinks |
| **A second disk** | Linux goes on that disk. Not yet for Debian, CachyOS, Kali, NixOS, Fedora KDE, Linux Mint, Zorin OS or Omarchy |

## Where the download goes

Your Downloads folder, unless it's short of room. To pick a drive yourself, open the drive list and click **Save the download on drive…** at the very bottom (it names the drive it's using now). It only shows when you have more than one drive with room.

## Why hop refuses a drive

The usual reasons:

- **USB, removable or network drive.** Linux has to go on a disk inside the PC. The download can still go there.
- **It could be unplugged.** Thunderbolt and USB4 drives are refused. So is an inside disk whose port has "hot-plug" turned on in the BIOS (the PC's settings screen). Turn that off and restart.
- **Not set up, or MBR.** A brand new disk needs setting up as GPT in Disk Management. Converting an MBR disk erases it, so copy your files off first.
- **RAID or dynamic.** Linux installers can't use these.
- **Locked with BitLocker.** Unlock it in File Explorer, then open hop again.
- **Not NTFS.** Windows can only shrink NTFS drives. Free space next to one is still offered.
- **Another system on the disk.** hop leaves a disk with another Windows or Linux alone.

The full list is in [Troubleshooting](guides/troubleshooting/#hop-wont-use-a-drive).

## How much space to give Linux

- **25 GB** is the least hop allows. It fills up fast.
- **60 to 120 GB** is comfortable for everyday use.
- **Games?** Add them up and add plenty. One big game can take 100 GB.

You can open your Windows files from Linux (unless BitLocker is on), so you don't need to copy them across.
