---
title: It went back to Windows
summary: The PC skipped the installer. Nothing is broken. Here's what to try.
group: Stuck
order: 2
---
Open hop again. It looks at what happened on your PC and shows what to try, in the right order. Your files are fine, and the installer is still there.

hop says your system "**isn't installed yet**" and offers **Try again**, plus **Try another way** or **Open BIOS**. The steps below are the same ones.

## Pick it by hand

Some PCs ignore hop's request to start the installer.

1. Restart, and keep tapping the boot menu key as the PC powers on.
2. Choose the entry ending in **(hop)**, such as "Ubuntu installer (hop)".

| Maker | Boot menu key |
| --- | --- |
| MSI | F11 |
| ASUS | F8 |
| HP | F9 |
| Acer, Dell, Lenovo, Gigabyte, Toshiba, Razer | F12 |

The key not working? In Windows, hold **Shift** while you click **Restart**, then choose **Use a device**, if your PC offers it.

## Try another way

If your PC ignored hop, click **Try another way**. hop puts the installer first in the startup order and restarts.

Until you open hop in Windows again, every restart goes to the installer. To reach Windows meanwhile, use the boot menu key and choose **Windows Boot Manager**. Opening hop puts Windows first again.

## Turn off Secure Boot

A security error, or Windows again, can mean Secure Boot stopped it.

1. Click **Open BIOS** in hop.
2. Find **Secure Boot**, usually under Security or Boot.
3. Set it to **Disabled**, then save and exit.

More in [Secure Boot](guides/secure-boot/).

## The entry isn't in the list

Your PC removed it. Click **Try again**, which adds it back.

On Lenovo PCs, if it keeps happening, turn off **Boot Order Lock** in the BIOS.

## It stops at a grub prompt

This happens with Linux on a second drive: the PC didn't wake that drive up in time. **Fast Boot** is the usual reason.

1. Hold the power button to turn the PC off. It goes back to Windows.
2. Click **Open BIOS** in hop and turn off **Fast Boot** (sometimes **Ultra Fast Boot**).
3. Click **Try again**.

## The screen went black

Usually the graphics driver. Restart, and in the installer's first menu, choose the entry with **safe graphics** or **basic graphics** in its name. More in [Troubleshooting](guides/troubleshooting/#a-black-screen-when-the-installer-or-linux-starts).

## A different installer started

The PC found another Linux installer first. Unplug any USB installers. Delete other tools' installer partitions in Disk Management if you don't need them.

## You'd rather stop here

Click **Undo changes** in hop. It removes everything hop made and gives the space back.
