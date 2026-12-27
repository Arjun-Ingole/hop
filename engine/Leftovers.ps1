# --- What earlier systems left behind ---------------------------------------
# Trying one system after another leaves things nothing else takes away: startup files on Windows' small EFI
# partition, entries in the startup menu, and the ISOs themselves. Nothing here goes without being shown first.

$DownloadsPath = Join-Path $StateDir 'downloads.json'   # the ISOs hop downloaded, so it never offers someone's own
$OldStartupDir = Join-Path $StateDir 'old-startup'       # copies of startup files hop cleared, in case their Linux turns up
$OldStartupDays = 30
$KeptPath = Join-Path $StateDir 'kept.json'             # installer partitions Undo emptied and left for a Linux's sake

$BiosBootType = '{21686148-6449-6e6f-744e-656564454649}'
$DynamicTypes = @('{5808c8aa-7e8f-42e0-85d2-e1e90434cfb3}', '{af9b60a0-1431-4f62-bc68-3311714a69ad}')
# What's never a Linux, by type alone: EFI, Microsoft reserved, Windows recovery and BIOS boot.
$NotLinuxTypes = @('{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}', '{e3c9e316-0b5c-4db8-817d-f92df00215ae}', '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}', $BiosBootType)
$MbrContainers = @(5, 15)                               # hold other partitions, which are listed on their own
$EspLoaderFloorMB = 2                                   # no system's own startup files, with hop's 1 MB to spare, take less

# Boot loaders only Linux puts there, by file name. rEFInd isn't one: people use it to start Windows too.
$EspLinuxFile = '^(shim|grub|systemd-boot|limine)[^\\]*\.efi$'
# Never offered, whatever is in them: Windows', the PC maker's, hop's own, and tools that start Windows as well.
$EspKeepFolders = @('Microsoft', 'Boot', 'hop', 'linuxhop', 'hop-shrink', 'refind', 'grub2win', 'ventoy', 'OC', 'CLOVER', 'tools',
    'Acer', 'ASUS', 'Dell', 'HP', 'Insyde', 'Intel', 'Lenovo', 'MSI', 'OEM', 'Samsung', 'Toshiba')
# Kernels and menus at the top of the partition, from a Linux that used it as /boot. That is what really fills it.
$EspKernelFile = '^(vmlinuz|initramfs|initrd)([-.].*)?$|^(amd|intel)-ucode\.img$|^limine\.(conf|cfg)(\.old)?$|^limine-(bios\.sys|splash\..+)$'

