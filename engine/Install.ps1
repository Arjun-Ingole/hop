# --- Main flows ------------------------------------------------------------

function Invoke-Install([string]$DistroId, [string]$IsoPath, [int]$LinuxGB, [string]$Target, [string]$DownloadDrive, [switch]$FullDisk) {
    Set-Stage 0
    Set-Status 'Checking this PC...'
    $checked = Use-ReadCache {
        Test-System
        if ((Get-InstallStatus) -ne 'none') { throw 'hop found changes from an earlier attempt. Clean them up first.' }
        $d = Get-Distro $DistroId $IsoPath
        Assert-SecureBootAllows $d
        Assert-FirmwareAccess
        Assert-DriveUsable $Target
        Assert-StateRoom
        # Replacing Windows only needs the installer, which the Linux installer later erases along with the rest.
        $s = $d.Strategy
        $gb = $LinuxGB
        if ($FullDisk) {
            Assert-FullDisk $d
            $gb = 0
            $s = 'freespace'
        } else {
            Assert-SystemFitsDrive $d $Target $IsoPath
            Assert-SystemFitsSpace $d $gb
            Assert-NoBitLocker $d $Target
        }
        # Before the download, not after it: a full or blocked EFI partition is no better for an hour's wait.
        Assert-EspReady $d $Target -FullDisk:$FullDisk
        [pscustomobject]@{ Distro = $d; Strategy = $s; LinuxGB = $gb }
    }
    $distro = $checked.Distro
    $strategy = $checked.Strategy
    $LinuxGB = $checked.LinuxGB
    $diskChanged = $false
    $hold = $null

    if (-not $IsoPath) {
        Set-Stage 1
        Set-Status "Finding the latest $($distro.Name) on $($distro.Source)..."
        $download = try { Resolve-Download $distro } catch {
            throw "Couldn't find the download on $($distro.Source): $($_.Exception.Message) Check the internet connection, or download the ISO yourself and pick ""Use an ISO file""."
        }
        Write-Log "Official download: $($download.Url)"
        $IsoPath = Join-Path (Get-DownloadFolder $DownloadDrive) $download.FileName
        Add-Download $IsoPath
        $hold = Get-Iso $download $IsoPath
    } elseif (-not (Test-Path -LiteralPath $IsoPath)) {
        throw "Can't find $IsoPath. Pick the ISO file again."
    } else {
        # Someone's own ISO has no checksum to go on, but it still mustn't change between being read and being copied.
        $hold = try { Open-IsoHold $IsoPath } catch { Write-Log "Could not hold $IsoPath open: $($_.Exception.Message)"; $null }
    }

    try {
        # Nothing on the disk changes until New-LinuxSpace.
        Set-Stage 2
        # Someone's own ISO whose name says nothing gets its system's own route if what's on it says which it is.
        # Everything checked for the system so far is checked again for that one.
        if ($distro.Id -eq 'custom') {
            $known = Find-CustomIsoDistro $IsoPath $hold
            if ($known) {
                Write-Log "This ISO is $($known.Name), by what's on it, so it gets $($known.Name)'s steps."
                $distro = $known
                Assert-SecureBootAllows $distro
                if ($FullDisk) { Assert-FullDisk $distro }
                else {
                    $strategy = $distro.Strategy
                    Assert-SystemFitsDrive $distro $Target $IsoPath
                    Assert-SystemFitsSpace $distro $LinuxGB
                    Assert-NoBitLocker $distro $Target
                }
            }
        }
        $iso = Read-Iso $IsoPath $distro $hold
        # Windows wouldn't open the ISO while hop held it, so it was let go for a moment: what's open has to be checked again.
        if ($hold -and $hold.Dropped -and $download -and $download.Sha256 -and -not (Test-Sha256 $IsoPath $download.Sha256)) {
            throw 'The ISO file changed after it was checked, so hop stopped. Nothing has been changed. Click Install to download it again.'
        }
        if ($FullDisk) { Assert-FullDiskIso $distro $iso }
        $plan = Get-Plan $LinuxGB $iso.InstallerGB $Target $iso.LiveGB
        Assert-IsoTriedThere $distro $iso -FullDisk:$FullDisk -SecondDisk:($plan.DiskNumber -ne (Get-WindowsPartition).DiskNumber)
        Assert-DriveLetters 2
        Use-Esp {
            param($root)
            Assert-EspRoom $root "$($iso.Letter):\EFI\BOOT" $(if ($FullDisk) { 0 } else { Get-EspLinuxMB $distro ($plan.DiskNumber -eq (Get-WindowsPartition).DiskNumber) }) $distro
            Assert-EspWritable $root
        }

        Set-Stage 3
        if (-not $Sync.Gate.EnterDiskStage()) { throw 'Cancelled.' }
        $disk = Get-Disk -Number $plan.DiskNumber
        $state = [pscustomobject]@{
            Distro = $distro.Name; DistroId = $distro.Id; Strategy = $strategy; LinuxGB = $LinuxGB; FullDisk = [bool]$FullDisk
            DiskNumber = $plan.DiskNumber; WindowsShrunk = $false; Partitions = @(); BootNumber = $null
            IsoPath = $IsoPath; Created = (Get-Date).ToString('s'); Copied = $false; RestartedAt = $null
            LoadersBefore = @(Get-LinuxLoaders $plan.DiskNumber | ForEach-Object { $_.Path })
            LinuxBefore = @(Get-LinuxPartitions @(Get-Partition -DiskNumber $plan.DiskNumber -ErrorAction SilentlyContinue) | ForEach-Object { $_.Guid })
            # WindowsShrunk and InstallerNextToWindows now mean the chosen drive, and keep their names so older files still read.
            FastStartupWasOn = (Get-FastStartup) -eq 1; BitLockerPaused = $false; InstallerNextToWindows = $plan.Kind -eq 'volume'
            DiskGuid = $disk.Guid; DiskName = Get-DiskLabel $disk; DiskGB = Get-DiskGB $disk
            OnWindowsDisk = $plan.DiskNumber -eq (Get-WindowsPartition).DiskNumber
            TargetKind = $plan.Kind; TargetLetter = $plan.Letter; TargetOffset = $plan.TargetOffset; AlongsideOk = $null
        }
        # What Make room set aside after this drive is the drive's to have back, as if this install had shrunk it.
        $aside = Read-RoomAside
        if ($aside -and -not $FullDisk -and (Get-AsideDiskNumber $aside) -eq [int]$plan.DiskNumber -and [int64]$aside.Offset -eq [int64]$plan.TargetOffset) {
            $state.WindowsShrunk = $true
            $state | Add-Member -NotePropertyName SizeBeforeShrink -NotePropertyValue ([int64]$aside.SizeBefore) -Force
        }
        $diskChanged = $true
        Save-State $state
        $asideTaken = $aside -and $state.WindowsShrunk
        if ($asideTaken) { Remove-RoomAside }
        $state.BitLockerPaused = Suspend-BitLockerForSetup
        Disable-FastStartup
        Save-State $state
        $installer = New-LinuxSpace $plan $strategy $state -OwnEsp:$distro.OwnEsp | Select-Object -Last 1
        $state.AlongsideOk = if ($FullDisk) { $null } else { try { Test-AlongsideFindsLinux $plan } catch { $null } }
        Save-State $state
        Restore-RoomSettings
        # Turning hibernation back on can turn Fast Startup on with it.
        Disable-FastStartup
        $letter = Get-DriveLetter $installer

        Set-Stage 4
        Copy-Installer $iso $letter
        if ($plan.LiveSize) {
            $live = Get-PartitionAt $plan.DiskNumber $plan.LiveOffset
            Copy-LiveFiles $iso (Get-DriveLetter $live)
            Remove-DriveLetter $live
        }
        Update-BootConfig $distro "$letter`:\" -FullDisk:$FullDisk
        if ($FullDisk -and -not (Test-FullDiskConfig $distro "$letter`:\")) {
            throw "hop couldn't change $($distro.Name)'s startup menu to let go of the disk."
        }
        $state.Copied = $true
        Save-State $state
        Write-StepsFile "$letter`:\"
    } catch {
        # Leave the PC as it was: a half-made installer is worse than none.
        if ($diskChanged) {
            Write-Log "Failed: $($_.Exception.Message)"
            Write-Log 'Undoing the changes made so far...'
            # What Make room set aside took a restart to get, and it wasn't this install's to give back: only Undo
            # does that. So the record goes back, and the space stays free after the drive for the next try.
            if ($asideTaken) {
                try {
                    $state.WindowsShrunk = $false
                    $state.PSObject.Properties.Remove('SizeBeforeShrink')
                    Save-State $state
                    Write-StateFile $AsidePath (ConvertTo-Json -InputObject $aside)
                    Write-Log 'Kept the space Make room set aside.'
                } catch { Write-Log "Could not keep the space Make room set aside: $($_.Exception.Message)" }
            }
            try { Invoke-Cleanup } catch { Write-Log "Could not undo everything: $($_.Exception.Message)" }
        }
        throw
    } finally {
        try { Dismount-DiskImage -ImagePath $IsoPath | Out-Null } catch { }
        Close-IsoHold $hold
    }

    # From here a failure doesn't undo anything: the installer is complete, and Restart
    # now tries the startup menu again and reports the problem if it persists. The one-time
    # start waits for Restart now: set here, a Windows Update restart would take it, however
    # long after someone clicked Later.
    Set-Stage 5
    try {
        $state.BootNumber = Register-Installer $distro.Name $distro -HideLoader:(-not $FullDisk)
        Save-State $state
    } catch {
        Write-Log "Could not add the installer to the startup menu yet: $($_.Exception.Message)"
    }

    Set-Stage 6
    Set-Status 'Ready to restart.' 100
    Write-Log "You can delete $IsoPath once Linux is installed."
}

function Get-StartupInfo {
    Restore-InstallerOrder (Read-State)
    try { Remove-StaleRestartCopies } catch { Write-Log "Could not look for old copies of hop: $($_.Exception.Message)" }
    # A shrink tool with no record of it, left by a crash, would shrink the drive if someone chose it from the boot menu.
    if (-not (Test-Path -LiteralPath $ShrinkStatePath)) {
        # Its folder on the EFI partition, when taking it away failed once: nothing else would try again.
        if (Test-Path -LiteralPath $ShrinkLeftPath) { Write-Log 'The shrink tool''s folder may still be on the EFI partition, so hop looks again.'; Clear-OfflineShrink }
        try { if (@(Get-ShrinkEntries).Count) { Write-Log 'Found the shrink tool with no record of it, so it goes.'; Clear-OfflineShrink } } catch { Write-Log "Could not look for the shrink tool: $($_.Exception.Message)" }
    }
    Use-ReadCache {
        $status = Get-InstallStatus
        # Only for a new install: what stops an install must not stop someone undoing one.
        if ($status -eq 'none') { Test-System }
        $state = Read-State
        $roomPhase = Get-RoomPhase
        $roomState = Read-RoomState
        $shrinkPhase = try { Get-ShrinkPhase } catch { Write-Log "Could not check the shrink's record: $($_.Exception.Message)"; $null }
        # C: can't always be measured, for example when it isn't NTFS and hop is here for another drive.
        # Windows' GetSupportedSize also serializes other Storage WMI calls while it runs, so finish
        # all fast disk/drive/leftover reads FIRST, then start the async size query at the end and wait
        # only briefly before returning the estimate so the first screen opens right away.
        $measureC = $status -eq 'none' -and $roomPhase -ne 'continue' -and $shrinkPhase -notin @('done', 'waiting')
        $volIndex = Get-CachedVolumeIndex
        $sysLetter = $env:SystemDrive.TrimEnd(':').ToUpperInvariant()
        $volume = if ($volIndex.IsReal -and $volIndex.ByLetter.ContainsKey($sysLetter)) { $volIndex.ByLetter[$sysLetter] } else { Get-Volume -DriveLetter $sysLetter }
        $drives = @(try { Get-DriveTargets } catch { Write-Log "Could not list the drives: $($_.Exception.Message)" })
        $stateDisk = if ($state) { Get-StateDisk $state }
        # Free space gives no drive anything back. An older file can only mean C:.
        $stateLetter = $null
        if ($state) { $stateLetter = if ($state.TargetOffset) { $state.TargetLetter } else { $env:SystemDrive.TrimEnd(':') } }
        # Only while there's nothing of hop's own in the way: Undo and Clean up come first, and take theirs with them.
        $oldStartup = if ($status -eq 'none') { try { Get-OldStartup | Select-Object MB, Items, Selection } catch { Write-Log "Could not look for old startup files: $($_.Exception.Message)"; $null } }
        $other = try { Get-OtherSystem | Select-Object Name, SizeGB, OnWindowsDisk, Kept, PartitionList, Selection } catch { Write-Log "Could not look for another Linux: $($_.Exception.Message)"; $null }
        $startupToRestore = if ($status -eq 'none') { try { Get-StartupToRestore | Select-Object MB, Items, Selection } catch { Write-Log "Could not look for copies of startup files: $($_.Exception.Message)"; $null } }
        $oldDownloads = try { Get-OldDownloads | Select-Object GB, Items, Selection } catch { Write-Log "Could not look for old downloads: $($_.Exception.Message)"; $null }
        $espMistyped = [bool]$(try { Find-MistypedEsp } catch { Write-Log "Could not check the EFI partition's type: $($_.Exception.Message)"; $null })
        $leftovers = @(if ($status -ne 'none') { try { Get-LeftoverList | Select-Object -Unique } catch { Write-Log "Could not list what hop left: $($_.Exception.Message)" } })
        $downloadDrives = @(try { Get-DownloadDrives } catch { Write-Log "Could not list the drives for the download: $($_.Exception.Message)" })
        $space = if ($measureC) {
            try { Get-SpaceInfo '' $StartupSizeWaitSeconds -Join } catch {
                if ("$($_.Exception.Data['ErrorId'])" -eq 'hop.SizePending') { Write-Log "Windows is still working out how far C: shrinks, so it shows its estimate for now." }
                else { Write-Log "Could not measure C:: $($_.Exception.Message)" }
                $null
            }
        }
        $disk = if ($space) { Get-CachedDisk $space.Partition.DiskNumber }
        $stuck = if ($space) { Get-StuckGB $volume.SizeRemaining $space } else { 0 }
        # Working this out takes a moment, and only matters when a lot is stuck.
        $blocker = if ($stuck -ge 20) { Get-ShrinkBlocker $space.Partition -Reuse }
        $windowsRow = $drives | Where-Object Id -eq '' | Select-Object -First 1
        if ($windowsRow -and $space) {
            $windowsRow.UsableGB = $space.UsableGB; $windowsRow.StuckGB = $stuck; $windowsRow.Estimated = $false
            $windowsRow.TailFreeGB = [int][math]::Floor($space.TailFree / 1GB)
            $windowsRow.ShrinkBlocker = $blocker; $windowsRow.BlockerKind = Get-BlockerKind $blocker
        }
        [pscustomobject]@{
            # C: on its own, for when the drives can't be listed.
            WindowsFallback = [pscustomobject]@{
                Id = ''; Kind = 'volume'; Letter = $env:SystemDrive.TrimEnd(':'); Title = "Drive $env:SystemDrive"; OnWindowsDisk = $true
                # With no figures, it has to say it couldn't measure, not that the drive is full.
                Estimated = -not $space
                DiskName  = Get-DiskLabel $disk
                SizeGB    = [int][math]::Floor($space.Partition.Size / 1GB)
                UsedGB    = [int][math]::Ceiling(($volume.Size - $volume.SizeRemaining) / 1GB)
                TailFreeGB = [int][math]::Floor($space.TailFree / 1GB)
                UsableGB  = $space.UsableGB
                StuckGB   = $stuck
                ShrinkBlocker = $blocker
                BlockerKind = Get-BlockerKind $blocker
            }
            RoomPhase = $roomPhase
            RoomAside = $(try { Get-RoomAside } catch { Write-Log "Could not check what Make room set aside: $($_.Exception.Message)" })
            RoomWantedGB = [int]$roomState.WantedLinuxGB
            RoomNotice = $(try { Get-RoomNotice } catch { Write-Log "Could not check Make room's record: $($_.Exception.Message)" })
            ShrinkPhase = $shrinkPhase
            ShrinkWantedGB = [int](Read-ShrinkState).WantedLinuxGB
            ShrinkReady = [bool](Test-ShrinkAvailable)
            RoomTriedLetter = $(try { Get-RoomTriedLetter } catch { $null })
            Other     = $other
            OldStartup = $oldStartup
            StartupToRestore = $startupToRestore
            OldDownloads = $oldDownloads
            EspMistyped = $espMistyped
            Status    = $status
            Leftovers = $leftovers
            State     = $state
            CameBack  = $status -eq 'ready' -and (Test-CameBack $state)
            SecureBoot = Test-SecureBoot
            BitLockerOn = Test-BitLockerOn
            BootKey   = Get-BootMenuKey
            Drives    = $drives
            DownloadDrives = $downloadDrives
            RoomLetter = $roomState.Drive -replace ':', ''
            StateLetter = $stateLetter
            StateDiskMissing = $state -and $null -eq $stateDisk
        }
    }
}

# True when hop restarted the PC for the installer and Windows has started since. By when Windows started, in UTC,
# against when it had started before the restart: a different start is a new one. Not by the clock now, which a live
# Linux can set back by hours, as it keeps the PC's clock in UTC and Windows reads it as local time.
function Test-CameBack($State) {
    if (-not $State.RestartedAt) { return $false }
    $booted = try { (Get-LastBoot).ToUniversalTime() } catch { return $false }
    $before = [datetime]::MinValue
    if ([datetime]::TryParse([string]$State.BootedBefore, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$before)) {
        # It moves by seconds when the clock is set, and by whole hours when Linux has set it.
        return [math]::Abs(($booted - $before.ToUniversalTime()).TotalMinutes) -gt 2
    }
    # A setup restarted by an older build only has the time it restarted.
    (Get-LastBoot) -gt [datetime]$State.RestartedAt
}

# A system removed from the catalog since the install still needs its steps and boot loader.
function Get-StateDistro($State) {
    # Set up by a build whose Linux Mint was 22: what's on the installer partition still is.
    $known = if ($State.DistroId -like 'mint-*' -and $State.IsoPath) { Get-KnownIso $State.IsoPath }
    $distro = if ($known -like 'mint-*') { Get-Distro $known '' } else { Get-Distro $State.DistroId $State.IsoPath }
    if (-not $distro) { $distro = Get-Distro 'custom' "$($State.Distro).iso" }
    $distro
}

function Get-StateSteps {
    $state = Read-State
    # Steps made up from nothing would look real, with a size of 0 GB.
    if (-not $state) { throw 'hop has no record of an installer on this PC. Open hop again and install it.' }
    Get-Steps (Get-StateDistro $state) $state.LinuxGB $state
}

function Restart-IntoInstaller {
    Set-InstallerForNextStart
    Invoke-InstallerRestart '/r', '/t', '0'
}

# For a PC that won't follow the one-time start. This one lasts, so hop's entry stays first until
# Windows and hop are back, or the Linux installer puts its own first. Refused by the firmware, nothing else changed.
function Restart-IntoInstallerFirst {
    # This firmware ignored hop's entry, so it may need the way it finds disks by itself.
    Set-InstallerForNextStart -ShowLoader
    $state = Read-State
    if (-not (Move-InstallerInOrder $state.BootNumber -First)) {
        # No restart follows, so the one-time start would wait for whichever came next, however much later.
        try { Clear-BootOnce } catch { Write-Log "Could not forget the one-time start: $($_.Exception.Message)" }
        try { $state.RestartedAt = $null; Save-State $state } catch { Write-Log "Could not save that the PC didn't restart: $($_.Exception.Message)" }
        throw "This PC's firmware wouldn't change its startup order. Restart and keep tapping $(Get-BootMenuKey) as the PC powers on, then choose the installer. If its BIOS has a Boot Order Lock setting, turn that off first."
    }
    $state | Add-Member -NotePropertyName InstallerFirst -NotePropertyValue $true -Force
    Save-State $state
    Write-Log ('Boot{0:X4} now starts first, until hop opens again.' -f [int]$state.BootNumber)
    Invoke-InstallerRestart '/r', '/t', '0'
}

function Test-InstallerStillFirst($State) {
    try { @([Hop.Firmware]::BootOrderNumbers())[0] -eq [int]$State.BootNumber } catch { $false }
}

function Move-InstallerInOrder([int]$Number, [switch]$First) {
    [Hop.Firmware]::MoveInBootOrder($Number, [bool]$First)
}

# Back in Windows, restarts have to go to Windows again. Only hop's entry moves, and only if it's still first:
# anything put first since, such as Linux's own entry, stays. The note stays too, so hop doesn't offer this again.
function Restore-InstallerOrder($State) {
    if (-not $State.InstallerFirst -or $null -eq $State.BootNumber) { return }
    try {
        $order = @([Hop.Firmware]::BootOrderNumbers())
        if ($order.Count -gt 1 -and $order[0] -eq [int]$State.BootNumber) {
            if (Move-InstallerInOrder $State.BootNumber) { Write-Log 'Windows starts first again.' }
            else { Write-Log "The firmware didn't keep hop's entry out of first place." }
        }
    } catch { Write-Log "Could not put the startup order back: $($_.Exception.Message)" }
}

# The BIOS settings, for turning off Secure Boot. Leaving them starts the installer.
function Restart-IntoFirmware {
    Set-InstallerForNextStart
    Invoke-InstallerRestart '/r', '/fw', '/t', '0'
}

# With no restart, the one-time start would wait for whichever came next, however much later.
function Invoke-InstallerRestart([string[]]$Arguments) {
    try { Invoke-Shutdown $Arguments } catch {
        try { Clear-BootOnce } catch { Write-Log "Could not forget the one-time start: $($_.Exception.Message)" }
        # It never went, so coming back to this screen isn't the installer failing to start.
        try { $state = Read-State; $state.RestartedAt = $null; Save-State $state } catch { Write-Log "Could not save that the PC didn't restart: $($_.Exception.Message)" }
        throw
    }
}

function Set-InstallerForNextStart([switch]$ShowLoader) {
    $others = @(Get-OtherInstallers)
    $usb = $others | Where-Object Usb | Select-Object -First 1
    if ($usb) { throw "Unplug $($usb.Name) and try again. It also holds a Linux installer, and the PC could start that one instead." }
    # Can't be unplugged, and may well be fine, so it's in the warnings and doesn't block.
    foreach ($other in $others) { Write-Log "Another installer is on $($other.Name); the PC could start that one instead." }
    $state = Read-State
    # It holds the space the installer is about to look for.
    if (-not (Test-LinuxInstalled $state)) { Remove-CasperPartition $state }
    Suspend-BitLockerForRestart $state
    $state.BootNumber = Register-Installer $state.Distro (Get-StateDistro $state) -HideLoader:(-not $ShowLoader -and -not $state.FullDisk)
    Set-BootOnce ([int]$state.BootNumber)
    # Builds before this one didn't have the field, so it may need adding.
    $state | Add-Member -NotePropertyName RestartedAt -NotePropertyValue (Get-Date).ToString('s') -Force
    $state | Add-Member -NotePropertyName BootedBefore -NotePropertyValue (Get-LastBoot).ToUniversalTime().ToString('o', [Globalization.CultureInfo]::InvariantCulture) -Force
    Save-State $state
}

function Invoke-Shutdown([string[]]$Arguments) {
    $ErrorActionPreference = 'Continue'
    # Just the words: an error record would bring PowerShell's own account of where it happened.
    $output = (& (Get-SystemTool 'shutdown.exe') @Arguments 2>&1 | ForEach-Object { "$_" }) -join ' '
    if ($LASTEXITCODE -ne 0) { throw "Windows could not restart this PC: $($output.Trim())" }
}

# The volume that gave up the space hop is about to free, as a disk and an offset, or nothing
# when it came from free space. Older state files and plain leftovers on the Windows disk mean C:.
function Get-SpaceOwner($State, $HopPartitions) {
    if ($State -and $null -ne $State.TargetOffset) {
        if ($State.TargetKind -eq 'gap') { return }
        $disk = Get-StateDisk $State
        if ($null -eq $disk) { Write-Log 'The drive this setup is on is not connected.'; return }
        $c = Get-PartitionAt $disk ([int64]$State.TargetOffset)
        $windows = $c -and $c.IsBoot
        return [pscustomobject]@{ DiskNumber = $disk; Offset = [int64]$State.TargetOffset; Windows = [bool]$windows }
    }
    $windows = [pscustomobject]@{ Windows = $true }
    if ($State) { return $windows }
    $windowsDisk = (Get-WindowsPartition).DiskNumber
    $first = @($HopPartitions | Where-Object { $_.Partition.DiskNumber -ne $windowsDisk } | Sort-Object { [int64]$_.Partition.Offset }) | Select-Object -First 1
    if (-not $first) { return $windows }
    $disk = $first.Partition.DiskNumber
    $before = @(Get-Partition -DiskNumber $disk -ErrorAction SilentlyContinue | Where-Object { [int64]$_.Offset -lt [int64]$first.Partition.Offset } | Sort-Object { [int64]$_.Offset }) | Select-Object -Last 1
    if (-not $before -or -not (Get-LetterOf $before)) { return }
    if (($before | Get-Volume -ErrorAction SilentlyContinue).FileSystemType -ne 'NTFS') { return }
    [pscustomobject]@{ DiskNumber = $disk; Offset = [int64]$before.Offset; Windows = $false }
}

# Removes what hop made: its startup entries and partitions, found by their
# description and labels, so this also works when an earlier attempt failed half way.
# With -InstallerOnly, Linux and its partitions stay.
function Get-DriveBytes([string]$Letter) { [int64](Get-Partition -DriveLetter $Letter.TrimEnd(':') -ErrorAction Stop).Size }

# Only entries pointing at exactly these partitions, by their own ID, and never Windows'.
function Remove-EntriesOnPartitions($Partitions, $Problems) {
    $guids = @($Partitions | Where-Object { $_ -and $_.Guid } | ForEach-Object { $_.Guid })
    if (-not $guids.Count) { return }
    $entries = @(try { Get-BootEntries } catch { Write-Log "Could not read startup entries: $($_.Exception.Message)" })
    foreach ($entry in @($entries | Where-Object { $_.PartitionGuid -and $guids -contains $_.PartitionGuid -and $_.Path -notlike '\EFI\Microsoft\*' })) {
        try {
            Remove-FirmwareEntry $entry.Number
            Write-Log ('Removed startup entry Boot{0:X4} ({1}), which started {2} on a partition hop is removing.' -f $entry.Number, $entry.Description, $entry.Path)
        } catch {
            Write-Log ('Could not remove startup entry Boot{0:X4}: {1}' -f $entry.Number, $_.Exception.Message)
            if ($Problems) { [void]$Problems.Add(('The startup entry {0} is still in the startup menu, and starts nothing now. The firmware refused to remove it.' -f $entry.Description)) }
        }
    }
}

function Invoke-Cleanup([switch]$InstallerOnly) {
    $state = Read-State
    $Sync.SpaceNote = $null
    # What it can't do doesn't stop the rest, but it does stop it saying it all went.
    $problems = New-Object Collections.ArrayList
    $Sync.CleanupProblems = $problems
    # While Make room's settings are off, its safety net is what brings them back.
    if (-not (Test-Path -LiteralPath $RoomPath)) { Unregister-RunAfterRestart }
    # Choosing "Linux isn't installed yet" by mistake must not take its boot partition with it.
    if (-not $InstallerOnly -and $state -and (Test-LinuxInstalled $state)) {
        Write-Log 'Linux is installed, so only the installer will be removed.'
        $InstallerOnly = [switch]$true
    }
    Set-Status 'Removing hop from the startup menu...'
    foreach ($id in @(Get-BcdEntries)) {
        try { Invoke-Bcdedit /delete $id | Out-Null; Write-Log "Removed startup entry $id." } catch { Write-Log "Could not remove $id."; [void]$problems.Add("hop's startup entry $id is still in the startup menu.") }
    }
    foreach ($number in @(Get-FirmwareEntries)) {
        # One the firmware refuses must not stop the rest. It still has hop's name, so it can be found later.
        try {
            Remove-FirmwareEntry $number
            Write-Log ('Removed startup entry Boot{0:X4}.' -f $number)
        } catch {
            Write-Log ('Could not remove startup entry Boot{0:X4}: {1}' -f $number, $_.Exception.Message)
            [void]$problems.Add(('hop''s startup entry Boot{0:X4} is still in the startup menu. The firmware refused to remove it.' -f $number))
        }
    }
    try {
        Use-Esp {
            param($root)
            foreach ($name in $EspFolders) {
                $folder = Join-Path $root $name
                if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force; Write-Log "Removed \$name." }
            }
        }
    } catch {
        Write-Log "Could not tidy the EFI system partition: $($_.Exception.Message)"
        [void]$problems.Add('hop''s startup files may still be on the EFI system partition. They do no harm.')
    }

    $labels = if ($InstallerOnly) { $InstallerLabels + $LiveLabel } else { $InstallerLabels + $LiveLabel, $RootLabel, $BootLabel }
    # An installer may keep the boot partition, but one that left it empty never will use it.
    $hopPartitions = @(Get-HopPartitions | Where-Object { $_.Label -in $labels -or ($InstallerOnly -and $_.Label -eq $BootLabel -and (Test-EmptyPartition $_.Partition)) })
    # Before anything goes: with no state file, the neighbours say whose space it was.
    $owner = try { Get-SpaceOwner $state $hopPartitions } catch { Write-Log "Could not tell whose space it was: $($_.Exception.Message)"; $null }
    # A crash can come after a shrink and before saying it happened. Only its real size says so, so
    # a drive that never shrank still doesn't take free space that was already there.
    if ($owner -and $state.SizeBeforeShrink -and $state.WindowsShrunk -eq $false) {
        try {
            $drive = if ($owner.Windows) { Get-WindowsPartition } else { Get-PartitionAt $owner.DiskNumber $owner.Offset }
            if ($drive -and [int64]$drive.Size -lt [int64]$state.SizeBeforeShrink) { $state.WindowsShrunk = $true }
        } catch { Write-Log "Could not tell whether the drive shrank: $($_.Exception.Message)" }
    }
    # Also before anything goes: it's known by where it starts, next to the installer. With Linux
    # staying, it stays too, because Windows can't see whether that Linux is using it. Failing here
    # only leaves that partition behind, and the rest still has to happen.
    if ($state -and -not $InstallerOnly) {
        try { Remove-CasperPartition $state } catch { Write-Log "Could not remove the partition the live system made: $($_.Exception.Message)" }
    }
    $roles = if ($InstallerOnly) { @('installer', 'live') } else { @('installer', 'live', 'root', 'boot') }
    $leftovers = @(Get-RecordedPartitions $state $roles)
    # Windows taking a partition away renumbers the ones after it, and a GRUB that names its partition by number
    # then stops at "no such partition". That goes for any Linux that stays, with state or without, so then they
    # stay too, emptied, as a drive both can use. Their space couldn't have gone back to Windows past Linux anyway.
    $removing = @(@($hopPartitions | ForEach-Object { $_.Partition }) + $leftovers)
    # A Linux installer told to put its boot loader on hop's partition now starts from there, so that one stays as it is.
    # Only while there's a Linux left for it to start, though: with none on any disk, that loader starts nothing (issue #21).
    $loaders = @(if ($removing.Count) { Get-LinuxLoaders @($removing | ForEach-Object { $_.DiskNumber } | Sort-Object -Unique) })
    $startsLinux = @(if ($loaders.Count -and (Test-LinuxStays $removing)) { $loaders | ForEach-Object { $_.PartitionGuid } })
    foreach ($partition in @($removing | Where-Object { $_.Guid -and $startsLinux -contains $_.Guid })) {
        Write-Log "Kept partition $($partition.Guid): Linux starts from it."
        [void]$problems.Add(('hop''s {0:N0} GB installer partition holds Linux''s boot loader, so hop left it. Linux was told to start from there, and would stop starting without it.' -f ($partition.Size / 1GB)))
        $hopPartitions = @($hopPartitions | Where-Object { [int64]$_.Partition.Offset -ne [int64]$partition.Offset })
        $leftovers = @($leftovers | Where-Object { [int64]$_.Offset -ne [int64]$partition.Offset })
    }
    $removing = @(@($hopPartitions | ForEach-Object { $_.Partition }) + $leftovers)
    # Entries that start something on a partition about to go, or be emptied, start nothing afterwards. Some are the
    # firmware's own, made for the ISO's fallback loader, and the firmware would offer them for ever.
    Remove-EntriesOnPartitions $removing $problems
    $keepForLinux = @($removing | Group-Object DiskNumber | Where-Object { Test-RemovalRenumbersLinux $_.Group ([int]$_.Name) }).Count -gt 0
    $Sync.KeptForLinux = $keepForLinux
    if ($keepForLinux) {
        $bytes = [int64]0
        $letters = New-Object Collections.ArrayList
        foreach ($partition in $removing) {
            if ($partition.Size) { $bytes += [int64]$partition.Size }
            Set-Status 'Emptying the installer partition...'
            try {
                $letter = Clear-KeptPartition $partition
                Add-KeptPartition $partition
                if ($letter) { [void]$letters.Add("$($letter):") }
            } catch {
                Write-Log "Could not empty a kept partition: $($_.Exception.Message)"
                [void]$problems.Add(('hop''s {0:N0} GB installer partition is still on the disk, and hop couldn''t empty it. Leave it there: removing it would stop Linux starting.' -f ($partition.Size / 1GB)))
            }
        }
        $gb = [int][math]::Round($bytes / 1GB)
        Write-Log 'Kept the installer partition: removing it would renumber a Linux partition its boot loader names by number.'
        $where = if ($letters.Count) { " It's now an empty drive, $($letters -join ' and '), called $SharedLabel, that Windows and Linux can both use." } else { " It's now an empty partition called $SharedLabel." }
        $Sync.SpaceNote = "hop left its $(if ($gb) { "$gb GB " })installer partition in place, because removing it would change the number of a Linux partition after it, and that can stop Linux starting.$where Don't delete it."
        $hopPartitions = @(); $leftovers = @()
    }
    # With no record, free space after the drive is only hop's to hand over if a partition of hop's was in it.
    $removedCount = @($hopPartitions).Count + @($leftovers).Count
    foreach ($found in $hopPartitions) {
        Set-Status "Removing the $($found.Label) partition..."
        Remove-PartitionAt $found.Partition.DiskNumber $found.Partition.Offset
    }
    foreach ($partition in $leftovers) {
        Set-Status 'Removing an unfinished partition...'
        Remove-PartitionAt $partition.DiskNumber $partition.Offset
    }

    # Only the disk can say they went.
    $stateDisk = if ($state) { Get-StateDisk $state }
    foreach ($record in @($state.Partitions | Where-Object { $_ -and $_.Role -in $roles -and -not $keepForLinux -and $null -ne $stateDisk })) {
        $left = Get-PartitionAt $stateDisk ([int64]$record.Offset)
        if ($left -and [int64]$left.Size -eq [int64]$record.Size -and -not (Get-VolumeOf $left).FileSystemLabel) {
            [void]$problems.Add(('A {0:N0} GB partition hop made is still on the disk. You can delete it in Disk Management.' -f ($left.Size / 1GB)))
        }
    }

    # Free space that was next to the drive before hop started stays free, unless it was shrunk.
    # With Linux staying, the installer's space goes to that drive, if it's next to it: builds
    # before InstallerNextToWindows put it after Linux, where Windows can't reach it.
    $growWindows = if ($InstallerOnly) { $state.InstallerNextToWindows } elseif ($null -eq $state) { $removedCount -gt 0 } else { $state.WindowsShrunk -ne $false }
    # Growing over the installer also takes whatever was left free before it. Another drive that
    # never gave anything up keeps its size, so that free space stays free for someone to use.
    if ($owner -and -not $owner.Windows -and $state.WindowsShrunk -eq $false) { $growWindows = $false }
    if ($growWindows -and $owner) {
        try {
            # Looked up again now: numbers can shift once partitions have gone, and offsets can't.
            $c = if ($owner.Windows) { Get-WindowsPartition } else { Get-PartitionAt $owner.DiskNumber $owner.Offset }
            if (-not $c) { throw "The drive that gave up the space isn't there any more." }
            $max = (Get-SupportedSize $c).SizeMax
            if ($max -gt $c.Size + 1MB) {
                Set-Status "Giving the space back to $(if ($owner.Windows) { 'Windows' } else { "drive $(Get-LetterOf $c):" })..."
                Resize-Partition -DiskNumber $c.DiskNumber -PartitionNumber $c.PartitionNumber -Size $max
            } else {
                # For example, Windows has made a recovery partition straight after C: since.
                Write-Log 'The freed space is not next to the drive, so Windows cannot use it directly.'
            }
        } catch {
            # The partitions are gone by now, so trying again couldn't help, and the rest still has to happen.
            Write-Log "Could not give the space back: $($_.Exception.Message)"
            $Sync.SpaceNote = "The space it used stays free, because hop couldn't give it back to the drive it came from. That drive may be gone, or Windows may have refused."
        }
    }

    # So hop can offer to remove it later: nothing else would say that Linux on this disk is hop's.
    if ($InstallerOnly -and $state.OnWindowsDisk -eq $false) { Add-LinuxDisk $state.DiskGuid }

    # Only without Linux: Fast Startup stays off for a dual boot, because it locks the Windows drive.
    if (-not $InstallerOnly) {
        if ($state.FastStartupWasOn) { try { Restore-FastStartup } catch { Write-Log "Could not turn Fast Startup back on: $($_.Exception.Message)"; [void]$problems.Add('Fast Startup is still off. You can turn it on again in Windows'' power settings.') } }
        if ($state.BitLockerPaused) { try { Resume-BitLockerAfterUndo } catch { Write-Log "Could not turn BitLocker back on: $($_.Exception.Message)" } }
    }

    foreach ($path in @($StatePath, $LegacyStatePath)) { if (Test-Path $path) { Remove-Item -LiteralPath $path -Force } }
    Set-Status $(if ($problems.Count) { 'hop couldn''t remove everything.' } else { 'hop changes removed.' }) 100
}
