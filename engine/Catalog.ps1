# --- Catalog ------------------------------------------------------------
# Strategy 'prepared': hop creates the boot + root partitions, for
#   installers whose easy mode can't use free space (elementary, Pop!_OS).
# Strategy 'freespace': hop leaves unallocated space and the
#   installer's "alongside Windows" option uses it (Ubuntu, Mint).

function New-Entry([string]$Id, [string]$Name, [string]$Note, [string]$Source, [string]$Color, [string]$Logo, [hashtable]$More) {
    $entry = [ordered]@{
        Id = $Id; Name = $Name; Version = $null; Note = $Note; Source = $Source; Color = $Color; Logo = $Logo
        Strategy = 'freespace'; SecureBootOff = $false; Kind = $null; Base = $null; Prefix = $null; Edition = $null
        Mode = $null; Alongside = $null; Manual = $null; ManualExtra = $null; Steps = $null
        Live = $null; LiveFiles = $null; NoBitLocker = $false; MinGB = 0; Notes = $null; BootConfigs = $null; BootEdits = $null; GrubDir = $null; GrubPrefix = $null; GrubFile = 'BOOTX64.EFI'; BootFiles = $null; OwnEsp = $false; EspShell = $null; EspLinuxMB = 0; FullDisk = $null; SecondDisk = $null; Refused = $null
    }
    foreach ($key in $More.Keys) { $entry[$key] = $More[$key] }
    [pscustomobject]$entry
}

# Casper, as it finds itself on a partition, adds an ext4 partition called writable after the last one on
# that disk, up to the end of the disk, for the live system's logs. On a USB stick that's spare space. Here it
# can be the space Linux is meant to go in. Nopersistent turns that off, and goes straight after the kernel's
# path, before any --- or --, because what's after those ends up in the installed system too.
# Safe to run again. See docs/ARCHITECTURE.md.
function Get-CasperBoot {
    @{
        BootConfigs = @('boot/grub/grub.cfg')
        BootEdits = [ordered]@{ '(?m)^(\s*linux(?:efi)?\s+/casper\S*)(?=\s|$)(?![^\n]*\snopersistent(?:\s|$))' = '$1 nopersistent' }
    }
}

# Ubiquity, started from the disk it's installing to, says it can't make partitions there, and shows no way to install
# alongside Windows. See docs/TESTING.md. Its steps stay in the catalog for when a route has been seen to the end.
# hop's own partition gets round that: its manual screen can still use an existing one. So those seen to the end, by id, use
# Strategy 'prepared' and these steps. {ROOTMB} is that partition's size in the MB it shows. Its loader goes on the existing
# EFI partition by itself, and hop's 1 GB LINUXBOOT is left alone. A second disk hasn't been seen to the end, so it's refused.
$UbiquityProven = @('mint-cinnamon-22', 'mint-mate-22', 'mint-xfce-22', 'zorin')

function Get-UbiquityRoute([string]$Id, [string]$Name) {
    if ($Id -notin $UbiquityProven) { return @{ Refused = (Get-UbiquityRefusal $Name) } }
    @{
        Strategy = 'prepared'; Mode = 'Something else'
        Steps = @(
            'Pick your language and keyboard, then click **Continue** until **Installation type**.'
            "It says you can't create, delete or resize partitions on this disk. That's expected: hop has already made the partition, from the {GB} GB it set aside."
            'In the list, click the {ROOTMB} MB partition, then **Change...**.'
            'Set **Use as** to **Ext4 journaling file system**, tick **Format the partition**, set **Mount point** to **/** and click **OK**.'
            'Leave **Device for boot loader installation** as it is, and click **Install Now**. It uses the existing EFI partition by itself.'
            'Check that only that partition is listed to be formatted as **ext4**, then click **Continue**.'
            "Don't format any other partition, including the 1 GB **fat32** one next to it, and don't change the **efi** one.")
        Notes = @("Afterwards this PC starts $Name first. Its menu lists **Windows Boot Manager**, and Windows stays in your PC's boot menu too. The installer also replaces the fallback loader **\EFI\Boot\bootx64.efi** on Windows' EFI partition. Windows' own files there aren't touched.")
    }
}

# Calamares's systems, by id, seen installing next to Windows with these steps and starting afterwards. See docs/TESTING.md.
# A user who followed them got GRUB's rescue prompt. The test got the same once HOPINSTALL was removed and Windows renumbered
# the partitions after it, which hop's Undo no longer does. Replacing Windows is separate, and is offered where it was seen working.
$CalamaresProven = @('debian', 'cachyos')

function Get-CalamaresRefusal([string]$Name) {
    "hop can't install $Name next to Windows yet, because it hasn't seen it start afterwards. Pick another system$(if ($Name -eq 'Debian') { ', or replace Windows with it' })."
}

function Get-UbiquityRefusal([string]$Name) {
    "hop can't install $Name next to Windows or on a second disk yet. Its installer won't make a partition on the disk it starts from, and hop hasn't got it to finish another way."
}

# Official Ubuntu flavours of 26.04 LTS, all published with SHA256SUMS on ubuntu.com.
function New-UbuntuFlavor([string]$Id, [string]$Name, [string]$Note, [string]$Color, [hashtable]$More = @{}) {
    $base = if ($Id -eq 'ubuntu') { 'https://releases.ubuntu.com/26.04/' } else { "https://cdimage.ubuntu.com/$Id/releases/26.04/release/" }
    $settings = @{ Kind = 'ubuntu'; Version = '26.04 LTS'; Base = $base; Prefix = $Id; Alongside = "Install $Name alongside Windows"; Manual = 'Manual installation' }
    $settings += Get-CasperBoot
    foreach ($key in $More.Keys) { $settings[$key] = $More[$key] }
    New-Entry $Id $Name $Note ([uri]$base).Host $Color $Id $settings
}