function Get-TreeBytes([string]$Path) {
    [int64](Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
}

# What on this EFI partition can only be a Linux's: Path below its root, Bytes, and Folder for one in \EFI.
function Get-EspLinuxItems([string]$Root) {
    foreach ($dir in @(Get-ChildItem -LiteralPath (Join-Path $Root 'EFI') -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($dir.Name -in $EspKeepFolders) { continue }
        $loaders = @(Get-ChildItem -LiteralPath $dir.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -eq '.efi' })
        # \EFI\Linux holds whole kernels as .efi files, under any name.
        if (@($loaders | Where-Object { $_.Name -match $EspLinuxFile }).Count -or ($dir.Name -eq 'Linux' -and $loaders.Count)) {
            [pscustomobject]@{ Path = "EFI\$($dir.Name)"; Bytes = Get-TreeBytes $dir.FullName; Folder = $dir.Name }
        }
    }
    foreach ($entry in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue)) {
        if (-not $entry.PSIsContainer) {
            if ($entry.Name -match $EspKernelFile) { [pscustomobject]@{ Path = $entry.Name; Bytes = [int64]$entry.Length; Folder = $null } }
            continue
        }
        $has = { param($relative) Test-Path -LiteralPath (Join-Path $entry.FullName $relative) }
        $linux = switch -Regex ($entry.Name) {
            '^loader$' { (& $has 'loader.conf') -or (& $has 'entries'); break }
            '^grub2?$' { (& $has 'grub.cfg') -or (& $has 'grubenv') -or (& $has 'x86_64-efi'); break }
            # systemd and Limine keep kernels in a folder named after the Linux's machine ID.
            '^[0-9a-f]{32}$' { @(Get-ChildItem -LiteralPath $entry.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(linux|vmlinuz|initrd|initramfs)' }).Count -gt 0; break }
            default { $false }
        }
        if ($linux) { [pscustomobject]@{ Path = $entry.Name; Bytes = Get-TreeBytes $entry.FullName; Folder = $null } }
    }
}

# True only for what Windows itself puts at the start of a partition: NTFS, exFAT, ReFS, BitLocker or FAT.
function Test-WindowsHead([byte[]]$Head) {
    if (-not $Head -or $Head.Length -lt 512) { return $false }
    [Text.Encoding]::ASCII.GetString($Head, 3, 8) -cin 'NTFS    ', 'EXFAT   ', '-FVE-FS-', "ReFS`0`0`0`0" -or (Test-FatHead $Head)
}

# A Linux kept in files on a Windows drive, as Wubi and Android-x86 do, has no partition to find.
function Test-LinuxInFiles([string]$Letter) {
    foreach ($place in 'ubuntu\disks', 'linuxmint\disks', 'AndroidOS', 'android-*') { if (Test-Path -Path "$($Letter):\$place") { return $true } }
    $false
}

# Which Linux this PC still has, on any disk. Any: there is one, or there could be. Certain: hop read the ID of every
# one, so startup files naming none of Uuids belong to none of them. What isn't plainly Windows' counts as a Linux hop
# can't identify, whatever its type says: an encrypted one has a type of its own, or no partition table at all.
function Get-LinuxPresence {
    $seen = @{ Any = $false; Certain = $true }
    $uuids = New-Object Collections.ArrayList
    $unknown = { param($why) $seen.Any = $true; $seen.Certain = $false; Write-Log "Taken as a Linux hop can't identify: $why" }
    $disks = @(Get-CachedDisks)
    # One hop put Linux on before, and that isn't plugged in now.
    if (@(Get-LinuxDisks | Where-Object { $_ -notin @($disks | ForEach-Object { $_.Guid }) }).Count) { & $unknown 'a disk that isn''t connected' }
    foreach ($disk in $disks) {
        if ($disk.IsOffline) { & $unknown "disk $($disk.Number), which is offline"; continue }
        $partitions = @(try {
                if ($null -ne $script:ReadCache -and $script:ReadCache.ContainsKey("Parts:$($disk.Number)")) { $script:ReadCache["Parts:$($disk.Number)"] }
                else {
                    $p = @(Get-Partition -DiskNumber $disk.Number)
                    if ($null -ne $script:ReadCache) { $script:ReadCache["Parts:$($disk.Number)"] = $p }
                    $p
                }
            } catch {
                if ("$($_.CategoryInfo.Category)" -ne 'ObjectNotFound') { & $unknown "disk $($disk.Number): $($_.Exception.Message)" }
            })
        if (-not $partitions.Count) {
            # A whole disk can be encrypted, or be one file system. An empty card reader has no size.
            if ("$($disk.PartitionStyle)" -in 'GPT', 'MBR' -or -not $disk.Size) { continue }
            $head = try { [Hop.DiskProbe]::ReadHead($disk.Number, 0) } catch { $null }
            if (-not $head -or -not ([Hop.DiskProbe]::IsBlank($head) -or (Test-WindowsHead $head))) { & $unknown "disk $($disk.Number), which has no partitions" }
            continue
        }
        foreach ($partition in $partitions) {
            if ($partition.IsBoot -or $partition.IsSystem -or $partition.GptType -in $NotLinuxTypes) { continue }
            if (-not $partition.GptType -and $null -ne $partition.MbrType -and [int]$partition.MbrType -in $MbrContainers) { continue }
            $head = try { Read-PartitionHead $partition } catch { $null }
            if ($partition.GptType -notin $LinuxPartitionTypes -and (Test-WindowsHead $head)) { continue }
            $seen.Any = $true
            if ([Hop.DiskProbe]::Identify($head) -eq 'swap') { continue }
            $uuid = [Hop.DiskProbe]::IdentifyUuid($head)
            if ($uuid) { [void]$uuids.Add($uuid) } else { & $unknown "partition $($partition.PartitionNumber) on disk $($disk.Number)" }
        }
    }
    foreach ($letter in @((Get-CachedVolumeIndex).All | Where-Object { $_.DriveLetter -and "$($_.DriveType)" -eq 'Fixed' } | ForEach-Object { $_.DriveLetter })) {
        if (Test-LinuxInFiles $letter) { & $unknown "files on drive $letter`:" }
    }
    [pscustomobject]@{ Any = $seen.Any; Certain = $seen.Certain; Uuids = @($uuids) }
}

# Whether this Windows started by its own entry, from this EFI partition, and will again. If a Linux's boot loader started
# it, that loader may be the only thing that can, even with its Linux long gone.
function Test-WindowsStartsItself([string]$EspGuid, [object[]]$Entries) {
    $current = try { Get-BootCurrent } catch { $null }
    if ($null -eq $current) { return $false }
    $own = @($Entries | Where-Object { $_.Number -eq [int]$current -and $_.PartitionGuid -eq $EspGuid -and $_.Path -like '\EFI\Microsoft\Boot\bootmgfw.efi' })
    $own.Count -eq 1 -and [int]$current -in @(try { Get-BootOrder } catch { })
}

function Get-BootOrder { [Hop.Firmware]::BootOrderNumbers() }

# Startup files and entries of systems that are gone, or nothing. With no Linux on any disk, everything that can only be
# Linux's is left over. With one, only a folder whose menu names a file system that isn't on this PC any more.
function Get-OldStartup {
    $windowsEsp = Get-WindowsEsp
    # Not a guess: only the one Windows itself says it starts from.
    if (-not $windowsEsp.IsSystem) { return }
    $esp = $windowsEsp.Guid
    $entries = @(Get-CachedBootEntries)
    if (-not (Test-WindowsStartsItself $esp $entries)) { return }
    $linux = Get-LinuxPresence
    $guids = @(Get-CachedAllPartitions | ForEach-Object { $_.Guid } | Where-Object { $_ })
    $onEsp = @($entries | Where-Object { $_.PartitionGuid -eq $esp -and $_.Path -match $LinuxLoaderPattern -and $_.Description -notmatch $EntryPattern })
    $found = Use-Esp {
        param($root)
        if (-not (Test-Path -LiteralPath (Join-Path $root 'EFI\Microsoft\Boot\bootmgfw.efi'))) { return }
        $items = @(Get-EspLinuxItems $root)
        if ($linux.Any) {
            $named = if ($linux.Certain) { Read-EspLoaderIds $root @($items | Where-Object Folder | ForEach-Object { $_.Folder }) } else { @{} }
            # One that names nothing could be any Linux's, such as Arch's own GRUB. @($null) counts as one, hence the filter.
            $items = @($items | Where-Object {
                    $ids = @(if ($_.Folder) { $named[$_.Folder] | Where-Object { $_ } })
                    $ids.Count -and -not @($ids | Where-Object { $_ -in $linux.Uuids }).Count
                })
        }
        [pscustomobject]@{
            Items = $items
            Missing = @($onEsp | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_.Path.TrimStart('\'))) } | ForEach-Object { $_.Number })
        }
    }
    if (-not $found) { return }
    $folders = @($found.Items | Where-Object Folder | ForEach-Object { $_.Folder })
    $old = @($entries | Where-Object {
            $_.PartitionGuid -and $_.Path -and $_.Path -notlike '\EFI\Microsoft\*' -and $_.Description -notmatch $EntryPattern -and $(
                if ($_.PartitionGuid -eq $esp) { $_.Number -in $found.Missing -or (Get-EspFolderName $_.Path) -in $folders }
                elseif ($_.PartitionGuid -in $guids) { $false }
                # hop's own, which some firmware renames, is hop's wherever it pointed. A Linux on a drive that isn't
                # plugged in looks just like one that's gone, so with any other Linux about, those stay.
                else { $_.Path -match '^\\EFI\\(hop|linuxhop)\\' -or (-not $linux.Any -and $_.Path -match $LinuxLoaderPattern) })
        })
    if (-not $found.Items.Count -and -not $old.Count) { return }
    $bytes = [int64]($found.Items | Measure-Object -Property Bytes -Sum).Sum
    [pscustomobject]@{
        MB = [int][math]::Ceiling($bytes / 1MB)
        Bytes = $bytes
        Paths = @($found.Items | ForEach-Object { $_.Path })
        Entries = $old
        Esp = $esp
        Items = @($found.Items | Sort-Object Bytes -Descending | ForEach-Object { "**\$($_.Path)**, $([int][math]::Ceiling($_.Bytes / 1MB)) MB, on Windows' EFI partition" }) +
            @($old | ForEach-Object { "**$($_.Description)** in the startup menu, which starts nothing now" })
        Selection = (@($found.Items | ForEach-Object { "$($_.Path)=$($_.Bytes)" }) + @($old | ForEach-Object { "$($_.Number)=$($_.PartitionGuid)$($_.Path)" }) | Sort-Object) -join '|'
    }
}

# The file system IDs named by any menu under here, which say whose startup files they were.
function Get-NamedIds([string]$Folder) {
    @(Get-ChildItem -LiteralPath $Folder -Recurse -Force -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cfg', '.conf' -and $_.Length -le 4MB } |
        ForEach-Object { [regex]::Matches((Read-BootConfig $_.FullName), '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}') } | ForEach-Object { $_.Value.ToLowerInvariant() } | Sort-Object -Unique)
}

# Only what was on the screen, and only while it's still exactly that. A copy comes first, because a Linux on a drive that
# isn't plugged in looks just like one that's gone.
function Remove-OldStartup([string]$Selection) {
    $old = Get-OldStartup
    if (-not $old) { throw 'There are no old startup files any more.' }
    if ($Selection -cne $old.Selection) { throw 'The startup files on this PC have changed, so nothing was removed. Go back and check the list again.' }
    [void](Suspend-BitLockerForSetup)
    Set-Status 'Clearing old startup files...'
    $left = New-Object Collections.ArrayList
    if ($old.Paths.Count) {
        $copy = Join-Path $OldStartupDir ((Get-Date).ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture))
        Use-Esp {
            param($root)
            Save-StartupCopy $root $copy $old
            foreach ($relative in $old.Paths) {
                try { Remove-Item -LiteralPath (Join-Path $root $relative) -Recurse -Force; Write-Log "Removed \$relative from the EFI partition." }
                catch { [void]$left.Add("\$relative"); Write-Log "Could not remove \$relative`: $($_.Exception.Message)" }
            }
        }
    }
    foreach ($entry in $old.Entries) {
        try { Remove-FirmwareEntry $entry.Number; Write-Log ('Removed startup entry Boot{0:X4} ({1}).' -f $entry.Number, $entry.Description) }
        catch { [void]$left.Add($entry.Description); Write-Log ('Could not remove startup entry Boot{0:X4}: {1}' -f $entry.Number, $_.Exception.Message) }
    }
    if ($left.Count) { throw "hop couldn't remove $($left -join ', '). The rest is gone. What's left does no harm." }
    Set-Status 'Old startup files removed.' 100
}

function Test-CopyRoom([int64]$Bytes) { ([IO.DriveInfo]$StateDir).AvailableFreeSpace -gt $Bytes + 1GB }

# Anything short of a whole copy stops it, with nothing removed yet.
function Save-StartupCopy([string]$Root, [string]$Copy, $Old) {
    if (-not (Test-CopyRoom $Old.Bytes)) { throw "Drive $env:SystemDrive doesn't have room for a copy of the old startup files, so nothing was removed. Free up 2 GB and try again." }
    try {
        foreach ($relative in $Old.Paths) {
            $to = Join-Path $Copy $relative
            New-Item -ItemType Directory -Path (Split-Path $to -Parent) -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $Root $relative) -Destination $to -Recurse -Force
        }
        if ((Get-TreeBytes $Copy) -ne [int64]$Old.Bytes) { throw 'The copy came out a different size.' }
        Write-StateFile (Join-Path $Copy 'hop-copy.json') (ConvertTo-Json -Depth 4 -InputObject ([pscustomobject]@{
                    Saved = (Get-Date).ToString('s'); Paths = @($Old.Paths); Ids = @(Get-NamedIds $Copy); Bytes = [int64]$Old.Bytes
                    # Only those that started one of these files. An entry for a missing partition can't be made again.
                    Entries = @($Old.Entries | Where-Object { $_.PartitionGuid -eq $Old.Esp } | ForEach-Object { [pscustomobject]@{ Description = $_.Description; Path = $_.Path } })
                }))
    } catch {
        Remove-Item -LiteralPath $Copy -Recurse -Force -ErrorAction SilentlyContinue
        throw "hop couldn't keep a copy of the old startup files, so nothing was removed. $($_.Exception.Message)"
    }
    Write-Log "Kept a copy in $Copy."
}

# The copies hop has, newest first. One past its time goes, and so does one that was never finished.
function Get-StartupCopies {
    foreach ($folder in @(Get-ChildItem -LiteralPath $OldStartupDir -Directory -Force -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
        $record = try { Get-Content -LiteralPath (Join-Path $folder.FullName 'hop-copy.json') -Raw | ConvertFrom-Json } catch { $null }
        $saved = [datetime]::MinValue
        $good = $record -and [datetime]::TryParse([string]$record.Saved, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$saved)
        # ConvertFrom-Json can hand the time back as a date already.
        if ($record -and $record.Saved -is [datetime]) { $saved = $record.Saved; $good = $true }
        if (-not $good -or $saved -lt (Get-Date).AddDays(-$OldStartupDays)) { Remove-Item -LiteralPath $folder.FullName -Recurse -Force -ErrorAction SilentlyContinue; continue }
        $record | Add-Member -NotePropertyName Folder -NotePropertyValue $folder.FullName -PassThru
    }
}

# A copy whose Linux is here after all: a file system it names is on this PC now.
function Get-StartupToRestore {
    $copies = @(Get-StartupCopies)
    if (-not $copies.Count) { return }
    $linux = Get-LinuxPresence
    foreach ($copy in $copies) {
        if (-not @($copy.Ids | Where-Object { $_ -and $_ -in $linux.Uuids }).Count) { continue }
        return [pscustomobject]@{
            MB = [int][math]::Ceiling([int64]$copy.Bytes / 1MB); Copy = $copy; Selection = [string]$copy.Folder
            Items = @($copy.Paths | ForEach-Object { "**\$_**, back on Windows' EFI partition" }) + @($copy.Entries | Where-Object { $_ } | ForEach-Object { "**$($_.Description)**, back in the startup menu" })
        }
    }
}

function Add-FirmwareEntry([string]$Description, [string]$Path) {
    $esp = Get-WindowsEsp
    $sector = (Get-Disk -Number $esp.DiskNumber).LogicalSectorSize
    [Hop.Firmware]::CreateBootEntry($Description, $esp.PartitionNumber, [int64]($esp.Offset / $sector), [int64]($esp.Size / $sector), $esp.Guid, $Path)
}

# Whatever is there now stays: a newer system may have put its own there since.
function Restore-OldStartup([string]$Selection) {
    $found = Get-StartupToRestore
    if (-not $found -or $found.Selection -cne $Selection) { throw 'That copy isn''t there any more.' }
    [void](Suspend-BitLockerForSetup)
    Set-Status 'Putting startup files back...'
    Use-Esp {
        param($root)
        if (([IO.DriveInfo]$root).AvailableFreeSpace -lt [int64]$found.Copy.Bytes + 1MB) { throw 'The EFI system partition doesn''t have room for these files now. Remove what filled it, and try again.' }
        foreach ($relative in @($found.Copy.Paths)) {
            $to = Join-Path $root $relative
            if (Test-Path -LiteralPath $to) { Write-Log "\$relative is there already, so it stays as it is."; continue }
            New-Item -ItemType Directory -Path (Split-Path $to -Parent) -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $found.Copy.Folder $relative) -Destination $to -Recurse -Force
            Write-Log "Put \$relative back on the EFI partition."
        }
    }
    $there = @(Get-BootEntries)
    foreach ($entry in @($found.Copy.Entries | Where-Object { $_ })) {
        if (@($there | Where-Object { $_.Path -eq $entry.Path }).Count) { continue }
        $number = Add-FirmwareEntry $entry.Description $entry.Path
        Write-Log ('Put {0} back in the startup menu, as Boot{1:X4}.' -f $entry.Description, $number)
    }
    Remove-Item -LiteralPath $found.Copy.Folder -Recurse -Force -ErrorAction SilentlyContinue
    Set-Status 'Startup files are back.' 100
}

# --- The EFI partition, before a download ---------------------------------------

# Everything at the top of it, with what it takes, largest first. Only on a small partition: a folder standing in for
# one, or a whole drive, would take for ever to add up.
function Test-SmallVolume([string]$Root) { try { ([IO.DriveInfo]$Root).TotalSize -le 4GB } catch { $false } }

function Get-EspTopSizes([string]$Root) {
    if (-not (Test-SmallVolume $Root)) { return }
    @(foreach ($entry in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin 'EFI', 'System Volume Information', '$RECYCLE.BIN' })) {
        [pscustomobject]@{ Name = $entry.Name; Bytes = $(if ($entry.PSIsContainer) { Get-TreeBytes $entry.FullName } else { [int64]$entry.Length }) }
    }) | Sort-Object Bytes -Descending
}

