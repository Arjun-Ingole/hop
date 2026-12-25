# --- Another Linux on this PC (for example Pond) ---------------------------

$LinuxPartitionTypes = @(
    '{0fc63daf-8483-4772-8e79-3d69d8477de4}'   # Linux file system
    '{4f68bce3-e8cd-4db1-96e7-fbcaf984b709}'   # Linux root (x86-64)
    '{933ac7e1-2eb4-4f13-b844-0e14e2aef915}'   # Linux /home
    '{3b8f8425-20e0-4f3b-907f-1a25a76f98e8}'   # Linux /srv
    '{bc13c2ff-59e6-4262-a352-b275fd6f7172}'   # Linux /boot (XBOOTLDR)
    '{0657fd6d-a4ab-43c4-84e5-0933c84b4f4f}'   # Linux swap
    '{e6d6d379-f507-44c2-a23c-238f2a3df928}'   # Linux LVM
    '{a19d880f-05fc-4d3b-a006-743f0f84911e}'   # Linux RAID
)

$LinuxLoaderPattern = '(shim|grub|systemd-boot|refind|limine)[^\\]*\.efi$'

# The partitions a Linux on these disks might start from, including an EFI partition on another
# disk. Whichever else is named, the Windows disk counts, since Linux Mint starts from there.
function Get-DiskGuids([object[]]$Disks) {
    foreach ($disk in @(@($Disks) + (Get-WindowsPartition).DiskNumber | Where-Object { $null -ne $_ } | Sort-Object -Unique)) {
        Get-Partition -DiskNumber $disk -ErrorAction SilentlyContinue | ForEach-Object { $_.Guid }
    }
    try { (Get-WindowsEsp).Guid } catch { }
}

# Startup entries for a Linux boot loader on these disks, other than hop's own. Some firmware, Acer's among it, adds
# an entry by itself for the fallback loader on any FAT32 partition it finds, such as "Linpus lite" for
# \EFI\Boot\grubx64.efi on HOPINSTALL (issue #21). That's the ISO's own loader, which hop put there, not Linux's.
function Get-LinuxLoaders([object[]]$Disks) {
    $onDisk = @(Get-DiskGuids $Disks)
    $hops = @(Get-HopInstallerGuids)
    $entries = @(try { Get-BootEntries } catch { Write-Log "Could not read startup entries: $($_.Exception.Message)" })
    @($entries | Where-Object {
            $_.PartitionGuid -and $onDisk -contains $_.PartitionGuid -and $_.Path -and
            $_.Path -notlike '\EFI\Microsoft\*' -and $_.Description -notmatch $EntryPattern -and
            $_.Path -match $LinuxLoaderPattern -and
            -not ($hops -contains $_.PartitionGuid -and $_.Path -like '\EFI\Boot\*')
        })
}

# hop's installer partitions, which hold the ISO's own \EFI\Boot.
function Get-HopInstallerGuids {
    @(try { Get-HopPartitions | Where-Object { $_.Label -in ($InstallerLabels + $LiveLabel) } | ForEach-Object { $_.Partition.Guid } | Where-Object { $_ } } catch { Write-Log "Could not list hop's partitions: $($_.Exception.Message)" })
}

# Whether any Linux partition stays on any disk once these go. Only then can a boot loader on one of hop's be worth keeping.
function Test-LinuxStays($Removing) {
    $going = @($Removing | Where-Object { $_ } | ForEach-Object { "$($_.DiskNumber):$([int64]$_.Offset)" })
    foreach ($disk in @(Get-Disk -ErrorAction SilentlyContinue)) {
        $linux = @(Get-LinuxPartitions @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue)) | Where-Object { "$($_.DiskNumber):$([int64]$_.Offset)" -notin $going }
        if (@($linux).Count) { return $true }
    }
    $false
}

function Get-LinuxPartitions($Partitions) {
    $linux = @($Partitions | Where-Object { $_.GptType -in $LinuxPartitionTypes })
    # Installers that run on Windows (Pond's does) may leave the generic "basic data" type on
    # their partitions, so also look at what is actually on those with no drive letter.
    $linux += @($Partitions | Where-Object {
            $_.GptType -eq $BasicDataType -and (-not $_.DriveLetter -or $_.DriveLetter -eq [char]0) -and $linux.Guid -notcontains $_.Guid -and
            (Test-LinuxSignature $_)
        })
    $linux
}