# From 27, Mint has an installer of its own. It leaves out the whole disk that /cdrom is mounted from, which here is the one with
# Windows on it, and it reads what it installs from the folders in /cdrom. So as the live system starts, this moves the mount
# away and puts each folder back where it was. Then /cdrom isn't a mount point, which is all the installer asks about.
# If any of it fails, /cdrom stays or comes back as it was, and the installer just doesn't list the disk.
$MintCdrom = @(
    '# hop started this Linux Mint from a partition on the disk it is installing to. See Get-MintBoot in hop''s engine.'
    '{'
    'mkdir -p /run/hop-cdrom || exit 1'
    'mount --bind /cdrom /run/hop-cdrom || exit 1'
    'umount -l /cdrom || exit 1'
    'for folder in /run/hop-cdrom/* /run/hop-cdrom/.disk; do'
    '    [ -d "$folder" ] || continue'
    '    mkdir -p "/cdrom/${folder##*/}" && mount --bind "$folder" "/cdrom/${folder##*/}" || { mount --bind /run/hop-cdrom /cdrom; exit 1; }'
    'done'
    'exit 0'
    '}'
) -join "`n"

# The kernel's arguments run that file the way Get-DracutBoot does, and it's on the installer partition, so nothing is unpacked.
function Get-MintBoot {
    $casper = Get-CasperBoot
    $run = '"systemd.run=/bin/sh /cdrom/boot/grub/hop-cdrom.sh" systemd.run_success_action=none systemd.run_failure_action=none systemd.unit=graphical.target systemd.wants=kernel-command-line.service'
    $casper.BootEdits['(?m)^(\s*linux(?:efi)?\s+/casper/\S+\s+nopersistent)(?=\s)(?![^\n]*systemd\.run=)'] = "`$1 $run"
    $casper.BootFiles = [ordered]@{ 'boot/grub/hop-cdrom.sh' = $MintCdrom }
    $casper
}

# {ROOTGB10} is hop's partition for Linux in the GB, of a thousand million bytes, that its list shows.
$MintSteps = @(
    'On the desktop, open **Install Linux Mint**. Pick your language, time zone and keyboard, then make your account.'
    'At **Installation Type**, choose **Manual Partitioning** and click **Next**.'
    'In the list, right-click the partition of about **{ROOTGB10} GB**, which hop made from the {GB} GB it set aside, and choose **Assign to /**. It will be formatted as **ext4**.'
    "Leave **/boot/efi** where it is, on Windows' small **EFI System Partition**. The installer picks it by itself, and doesn't format it."
    'Click **Next**, and **Next** again on **Advanced options**.'
    'Check that the **Summary** formats only that one partition, then click **Install**.'
    "Don't choose **Automated Installation**: it erases the whole disk, Windows too. And don't assign or format any other partition, including the 1 GB one next to it.")

function New-MintEdition([string]$Edition, [string]$Name, [string]$Note) {
    New-Entry "mint-$Edition" $Name $Note 'the Linux Mint mirror at kernel.org' '#69B53F' 'mint' ((Get-MintBoot) + @{
        Kind = 'mint'; Edition = $Edition; Manual = 'Manual Partitioning'; Strategy = 'prepared'; Mode = 'Manual Partitioning'; Steps = $MintSteps
        Notes = @("Afterwards this PC starts $Name first. Its menu lists **Windows Boot Manager**, and Windows stays in your PC's boot menu too. The installer also replaces the fallback loader **\EFI\Boot\bootx64.efi** on Windows' EFI partition. Windows' own files there aren't touched.") })
}

# Mint before 27, which someone can still have the ISO of, installs with Ubiquity.
function New-OlderMintEdition([string]$Edition, [string]$Name) {
    New-Entry "mint-$Edition-22" $Name '' 'the Linux Mint mirror at kernel.org' '#69B53F' 'mint' ((Get-CasperBoot) + (Get-UbiquityRoute "mint-$Edition-22" $Name) + @{
        Kind = 'mint'; Edition = $Edition; Alongside = 'Install Linux Mint alongside Windows Boot Manager'; Manual = 'Something else' })
}

# How live systems that don't search every partition, as casper does, find the installer.
# Dracut needs the name in root=live:. Its GRUB also runs a media check by default, which is for discs.
# Anaconda protects the whole disk behind /run/initramfs/live, and refuses to install on it. So systemd
# takes that mount point away as it starts, using only kernel arguments, which Secure Boot doesn't check.
# systemd.run on its own would replace the desktop and power off, which the other four arguments prevent.
function Get-DracutBoot([string]$GrubDir) {
    $release = '"systemd.run=/usr/bin/umount -l /run/initramfs/live" systemd.run_success_action=none systemd.run_failure_action=none systemd.unit=graphical.target systemd.wants=kernel-command-line.service'
    @{
        Live = 'LiveOS/squashfs.img'; GrubDir = $GrubDir; BootConfigs = @("$GrubDir/grub.cfg"); EspLinuxMB = 25
        BootEdits = [ordered]@{
            'root=live:CDLABEL=\S+' = "root=live:LABEL=$InstallerLabel $release"
            '\s+rd\.live\.check' = ''
            '(?m)^[ \t]*search\s.*$' = "search --no-floppy --label --set=root $InstallerLabel"
        }
    }
}