# A download can take an hour, and what fills or blocks this partition is just as true before it. Only the least any
# system needs, as the ISO isn't here to be measured yet: Assert-EspRoom does that once it is.
function Assert-EspReady($Distro, [string]$Target, [switch]$FullDisk) {
    $linuxMB = 0
    if (-not $FullDisk) {
        $windowsDisk = (Get-WindowsPartition).DiskNumber
        $linuxMB = Get-EspLinuxMB $Distro (-not $Target -or (Resolve-Target $Target).Disk.Number -eq $windowsDisk)
    }
    Use-Esp {
        param($root)
        Assert-EspWritable $root
        Assert-EspFree $root ([int64]($EspLoaderFloorMB + $linuxMB) * 1MB)
    }
}

# --- An EFI partition marked as something else -----------------------------------

function Test-FatHead([byte[]]$Head) {
    if (-not $Head -or $Head.Length -lt 512 -or $Head[510] -ne 0x55 -or $Head[511] -ne 0xAA) { return $false }
    [Text.Encoding]::ASCII.GetString($Head, 82, 5) -ceq 'FAT32' -or [Text.Encoding]::ASCII.GetString($Head, 54, 5) -cin 'FAT16', 'FAT12'
}

# Partition tools and Linux installers can change what kind of partition this says it is, for example with a flag called
# bios-grub (issue #36). The firmware doesn't mind, so Windows still starts, but Windows can't open it any more. It's the
# one this Windows really started from, by the firmware's own word, and it has to hold the file system it should.
function Find-MistypedEsp {
    $allParts = @(Get-CachedAllPartitions)
    if (@($allParts | Where-Object { $_.GptType -eq $EspType -and $_.IsSystem }).Count) { return }
    $current = try { Get-BootCurrent } catch { $null }
    if ($null -eq $current) { return }
    $entry = @(Get-CachedBootEntries | Where-Object { $_.Number -eq [int]$current -and $_.Path -like '\EFI\Microsoft\Boot\bootmgfw.efi' }) | Select-Object -First 1
    if (-not $entry -or -not $entry.PartitionGuid) { return }
    $match = @($allParts | Where-Object { $_.Guid -eq $entry.PartitionGuid })
    # A cloned disk has the same IDs, and then it can't be told which one it was.
    if ($match.Count -ne 1) { return }
    $partition = $match[0]
    if ($partition.GptType -notin $BiosBootType, $BasicDataType -or $partition.IsBoot -or [int64]$partition.Size -gt 4GB) { return }
    if (-not (Test-FatHead (Read-PartitionHead $partition))) { return }
    $partition
}

