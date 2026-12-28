# The one-time start is still set, so the firmware never acted on it.
function Test-BootNextIgnored($State) {
    if ($null -eq $State.BootNumber) { return $false }
    $next = try { [Hop.Firmware]::BootNext() } catch { $null }
    $null -ne $next -and $next -eq [int]$State.BootNumber
}

# The firmware took hop's entry out of its list after the restart, which is what Boot Order
# Lock does on some Lenovo PCs. Telling those two apart from Secure Boot avoids a needless change.
function Test-EntryDropped($State) {
    if ($null -eq $State.BootNumber) { return $false }
    $number = [int]$State.BootNumber
    try { $number -notin @(Get-FirmwareEntries) -or $number -notin @([Hop.Firmware]::BootOrderNumbers()) } catch { $false }
}

# When the PC came back to Windows instead of starting the installer.
function Get-ReturnedHelp {
    $state = Read-State
    $entry = "$($state.Distro) installer $EntryMarker"
    $key = Get-BootMenuKey
    $tried = [bool]$state.InstallerFirst
    $stillFirst = $tried -and (Test-InstallerStillFirst $state)
    $canPutFirst = $false
    if (Test-EntryDropped $state) {
        $steps = @(
            "This PC's firmware removed hop's startup entry, so it never tried the installer."
            'If its BIOS has a **Boot Order Lock** setting, turn it off. **Open BIOS** takes you there.'
            'Click **Try again**, which adds the entry back.'
        )
        $notes = @("If it still comes back to Windows, restart and keep tapping **$key** as the PC powers on, then choose **$entry**.")
    } elseif (Test-BootNextIgnored $state) {
        $canPutFirst = -not $tried
        $steps = if ($canPutFirst) { @(
            "This PC ignored hop's request to start the installer. Click **Try another way**, which restarts with the installer first in the startup order."
            "To go back to Windows before Linux is installed, keep tapping **$key** as the PC powers on and choose **Windows Boot Manager**. Opening hop there puts Windows first again, and it says so if the PC refuses."
        ) } else { @(
            "This PC ignored hop's request to start the installer. Restart and keep tapping **$key** as the PC powers on, which opens its boot menu."
            "Choose **$entry**."
        ) }
        $notes = @(if (-not $canPutFirst) { "If it isn't listed, this PC's firmware removed it. Click **Try again** and hop adds it back." })
    } elseif (Test-SecureBoot) {
        $steps = @(
            "Restart and keep tapping **$key** as the PC powers on, then choose **$entry**."
            'If you see a security error or Windows again, Secure Boot may have stopped it. Click **Open BIOS**.'
            'Find **Secure Boot**, usually under Security or Boot, set it to **Disabled**, then save and exit.'
        )
        $notes = @()
    } else {
        $canPutFirst = -not $tried
        $steps = @(
            "Restart and keep tapping **$key** as the PC powers on, which opens its boot menu."
            "Choose **$entry**."
        )
        if ($canPutFirst) { $steps += 'Or click **Try another way**, which puts the installer first in the startup order until you open hop again in Windows.' }
        $notes = @("If it isn't listed, this PC's firmware removed it. Click **Try again** and hop adds it back.")
    }
    # A black screen after choosing the installer is usually the graphics driver. The installer's own menu has a way round it.
    $notes = @($notes) + "If the installer started but the screen stayed black, restart, and in its first menu choose the entry with **safe graphics** or **basic graphics** in its name."
    if ($stillFirst) { $notes = @("**This PC wouldn't let hop put Windows first again**, so restarts still start the installer. To reach Windows, keep tapping **$key** as the PC powers on, then use **Undo changes** or install Linux.") + @($notes) }
    [pscustomobject]@{ Steps = $steps; Notes = $notes; CanPutFirst = $canPutFirst }
}

# A catalog entry's own Steps are written for the disk Windows is on: some say to use "the existing EFI
# partition" on the drive with free space, which a second disk hasn't got. A system that hasn't been seen
# installing on a second disk has no SecondDisk steps, so it's refused rather than guessed at. Replacing
# Windows isn't affected: its installer always goes on Windows' disk.
function Assert-SystemFitsDrive($Distro, [string]$Target, [string]$IsoPath) {
    if ($Distro.Refused) { throw $Distro.Refused }
    # OwnIsoOnly: seen there only with a version older than hop downloads, so only someone's own ISO can be, which
    # Assert-IsoTriedThere then checks. Said here, before the download, and not after it.
    $ownIsoOnly = $Distro.SecondDisk -and $Distro.SecondDisk.OwnIsoOnly -and -not $IsoPath
    if (-not $Distro.Steps -or ($Distro.SecondDisk -and -not $ownIsoOnly) -or -not $Target) { return }
    if ((Resolve-Target $Target).Partition.DiskNumber -eq (Get-WindowsPartition).DiskNumber) { return }
    throw "hop hasn't got $($Distro.Name) to finish on a second disk yet. Choose a drive on the disk Windows is on, or another system."
}

