---
title: Living with two systems
summary: Switching between them, and fixing the small things.
group: Afterwards
order: 1
---
Your PC now usually starts Linux first, with a menu to pick Windows. Your boot menu key always works too.

## First, remove the installer

Open hop in Windows. It says Linux **is installed** and offers **Remove the installer**. Click it to free about 8 GB. Linux stays. Then click **Delete downloads** to remove the ISO too.

Sometimes hop keeps the installer partition, because removing it would stop Linux starting. CachyOS is one. hop empties it into a drive called **SHARED** that Windows and Linux can both use, and says why. Don't delete it yourself: it goes when you remove that Linux with hop.

## Switching between Windows and Linux

Most Linux systems show a menu with Windows on it as the PC starts. Or tap your boot menu key as the PC powers on, and pick.

| Maker | Boot menu key |
| --- | --- |
| MSI | F11 |
| ASUS | F8 |
| HP | F9 |
| Acer, Dell, Lenovo, Gigabyte, Toshiba, Razer | F12 |

## Windows isn't in the Linux menu

Start Windows with the boot menu key for now. Then, in Linux, open a terminal and run:

```
sudo update-grub
```

Some systems also need `GRUB_DISABLE_OS_PROBER=false` in `/etc/default/grub` first. On Omarchy, run `limine-scan` instead.

## The clock is wrong after switching

Windows and Linux read the PC's clock differently. In Linux, run:

```
timedatectl set-local-rtc 1
```

## Windows' drive is read-only in Linux

Windows may be half-asleep, which laptops do by themselves. Restart Windows (a real restart, not shut down or sleep), then try again in Linux. Don't force it: that can damage your files.

## A Windows recovery update fails

Linux sits right after C:, where Windows keeps a small recovery partition. If an update fails with error 4502 because that partition is too small, Windows can't grow it. Microsoft's fix is in [KB5028997](https://support.microsoft.com/en-us/topic/kb5028997-instructions-to-manually-resize-your-partition-to-install-the-winre-update-400faa27-9343-461c-ada9-24c8229763bf).

## First things to do in Linux

- Install updates with the system's own updater.
- Check Wi-Fi, sound and sleep all work.
- If you game, install Steam from its app store.