function Get-BootCurrent { [Hop.Firmware]::BootCurrent() }

# Changes only the mark. Nothing in the partition is written, and its place, size and ID stay.
function Repair-EspType {
    $partition = Find-MistypedEsp
    if (-not $partition) { throw 'Windows'' startup partition doesn''t need repairing any more.' }
    [void](Suspend-BitLockerForSetup)
    Write-Log "Marking partition $($partition.PartitionNumber) on disk $($partition.DiskNumber) as the EFI system partition again. It said $($partition.GptType)."
    Set-Partition -DiskNumber $partition.DiskNumber -PartitionNumber $partition.PartitionNumber -GptType $EspType
    $now = Get-PartitionAt $partition.DiskNumber ([int64]$partition.Offset)
    if ($now.GptType -ne $EspType) { throw 'Windows didn''t change the partition, and gave no reason. Nothing else was touched.' }
    # Windows can go on with what it knew until it starts again.
    try { Use-Esp { param($root) Assert-EspWritable $root } } catch { throw 'The partition is repaired. Restart Windows once so it notices, then open hop again.' }
    Set-Status 'Repaired.' 100
}

# --- ISOs hop downloaded -----------------------------------------------------------

function Read-Downloads {
    if (-not (Test-Path -LiteralPath $DownloadsPath)) { return }
    try { Get-Content -LiteralPath $DownloadsPath -Raw | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_ -is [string] -and $_ -like '*.iso' } }
    catch { Write-Log "Could not read what hop downloaded: $($_.Exception.Message)" }
}