# What the Linux installer adds to Windows' EFI partition. On a second disk, some make their own instead.
function Get-EspLinuxMB($Distro, [bool]$OnWindowsDisk) {
    if (-not $OnWindowsDisk -and $Distro.SecondDisk -and $Distro.SecondDisk.ContainsKey('EspLinuxMB')) { return [int]$Distro.SecondDisk.EspLinuxMB }
    [int]$Distro.EspLinuxMB
}

# The most an installer's refusal can cost is a restart, but it's cheaper here, before the download.
function Assert-SystemFitsSpace($Distro, [int]$LinuxGB) {
    if ($Distro.MinGB -and $LinuxGB -lt $Distro.MinGB) { throw "$($Distro.Name)'s installer needs at least $($Distro.MinGB) GB. Set the Linux size to that or more and click Install again." }
}

# BitLocker's mark, at the start of a partition, whether it's locked, unlocked or paused. It stays until the drive has finished decrypting.
function Test-BitLockerHead([byte[]]$Head) {
    $Head.Length -ge 11 -and [Text.Encoding]::ASCII.GetString($Head, 3, 8) -ceq '-FVE-FS-'
}

# Omarchy's installer reads every partition on its disk for that mark, and stops if it finds one. Pausing BitLocker, which
# hop does for everything else, doesn't remove it. So this looks the same way, while nothing has changed. Turning it off is
# the owner's decision, and hop doesn't make it. Not being able to look counts as a no: the installer would look too.
function Assert-NoBitLocker($Distro, [string]$Target) {
    if (-not $Distro.NoBitLocker) { return }
    $disk = if ($Target) { (Resolve-Target $Target).Partition.DiskNumber } else { (Get-WindowsPartition).DiskNumber }
    foreach ($partition in @(Get-Partition -DiskNumber $disk)) {
        $head = try { Read-PartitionHead $partition } catch { throw "hop couldn't check this disk for BitLocker, which $($Distro.Name)'s installer refuses: $($_.Exception.Message)" }
        if (Test-BitLockerHead $head) {
            $letter = Get-LetterOf $partition
            $name = if ($letter) { "Drive $letter`:" } else { 'A drive on this disk' }
            throw "$name is encrypted with BitLocker, and $($Distro.Name)'s installer won't use a disk with BitLocker on it. Pausing it isn't enough. To install $($Distro.Name), turn off BitLocker or Device encryption in Windows Settings, wait until the drive has finished decrypting, then open hop again. hop won't do this for you."
        }
    }
}

# What to click in the Linux installer. The app shows Steps as a numbered list
# and Notes underneath; text between ** is shown in a heavier weight. $Place is the
# saved state, which says where Linux is going; without it, that's next to C:.
# Windows' EFI partition as a Linux installer shows it: Debian's and CachyOS's list it as /dev/nvme0n1p1 and call it
# Windows Boot Manager, others EFI System Partition. Its size and FAT32 are what they all show. And the installer partition,
# which is FAT32 too, so it doesn't get picked instead.
function Get-EspWords($Place) {
    $esp = try { Get-WindowsEsp } catch { $null }
    $mb = if ($esp -and $esp.Size) { [int][math]::Round($esp.Size / 1MB) } else { $null }
    $what = if ($mb) { "the **$mb MiB FAT32** partition" } else { "Windows' small **FAT32** EFI partition" }
    $installer = @($Place.Partitions | Where-Object { $_ -and $_.Role -eq 'installer' } | Select-Object -First 1)
    $not = if ($installer -and $installer[0].Size) { " Not the $([int][math]::Round($installer[0].Size / 1GB)) GB **$InstallerLabel** one, which the installer is running from." } else { " Not **$InstallerLabel**, which the installer is running from." }
    "$what, usually first in the list. Some installers call it **EFI System Partition** or **Windows Boot Manager**.$not"
}