# NixOS's live system mounts its files from the ISO's own name, which is written inside its initrd. systemd takes a small
# file that says otherwise, and GRUB can hand the initrd that file as it starts, so nothing is unpacked. It goes in
# system.control because GRUB makes the folders on the way, and NixOS's /etc/systemd/system is a link, which that would replace.
function Get-NixosBoot {
    $menu = 'EFI/BOOT/grub.cfg'
    @{
        Live = 'nix-store.squashfs'; GrubDir = 'EFI/BOOT'; GrubPrefix = '/EFI/BOOT'; BootConfigs = @($menu)
        BootFiles = [ordered]@{ 'EFI/BOOT/hop-iso.conf' = "[Mount]`nWhat=/dev/disk/by-label/$InstallerLabel`nType=vfat`n" }
        BootEdits = [ordered]@{
            '(?m)^([ \t]*initrd[ \t]+\S+/initrd)[ \t]*$' = '$1 newc:etc/systemd/system.control/sysroot-iso.mount.d/hop.conf:/EFI/BOOT/hop-iso.conf'
            '(?m)^([ \t]*)search --set=root --file /EFI/nixos-installer-image[ \t]*$' = "`$1search --no-floppy --label --set=root $InstallerLabel"
        }
    }
}

# Kali's installer is Debian's, not a live system. It looks for its files on discs and USB drives only, and asks udev which
# is which. So a rule, handed to its initrd by GRUB, says hop's partition is one of a USB drive. It then leaves that
# partition alone, and can still use the rest of the disk.
function Get-KaliBoot {
    @{
        Live = 'install.amd/gtk/initrd.gz'; GrubDir = 'boot/grub'; GrubPrefix = '/EFI/kali'; GrubFile = 'grubx64.efi'; BootConfigs = @('boot/grub/grub.cfg')
        BootFiles = [ordered]@{ 'boot/grub/hop.rules' = "ENV{ID_FS_LABEL}==`"$InstallerLabel`", ENV{ID_BUS}=`"usb`", ENV{ID_TYPE}=`"disk`"`n" }
        BootEdits = [ordered]@{ '(?m)^([ \t]*initrd[ \t]+/install\.amd/\S*initrd\.gz)[ \t]*$' = '$1 newc:usr/lib/udev/rules.d/61-hop.rules:/boot/grub/hop.rules' }
    }
}

# Archiso needs the name in archisolabel=, instead of the date stamp it looks for on a disc.
function Get-ArchisoBoot([string[]]$Configs) {
    @{
        Live = 'arch/x86_64/airootfs.sfs'; BootConfigs = $Configs
        BootEdits = [ordered]@{ 'archisosearchuuid=\S+' = "archisolabel=$InstallerLabel" }
    }
}

# Omarchy's live image can be over 4 GB, so it goes on a second partition, as exFAT, which its initramfs can read. From 4.5
# its installer also reads a root image from the same folder, so that whole folder goes there. The boot loader and kernel
# stay on the FAT32 one, and archisolabel= names the second. Its installer hides the disk behind /run/archiso/bootmnt, so
# systemd takes that mount point away as it starts, as for Fedora, then puts the folder back where it was, straight from the
# partition, so 4.5's installer still finds its image. Then that path isn't a mount point, which is all the installer
# checks. It all goes in one edit, because Register-Installer runs them again. Nothing is copied to memory: 4.0.6 installed
# with 8 GB, and 4.5.0-rc3 with 4 GB.
$OmarchyRootImage = 'arch\x86_64\omarchy-root.img.zst'   # what 4.5's installer unpacks, which 4.0 didn't have
$OmarchyRootImage46 = 'arch\x86_64\omarchy-root.sfs'   # the same from 4.6, which hop hasn't seen install yet