function Set-Downloads([string[]]$Paths) {
    if (-not $Paths) { Remove-Item -LiteralPath $DownloadsPath -Force -ErrorAction SilentlyContinue; return }
    Write-StateFile $DownloadsPath (ConvertTo-Json -InputObject @($Paths))
}

# Before the download starts, so one that's cancelled is known too. A file already there and not on the list is
# someone's own, whatever its name, and never goes on it.
function Add-Download([string]$Path) {
    try {
        $known = @(Read-Downloads)
        if ($Path -in $known -or (Test-Path -LiteralPath $Path)) { return }
        Set-Downloads (@($known) + $Path)
    } catch { Write-Log "Could not note the download: $($_.Exception.Message)" }
}

# Finished and unfinished ones that are still there, or nothing.
function Get-OldDownloads {
    $files = @(foreach ($path in @(Read-Downloads)) {
        foreach ($file in $path, "$path.part") {
            $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
            if ($item -and -not $item.PSIsContainer) { [pscustomobject]@{ Path = $file; Bytes = [int64]$item.Length; Unfinished = $file -like '*.part' } }
        }
    })
    # One whose file has gone is forgotten, so the same name downloaded later in a browser isn't taken for hop's.
    $known = @(Read-Downloads)
    $here = @($known | Where-Object { $_ -in @($files | ForEach-Object { $_.Path -replace '\.part$' }) })
    if ($here.Count -ne $known.Count) { Set-Downloads $here }
    if (-not $files.Count) { return }
    [pscustomobject]@{
        GB = [math]::Round([double]($files | Measure-Object -Property Bytes -Sum).Sum / 1GB, 1)
        Paths = @($files | ForEach-Object { $_.Path })
        Items = @($files | ForEach-Object { "**$((Split-Path $_.Path -Leaf) -replace '\.part$')**, $('{0:N1}' -f ($_.Bytes / 1GB)) GB$(if ($_.Unfinished) { ', unfinished' }), in $(Split-Path $_.Path -Parent)" })
        Selection = @($files | ForEach-Object { "$($_.Path)=$($_.Bytes)" }) -join '|'
    }
}

