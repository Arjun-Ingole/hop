# Changelog

## Unreleased

### Changed

- hop's shrink tool can see the eMMC storage of older Atom and Celeron laptops, and shows how far it has got while it shrinks. This comes with the next shrink image, shrink-2: 0.3.10 still uses shrink-1, which was tested end to end.

## 0.3.10 - 2026-12-28

### Added

- **Linux Mint 27**, in Cinnamon, MATE and Xfce. It came out with an installer of its own, which leaves out the disk it was started from, and that's the one Windows is on. hop moves what it looks at out of the way as the live system starts, and has the steps for the new installer. 0.3.9 downloaded Mint 27 but still showed the steps for the old one. Your own ISO of an older Mint keeps the steps that fit it, and a Mint release hop hasn't tried is no longer picked up by itself.
- **Start Linux**, for a PC that only starts Windows after Linux is installed (issue #41). Some firmware, an Acer's among it, drops startup entries it didn't make. hop finds Linux's boot loader on the disk, adds the entry back if it's missing, and restarts into Linux once. What the PC starts by default stays as it is. If the PC opens Windows again, it says what to try, including an Acer's own setting for trusting a boot file.

### Fixed

- **A download over a slow or shaky connection no longer starts over** (issue #45). Each connection had to bring in a whole 8 to 32 MB piece without a break, or begin that piece again, and after a few tries everything went to the slower way, whose unfinished file hop then deleted. Now a dropped connection goes on from the byte it got to, hop waits up to four minutes for the internet to come back, and an unfinished file is always kept. Only one that's bigger than it should be is thrown away.
- An ISO of Omarchy 4.6 is refused on a second disk, as 4.5 is. hop still downloads 4.5.0, because 4.6.3 didn't finish installing when it was tried.

All three Linux Mint 27 editions were installed and started in a virtual PC, with their real installer. Start Linux was tested on Windows 11 in a virtual PC, with a stand-in for Linux's boot loader, not on that Acer. Nobody has reported trying either on a real PC yet.

## 0.3.9 - 2026-12-27



### Added

- **Kali Linux**, next to Windows, with its full offline installer. It needs Secure Boot off.

### Changed

- **hop opens much faster.** On a test PC the first screen came up in 3 seconds instead of 20, and in 14 instead of 58 right after Windows started. Picking a drive, checking the PC, undoing and checking the copy are each about 2 to 6 times faster.
- **Downloads use up to four connections** where the server allows it, which helps most where each connection is limited. A download that's cut off still carries on from where it was, and every file is still checked against its official checksum.
- The ISO is read once instead of twice while it's copied. Every file is still read back from the disk and compared.

### Fixed

- **The installer no longer opens again after Linux is installed** (issue #41). Some PCs, an Acer among them, make a startup entry of their own for any disk with a standard boot loader on it, and put it first. The installer partition had one, so each restart opened the installer instead of the new Linux. hop now renames that file once it has its own copy in place.
- CachyOS comes from its mirror when its download server can't be reached (issue #41).
- **Fedora KDE** has its whole name in the list.
- While a list is open, nothing behind it moves any more.

Kali was installed and started in a virtual PC, with its real installer. Nobody has reported trying it on a real PC yet. The fix for issue #41 was tested by giving a virtual PC the same kind of startup entry, not on that Acer.

## 0.3.8 - 2026-12-26

### Added

- **NixOS**, next to Windows, with its graphical installer. hop takes the newest stable release, checked against the project's own checksum. NixOS keeps its kernels where the PC starts from, and Windows' startup partition is too small for them, so hop makes NixOS a 1 GB one of its own and Windows' isn't touched. It needs Secure Boot off. Thanks to [5ejd](https://github.com/5ejd), who started this in #40.
- **Fedora KDE**, next to Windows (issue #20). It's signed as Fedora Workstation is, so Secure Boot can stay on.
- Your own ISO of either is recognised by what's on it. One made for ARM64 PCs is refused with a message that says so.

### Changed

- Fedora's and Ultramarine's steps say to click **Next** again when the installer warns that `/boot/efi` is small, as its screen asks.

Both systems were installed and started in virtual PCs, with their real installers. Nobody has reported trying them on a real PC yet. Fedora KDE was tried with Secure Boot off.

## 0.3.7 - 2026-12-25

### Added

- **A Vietnamese translation of the README** (README.vi.md), linked from the top of the English one.
- **hop clears what earlier systems left behind.** Trying one Linux after another could fill Windows' small EFI partition with old kernels and boot loaders, and the startup menu with entries that start nothing. When there are some, the first screen offers **Clear old startup files**, lists each one, and clears them. With another Linux installed, it only offers what names a Linux that's gone. Windows' files, the PC maker's and anything hop can't be sure of stay, and nothing goes while a Linux boot menu may be what starts Windows. hop keeps a copy for 30 days, and offers to put it back if that Linux turns up.
- **hop offers to delete the ISOs it downloaded**, finished or not, on the first screen and after removing the installer. Your own ISO is never offered.
- **An EFI partition marked as the wrong kind can be repaired** (issue #36). A Linux installer or a partition tool can do that, and then Windows can't open it. hop used to blame security software. Now it says what's wrong and puts the mark back, without writing anything in the partition.

### Changed

- **A full or blocked EFI partition stops an install before the download**, not after it (issue #41). The message also counts what's outside `\EFI`, where a Linux that used the partition as `/boot` leaves its kernels. Before, it said Windows' own files filled it.
- Removing another Linux pauses BitLocker first, as installing does, because a change to the startup menu can make it ask for the recovery key.
- Closing hop while it reads the PC lets it finish with the EFI partition first, so that doesn't keep a drive letter.
- The empty partition Undo sometimes leaves so a Linux keeps starting now goes when hop removes that Linux.
- The steps for Arch and CachyOS say why the EFI partition goes on `/boot/efi`, and every system's steps say to open hop again afterwards.
- When Windows can't say which disk it's on, hop says so in plain words (issue #37). When something stops with Windows' own error, hop leaves out PowerShell's account of it, and the log says which command it was (issue #26).
- An ISO without `\EFI\BOOT\BOOTX64.EFI` is no longer called one that can't start on a UEFI PC (issue #39), and hop says which Fedora editions it knows when given another (issue #20).
- The bug report lists what's on the EFI partition, and every disk.

## 0.3.6 - 2026-12-10

### Fixed

- **Make room stopped before its restart on some PCs** (issue #24). Windows refused to set up the task that opens hop again when it was given the account's ID, as can happen with a Microsoft account, with `(15,8):UserId:` in the message. hop now tries the account's name when that happens, and says what Windows answered both times if neither works. Thanks to Rafet (#29).
- If the PC doesn't restart into hop's shrink tool, **Restart now** and **Don't shrink** no longer wait behind Windows measuring C:, which could take minutes.
- If Windows can't restart into the shrink tool, hop takes away the one-time startup entry, so it doesn't run at some later restart.
- The low-memory warning no longer suggests Lubuntu, which isn't offered. It suggests Xubuntu and Linux Mint Xfce.
- Your own ISO's error message no longer says it has to keep the name its project gave it, and the file picker no longer asks for an Ubuntu-based ISO. A renamed Ultramarine ISO is recognised by what's on it.
- On Windows in a language other than English, a download that fails over the newest TLS now falls back on TLS 1.2, as it does in English.
- Make room no longer stops when clearing the change journal prints a warning, and shows its notice straight away if putting settings back gave up when Windows started.
- Startup entries split into several paths, large firmware variables, a start order that lists an entry twice, and cut-off 64-bit startup files are read correctly instead of stopping hop. A firmware variable hop can't read is never taken to be free.
- Disk reads that come back empty or short are treated as unreadable, never as an empty partition.

### Changed

- **Opening hop is quicker when it's finishing something.** Opening to Restart, Undo, Clean up or the end of Make room no longer waits for Windows to measure C:. Listing drives no longer checks the same disk again for each partition, startup entries are read from the firmware once instead of twice, and checking the installer's copy uses less memory.
- **Safer as administrator.** hop only loads Windows' own DLLs from System32, never from the folder it was opened from, such as Downloads, and runs Windows' tools, such as `bcdedit` and `diskpart`, by their full path. Downloads only use HTTPS, curl's messages no longer go through a file in your temp folder, and stopping a download can only stop hop's own curl.
- hop checks who can change `C:\ProgramData\hop` before it trusts it, and resets it if anyone but administrators and Windows can.
- Removing another Linux's startup files only ever removes one folder directly under `\EFI`, never hop's own, and hop refuses to remove the partition Windows starts from.
- The bug report also hides a shortened Microsoft-account folder name, download tokens and proxy passwords.

## 0.3.5 - 2026-11-28

### Added

- **The install steps outlast the restart.** The Ready screen has a **Copy steps** link, and the steps are also written to `HOP-STEPS.txt` on the installer partition, which can be opened from the live system.
- **Your own ISO is known by what's on it**, not only by its file name. A renamed `mint.iso` now gets Linux Mint's route, and so do Zorin OS, elementary OS, Pop!_OS, the Ubuntu flavours, Debian, Fedora, Ultramarine, Arch, CachyOS and Omarchy, when the ISO says plainly which it is. Anything hop isn't sure of is treated as before.
- The preparing screen says what hop is doing at each step, such as checking the download or the copy, and the download's speed and time left. The taskbar shows the progress too, and Windows says hop is changing the disk if a shutdown has to wait for it.
- In the list of systems, those hop doesn't offer yet are dimmed, and those that need Secure Boot off say so on a PC where it's on. Typing a letter jumps to a system, the mouse wheel changes the Linux size, Escape goes back, and screen readers can name every control.

### Changed

- **Opening hop no longer waits for Windows to measure C:.** When that takes more than 20 seconds, the screen appears with C:'s estimate, and the systems and other drives can be chosen while Windows carries on. Nothing that changes the disk is offered until it has answered.
- **The download no longer costs the free space after the drive.** It goes inside the drive, so only what the drive can give up pays for it. The shrink tool no longer shrinks the drive by an extra 8 GB for it, and no longer refuses a drive that has room for Linux and the download.
- **Fewer things that look like malware to security software** (issue #23). Restore points are deleted one by one, for that drive only, instead of with `vssadmin delete shadows /all`. The change journal is only cleared when it may be what's in the way. hop's copy for Make room's tasks is deleted by Windows as it next starts, instead of by a command line that waits and deletes, and hop tidies any left over when it opens. hop.exe says who made it in its properties.
- Downloads use the newest TLS this Windows has, such as TLS 1.3 on Windows 11, falling back on TLS 1.2. Pop!_OS's and Fedora's download lists are tried again when the connection drops, curl's own error is logged when a download fails, and a server that doesn't say the file's size still shows how far it has got.
- A PC that only has Microsoft's older 2011 Secure Boot certificate is told to install Windows updates or a BIOS update for an ISO signed with the 2023 one, not to look for a BIOS option.
- The copy of the installer is checked from the disk itself, past Windows' memory, which only gave back what was written.
- The bug report says which partition each startup entry starts from, and hides the signed-in person's name and domain, and a work OneDrive's organisation, as well as the account hop runs as.
- An internal SATA drive on a hot-plug port is no longer called a Thunderbolt or USB4 drive. It's still refused, with what to change in the BIOS.

### Fixed

- **Clean up couldn't remove the installer partition on some Acer laptops** (issue #21). Their firmware adds a startup entry of its own, such as `Linpus lite`, for the ISO's fallback loader on the installer partition. hop took that for Linux's boot loader: it said Linux was installed when it wasn't, and kept the partition for good. That entry no longer counts, a boot loader alone no longer means Linux is installed, and Clean up only keeps the partition for a Linux boot loader while a Linux partition is still on a disk. Entries that start from a partition hop removes go with it.
- **Make room could go round "Moving files out of the way" for ever on a slow disk.** Windows' file move has a 15-minute limit, and on an old laptop it reached it every time and freed nothing ("Windows can only release 0.0 GB"). Being stopped part way made hop offer to move files again, and never its shrink tool, so each try ended where it started. Now, after two runs in a row that were stopped and freed nothing, hop offers its shrink tool instead, even with hop closed between them. A run that frees some still offers to move files again. Which drive Make room tried is now kept by its disk's ID, not its number, which Windows can change between starts.
- hop could miss that the PC had come back from the installer, when the live system had set the PC's clock to UTC in a time zone ahead of it.
- Deleting restore points now sets the space aside straight away, as Make room does, so a new restore point can't take it back before the install.
- The memory check for replacing Windows with Omarchy, once the ISO is open, now counts the live image on its second partition.
- The ISO is held open from its checksum until the copy is done, so nothing else can change it in between.
- What Windows says about moving files is about its last run, and Make room moves less on a data drive, which keeps less free. Make room's task is set up by the account's ID, which work accounts need. Giving free space back to a drive goes through the same time limit as every other question to Windows.
- Startup entries numbered above 0x00FF, as some firmware numbers its own, are now seen.

## 0.3.4 - 2026-11-15

### Changed

- **Lubuntu and Ubuntu Unity are refused next to Windows for now.** They use Calamares, not Ubuntu's installer, hop's steps for Ubuntu Unity named choices its installer doesn't have, and neither has been seen starting afterwards. Debian and CachyOS waited for the same proof.
- **Replacing Windows with Omarchy works with 4.5, which is what hop downloads.** It was only made for 4.0, so with 4.5 it was refused after a 6 GB download. 4.5's menu stops the live system copying itself to memory, and its installer reads a 3.9 GB root image from the partition it would erase. hop now takes that word out, and has the live system copy the root image and its checksum to memory as it starts, then let go of the partition. Seen in a virtual PC with 11 GB of memory, with and without encryption: nothing on the disk was open, the installer erased it, and Omarchy 4.5.0 started from it. It needs the ISO's size plus 4 GB of memory, about 10 GB, as before.
- **Omarchy on a second disk is refused before hop's own download, not after it.** That was only seen with 4.0, and still works with your own 4.0 ISO.
- **Your own ISO of Linux Mint, Zorin OS, elementary OS or Pop!_OS now gets that system's own route**, by its file name. As an ordinary Ubuntu-style ISO, Mint's and Zorin OS's installer couldn't make partitions on the disk it started from.

### Fixed

- **hop could sit on "Looking at the drive and the startup menu" for a very long time** (issue #17). Opening hop waited for Windows to work out how far C: shrinks, which can take minutes, then asked again for the file in the way, and again when C: was chosen, each time with a 5-minute limit, and a question it gave up on went on running behind the next. Now there's only ever one question per drive. Opening hop waits 20 seconds for it, then goes on with C:'s estimate while Windows carries on, and choosing C: waits for that same answer, within the same 5 minutes. The file in the way is read from the answer just had. While it waits, the screen says what for. Make room and Install still ask afresh, after any earlier question has finished, so their figures are never from before the drive changed. A copied report no longer waits for it at all.

- **CachyOS and Debian could be stopped by "The EFI system partition is too full" when there was room.** hop kept 25 MB free there for their installers, as for Fedora's, but in a virtual PC CachyOS's added one 168 KB file and Debian's about 5 MB. It now keeps 4 MB for CachyOS and 8 MB for Debian. hop also no longer copies an ISO's 32-bit startup files, such as `BOOTIA32.EFI`, to that partition: the 64-bit loader it starts never uses them. And for Arch it now counts the file it really copies there, the ISO's EFI Shell. When the partition really is too full, hop now says which other systems' folders take the most room there, and logs every folder's size.
- **A full audit, with every fix below found by reading the code and none of them seen on a real PC.** None could lose data or stop a PC starting.
  - Continue on a Make room notice left hop on "Checking this PC" for good.
  - The slider cut the size chosen when only hop's shrink tool could reach it, so the tool shrank for less than the screen said.
  - A failed install gave back the space Make room or the shrink tool had set aside, so it had to be made again.
  - Remove could be started twice. Closing hop while it only read the PC again said "hop is changing the disk". A failed second look after work that succeeded was reported as that work failing.
  - A drive is now measured before anything is offered on it, and isn't measured at all when hop opens to Restart or Undo.
  - With another Linux on the disk, the Make room link was missing.
  - Clean up with no record no longer grows C: over free space hop's partitions were never in.
  - hop checks for two free drive letters before the disk changes. An EFI partition that already has a letter is used as it is.
  - "Try another way" no longer leaves the one-time start set when the firmware refuses the new order.
  - Make room's set-aside space is now recorded by its disk's ID, not its number, which Windows can change between starts.
  - The shrink tool: its tasks' copy of hop is no longer deleted while they need it, its folder on the EFI partition is looked for again if it couldn't be removed, a set-up that stopped part way is taken away instead of offered, and hibernation comes back before the drive's files are counted.
  - A missing checksum from Pop!_OS's or Fedora's own list now stops the download instead of skipping the check.
  - The memory check for replacing Windows used sizes rounded to whole GB, so an 8 GB PC could be refused elementary OS or Ultramarine with "needs 8 GB, this PC has 8 GB".
  - Built-in eMMC storage is no longer called a USB, removable or network drive.

## 0.3.3 - 2026-11-09

### Added

- **Make room can shrink a drive from outside Windows.** On some PCs, Windows can't move a few of its own files, such as `$Mft::$BITMAP`, so it releases almost nothing from a drive with plenty free: 0 GB of 197 GB free on one Dell, about 1 GB in issue #6. When Windows' own way falls short, Make room now offers to restart into hop's shrink tool, which shrinks the drive with `ntfsresize`, as GParted does, and restarts into Windows. It's Fedora's signed startup files and a small Linux that does only that, so it starts with Secure Boot on. It checks everything before writing anything, and changes nothing if Windows is hibernated, the drive is marked to be checked, or the drive changed since. hop then has Windows' own disk check scan the drive, finds the space set aside, as Make room leaves it, and Undo gives it back. It can't shrink an encrypted drive, so it asks for BitLocker or Device encryption to be off first. Tested on a real Windows 11 in a virtual PC with Secure Boot on: C: went from 127 to 82 GB, with every file the same afterwards and Windows' disk check finding no errors.

- Omarchy 4.5.0, tested installing next to Windows in a virtual PC, with and without encryption, and with 4 GB of memory. When omarchy.org offers a version hop hasn't tried yet, hop now installs the newest one it has, by its own checksum, instead of refusing.

### Changed

- **Make room is part of choosing the size.** The slider now reaches as far as the drive's free space, with the part Windows can't release yet striped. Drag into it and the button becomes Make room, which says how much Windows releases now and what it takes to get the rest. Before, the slider stopped at what Windows released, and Make room was a small link that people missed.

### Fixed

- **Make room's space could be taken again before the install.** It turned off the paging file and hibernation, moved files, and only shrank the drive when you clicked Install. Closing hop, restarting, or waiting too long turned them back on, and the paging file could come back at the end of the drive, as it did in issue #6. Make room now shrinks the drive by the size you chose as soon as there's room, so the space waits after it, and turns everything back on straight away. The install uses that space, Undo gives it back, and until you install, a link gives it back to the drive. hop comes back from the restart with the size you chose, and says plainly when Windows released less.
- **Remove the installer could stop Linux starting.** Windows renumbers every partition after one it removes, and CachyOS's GRUB finds its partition by number, so it stopped at "no such partition". hop now reads Linux's boot files on the EFI partition first. When something there names a partition that would be renumbered, or hop can't tell, it keeps the installer partition, empties it into a drive called SHARED that Windows and Linux can both use, and says why. When they find Linux by ID, as Debian's do, the installer is removed as before. Seen in a real GPT on a virtual disk, and in CachyOS's and Debian's own boot files.
- **Make room could give up on `$Mft::$BITMAP` without moving any of it** (issue #6). When NTFS turned down a move, hop tried again elsewhere until it ran out of tries, so one part NTFS won't move, such as clusters past the end of a file's data, could stop the rest, and the log didn't say why. hop now moves only the part NTFS can move, stops at once on a move NTFS will never make, and logs why a move failed and where the file sits. When that file is still in the way afterwards, hop no longer offers to move files again, since that can't help.
- The log no longer says `Finished moving files (code )` when moving files stopped at the time limit.
- An installer partition a Linux installer was told to boot from now stays as it is, instead of being removed with Linux's boot loader on it.
- hop now keeps the PC awake through the whole install, including the download and the copy, not only Make room and clean-up.
- When something stopped Windows restarting into the installer, hop now says the next restart opens the installer, whenever it happens, as it always did.
- Make room's safety task now reads the time it saved the same way on every PC. On a PC set to the Thai or Arabic calendar, it could put the settings back 20 minutes after the restart instead of waiting a day for someone to sign in.
- The install steps now say to keep the installer in English, because every button they name is the English one.
- Debian's and CachyOS's steps next to Windows now match their real installer screens, as followed to a working install in a virtual PC: ext4 rather than CachyOS's btrfs, the EFI partition warning and what to do about it, and CachyOS's Desktop screen, which starts on No Desktop. Both started with Windows' EFI partition at 100 MB and 200 MB.
- The steps for Debian, CachyOS and Arch now find Windows' EFI partition by its size and FAT32, as every installer shows it. CachyOS lists it as /dev/nvme0n1p1 or Windows Boot Manager, never "EFI System Partition", and HOPINSTALL is FAT32 too.
- When an ordinary file limits the shrink, Make room tries to move it too. Something usually keeps a file like that in place, such as the app using it, so this may not work. If it doesn't, hop now names the full path and says what to do.

## 0.3.2 - 2026-11-02

### Added

- Omarchy 4.5.0-rc3, from your own ISO with the name it's downloaded with. Its new installer reads a system image from the install media, which hop now keeps where it looks. Tested installing next to Windows in a virtual PC, with and without encryption.

### Fixed

- New partitions that start offline, as on some PCs, are brought online. Formatting them failed with "Invalid Parameter".
- Undo after a failed install removes the partitions it just made, even over old data, and says if one is left.
- Make room moves NTFS system files even when defrag used up its time.
- Your own ISO of Omarchy, Arch, CachyOS, Fedora, Ultramarine or Debian is accepted, by its original name.
- hop says when BitLocker is encrypting or decrypting C:, and when it's on for a drive that's short of room.
- A damaged Make room record no longer reopens hop at every sign-in, and hop says so, and what Make room couldn't turn back on, as it opens.
- hop checks which partition diskpart has selected before deleting with it.
- Make room's safety task names SYSTEM by its SID, so it registers on Windows in any language.

## 0.3.1 - 2026-11-02

### Added

- **Try another way.** When the firmware won't follow hop's one-time start, hop can put the installer first in the startup order, and moves it back the next time hop opens in Windows. Until then, the PC's boot menu is how to reach Windows.
- **Turn off Secure Boot.** Systems that need it off now get a button and steps, by PC maker, and hop restarts into the BIOS for you. BitLocker is paused for that restart.
- **Report this on GitHub** copies a report and opens a new issue to paste it into. Nothing is sent by itself.
- hop keeps the PC from sleeping on its own while it works.
- hop tests a startup menu change before the disk changes, and warns if the firmware refuses it.
- Intel RST/VMD and other RAID controllers are spotted by name, because their drives can report as plain NVMe.
- Troubleshooting for a black screen, with `nomodeset`.

### Fixed

- **hop no longer says a system is ready when it isn't.** A Cancel could stop the install with no error, and hop read that as success: "ready", with steps for 0 GB. A stopped install now counts as stopped, hop checks it reached the end, and Cancel appears a moment later, so a double click on Start can't hit it.
- **Screens only say what's been checked.** Removed, gone and space back now rest on reading the PC afterwards. A new partition alone no longer means Linux is installed. Clean up lists what it couldn't remove. Undo says the ISO stays, and where. A drive that can't be measured no longer reads as full.
- **Make room gets past `$Mft::$BITMAP`.** Windows' defrag can leave this NTFS file near the end of a drive, where it stops Windows shrinking it. hop now moves it, and the other NTFS files Microsoft lists as movable, when Windows names one.
- hop took its 8 GB safety margin off what Windows could release, even with plenty left free inside the drive, so a drive that could release a few GB showed 0.
- Make room left the paging file on for most 8 GB PCs, which report less than 8 GB. PCs with too little memory now get told why it may not help.
- If Windows stops moving files early, hop offers **Move files again** instead of saying it did all it could. Make room also waits up to a day for you to sign in before undoing itself, and says so when hop won't reopen by itself.
- Remove now lists every partition it deletes, because it takes all the Linux partitions on the disk, and it stops if that list has changed. It deletes partitions before startup entries, so trying again after a failure finds everything.
- hop's startup entry can no longer land first in the startup order if that order lists an entry that's gone, which would have started the installer on every restart.
- Copied installer files are compared by checksum, so damage that keeps a file's size is found before the restart.
- Downloads retry once when antivirus or a work network breaks the certificate revocation check. A web page saved as an ISO no longer gets reused for systems with no checksum.
- A missing EFI shell on an Arch ISO is found before the disk changes, and an empty card reader's letter is no longer used for the EFI partition.
- After keeping Linux and removing the installer, Mint and Zorin PCs no longer get a false "earlier attempt" screen.
- Closing hop can't freeze while a bug report is being made, messages name the real Windows drive, and bug reports keep the partition table when a drive can't be measured.

## 0.3.0 - 2026-11-01

### Added

- **Replace Windows, where hop has seen it work.** For Ubuntu, Xubuntu, Ubuntu Budgie, Ubuntu Cinnamon, Edubuntu, Ubuntu Studio, Zorin OS, Fedora Workstation, Ultramarine,
  elementary OS, Debian, Arch and Omarchy, hop can set up an installer
  that erases the whole disk Windows is on. It's the last row of the drive list, is never chosen for you, and shows the disk,
  its size and every drive on it that would go, then asks you to type ERASE. hop itself still only makes the
  installer: the Linux installer does the erasing, when you tell it to. Undo works until then.
  It needs enough memory to hold the ISO with 4 GB left over, and says so if there isn't.
- Omarchy 4.0, next to Windows. Its 6 GB file doesn't fit on the installer partition, so hop makes a second one for it. It needs Secure Boot off, and
  BitLocker fully off on its disk, because its installer refuses even a paused one. hop checks before the download and won't turn it off for you. A full install
  and restart worked in a virtual PC. Afterwards the PC starts Omarchy, and its menu doesn't list Windows until you add it. Later versions of Omarchy
  are refused until they've been tried.
- Omarchy, Fedora, Ultramarine and Arch on a second disk. A full install and restart worked in a virtual PC for each. The first three make their own EFI partition there, and use the largest free space on that disk, which can be more than hop set aside. Arch uses Windows' EFI partition. Fedora, Ultramarine and Arch ran with an unattended config, so their screens are still unclicked.
- Zorin OS, Debian, Fedora Workstation, Ultramarine, CachyOS and Arch Linux. CachyOS and Arch need Secure
  Boot off, as they say when picked, and Arch installs from a text prompt.
- Fedora and Ultramarine no longer need a command typed in Terminal. Their installer can now use the drive
  by itself, with Secure Boot on. Automated installs into free space finished and started again in a virtual
  PC, though the installer's graphical screens haven't been clicked through yet.
- hop checks the EFI partition has about 20 MB more room for Arch, whose GRUB files go there, before changing the disk. Fedora and Ultramarine on a second disk no longer need it, as they make their own.
- hop checks the EFI partition has about 25 MB more room for Fedora and Ultramarine before changing the disk.
  Without it, their installer says it finished but the PC can't start the new system.
- hop now changes the copy of the boot menu for systems that look for their USB stick by name. It checks
  it can do that before the disk changes.
- **Choose where Linux goes.** hop can shrink another drive such as D:, use free space on any disk inside
  the PC, or use a second disk. C: is still the default when it has room, and when it hasn't, hop suggests
  a drive that has.
- **hop says why it can't use a drive.** USB drives, virtual disks, Storage Spaces, RAID, MBR and dynamic
  disks, locked BitLocker drives, drives that aren't NTFS, and disks holding another system are each
  refused with the reason. A problem with C: only stops hop if no other drive will do.
- **The download goes where there's room.** A full C: no longer blocks it, and you can choose the drive.

### Fixed

- **Linux Mint Cinnamon, Xfce and MATE and Zorin OS are back next to Windows, through a partition hop makes first,** after a full install and restart in a virtual PC for each. They stay refused on a second disk. Its installer replaces the fallback loader `\EFI\Boot\bootx64.efi` on Windows' EFI partition.
- **hop's steps for Zorin OS and Linux Mint were wrong in earlier builds.** Their installer, started from the disk it's installing to, says it can't make partitions there and doesn't offer to install alongside Windows. The steps above replace them.
- **The Ready screen could hide its buttons.** Omarchy's and Arch's steps ran over Undo changes, Restart now and Later, so they couldn't be seen or clicked. Long lists now stop above the buttons and scroll, with the wheel, the keyboard or a thin bar.
- Clicking something while hop was checking the PC could start two things at once, and let hop be closed in the middle of changing the disk. Nothing can be clicked during those checks now.
- After a failed install, Choose and Make room kept showing the old log in place of the drive.
- If Windows didn't restart when asked, the buttons stayed greyed out for good. After a minute hop now says so and they come back.
- Cancel could stop an unrelated program, if it had been given the number the finished download had.
- "Choose another drive" could crash hop on a PC with one drive. It's gone when there's no other drive.
- hop refused to close during checks that only read the PC, saying it was changing the disk. It closes now. When it really is changing the disk, that message stays on screen.
- Labels in the drive bar were cut to "1 GB used ·…", "Wind…" or vanished on big drives, and the stuck bar's mark could land on them. The mark was also in the wrong place when there was free space after the drive.
- Long disk names and restore-point file names ran over each other or off the screen.
- The bar always drew an 8 GB installer even for your own ISO, and on a very small space its labels went off the left edge.
- The window could be taller than the screen, as at 1920×1080 with 200% scaling, which put its buttons out of reach.
- Holding Enter on Install went straight through the confirmation and started.
- A stuck drive said "Windows can release 0 GB" when Windows could release a little and hop's reserve took it. It now says what hop can use.
- **hop's folder in `%ProgramData%` wasn't protected, though hop trusts what's in it.** Any user could leave files there that hop, running as administrator, would then act on, including settings it writes at startup and a partition for Clean up to delete. hop now makes the folder so that only administrators and SYSTEM can write there. It takes over the folder an older build left, keeps what's in it, and moves anything an ordinary user could have put there to a folder named `hop-moved-...`. With UAC turned off, the older folder itself is moved, so Undo goes by partition labels instead of the state file.
- **Clean up could delete a Linux partition.** A recorded partition it couldn't read, or whose file system Windows didn't know, counted as unfinished. Now it has to be unformatted, with nothing written at its start, and not marked as Linux.
- **Make room's safety net went before the settings were back.** A failed shrink, or hop being stopped part way, could leave hibernation and the paging file off with nothing to bring them back. The tasks and the file now go only once everything is back. What didn't go back is tried again by the task and when hop next opens, up to 8 times, and hop still opens.
- A second Make room that restarted the PC, run from the copy the tasks use, set its tasks on a folder Windows deleted as it started.
- A damaged Make room file made the safety net remove itself, and starting again lost the original settings. It's now kept, and hop says what to do.
- One startup entry the firmware refused stopped Undo part way.
- Restart now could say the EFI partition was too full, counting the copy of the boot loader it was about to replace.
- A disk with no partitions could stop hop opening, or Undo finishing.
- Moving files had 15 minutes for each try rather than for them all, and asking Windows how far a drive shrinks had no limit, while hop couldn't be closed. If Windows cancels every try, the log now says nothing moved.
- A problem reading the copy's progress undid the install while the copy was still writing.
- A crash just after shrinking the drive, or just after making a partition, left no record of it for Undo.
- If Windows refused a restart, the one-time start stayed set for whichever restart came next.
- Opening hop while the safety net was running could crash before hop could say anything. The safety net also now stops after 5 minutes, so it can't keep hop locked.
- Removing another Linux's EFI partition no longer runs diskpart from a script in the temp folder.
- Removing Omarchy left its `Limine` startup entry and its EFI partition behind, because hop didn't count its boot loader as a Linux one.
- **Make room asked for permission at sign-in, with No already chosen.** hop came back through an elevation prompt after its
  restart, from an unknown publisher. Clicking No left hibernation and the paging file off until hop was next opened. hop now
  comes back by itself, with no prompt, through a scheduled task that it removes as soon as hop has opened.
- **Make room's settings come back even if you never return to hop.** A second task puts them back from 20 minutes after Windows
  starts, once hop isn't running. If either task can't be made, hop puts the settings back and doesn't restart.
- **The tasks can't be used to get around UAC.** They run a copy of hop in a new folder under `%ProgramData%` that only administrators
  can write to, with fixed arguments, and it's deleted when Make room is finished.
- **Make room could leave hibernation off on a new Windows.** Windows only records a default there until something changes it, and hop
  read that as hibernation being off, so it never turned it back on.
- **Words ran together at 100% display scale,** as in "Movingfiles". Text was measured with different settings from those it was drawn with.
- **Ubuntu's live system could take the space set aside for Linux.** If nothing came after that space on the disk, its
  `casper` startup code made a partition called `writable` over all of it, and the installer then had nowhere to put
  Linux. This also affects released builds, and every system built on it: Ubuntu's flavours, Linux Mint, elementary OS,
  Pop!_OS and Zorin OS. A PC with Windows' recovery partition at the end of the disk wasn't affected. hop now tells it
  not to, in the installer's copy of the boot menu, which still starts with Secure Boot on.
- That partition made hop say Linux was installed, and Undo left it there. hop now recognises it when it can tie it
  to its own setup, and doesn't say that. Undo and Restart now remove it. One it can't tie to its setup is left alone.
- A chosen ISO whose boot menu doesn't start the kernel from a `casper` folder is now refused before the disk changes.
- A Thunderbolt or USB4 NVMe enclosure counted as a drive inside the PC, because it reports the same bus. hop now asks
  Windows whether it expects a drive to be unplugged, and refuses it if so, or if Windows won't say. Windows' own disk
  isn't affected. This hasn't been tried on real Thunderbolt hardware.
- **Make room's restart could be blocked by hop itself**, because it refused to close while waiting for that
  restart. Windows could then say hop was preventing it. If something else stops the restart, hop now says so
  and offers to restart again or put its settings back.
- **Replace Windows no longer risks the wrong disk.** It refuses when another disk has the same name and size,
  because the Linux installer's list couldn't tell them apart.
- **Replace Windows no longer says other disks are safe when they aren't.** A Linux or a second Windows that
  starts from the EFI partition on that disk is named in the warning as stopping, or hop refuses if it can't look.
- **Removing one Linux no longer takes another's way of starting.** It only removes startup entries and files it
  can tie to that system, and says which it left, so the name on the screen is the right one too.
- Clean up lists what it will delete, with size and drive, and a drive that only shares a name with what hop makes
  is no longer treated as hop's.
- Undo can't get stuck: if the drive that gave up the space has gone or won't grow, it finishes everything else and
  says the space stays free. A problem working out how far a drive shrinks no longer hides Undo either.
- Make room on a second drive turned C:'s settings off for good, a drive missing after its restart stopped
  hop opening at all, and closing hop during the download left the settings off. All three now put them back.
- The startup entry could point at a different EFI partition from its files on a PC with two Windows Boot Manager entries.
- Undo reported the wrong result straight after an install, and the confirmation could say a drive would keep its
  size when a bigger ISO would shrink it. Two drives that couldn't release their space kept suggesting each other.
- Sentences such as "Linux Mint , downloaded from..." no longer have a gap where a value is missing.
- If hop gave up turning hibernation or the paging file back on, only the log said so. It now tells you before the next install.
- If Windows refused a restart, hop could later say the installer hadn't started, when the PC had never restarted.

### Changed

- **Stuck space no longer looks like an error.** A drive with free space Windows can't release yet shows how much is free,
  the mark it can't shrink past and the file in the way, with Make room as the next step. The Make room screen now says how
  much is stuck, and moving files has its own screen.
- The size slider starts at what the chosen system needs, so Omarchy's starts at 33 GB.
- Make room works on the chosen drive. Other drives usually need no restart.
- The steps for the Linux installer now depend on where Linux is going. They use the manual option if the
  easy one would pick different free space.
- Undo gives space back to the drive it came from, and clean-up finds hop's partitions on any internal disk.
- Debian, CachyOS, Linux Mint and Zorin OS can't go on a second disk for now, because none has finished an install there.
  hop says so before anything changes.

## 0.2.0 - 2026-10-31

### Fixed

- hop said C: needed more free space when it had plenty, but Windows couldn't shrink it. **Make room**
  now clears what's in the way in one click: hibernation, the paging file and the change journal, then a
  restart and moving what's left. It turns them back on afterwards. Bug reports name the file in the way.

## 0.1.1 - 2026-10-31

### Fixed

- The Secure Boot check turned off the permission hop needs for the startup menu, and hop assumed it
  still had it. Adding the startup entry could then fail after the disk had changed, on any PC. hop now
  asks for the permission before every firmware read and write.
- A PC whose startup menu can't be changed was only caught after the disk had changed. hop now checks
  before the download and stops with nothing changed.
- Firmware errors now include the Windows error code.
- The reason hop stopped wasn't in the log, so bug reports didn't show it.

### Changed

- Pop!_OS says it needs Secure Boot off as soon as it's picked, instead of after clicking Install.

## 0.1.0 - 2026-10-31

### Added

- Checks before anything changes: Legacy BIOS, MBR, ARM, virtual disks, non-NTFS and damaged drives
  stop with an explanation. Running on battery, RAID mode, a pending Windows update, BitLocker and low
  memory get a "before you start" screen.
- A screen for when the PC comes back to Windows instead of the installer, with the likely cause, the
  boot menu key for that PC's maker, and a button that restarts straight into the BIOS.
- A screen for when Linux has been installed, offering to remove the installer.
- Logs in `C:\ProgramData\hop\logs`, and "Copy a bug report" on failure screens.
- Only one copy of hop can run at a time. Crashes are written to the log.
- Before the disk changes, hop checks Secure Boot will start the system: that the PC trusts the
  certificate behind its boot loader, and that its kernel is signed. Pop!_OS, whose kernel isn't, is
  stopped before the download.
- The "didn't start" screen can tell when the firmware ignored the request to start the installer.
  Bug reports include the boot order and trusted certificates.

### Fixed

- Undo could remove the wrong partition, even Windows' recovery partition, if partition numbers
  shifted while it worked. It now finds each by where it starts.
- Undo could remove the partition Linux starts from if the firmware had dropped its startup entry.
  hop now also notices Linux by its partitions.
- Windows on a second drive, starting from the first drive's EFI partition, failed after the disk had changed.
- A full EFI partition is now caught before the disk changes.
- A problem that stops new installs, such as damage reported on C:, also hid Undo.
- BitLocker's pause could run out before the BIOS trip to turn off Secure Boot. Each restart now renews it.
- A server error while resuming deleted the partly downloaded file.
- Undo grew C: over free space it had never taken from it.
- The check for Legacy BIOS now asks Windows directly.
- Removing another Linux could select a locked BitLocker drive, because it looked for partitions
  Windows couldn't read. It now reads each partition's own signature.
- A failure while adding the startup entry threw away a finished copy. The installer is now kept and
  Restart now tries again.
- Undo missed partitions that were created but never formatted.
- Undo left Fast Startup off and BitLocker paused.
- A missing drive letter after a restart looked like a failed attempt and offered to delete the installer.
- A download that had already finished, or came from an expired link, failed on every retry.
- Downloads now check for disk space first, detect stalled connections, use the Windows proxy, verify
  the final size and use the real Downloads folder.
- Sparse ISO files, ISOs in cloud folders, ISOs too big for FAT32 and a full EFI partition now work or
  explain themselves.

- Installer files with very long names, like two of Pop!_OS's packages, now keep their real names.
- Cancel could land just as the disk started changing. Now either Cancel wins or the install does.
- The message after Undo says what actually happened to the space.

- The next restart only goes to the installer after **Restart now**. Before, a Windows Update restart could
  start it after you clicked **Later**.
- If the firmware removes hop's startup entry, hop says so, and no longer suggests turning off Secure Boot.
- A blocked EFI partition is now found before the disk changes, not after.
- Work proxies that need a Windows sign-in now work for downloads.
- ISOs whose kernel depends on a link are refused before the disk changes.

### Changed

- The installer now sits next to C:, so removing it after installing Linux gives its space to Windows.
- hop warns about another Linux installer on the PC, and won't restart with one on a USB drive.
- Renamed from LinuxHop to hop, with a new logo. Setups made by LinuxHop builds are still recognised.
- The boot loader now runs from Windows' EFI partition, because many firmwares won't start files from anywhere else.