# Another Linux on the Windows disk, or on a disk where hop put it.
function Get-OtherSystem {
    $windowsDisk = (Get-WindowsPartition).DiskNumber
    $known = @(Get-LinuxDisks)
    $disks = @($windowsDisk) + @(Get-Disk | Where-Object { $_.Number -ne $windowsDisk -and $known -contains $_.Guid } | ForEach-Object { $_.Number })
    foreach ($disk in $disks) {
        $found = Find-OtherSystem $disk
        if ($found) { return $found }
    }
}

# Whether a Linux hop isn't removing could be somewhere else, on another disk or one that's unplugged.
function Test-LinuxElsewhere([int]$Disk) {
    $guid = (Get-Disk -Number $Disk).Guid
    if (@(Get-LinuxDisks | Where-Object { $_ -ne $guid }).Count) { return $true }
    foreach ($other in @(Get-Disk | Where-Object Number -ne $Disk)) {
        if (@(Get-LinuxPartitions @(Get-Partition -DiskNumber $other.Number -ErrorAction SilentlyContinue)).Count) { return $true }
    }
    $false
}

function Get-FileSystemUuid($Partition) {
    try { [Hop.DiskProbe]::ReadUuid($Partition.DiskNumber, [int64]$Partition.Offset) } catch { $null }
}