function Remove-OldDownloads([string]$Selection) {
    $old = Get-OldDownloads
    if (-not $old) { return }
    if ($Selection -cne $old.Selection) { throw 'The downloads have changed, so nothing was deleted. Go back and check the list again.' }
    Set-Status 'Deleting old downloads...'
    $left = New-Object Collections.ArrayList
    foreach ($path in $old.Paths) {
        try {
            Remove-Item -LiteralPath $path -Force
            if ($path -like '*.part') { Remove-Item -LiteralPath "$path.chunks" -Force -ErrorAction SilentlyContinue }
            Write-Log "Deleted $path."
        }
        catch { [void]$left.Add((Split-Path $path -Leaf)); Write-Log "Could not delete $path`: $($_.Exception.Message)" }
    }
    Set-Downloads @(Read-Downloads | Where-Object { (Test-Path -LiteralPath $_) -or (Test-Path -LiteralPath "$_.part") })
    if ($left.Count) { throw "Windows wouldn't delete $($left -join ', '). Another app may have it open. Close that and try again." }
    Set-Status 'Old downloads deleted.' 100
}

# --- Installer partitions kept for a Linux ------------------------------------------

function Read-KeptPartitions {
    if (-not (Test-Path -LiteralPath $KeptPath)) { return }
    try { Get-Content -LiteralPath $KeptPath -Raw | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.Guid } }
    catch { Write-Log "Could not read which partitions hop kept: $($_.Exception.Message)" }
}

