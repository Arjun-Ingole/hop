---
title: What to click in the installer
summary: Keep hop's steps with you through the restart, and what they say for each system.
group: During the install
order: 2
---
hop's Ready screen lists the exact choices, with your sizes filled in. **Follow those.** This page is the backup, for when hop isn't open.

> Don't choose **Erase disk**, unless you chose Replace Windows. The installer is running from this same disk.

## Keep the steps with you

hop closes when the PC restarts, so take the steps along:

1. On the Ready screen, click **Copy steps**.
2. Paste them somewhere you can see during the install, such as a note on your phone.

They're also saved as `HOP-STEPS.txt` on hop's installer partition, called **HOPINSTALL**, which you can open from the live system.

Keep the installer in **English**. Every button the steps name is the English one. You can change the language in Linux afterwards.

## Ubuntu and its flavours

For Ubuntu, Xubuntu, Ubuntu Budgie, Ubuntu Cinnamon, Edubuntu and Ubuntu Studio:

1. Pick your language and keyboard, then start the installer.
2. Choose **Install (name) alongside Windows**. It uses the space hop set aside.
3. If that's missing, choose **Manual installation**, select the free space, click **+** and make an **ext4** partition mounted at **/**.

## elementary OS and Pop!_OS

hop has already made two partitions for these.

1. Pick your language and keyboard, then choose **Custom Install (Advanced)** on elementary OS, or **Custom (Advanced)** on Pop!_OS.
2. Click the big partition named **LINUXROOT**. Use it as Root (/) and format it as ext4.
3. Click the 1 GB partition named **LINUXBOOT**. Use it as Boot (/boot/efi) and format it as FAT32.
4. Leave everything else alone and click **Install**.

## Linux Mint

These are for Linux Mint 27. For an older Mint's ISO, follow [Zorin OS](#zorin-os) below: it has the same installer.

1. On the desktop, open **Install Linux Mint** and click **Let's go!**. Pick your language, time zone and keyboard, then make your account.
2. At **Installation Type**, choose **Manual Partitioning** and click **Next**.
3. Right-click the big partition hop made and choose **Assign to /**. hop tells you its size.
4. Leave **/boot/efi** where it is, on Windows' small **EFI System Partition**. It isn't formatted.
5. Click **Next**, and **Next** again on **Advanced options**.
6. Check the **Summary** formats only that one partition, then click **Install**.

Don't choose **Automated Installation**: it erases the whole disk, Windows too.

## Zorin OS

1. Pick your language and keyboard, then click **Continue** until **Installation type**.
2. It says it can't create, delete or resize partitions here. That's expected: hop already made one.
3. Click the big partition hop made, then **Change...**.
4. Set **Use as** to **Ext4 journaling file system**, tick **Format the partition**, set **Mount point** to **/** and click **OK**.
5. Leave **Device for boot loader installation** alone, and click **Install Now**.
6. Check only that partition will be formatted as **ext4**, then click **Continue**.

Don't format anything else, including the 1 GB **fat32** partition next to it.

## Fedora and Ultramarine

1. On the welcome screen, choose **Not Now**.
2. Open the install app from the dock, then pick your language.
3. Select the drive with hop's space and choose **Share disk with other operating systems**.
4. If it warns **/boot/efi** is small, click **Next** again. hop checked there's room.

Don't choose **Use entire disk**.

## Fedora KDE

1. In the **Welcome Center** window, click **Install to Hard Drive**, then pick your language.
2. The rest is the same as Fedora, from step 3 above.
3. After the restart, click **Begin Setup** to make your account.

## Kali Linux

1. At the menu after restarting, press Enter on **Graphical install**.
2. Pick your language, location and keyboard. Fill in a name for the PC, your name and a password.
3. At **Partition disks**, choose **Guided - use the largest continuous free space**, then **All files in one partition**.
4. Choose **Finish partitioning and write changes to disk**. It lists what it formats: only its own new **ESP**, **ext4** and **swap**. Then choose **Yes**.
5. Leave **Software selection** as it is and click **Continue**. It takes a while.
6. It says to remove the installation media at the end. There's nothing to remove. Click **Continue**.

## NixOS

It needs the internet, so connect first, from the menu at the top right. The installer opens by itself.

1. Pick your language, location and keyboard. Fill in your name and password, tick **Use the same password for the administrator account**, and choose a desktop.
2. At **Partitions**, choose **Manual partitioning**.
3. Click **LINUXROOT**, the big one, then **Edit**. Choose **Format**, set **File System** to **ext4** and **Mount Point** to **/**.
4. Click **LINUXBOOT**, the 1 GB one, then **Edit**. Leave it on **Keep** and set **Mount Point** to **/boot**.
5. The **Summary** says it deletes one partition and makes a new one. That's the empty **LINUXROOT** being replaced. If that's the only one, click **Install**.

NixOS's menu doesn't list Windows. Use your PC's boot menu key.

## Debian and CachyOS

**Debian:** at the menu after restarting, press Enter on **Live system**. Then open **Install Debian** on the desktop.

**CachyOS:** in the CachyOS Hello window, click **Launch installer**. On the **Bootloader** screen, choose **GRUB**. The others can fill Windows' small startup partition.

Then, for both:

1. At **Partitions**, choose **Manual partitioning**.
2. Click the **Free Space**, then **Create**. Set **File System** to **ext4** and **Mount Point** to **/**.
3. Click Windows' small **FAT32** partition, usually first in the list. Not **HOPINSTALL**. Click **Edit**, leave **Content** on **Keep**, and set **Mount Point** to **/boot/efi**.
4. It says the EFI system partition is set up wrong. Click **OK** and carry on. hop checked there's room.
5. CachyOS only: on **Desktop**, pick one, such as **Plasma Desktop**. It starts on **No Desktop**.
6. Fill in your name and password. Check the **Summary** lists only the new ext4 partition and /boot/efi, then click **Install** (and **Install Now** on CachyOS).

CachyOS needs the internet during its install.

## Arch Linux

Arch starts at a text prompt and needs the internet. Plug in a cable, or connect to Wi-Fi with `iwctl`.

1. Type `archinstall` and press Enter.
2. Open **Disk configuration**, then **Partitioning**, and choose **Manual Partitioning**. Select the drive with the free space.
3. Select the free space and make an **ext4** partition with the mountpoint **/**.
4. Select Windows' small **FAT32** partition, choose **Assign mountpoint**, type **/boot/efi** and keep it unformatted. Don't use **/boot**: that would fill it.
5. Under **Bootloader**, choose **Grub**. Set up the rest as you like, then choose **Install**.

## Omarchy

1. Press **Return**. Choose your language if asked, then your keyboard.
2. Make your account. Your password also unlocks the disk if Omarchy encrypts it.
3. Under **Select install disk**, choose the disk Windows is on.
4. Under **Select installation mode**, press Down to **Free space install (alongside existing data)**. **Not Full disk install**, where the cursor starts: that erases Windows.
5. Check it says it will install in about the size you chose, then choose **Yes, install**.
6. When it's done, choose **Reboot Now**.

Omarchy's menu doesn't list Windows. Use your PC's boot menu key, or run `limine-scan` in Omarchy to add it.

## On a second disk

The steps are different there, and hop shows the right ones. They name the disk to pick. Choose that one, not the disk Windows is on.