# The folder directly under \EFI\ that a startup entry starts from, or nothing. Rejects anything that could
# leave \EFI\ (such as ..), and accepts paths with or without a leading backslash.
function Get-EspFolderName([string]$Path) {
    if (-not $Path) { return }
    $parts = $Path.TrimStart('\') -split '\\'
    if ($parts.Count -lt 3 -or $parts[0] -ne 'EFI') { return }
    $folder = $parts[1]
    if (-not $folder -or $folder -match '^\.\.?$' -or $folder -match '[\\/:*?"<>|]') { return }
    $folder
}

# The IDs each loader folder's small grub.cfg names: that's how GRUB finds the Linux it belongs to.
function Read-EspLoaderIds([string]$Root, [string[]]$Folders) {
    $ids = @{}
    foreach ($folder in $Folders) {
        $config = Join-Path $Root "EFI\$folder\grub.cfg"
        if (Test-Path -LiteralPath $config) {
            $ids[$folder] = @([regex]::Matches((Read-BootConfig $config), '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}') | ForEach-Object { $_.Value })
        }
    }
    $ids
}

# Which of these folders on Windows' EFI partition belong to the Linux on $Linux. Any of them can, if
# there's no other Linux for them to belong to. Otherwise only one that names it does. Linux Mint on
# a second disk keeps its loader there too, so one that can't be tied to this system isn't its to take.
function Get-OwnedEspFolders([string[]]$Folders, $Linux, [int]$Disk) {
    if (-not $Folders) { return }
    if (-not (Test-LinuxElsewhere $Disk)) { return $Folders }
    $mine = @($Linux | ForEach-Object { Get-FileSystemUuid $_ } | Where-Object { $_ })
    $ids = try { Use-Esp { param($root) Read-EspLoaderIds $root $Folders } } catch { Write-Log "Could not read the EFI system partition: $($_.Exception.Message)"; @{} }
    foreach ($folder in $Folders) {
        if (@($ids[$folder] | Where-Object { $_ -in $mine }).Count) { $folder }
    }
}

# Linux partitions on a disk, the startup entries tied to them, and a separate EFI partition if that
# Linux made its own. Windows' EFI partition is never included. Kept names the startup entries there
# that can't be tied to this Linux, which stay.
function Find-OtherSystem([int]$Disk) {
    $partitions = @(Get-Partition -DiskNumber $Disk -ErrorAction SilentlyContinue)
    $state = Read-State
    $casper = if ($state) { @(Get-CasperPartition $state $partitions | ForEach-Object { $_.Guid }) } else { @() }
    $linux = @(Get-LinuxPartitions $partitions | Where-Object { $_.Guid -notin $casper })
    if (-not $linux.Count) { return $null }
    $removing = @($linux | ForEach-Object { $_.Guid })

    $entries = @(try { Get-BootEntries } catch { Write-Log "Could not read startup entries: $($_.Exception.Message)" })
    $microsoft = @($entries | Where-Object { $_.Path -like '\EFI\Microsoft\*' } | ForEach-Object { $_.PartitionGuid })
    $windowsEsp = try { (Get-WindowsEsp).Guid } catch { $null }
    $own = @($partitions | Where-Object { $_.GptType -eq $EspType -and $_.Guid -ne $windowsEsp -and $_.Guid -notin $microsoft } | ForEach-Object { $_.Guid })
    # The one hop made for this Linux, by its name: it goes too, even if the firmware has lost the entry that starts it.
    # An empty one belongs to a setup of hop's that isn't finished.
    $made = @($partitions | Where-Object { $own -contains $_.Guid -and (Get-VolumeOf $_).FileSystemLabel -eq $BootLabel -and -not (Test-EmptyPartition $_) } | ForEach-Object { $_.Guid })
    $others = @($entries | Where-Object { $_.PartitionGuid -and $_.Path -and $_.Path -notlike '\EFI\Microsoft\*' -and $_.Description -notmatch $EntryPattern })

    $shared = @($others | Where-Object { $_.PartitionGuid -eq $windowsEsp -and $_.Path -match $LinuxLoaderPattern })
    $owned = @(Get-OwnedEspFolders @($shared | ForEach-Object { Get-EspFolderName $_.Path } | Where-Object { $_ } | Sort-Object -Unique) $linux $Disk)
    $boot = @($others | Where-Object {
            $removing -contains $_.PartitionGuid -or $made -contains $_.PartitionGuid -or ($own -contains $_.PartitionGuid -and $_.Path -match $LinuxLoaderPattern) -or
            ($_.PartitionGuid -eq $windowsEsp -and $_.Path -match $LinuxLoaderPattern -and $owned -contains (Get-EspFolderName $_.Path))
        })
    $kept = @($shared | Where-Object { $owned -notcontains (Get-EspFolderName $_.Path) } | ForEach-Object { $_.Description } | Select-Object -Unique)

    # Only when Windows' own EFI partition is known for certain, so it can never be picked.
    $esps = if (-not $microsoft.Count) { @() } else {
        @($partitions | Where-Object { $own -contains $_.Guid -and ($made -contains $_.Guid -or ($boot | Where-Object PartitionGuid -eq $_.Guid)) })
    }

    $name = ($boot | Select-Object -First 1).Description
    if (-not $name) { $name = 'the other Linux' }
    $emptied = @(Get-KeptPartitions $Disk $partitions)
    $all = @($linux) + @($esps) + $emptied
    [pscustomobject]@{
        Name       = $name
        SizeGB     = [int][math]::Round((($all | Measure-Object -Property Size -Sum).Sum) / 1GB)
        Partitions = $all
        Entries    = $boot
        Kept       = $kept
        WindowsEsp = $windowsEsp
        OnWindowsDisk = $Disk -eq (Get-WindowsPartition).DiskNumber
        DiskGuid   = (Get-Disk -Number $Disk).Guid
        PartitionList = @($all | ForEach-Object { "Partition $($_.PartitionNumber), $([math]::Round($_.Size / 1GB, 1)) GB, $(if ($_.GptType -eq $EspType) { 'its startup files' } elseif ($_.Guid -in @($emptied | ForEach-Object { $_.Guid })) { 'the empty one hop left for it' } else { 'Linux' })" })
        Selection  = Get-OtherSelection $all
    }
}

# What was on the screen when someone agreed to it, so anything different isn't what they agreed to.
function Get-OtherSelection($Partitions) {
    (@($Partitions | ForEach-Object { "$($_.Guid)=$([int64]$_.Size)" }) | Sort-Object) -join ','
}

# True only when the partition's own first bytes say it holds a Linux file system. Being
# unreadable to Windows isn't enough: a locked BitLocker drive is unreadable too.
function Test-LinuxSignature($Partition) {
    if ($Partition.IsSystem -or $Partition.IsBoot) { return $false }
    $found = try { [Hop.DiskProbe]::ReadSignature($Partition.DiskNumber, [int64]$Partition.Offset) } catch {
        Write-Log "Could not read partition $($Partition.PartitionNumber): $($_.Exception.Message)"
        $null
    }
    $found -in $LinuxSignatures
}

function Invoke-Diskpart([string[]]$Commands) {
    $ErrorActionPreference = 'Continue'
    $Commands | & (Get-SystemTool 'diskpart.exe') 2>&1 | Out-String
}

# Only on the disk it was found on: a cloned disk can have the same GUIDs.
function Remove-PartitionByGuid([string]$Guid, [int]$DiskNumber) {
    $partition = Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue | Where-Object Guid -eq $Guid | Select-Object -First 1
    if (-not $partition) { return }
    if ($partition.IsSystem -or $partition.IsBoot) { throw "Refusing to remove partition $($partition.PartitionNumber): Windows needs it to start." }
    try {
        Remove-Partition -DiskNumber $partition.DiskNumber -PartitionNumber $partition.PartitionNumber -Confirm:$false
        return
    } catch { }
    # Windows protects EFI partitions; diskpart can still delete one that isn't Windows' own.
    # On its input, because a script in the temp folder could be changed by anything this user runs.
    # diskpart numbers partitions its own way. Its details have to show where this one starts, or it isn't this one.
    $detail = Invoke-Diskpart @("select disk $($partition.DiskNumber)", "select partition $($partition.PartitionNumber)", 'detail partition', 'exit')
    if ($detail -notmatch "(?<![0-9])$([int64]$partition.Offset)(?![0-9])") {
        throw "hop couldn't check which partition diskpart would delete, so it deleted nothing. Delete partition $($partition.PartitionNumber) in Disk Management if you're sure it isn't needed."
    }
    $output = Invoke-Diskpart @("select disk $($partition.DiskNumber)", "select partition $($partition.PartitionNumber)", 'delete partition override', 'exit')
    # This way diskpart doesn't report failure in its exit code, so what counts is whether it's gone. Windows can take a moment to notice.
    for ($i = 0; $i -lt 5; $i++) {
        if (-not (Get-Partition -DiskNumber $partition.DiskNumber -ErrorAction SilentlyContinue | Where-Object Guid -eq $Guid)) { return }
        Start-Sleep -Seconds 1
    }
    throw "Could not delete partition $($partition.PartitionNumber): $output"
}

function Remove-OtherSystem([string]$Selection) {
    $other = Get-OtherSystem
    if (-not $other) { throw 'There is no other Linux on this drive.' }
    if ($Selection -cne $other.Selection) { throw 'The Linux partitions on this drive have changed, so nothing was removed. Go back and check the list again.' }
    # Its startup entries go too, and a change there can make BitLocker ask for the recovery key.
    [void](Suspend-BitLockerForSetup)
    Set-Status "Removing $($other.Name)..."
    foreach ($name in @($other.Kept)) { if ($name) { Write-Log "Kept the startup entry for $name, which hop can't tie to this Linux." } }

    # Partitions first: if one can't go, trying again still finds it all, and the startup entry still works.
    foreach ($partition in $other.Partitions) {
        Set-Status "Removing $($other.Name) ($([math]::Round($partition.Size / 1GB)) GB partition)..."
        Remove-PartitionByGuid $partition.Guid $partition.DiskNumber
    }

    foreach ($entry in $other.Entries) {
        [Hop.Firmware]::DeleteBootEntry($entry.Number)
        Write-Log ('Removed startup entry Boot{0:X4} ({1}).' -f $entry.Number, $entry.Description)
    }

    # Its boot loader files on Windows' EFI partition, e.g. \EFI\pond.
    $keep = @('Microsoft', 'Boot') + @($EspFolders + $ShrinkFolder | ForEach-Object { Split-Path $_ -Leaf })
    $folders = @($other.Entries | Where-Object { $_.PartitionGuid -eq $other.WindowsEsp } |
        ForEach-Object { Get-EspFolderName $_.Path } | Where-Object { $_ -and $_ -notin $keep } | Sort-Object -Unique)
    if ($folders.Count) {
        Use-Esp {
            param($root)
            foreach ($folder in $folders) {
                $path = Join-Path $root "EFI\$folder"
                if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force; Write-Log "Removed \EFI\$folder." }
            }
        }
    }
    if (-not $other.OnWindowsDisk) { Set-LinuxDisks (@(Get-LinuxDisks) | Where-Object { $_ -ne $other.DiskGuid }) }
    Set-Status "$($other.Name) removed." 100
}

# Gives the free space right after a drive, C: unless told otherwise, to that drive.
function Expand-Windows([string]$Target) {
    $c = (Resolve-Target $Target).Partition
    $letter = Get-LetterOf $c
    # Through the same limit as every other question: on a big drive Windows can take very long to answer.
    $max = (Get-SupportedSize $c).SizeMax
    if ($max -le $c.Size + 1MB) { throw "The free space isn't next to drive $letter`:, so Windows can't use it directly." }
    Set-Status "Giving the space to drive $letter`:..."
    Resize-Partition -DiskNumber $c.DiskNumber -PartitionNumber $c.PartitionNumber -Size $max
    # What Make room set aside there is the drive's again.
    $aside = Read-RoomAside
    if ($aside -and (Get-AsideDiskNumber $aside) -eq [int]$c.DiskNumber -and [int64]$aside.Offset -eq [int64]$c.Offset) { Remove-RoomAside }
    Set-Status 'Done.' 100
}