function Add-KeptPartition($Partition) {
    try {
        $record = [pscustomobject]@{ DiskGuid = Get-DiskGuidOf $Partition.DiskNumber; Guid = $Partition.Guid; Size = [int64]$Partition.Size }
        Write-StateFile $KeptPath (ConvertTo-Json -InputObject @(@(Read-KeptPartitions | Where-Object { $_.Guid -ne $record.Guid }) + $record))
    } catch { Write-Log "Could not note the partition hop kept: $($_.Exception.Message)" }
}

# Undo left these only because removing them would renumber a Linux after them. Once that Linux goes, so can they,
# unless someone has put something in them: they were told both systems can use them.
function Get-KeptPartitions([int]$Disk, $Partitions) {
    $records = @(Read-KeptPartitions)
    if (-not $records.Count) { return }
    $guid = Get-DiskGuidOf $Disk
    foreach ($partition in @($Partitions)) {
        $record = $records | Where-Object { $_.Guid -eq $partition.Guid -and $_.DiskGuid -eq $guid -and [int64]$_.Size -eq [int64]$partition.Size }
        if (-not $record -or $partition.IsSystem -or $partition.IsBoot) { continue }
        if ((Get-VolumeOf $partition).FileSystemLabel -eq $SharedLabel -and (Test-EmptyPartition $partition)) { $partition }
    }
}