# One command each, run in this order as the live system starts, and the rest skipped if one fails. GRUB escapes
# quotes inside quotes, so no shell.
function Get-OmarchyRun([string[]]$Commands) { @($Commands | ForEach-Object { "`"systemd.run=$_`"" }) -join ' ' }

$OmarchyKeepFolder = @(
    'mkdir -p /run/hop'
    'mount --bind /run/archiso/bootmnt/arch /run/hop'
    'umount -l /run/archiso/bootmnt'
    'mkdir -p /run/archiso/bootmnt/arch'
    'mount --bind /run/hop /run/archiso/bootmnt/arch')

# For replacing Windows, nothing may stay open on the disk. The live system copies itself to memory and lets go, which
# 4.5's own menu turns off with copytoram=n, so that goes. Its installer still wants its root image where the disc had
# it, so that's copied to memory too, with its checksum, and the partition is let go again. Together they're about the
# ISO's size, which is what hop asks for in memory, plus room to run.
$OmarchyCopyImage = @(
    'mkdir -p /run/hop /run/archiso/bootmnt/arch'
    'mount -t tmpfs -o size=16g tmpfs /run/archiso/bootmnt/arch'
    'mkdir -p /run/archiso/bootmnt/arch/x86_64'
    "mount -o ro /dev/disk/by-label/$LiveLabel /run/hop"
    'cp /run/hop/arch/x86_64/omarchy-root.img.zst /run/hop/arch/x86_64/omarchy-root.img.zst.sha256 /run/archiso/bootmnt/arch/x86_64/'
    'umount /run/hop')

function Get-OmarchyFullDiskBoot {
    $boot = Get-FullDiskBoot 'archiso'
    $boot.Edits['\s+copytoram=\S+'] = ''
    $boot.Edits[[regex]::Escape((Get-OmarchyRun $OmarchyKeepFolder))] = (Get-OmarchyRun $OmarchyCopyImage)
    $boot
}

function Get-OmarchyBoot {
    $release = (Get-OmarchyRun $OmarchyKeepFolder) + ' systemd.run_success_action=none systemd.run_failure_action=none systemd.unit=multi-user.target systemd.wants=kernel-command-line.service'
    @{
        Live = 'arch/x86_64/airootfs.sfs'; LiveFiles = 'arch\x86_64\*'; GrubDir = 'boot/grub'; BootConfigs = @('boot/grub/grub.cfg')
        BootEdits = [ordered]@{ 'archisosearchuuid=\S+' = "archisolabel=$LiveLabel $release" }
    }
}

# What makes a live system copy itself to memory and let go of the disk it started from, so that
# its installer can erase that disk. Each goes before anything like casper's --- in the kernel's
# line, because what's after that ends up in the installed system too. Word is what must be there
# afterwards. Whether a system gets this at all is up to its catalog entry: see FullDisk below.
# IsoGB and Steps come from the entry.
function Get-FullDiskBoot([string]$Family) {
    switch ($Family) {
        'casper' { @{ Word = 'toram'; Configs = @('boot/grub/grub.cfg'); Edits = [ordered]@{ '(?m)^(\s*linux\s+/casper[^/\s]*/\S+)' = '$1 toram' } } }
        'liveboot' { @{ Word = 'toram'; Configs = @('boot/grub/grub.cfg'); Edits = [ordered]@{ '(?m)^(\s*linux\s+/live/\S+)' = '$1 toram' } } }
        'dracut' { @{ Word = 'rd.live.ram=1'; Configs = @(); Edits = [ordered]@{ 'root=live:LABEL=(\S+)' = 'root=live:LABEL=$1 rd.live.ram=1' } } }
        'archiso' { @{ Word = 'copytoram'; Configs = @(); Edits = [ordered]@{ '(archisobasedir=\S+)' = '$1 copytoram' } } }
    }
}

# Color is the project's brand color, used for its part of the drive in the app.
# Logo names an embedded image (assets/logos/<Logo>.png).
# SecureBootOff: its boot loader or kernel isn't signed, as in Pop!_OS 24.04's ISO, so it can't start with Secure Boot on.
# Live: a file its ISO must have, for systems that aren't Ubuntu-style. Empty means casper, which Read-Iso checks for.
# LiveFiles: what goes on a second, exFAT partition because it's too big for FAT32, as a path pattern on the ISO.
# UntriedFile: in FullDisk or SecondDisk, a file that means this ISO installs in a way hop hasn't tried there, though it
#   has next to Windows. RequiredFile is the opposite: without it, hop hasn't tried it there. See Assert-IsoTriedThere.
# NoBitLocker: its installer refuses a disk with BitLocker on it, even paused. See Assert-NoBitLocker.
# MinGB: the least its installer accepts, or what it needs, if that's more than $MinLinuxGB.
# Notes: anything more to say under its Steps.
# BootConfigs and BootEdits: which copied boot files to change, and how (regex = replacement). The first
#   edit is the one hop can't do without. See Update-BootConfig.
# GrubDir: where its menu is, when GRUB should find the installer partition by label and not /.disk/info.
# GrubPrefix: the folder its GRUB was built to read its menu from, when it looks nowhere else, and GrubFile: which file that GRUB is. See Set-GrubPrefix.
# BootFiles: small text files to add to the installer partition, by path, for BootEdits to point at.
# OwnEsp: with Strategy 'prepared', LINUXBOOT is marked as an EFI partition, for a system that keeps kernels on its own.
# EspShell: the ISO's EFI Shell, for a boot loader that can't leave its own partition. See Get-EspShellScript.
# EspLinuxMB: what its installer adds to the EFI partition, if it doesn't notice running out. Anaconda uses 21 MB, and archinstall's GRUB 16 MB,
#   Debian's about 5 MB and CachyOS's 168 KB, each also replacing \EFI\Boot\bootx64.efi: see docs/TESTING.md.
# Steps: the words to show when the usual choices don't fit its installer. {GB} is the size hop set aside.
# SecondDisk: its Steps and Notes for a disk Windows isn't on, which replace the usual ones. Only for a system really seen
#   installing on a second disk and then starting from it: see docs/TESTING.md. {DISK} names the disk. Without this, a system
#   with its own Steps is refused there. EspLinuxMB here replaces the usual one, for a system that makes its own EFI partition there.
# Refused: why it can't go next to Windows or on a second disk, in plain words. Replacing Windows is separate.
# FullDisk: offers replacing Windows. Only for a system really seen erasing the disk it started from and then
#   starting from that disk: see docs/TESTING.md. IsoGB is its ISO's size, for refusing before the download
#   when memory's short. Steps is what to click, and {DISK} names the disk.
# Kubuntu is missing on purpose: its ISO has a file over 4 GB, which FAT32 cannot hold.
function Get-Catalog {
    # The same installer as Ubuntu's, whose first choice ends in each flavour's own name.
    $UbuntuErase = @(
        'Pick your language and keyboard, then start the installer.'
        'When asked how to install, choose the one that starts **Erase disk and install**.'
        'Under **Select drive**, choose **{DISK}**. Leave any other drive alone.'
        'On **Ready to install**, check that only **{DISK}** is listed under **Erased**, then click **Install**.')
    $AnacondaErase = @(
        'On the welcome screen, choose **Not Now**.'
        'Open the install app from the dock, then pick your language.'
        'Select **{DISK}** and choose **Use entire disk**. Leave any other drive alone.'
        'On the last screen, check it names only **{DISK}**, then click **Erase data and install**.')
    # Installers name it differently, so it's told apart by what they all show: its size and FAT32. See Get-EspWords.
    # {ESP} is whole sentences, ending in a full stop. See Get-EspWords.
    $EspExtra = 'Also click {ESP} Then choose **Edit**, set the mount point to **/boot/efi** and keep its contents: don''t format it.'
    # In the words of Debian 13's and CachyOS's screens. Both say Windows' EFI partition is too small, and both carry on.
    $CalamaresSteps = @(
        'At **Partitions**, choose **Manual partitioning** and click **Next**. If it lists several drives, pick the one with the {GB} GB of free space.'
        'Click the {GB} GB of **Free Space**, then **Create**. Set **File System** to **ext4** and **Mount Point** to **/**, then click **OK**.'
        'Click {ESP} Then click **Edit**, leave **Content** on **Keep** so it isn''t formatted, set **Mount Point** to **/boot/efi** and click **OK**.'
        'Click **Next**. It says **EFI system partition configured incorrectly**, because it asks for a bigger one. Click **OK** and carry on: hop checked there is room, and its boot loader needs only a few MB.')
    $CalamaresDont = "Don't choose **Erase disk**. The installer is running from this drive."
    # Removing hop's installer partition renumbers the ones after it, and CachyOS's GRUB finds its files by number. hop's Undo leaves it.
    $CalamaresNotes = @("Afterwards this PC starts {NAME}'s GRUB first. Its menu lists **Windows Boot Manager**, and Windows stays in your PC's boot menu too. The installer also replaces the fallback loader **\EFI\Boot\bootx64.efi** on Windows' EFI partition. Windows' own files there aren't touched.")
    $AnacondaSteps = @(
        'On the welcome screen, choose **Not Now**.'
        'Open the install app from the dock, then pick your language.'
        "Select the drive with the {GB} GB hop set aside and choose **Share disk with other operating systems**."
        'If it warns that **/boot/efi** is smaller than recommended, click **Next** again and carry on: hop has checked there is room.'
        "Don't choose **Use entire disk**. The installer is running from this drive.")
    # With only that drive chosen, Anaconda makes a new EFI partition and /boot there, and fills that drive's largest free space.
    $AnacondaSecondDisk = @(
        'On the welcome screen, choose **Not Now**.'
        'Open the install app from the dock, then pick your language.'
        "Select only **{DISK}**, not the disk Windows is on, and choose **Share disk with other operating systems**."
        'It makes its own EFI partition on that drive and uses its largest free space, which can be more than the {GB} GB hop set aside.'
        "Don't choose **Use entire disk**. The installer is running from this drive.")
    @(
        New-Entry 'elementary' 'elementary OS' 'Mac-like' 'elementary.io' '#3689E6' 'elementary' ((Get-CasperBoot) + @{
            Kind = 'elementary'; Strategy = 'prepared'; Mode = 'Custom Install (Advanced)'
            FullDisk = (Get-FullDiskBoot 'casper') + @{ IsoGB = 3.2; Steps = @(
                'Pick your language and keyboard.'
                'At **Try or Install**, choose **Erase Disk and Install**, then click **Next**.'
                'At **Select a Drive**, choose **{DISK}**. Leave any other drive alone. Then click **Next**.'
                "Choose **Don't Encrypt**, or **Enable Drive Encryption** and set a password. The install starts straight after that.") } })
        New-UbuntuFlavor 'ubuntu' 'Ubuntu' 'Most popular' '#E95420' @{ FullDisk = (Get-FullDiskBoot 'casper') + @{ IsoGB = 6; Steps = @(
                'Pick your language and keyboard, then start the installer.'
                'When asked how to install, choose **Erase disk and install Ubuntu**.'
                'Under **Select drive**, choose **{DISK}**. Leave any other drive alone.'
                'On **Ready to install**, check that only **{DISK}** is listed under **Erased**, then click **Install**.') } }
        New-MintEdition 'cinnamon' 'Linux Mint' 'Windows-like'
        New-Entry 'pop' 'Pop!_OS' 'Gaming' 'pop-os.org' '#48B9C7' 'pop' ((Get-CasperBoot) + @{
            Kind = 'pop'; Version = '24.04'; Strategy = 'prepared'; Mode = 'Custom (Advanced)'; SecureBootOff = $true })
        New-Entry 'zorin' 'Zorin OS' 'Windows-like' 'the Zorin OS mirror at kernel.org' '#15A6F0' 'zorin' ((Get-CasperBoot) + (Get-UbiquityRoute 'zorin' 'Zorin OS') + @{
            Kind = 'zorin'; Alongside = 'Install Zorin OS alongside Windows Boot Manager'; Manual = 'Something else'
            FullDisk = (Get-FullDiskBoot 'casper') + @{ IsoGB = 3.7; Steps = @(
                'Pick your language and keyboard, then start the installer.'
                'When asked how to install, choose **Erase disk and install Zorin OS**.'
                'If it lists more than one drive, choose **{DISK}**. Leave any other drive alone.'
                'Click **Install Now**, check that only **{DISK}** is in the list of changes, then click **Continue**.') } })
        New-Entry 'fedora' 'Fedora Workstation' 'Up to date' 'fedoraproject.org' '#51A2DA' 'fedora' ((Get-DracutBoot 'boot/grub2') + @{
            Kind = 'fedora'; Edition = 'Workstation'; Manual = 'Manual disk configuration'; Steps = $AnacondaSteps
            FullDisk = (Get-FullDiskBoot 'dracut') + @{ IsoGB = 3; Steps = $AnacondaErase }
            SecondDisk = @{ EspLinuxMB = 0; Steps = $AnacondaSecondDisk; Notes = @("Afterwards this PC starts Fedora, from that disk. Its menu lists Windows too.") } })
        New-Entry 'fedora-kde' 'Fedora KDE' 'Windows-like' 'fedoraproject.org' '#1D99F3' 'fedora' ((Get-DracutBoot 'boot/grub2') + @{
            Kind = 'fedora'; Edition = 'KDE'; Manual = 'Manual disk configuration'
            Steps = @('In the **Welcome Center** window, click **Install to Hard Drive**, then pick your language.') + @($AnacondaSteps | Select-Object -Skip 2)
            Notes = @("Its first start opens its own setup, where you make your account: click **Begin Setup**.") })
        New-Entry 'debian' 'Debian' 'Rock solid' 'cdimage.debian.org' '#A80030' 'debian' @{
            Kind = 'debian'; Live = 'live/filesystem.squashfs'; EspLinuxMB = 8; Refused = $(if ('debian' -notin $CalamaresProven) { Get-CalamaresRefusal 'Debian' }); Manual = 'Manual partitioning'; ManualExtra = $EspExtra
            FullDisk = (Get-FullDiskBoot 'liveboot') + @{ IsoGB = 3.6; Steps = @(
                'At the menu that appears after restarting, press Enter on **Live system**. It waits until you do, then takes a few minutes to copy itself to memory.'
                'On the desktop, open **Install Debian**, then pick your language and keyboard.'
                'At **Partitions**, choose **{DISK}** under **Select storage device**, then choose **Erase disk**.'
                'Fill in your name and password. Check the **Summary** names only that drive, then click **Install**.') }
            Steps = @(
                'At the menu that appears after restarting, press Enter on **Live system**. It waits until you do.'
                'On the desktop, open **Install Debian**, then pick your language and keyboard.') + $CalamaresSteps + @('Fill in your name and password, check the **Summary** lists only the new **ext4** partition and **/boot/efi**, then click **Install**.', $CalamaresDont)
            Notes = @($CalamaresNotes -replace '\{NAME\}', 'Debian') }
        New-Entry 'cachyos' 'CachyOS' 'Fast, for gaming' 'cachyos.org' '#008066' 'cachyos' ((Get-ArchisoBoot @('boot/grub/grub.cfg')) + @{
            Kind = 'cachyos'; SecureBootOff = $true; EspLinuxMB = 4; Refused = $(if ('cachyos' -notin $CalamaresProven) { Get-CalamaresRefusal 'CachyOS' }); GrubDir = 'boot/grub'; Manual = 'Manual partitioning'; ManualExtra = $EspExtra
            # Its other boot loaders keep kernels on the EFI partition, which Windows made too small for them.
            # Its desktop list starts on No Desktop.
            Steps = @('In the CachyOS Hello window, click **Launch installer**, then pick your language and keyboard.', 'On the **Bootloader** screen, choose **GRUB**. The others keep kernels on Windows'' small startup partition, and fill it.') + $CalamaresSteps + @(
                'On **Desktop**, choose one, such as **Plasma Desktop**. It starts on **No Desktop**, which has none.'
                'Fill in your name and password, check the **Summary** lists only the new **ext4** partition and **/boot/efi**, then click **Install** and **Install Now**.', $CalamaresDont)
            Notes = @(($CalamaresNotes -replace '\{NAME\}', 'CachyOS') + " Don't delete hop's installer partition yourself: CachyOS's GRUB finds itself by partition number, which Windows changes when a partition before it goes.") })
        New-Entry 'arch' 'Arch Linux' 'Do it yourself' 'geo.mirror.pkgbuild.com' '#1793D1' 'arch' ((Get-ArchisoBoot @('loader/entries/*.conf')) + @{
            Kind = 'arch'; SecureBootOff = $true; EspShell = 'shellx64.efi'; EspLinuxMB = 20; Manual = 'Manual Partitioning'; ManualExtra = $EspExtra
            FullDisk = (Get-FullDiskBoot 'archiso') + @{ IsoGB = 2; Steps = @(
                "Arch has no graphical installer. It starts at a text prompt, and it needs the internet: plug in a network cable, or connect to Wi-Fi with **iwctl**."
                'Type **archinstall** and press Enter.'
                'Open **Disk configuration**, then **Partitioning**. Choose **Use a best-effort default partition layout**, select **{DISK}** and choose **ext4**. This wipes that drive.'
                'Under **Bootloader**, choose **Grub**. Set up the rest of the menu as you like, including a Profile if you want a desktop, then choose **Install**.') }
            Steps = @(
                "Arch has no graphical installer. It starts at a text prompt, and it needs the internet: plug in a network cable, or connect to Wi-Fi with **iwctl**."
                'Type **archinstall** and press Enter.'
                "Open **Disk configuration**, then **Partitioning**. Choose **Manual Partitioning** and select the drive with the free space."
                'Select the {GB} GB of free space and make an **ext4** partition with the mountpoint **/**.'
                'Select {ESP} Choose **Assign mountpoint**, type **/boot/efi** and keep it unformatted. Not **/boot**: kernels there would fill it.'
                'Under **Bootloader**, choose **Grub**. Set up the rest of the menu as you like, including a Profile if you want a desktop, then choose **Install**.'
                "Don't change any other partition. The installer is running from this drive.")
            # GRUB goes on Windows' EFI partition, the one this firmware is known to start, so both disks are chosen.
            SecondDisk = @{
                Steps = @(
                    "Arch has no graphical installer. It starts at a text prompt, and it needs the internet: plug in a network cable, or connect to Wi-Fi with **iwctl**."
                    'Type **archinstall** and press Enter.'
                    'Open **Disk configuration**, then **Partitioning**. Choose **Manual Partitioning**.'
                    'Under **Select disks for the installation**, press Space on **{DISK}** and on the disk Windows is on, so both have an **X**, then press Enter.'
                    'On **{DISK}**, select the {GB} GB of free space and make an **ext4** partition with the mountpoint **/**.'
                    'On the disk Windows is on, select {ESP} Choose **Assign mountpoint**, type **/boot/efi** and keep it unformatted. Not **/boot**: kernels there would fill it.'
                    'Under **Bootloader**, choose **Grub**. Set up the rest of the menu as you like, including a Profile if you want a desktop, then choose **Install**.'
                    "Don't change any other partition. The installer is running from {DISK}, and Windows needs the rest of its disk.")
                Notes = @("Afterwards this PC starts Arch's GRUB from Windows' EFI partition, and Arch itself from {DISK}. Windows stays in your PC's boot menu.")
            } })
        New-Entry 'omarchy' 'Omarchy' 'Hyprland, ready to go' 'omarchy.org' '#9ECE6A' 'omarchy' ((Get-OmarchyBoot) + @{
            # The same words in 4.0.6 and 4.5.0-rc3, which also asks for a language first and a timezone with the account.
            Kind = 'omarchy'; Manual = 'Free space install'; SecureBootOff = $true; NoBitLocker = $true; MinGB = 33; Steps = @(
                'Press **Return** to start. Choose your language if it asks, then your keyboard.'
                'Make your account. Your password also unlocks the disk if Omarchy encrypts it. If it asks for your timezone, type your city to find it. Name, email and hostname can be left empty. Then choose **Yes**.'
                'Under **Select install disk**, choose the disk Windows is on.'
                "Under **Select installation mode**, press Down to reach **Free space install (alongside existing data)**, then Return. **Don't choose Full disk install**, where the cursor starts: it erases Windows."
                'It should say **Install Omarchy in the {GB} GB of free space**, or close to that. Choose **Yes, install**. To install without encryption, press **Ctrl+C** first.'
                'When it has finished, choose **Reboot Now**.')
            Notes = @("Afterwards this PC starts Omarchy, and its menu doesn't list Windows. To get to Windows, use your PC's boot menu, or run **limine-scan** in Omarchy to add it to the menu.")
            # For 4.5, which hop downloads: see Get-OmarchyFullDiskBoot. 4.0 has no root image to copy, and hop only
            # replaces Windows from its own download, so an ISO without one is refused.
            FullDisk = (Get-OmarchyFullDiskBoot) + @{ IsoGB = 6.2; RequiredFile = $OmarchyRootImage; Steps = @(
                'Press **Return** to start. Choose your language, then your keyboard.'
                'Type your city to find your timezone, then make your account. Your password also unlocks the disk if Omarchy encrypts it. The hostname can stay as it is. Then choose **Yes**.'
                'Under **Select install disk**, choose **{DISK}**. Leave any other drive alone.'
                'Under **Select installation mode**, choose **Full disk install**, where the cursor starts.'
                'At **Confirm overwriting**, choose **Yes, install**. To install without encryption, press **Ctrl+C** first.'
                'When it has finished, choose **Reboot Now**.') }
            # It always makes its own EFI partition, in the largest free space on the disk it's given, which isn't always hop's.
            # Seen with 4.0.6 only.
            SecondDisk = @{
                UntriedFile = @($OmarchyRootImage, $OmarchyRootImage46); OwnIsoOnly = $true
                Steps = @(
                    'Press **Return** to start, then choose your keyboard.'
                    'Make your account. Your password also unlocks the disk if Omarchy encrypts it. Name, email and hostname can be left empty.'
                    'Under **Select install disk**, press Down to reach **{DISK}**, then Return. **Don''t choose the disk Windows is on.**'
                    "Under **Select installation mode**, press Down to reach **Free space install (alongside existing data)**, then Return. **Don't choose Full disk install**, where the cursor starts: it erases that disk."
                    'It should say **Install Omarchy in the** and at least {GB} GB **of free space**. It uses the largest free space on the disk, which can be more than hop set aside. Check it says **Confirm installing on** that disk, then choose **Yes, install**. To install without encryption, press **Ctrl+C** first.'
                    'When it has finished, choose **Reboot Now**.')
                Notes = @("Afterwards this PC starts Omarchy, from that disk. To get to Windows, use your PC's boot menu.")
            } })
        New-Entry 'ultramarine' 'Ultramarine' 'Fedora made easy' 'images.fyralabs.com' '#00078F' 'ultramarine' ((Get-DracutBoot 'boot/grub') + @{
            Kind = 'ultramarine'; Edition = 'gnome'; Manual = 'Manual disk configuration'; Steps = $AnacondaSteps
            FullDisk = (Get-FullDiskBoot 'dracut') + @{ IsoGB = 3.4; Steps = $AnacondaErase }
            SecondDisk = @{ EspLinuxMB = 0; Steps = $AnacondaSecondDisk; Notes = @("Afterwards this PC starts Ultramarine, from that disk, and its first start opens its own setup, beginning with **Language**.") } })
        New-UbuntuFlavor 'ubuntu-budgie' 'Ubuntu Budgie' 'Dock at the bottom' '#404552' @{ FullDisk = (Get-FullDiskBoot 'casper') + @{ IsoGB = 3.9; Steps = $UbuntuErase } }
        New-UbuntuFlavor 'xubuntu' 'Xubuntu' 'Lightweight' '#0044AA' @{ FullDisk = (Get-FullDiskBoot 'casper') + @{ IsoGB = 5; Steps = $UbuntuErase } }
        # Lubuntu and Ubuntu Unity use Calamares, as Debian and CachyOS do, and wait for the same proof: see $CalamaresProven.
        New-UbuntuFlavor 'lubuntu' 'Lubuntu' 'Lightest' '#0068C8' @{
            Alongside = $null; Manual = 'Manual partitioning'; ManualExtra = $EspExtra; Refused = $(if ('lubuntu' -notin $CalamaresProven) { Get-CalamaresRefusal 'Lubuntu' }) }
        New-UbuntuFlavor 'ubuntucinnamon' 'Ubuntu Cinnamon' 'Windows-like layout' '#DD682A' @{ FullDisk = (Get-FullDiskBoot 'casper') + @{ IsoGB = 6; Steps = $UbuntuErase } }
        New-UbuntuFlavor 'ubuntu-unity' 'Ubuntu Unity' 'Classic Ubuntu' '#5A06C3' @{
            Alongside = $null; Manual = 'Manual partitioning'; ManualExtra = $EspExtra; Refused = $(if ('ubuntu-unity' -notin $CalamaresProven) { Get-CalamaresRefusal 'Ubuntu Unity' }) }
        New-MintEdition 'xfce' 'Linux Mint Xfce' 'Lighter Mint'
        New-MintEdition 'mate' 'Linux Mint MATE' 'Traditional'
        New-UbuntuFlavor 'edubuntu' 'Edubuntu' 'For students' '#A30B00' @{ FullDisk = (Get-FullDiskBoot 'casper') + @{ IsoGB = 7.5; Steps = $UbuntuErase } }
        New-UbuntuFlavor 'ubuntustudio' 'Ubuntu Studio' 'For creators' '#009BF9' @{ FullDisk = (Get-FullDiskBoot 'casper') + @{ IsoGB = 7; Steps = $UbuntuErase } }
        New-Entry 'kali' 'Kali Linux' 'Security testing' 'cdimage.kali.org' '#367BF0' 'kali' ((Get-KaliBoot) + @{
            Kind = 'kali'; SecureBootOff = $true; MinGB = 30   # it filled 16 GB, and makes swap and its own startup partition
            Manual = 'Manual'
            Steps = @(
                'At the menu that appears after restarting, press Enter on **Graphical install**.'
                'Pick your language, location and keyboard, then fill in a name for the PC, your name and a password.'
                'At **Partition disks**, choose **Guided - use the largest continuous free space**. That''s the {GB} GB hop set aside. Then choose **All files in one partition**.'
                'Choose **Finish partitioning and write changes to disk**. It lists what it formats: only its own new **ESP**, **ext4** and **swap**. Then choose **Yes**.'
                'Leave **Software selection** as it is, or pick another desktop, then click **Continue**.'
                "Don't change any other partition. The installer is running from this drive, and Windows is on it.")
            Notes = @("Its last screen says to remove the installation media. There's nothing to remove, so click **Continue**. Afterwards this PC starts Kali first, and its menu lists **Windows Boot Manager**.") })
        New-Entry 'nixos' 'NixOS' 'Set up from one file' 'nixos.org' '#5277C3' 'nixos' ((Get-NixosBoot) + @{
            Kind = 'nixos'; SecureBootOff = $true; Strategy = 'prepared'; Mode = 'Manual partitioning'; OwnEsp = $true
            Steps = @(
                'The installer opens by itself once the desktop is up. It needs the internet, so connect first: the menu at the top right has Wi-Fi.'
                'Pick your language, location and keyboard. Fill in your name and password, tick **Use the same password for the administrator account**, then choose a desktop.'
                'At **Partitions**, choose **Manual partitioning** and click **Next**. If it lists several drives, pick the one with **{BOOT}** and **{ROOT}** on it.'
                'Click **{ROOT}**, the {ROOTGB} GB one, then **Edit**. Choose **Format**, set **File System** to **ext4** and **Mount Point** to **/**, then click **OK**.'
                'Click **{BOOT}**, the 1 GB one, then **Edit**. Leave **Content** on **Keep**, set **Mount Point** to **/boot** and click **OK**.'
                'Click **Next**. The **Summary** says it deletes one partition and makes a new one: that''s the empty **{ROOT}** being replaced. If that''s the only one it deletes, click **Install**.'
                "Don't choose **Erase disk**. The installer is running from this drive.")
            Notes = @("Afterwards this PC starts NixOS, and its menu doesn't list Windows. To get to Windows, use your PC's boot menu key.") })
    )
}

# Someone's own copy of a system hop knows, for those that don't start the way Ubuntu's do. Named as its project
# names it. If the name is wrong, Read-Iso finds out before the disk changes.
function Get-KnownIso([string]$IsoPath) {
    switch -Regex ([IO.Path]::GetFileName($IsoPath)) {
        '^omarchy-\d' { return 'omarchy' }
        '^archlinux-' { return 'arch' }
        '^cachyos-' { return 'cachyos' }
        '^Fedora-Workstation-' { return 'fedora' }
        '^Fedora-KDE-Desktop-' { return 'fedora-kde' }
        '^Ultramarine-' { return 'ultramarine' }
        '^debian-live-' { return 'debian' }
        # Their installer can't make partitions on the disk it starts from, so they need hop's own partition.
        '^linuxmint-(\d+).*-(cinnamon|mate|xfce)-' { return "mint-$($Matches[2].ToLowerInvariant())$(if ([int]$Matches[1] -lt 27) { '-22' })" }
        '^Zorin-OS-' { return 'zorin' }
        '^elementaryos-' { return 'elementary' }
        '^pop-os_' { return 'pop' }
        '^nixos-graphical-' { return 'nixos' }
        '^kali-linux-[\d.]+[a-z]?-installer-amd64' { return 'kali' }
        # Calamares, which Ubuntu's steps don't fit.
        '^lubuntu-' { return 'lubuntu' }
        '^ubuntu-unity-' { return 'ubuntu-unity' }
    }
}

function Get-Distro([string]$Id, [string]$IsoPath) {
    if ($Id -eq 'custom') {
        $known = Get-KnownIso $IsoPath
        if ($known) { return Get-Distro $known '' }
        return New-Entry 'custom' ([IO.Path]::GetFileNameWithoutExtension($IsoPath)) '' '' '#1D1D1F' '' ((Get-CasperBoot) + @{
            Alongside = 'Install ... alongside Windows'; Manual = 'Manual installation' })
    }
    @(Get-Catalog) + @(Get-OlderCatalog) | Where-Object Id -eq $Id
}

# What hop doesn't list or download any more, but someone can have the ISO of, or an installer prepared from.
function Get-OlderCatalog {
    New-OlderMintEdition 'cinnamon' 'Linux Mint'
    New-OlderMintEdition 'mate' 'Linux Mint MATE'
    New-OlderMintEdition 'xfce' 'Linux Mint Xfce'
}