function Get-Steps($Distro, [int]$LinuxGB, $Place) {
    if ($Place.FullDisk) { return Get-FullDiskSteps $Distro $Place }
    $otherDisk = $Place.OnWindowsDisk -eq $false
    $own = if ($otherDisk -and $Distro.SecondDisk) { $Distro.SecondDisk } else { $Distro }
    $diskText = "$($Place.DiskName) ($($Place.DiskGB) GB)"
    if ($Distro.Steps) {
        $rootMB = [string][int64][math]::Floor(([int64]$LinuxGB - 1) * 1GB / 1000000)
        # With a point, whatever this Windows writes: the installers do.
        $rootGB10 = (([int64]$LinuxGB - 1) * 1GB / 1e9).ToString('0.0', [Globalization.CultureInfo]::InvariantCulture)
        $steps = @($own.Steps | ForEach-Object { $_.Replace('{GB}', [string]$LinuxGB).Replace('{ROOTMB}', $rootMB).Replace('{ROOTGB10}', $rootGB10).Replace('{ROOTGB}', [string]($LinuxGB - 1)).Replace('{BOOT}', $BootLabel).Replace('{ROOT}', $RootLabel).Replace('{DISK}', $diskText) })
    } elseif ($Distro.Strategy -eq 'prepared') {
        $steps = @(
            "Pick your language and keyboard, then choose **$($Distro.Mode)**."
            "Click the $($LinuxGB - 1) GB partition named **$RootLabel**. Use it as Root (/) and format it as ext4."
            "Click the 1 GB partition named **$BootLabel**. Use it as Boot (/boot/efi) and format it as FAT32."
            'Leave everything else alone and click **Install**.'
        )
    } else {
        $manual = "choose **$($Distro.Manual)**, select the $LinuxGB GB of free space, click **+** and create an ext4 partition mounted at **/**."
        $steps = @('Pick your language and keyboard, then start the installer.')
        if ($otherDisk) {
            $steps += Get-OtherDiskSteps $Distro $LinuxGB "$($Place.DiskName) ($($Place.DiskGB) GB)"
        } elseif ($Distro.Alongside -and (-not $Place -or $Place.AlongsideOk -eq $true)) {
            $steps += "Choose **$($Distro.Alongside)**. It uses the $LinuxGB GB hop set aside."
            $steps += "If that option is missing, $manual"
        } else {
            $steps += "When asked how to install, $manual"
        }
        if ($Distro.ManualExtra) { $steps += $Distro.ManualExtra }
        $steps += "Don't choose **Erase disk**. The installer is running from this drive."
    }
    if (@($steps | Where-Object { $_.Contains('{ESP}') }).Count) {
        $espWords = Get-EspWords $Place
        $steps = @($steps | ForEach-Object { $_.Replace('{ESP}', $espWords) })
    }
    $notes = @('If the PC starts Windows again or shows a security error, turn off Secure Boot in the BIOS, then open hop and restart again.')
    # Every name in the steps is the installer's English one, and the first step asks for a language.
    $notes += 'The names here are the installer''s English ones. Keep the installer in English to follow them, and change the language in Linux afterwards.'
    $notes += 'Once Linux is installed, open hop in Windows again. It takes its installer off the disk and can delete the ISO.'
    if ($own.Notes) { $notes += @($own.Notes | ForEach-Object { $_.Replace('{DISK}', $diskText) }) }
    if ($otherDisk) { $notes += 'If it stops at a **grub>** prompt, turn off **Fast Boot** in the BIOS, because it can hide a second drive. Hold the power button to get back to Windows.' }
    [pscustomobject]@{ Steps = $steps; Notes = $notes }
}

# The easy "alongside" option takes the largest free space on any disk and is often missing on
# a second one, so these go straight to the manual screen and name the disk. Ubuntu's asks where
# its boot loader goes, and only makes a partition for it in free space that's still there. So
# that comes first. Linux Mint's has no real choice: it always uses the first EFI partition.
function Get-OtherDiskSteps($Distro, [int]$LinuxGB, [string]$Disk) {
    $bootLoader = if ($Distro.Manual -eq 'Something else') {
        " Leave **Device for boot loader installation** as it is: this installer puts its startup files on the first EFI partition it finds, usually Windows'."
    } elseif (-not $Distro.ManualExtra) {
        " If there's a **Device for boot loader installation** list, choose **$Disk** there first."
    }
    "When asked how to install, choose **$($Distro.Manual)**.$bootLoader"
    "Select the $LinuxGB GB of free space on **$Disk**, click **+** and create an ext4 partition mounted at **/**."
}

# The steps as plain text, numbered, for the clipboard and for HOP-STEPS.txt on the installer partition, which can be
# opened from the live system once this screen has gone with the restart.
function Format-StepsText([string]$Title, $Steps) {
    $lines = New-Object Collections.Generic.List[string]
    if ($Title) { $lines.Add($Title); $lines.Add('') }
    $n = 0
    foreach ($step in @($Steps.Steps)) { $n++; $lines.Add("$n. $($step -replace '\*\*', '')") }
    if (@($Steps.Notes).Count) { $lines.Add('') }
    foreach ($note in @($Steps.Notes)) { if ($note) { $lines.Add(($note -replace '\*\*', '')) } }
    $lines -join "`r`n"
}

# A convenience: not managing it must never cost a finished installer.
function Write-StepsFile([string]$Root) {
    try {
        $state = Read-State
        $text = Format-StepsText "Installing $($state.Distro) with hop" (Get-StateSteps)
        [IO.File]::WriteAllText((Join-Path $Root 'HOP-STEPS.txt'), $text + "`r`n", (New-Object Text.UTF8Encoding($true)))
        Write-Log 'Wrote the steps to HOP-STEPS.txt on the installer partition.'
    } catch { Write-Log "Could not write the steps to the installer partition: $($_.Exception.Message)" }
}
