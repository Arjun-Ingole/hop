# --- Disk ----------------------------------------------------------------

function Get-WindowsPartition {
    if ($null -ne $script:ReadCache -and $script:ReadCache.ContainsKey('WinPart')) { return $script:ReadCache['WinPart'] }
    $part = try { Get-Partition -DriveLetter $env:SystemDrive.TrimEnd(':') } catch {
        if ("$($_.CategoryInfo.Category)" -ne 'ObjectNotFound') { throw }
        Write-Log "Windows doesn't list a partition for $env:SystemDrive`: $($_.Exception.Message)"
        throw (Get-NoWindowsPartitionReason)
    }
    if ($null -ne $script:ReadCache) { $script:ReadCache['WinPart'] = $part }
    $part
}

# Windows runs from somewhere its own disk tools don't list, so hop can't tell where anything is, and mustn't guess (issue #37).
function Get-NoWindowsPartitionReason {
    $dynamic = @(try { Get-Partition -ErrorAction SilentlyContinue | Where-Object { $_.GptType -in $DynamicTypes -or [string]$_.MbrType -eq '66' } } catch { }).Count
    if ($dynamic) { return "Drive $env:SystemDrive is on a dynamic disk, which Linux installers can't share. hop needs a basic disk. Nothing has been changed." }
    "Windows can't say which disk drive $env:SystemDrive is on. That happens when it's on a RAID array, a virtual or network disk, or one that storage software looks after. hop can't change a disk like that safely, so nothing has been changed."
}

# Unallocated space directly after a partition, C: unless told otherwise, for example where another Linux used to be.
function Get-TailFree($Partition, $Partitions = $null, $Disk = $null) {
    $c = if ($Partition) { $Partition } else { Get-WindowsPartition }
    $end = $c.Offset + $c.Size
    $onDisk = if ($null -ne $Partitions) { $Partitions } else { Get-CachedPartitions $c.DiskNumber }
    $next = $onDisk | Where-Object Offset -gt $c.Offset | Sort-Object Offset | Select-Object -First 1
    $limit = if ($next) { $next.Offset } else { $(if ($Disk) { $Disk.Size } else { (Get-CachedDisk $c.DiskNumber).Size }) - 2MB }   # GPT keeps a backup at the end
    [math]::Max([int64]0, [int64]($limit - $end))
}

# What a volume can give up: as far as Windows can shrink it, while it keeps its reserve free. That's free
# space left inside it, so a file stuck near the end doesn't cost the reserve as well. Windows' limit moves
# as files are written, so this doesn't plan right up to it.
function Get-ShrinkableBytes($Partition, $Supported, [int64]$Reserve) {
    $room = [int64]($Partition.Size - $Supported.SizeMin)
    $volume = Get-VolumeOf $Partition
    $spare = if ($volume -and $volume.Size) { [math]::Min([int64]($room - $ShrinkMargin), [int64]($volume.SizeRemaining - $Reserve)) } else { [int64]($room - $Reserve) }
    [math]::Max([int64]0, [int64]$spare)
}

# -WaitSeconds and -Join are Get-SupportedSize's, for a caller that only reads.
function Get-SpaceInfo([string]$Target, [double]$WaitSeconds = $SizeQueryLimitSeconds, [switch]$Join) {
    $place = Resolve-Target $Target
    $c = $place.Partition
    if ($place.Kind -eq 'gap') {
        return [pscustomobject]@{
            Partition = $c; MinSize = [int64]0; TailFree = [int64]$place.Gap.Size; Reserve = [int64]0
            UsableGB = [int][math]::Floor($place.Gap.Size / 1GB); Kind = 'gap'; Name = 'that free space'; Letter = ''
        }
    }
    $supported = try { Get-SupportedSize $c $WaitSeconds -Join:$Join } catch {
        # 42008: Windows won't say how far a drive shrinks while it's marked for a disk check. It can't shrink it
        # either, so nothing more can come from it until then, but free space after it still can.
        if ("$($_.Exception.Data['ErrorId'])" -notlike 'StorageWMI 42008*') { throw }
        Write-Log "Windows won't shrink drive $(Get-LetterOf $c): until it has checked it."
        [pscustomobject]@{ SizeMin = [int64]$c.Size; SizeMax = [int64]$c.Size }
    }
    $tail = Get-TailFree $c
    $reserve = if ($place.IsWindows) { $WindowsReserve } else { $DataReserve }
    $letter = Get-LetterOf $c
    [pscustomobject]@{
        Partition = $c
        MinSize   = [int64]$supported.SizeMin
        TailFree  = $tail
        Reserve   = [int64]$reserve
        # GB Linux can get: free space after the drive, plus what it can give up while keeping its reserve.
        UsableGB  = [int][math]::Floor(($tail + (Get-ShrinkableBytes $c $supported $reserve)) / 1GB)
        Kind      = 'volume'
        Name      = "$letter`:"
        Letter    = $letter
    }
}

# GB that a drive could spare but Windows can't release. Files it can't move, such as the paging
# file, stop a shrink wherever they sit, so a drive with plenty free can still give up very little.
function Get-StuckGB([int64]$FreeBytes, $Space, [int64]$Reserve = $WindowsReserve) {
    $spareGB = [math]::Floor(($FreeBytes - $Reserve) / 1GB)
    $shrinkGB = $Space.UsableGB - [math]::Floor($Space.TailFree / 1GB)
    [int][math]::Max(0, $spareGB - [math]::Max(0, $shrinkGB))
}

$ShrinkAdvice = "open hop again and click Make room, which tries to clear what's in the way."

# $LiveGB is the second partition, straight after the installer, for a system whose live image FAT32 can't hold.
function Get-Plan([int]$LinuxGB, [int]$InstallerGB, [string]$Target, [int]$LiveGB = 0) {
    $space = Get-SpaceInfo $Target
    $drive = if ($space.Name) { $space.Name } else { 'C:' }
    $maxLinux = $space.UsableGB - $InstallerGB - $LiveGB
    # Replacing Windows only needs the installer: Linux gets the disk once it's been erased.
    if ($LinuxGB -eq 0 -and $maxLinux -lt 0) {
        if ($space.Kind -eq 'gap') { throw "That free space is too small for the installer. It needs $(-$maxLinux) GB more. Choose another drive." }
        throw "Windows can't release enough space from $drive for the installer. It needs $(-$maxLinux) GB more. If $drive is nearly full, delete some files. If it has plenty free, $ShrinkAdvice"
    }
    if ($LinuxGB -gt $maxLinux) {
        if ($space.Kind -eq 'gap') { throw "That free space is too small for $LinuxGB GB of Linux and its installer. Lower the Linux size to $maxLinux GB or less, or choose another drive." }
        if ($maxLinux -lt $MinLinuxGB) { throw "Windows can't release enough space from $drive. It needs $($MinLinuxGB - $maxLinux) GB more. If $drive is nearly full, delete some files. If it has plenty free, $ShrinkAdvice" }
        throw "Windows can't release enough space from $drive for $LinuxGB GB. Lower the Linux size to $maxLinux GB or less and click Install again."
    }
    # Linux goes last and the installer straight before it, at the end of the drive and the free
    # space after it. So the installer's space, and anything left over, stays next to the drive,
    # which is the only place Windows can use it once Linux is installed. The drive only shrinks
    # when the free space isn't enough.
    $c = $space.Partition
    $windowsEnd = [int64]($c.Offset + $c.Size)
    $regionEnd = [int64]([math]::Floor(($windowsEnd + $space.TailFree) / 1MB) * 1MB)
    $linuxStart = [int64]($regionEnd - [int64]$LinuxGB * 1GB)
    $installerOffset = [int64]($linuxStart - [int64]($InstallerGB + $LiveGB) * 1GB)
    $shrink = $installerOffset -lt $windowsEnd
    [pscustomobject]@{
        DiskNumber      = $c.DiskNumber
        PartitionNumber = $c.PartitionNumber
        Shrink          = $shrink
        NewWindowsSize  = if ($shrink) { [int64]($installerOffset - $c.Offset) } else { [int64]$c.Size }
        FreeStart       = $linuxStart
        LinuxGB         = $LinuxGB
        InstallerOffset = $installerOffset
        InstallerSize   = [int64]$InstallerGB * 1GB
        LiveOffset      = [int64]($installerOffset + [int64]$InstallerGB * 1GB)
        LiveSize        = [int64]$LiveGB * 1GB
        TargetOffset    = [int64]$c.Offset
        TargetSize      = [int64]$c.Size
        Kind            = if ($space.Kind) { $space.Kind } else { 'volume' }
        Letter          = $space.Letter
    }
}

# The installer partition needs a letter while the EFI partition or the live partition has another. Running out
# is found here, before the disk changes, and not after the copy.
function Get-FreeDriveLetters {
    $taken = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name[0] })
    @([char[]](68..90) | Where-Object { $_ -notin $taken })
}

function Assert-DriveLetters([int]$Needed) {
    if (@(Get-FreeDriveLetters).Count -lt $Needed) {
        throw "hop needs $Needed free drive letters for a few minutes, and Windows has fewer left. Remove a network drive or USB drive and try again."
    }
}

function Get-DriveLetter($Partition) {
    for ($i = 0; $i -lt 100; $i++) {
        $letter = (Get-Partition -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber).DriveLetter
        if ($letter -and $letter -ne [char]0) { return [string]$letter }
        # Asking while Windows is already on it fails harmlessly.
        if ($i % 10 -eq 0) { try { Add-PartitionAccessPath -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber -AssignDriveLetter } catch { } }
        Start-Sleep -Milliseconds 100
    }
    throw 'Windows did not give the installer partition a drive letter. If every letter is in use, remove a network drive or USB drive and try again.'
}

# Partition numbers can shift once a partition is removed, and acting on a stale one could
# delete Windows' recovery partition. So each is looked up again by where it starts.
# Each partition's number in the GPT, by where it starts, read from the disk itself. Linux and GRUB name partitions
# by these, as nvme0n1p6 and (hd0,gpt6), and Windows closes the gap when it removes one, so every later one moves down.
function Get-GptNumbers([int]$Disk) {
    $sector = [int64](Get-Disk -Number $Disk).LogicalSectorSize
    $header = [Hop.DiskProbe]::ReadHead($Disk, $sector)
    if ([Text.Encoding]::ASCII.GetString($header, 0, 8) -cne 'EFI PART') { throw 'There is no GPT on this disk.' }
    $first = [BitConverter]::ToInt64($header, 72)
    $count = [BitConverter]::ToUInt32($header, 80)
    $size = [BitConverter]::ToUInt32($header, 84)
    $table = [Hop.DiskProbe]::ReadHead($Disk, $first * $sector)
    $numbers = @{}
    for ($i = 0; $i -lt $count -and ($i + 1) * $size -le $table.Length; $i++) {
        $used = $false
        for ($b = 0; $b -lt 16; $b++) { if ($table[$i * $size + $b]) { $used = $true; break } }
        if ($used) { $numbers[[int64]([BitConverter]::ToInt64($table, $i * $size + 32) * $sector)] = $i + 1 }
    }
    $numbers
}

# Whether taking these away would change the number of a Linux partition that stays in a way that stops it starting:
# Windows closes up the gap. Only what names a partition by number minds, so Linux's boot files say. Not being able
# to read the GPT or those files counts as yes.
function Test-RemovalRenumbersLinux($ToRemove, [int]$Disk) {
    if (-not @($ToRemove).Count) { return $false }
    # With no Linux staying, there's nothing to renumber, whatever the GPT says.
    $going = @($ToRemove | ForEach-Object { [int64]$_.Offset })
    $linux = @(Get-LinuxPartitions @(Get-Partition -DiskNumber $Disk -ErrorAction SilentlyContinue) | Where-Object { [int64]$_.Offset -notin $going })
    if (-not $linux.Count) { return $false }
    $numbers = try { Get-GptNumbers $Disk } catch { Write-Log "Could not read the GPT: $($_.Exception.Message)"; return $true }
    $lowest = @($ToRemove | ForEach-Object { $numbers[[int64]$_.Offset] } | Where-Object { $_ } | Sort-Object)[0]
    if (-not $lowest) { return $true }
    $shifting = @($linux | ForEach-Object { $numbers[[int64]$_.Offset] } | Where-Object { $_ -gt $lowest })
    if (-not $shifting.Count) { return $false }
    $named = Get-LinuxBootNumbers
    if (-not $named) { Write-Log "Linux's partition $($shifting -join ', ') would be renumbered, and hop can't see whether that matters."; return $true }
    $hit = @($named.Numbers | Where-Object { $_ -in $shifting })
    if ($hit.Count) { Write-Log "Linux's boot files name partition $($hit -join ', ') by number, which removing this would change."; return $true }
    Write-Log "Linux's partition $($shifting -join ', ') will be renumbered, which is fine: its boot files find it by ID."
    $false
}

# A partition kept for Linux's sake, emptied and named so hop never takes it for its own again. Says its letter, if it has one.
function Clear-KeptPartition($Partition) {
    $format = if ((Get-VolumeOf $Partition).FileSystemType -eq 'exFAT') { 'exFAT' } else { 'FAT32' }
    # Windows won't format one marked as an EFI partition, which NixOS's LINUXBOOT is.
    if ($Partition.GptType -eq $EspType) { Set-Partition -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber -GptType $BasicDataType }
    Format-NewPartition $Partition $format $SharedLabel
    try { Get-DriveLetter $Partition } catch { $null }
}

function Get-PartitionAt([int]$DiskNumber, [int64]$Offset) {
    Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue | Where-Object { [int64]$_.Offset -eq $Offset } | Select-Object -First 1
}

function Remove-PartitionAt([int]$DiskNumber, [int64]$Offset) {
    $partition = Get-PartitionAt $DiskNumber $Offset
    if (-not $partition) { return }
    if ($partition.IsSystem -or $partition.IsBoot) { throw "Refusing to remove partition $($partition.PartitionNumber): Windows needs it to start." }
    # Windows protects anything marked as an EFI partition, hop's own too.
    if ($partition.GptType -eq $EspType) { Remove-PartitionByGuid $partition.Guid $DiskNumber; return }
    Remove-Partition -DiskNumber $DiskNumber -PartitionNumber $partition.PartitionNumber -Confirm:$false
}

function Remove-DriveLetter($Partition) {
    $p = Get-Partition -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber
    if ($p.DriveLetter -and $p.DriveLetter -ne [char]0) {
        Remove-PartitionAccessPath -DiskNumber $p.DiskNumber -PartitionNumber $p.PartitionNumber -AccessPath "$($p.DriveLetter):\"
    }
}

function Format-NewPartition($Partition, [string]$FileSystem, [string]$Label) {
    Format-Volume -Partition $Partition -FileSystem $FileSystem -NewFileSystemLabel $Label -Confirm:$false -Force | Out-Null
}

# Written down first, so a crash straight after making it can't leave one nothing knows about. It's
# only ever acted on if a blank partition is really there: see Get-RecordedPartitions.
function New-RecordedPartition($Plan, $State, [string]$Role, [int64]$Offset, [int64]$Size) {
    $record = [pscustomobject]@{ Role = $Role; Offset = $Offset; Size = $Size }
    $State.Partitions += $record
    Save-State $State
    $partition = New-Partition -DiskNumber $Plan.DiskNumber -Offset $Offset -Size $Size
    $record.Offset = $partition.Offset
    $record.Size = $partition.Size
    Save-State $State
    Set-PartitionOnline $partition
}

# On some PCs a new partition starts offline, and formatting it then fails with just "Invalid Parameter".
function Set-PartitionOnline($Partition) {
    if (-not $Partition.IsOffline) { return $Partition }
    Write-Log "Partition $($Partition.PartitionNumber) started offline, so hop is bringing it online."
    Set-Partition -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber -IsOffline $false
    Get-Partition -DiskNumber $Partition.DiskNumber -PartitionNumber $Partition.PartitionNumber
}

function New-LinuxSpace($Plan, [string]$Strategy, $State, [switch]$OwnEsp) {
    if ($Plan.Shrink) {
        $letter = if ($Plan.Letter) { $Plan.Letter } else { 'C' }
        $what = if ($letter -eq $env:SystemDrive.TrimEnd(':')) { 'Windows' } else { "drive $letter`:" }
        Set-Status ('Shrinking {0} to {1:N0} GB to make room (can take a few minutes)...' -f $what, ($Plan.NewWindowsSize / 1GB))
        # The size it was, because a crash can come after the shrink and before saying it happened. See Invoke-Cleanup.
        # Make room may have shrunk it already, and what it was before that is what Undo gives back.
        if (-not $State.SizeBeforeShrink) { $State | Add-Member -NotePropertyName SizeBeforeShrink -NotePropertyValue $Plan.TargetSize -Force }
        Save-State $State
        try {
            Resize-Partition -DiskNumber $Plan.DiskNumber -PartitionNumber $Plan.PartitionNumber -Size $Plan.NewWindowsSize
        } catch {
            # Hibernation, paging and restore point files can't be moved, so they limit the shrink.
            throw "Windows could not shrink $letter`: that far ($($_.Exception.Message)). Try a smaller Linux size. If that doesn't help, $ShrinkAdvice"
        }
        $State.WindowsShrunk = $true
        Save-State $State
    } else {
        Write-Log 'Using free space; the drive next to it keeps its size.'
    }

    if ($Strategy -eq 'prepared') {
        Set-Status 'Creating the Linux partitions...'
        $boot = New-RecordedPartition $Plan $State 'boot' $Plan.FreeStart 1GB
        Format-NewPartition $boot FAT32 $BootLabel
        Remove-DriveLetter $boot
        # Only now: Windows won't format one that's already marked, or give it a letter.
        if ($OwnEsp) { Set-Partition -DiskNumber $boot.DiskNumber -PartitionNumber $boot.PartitionNumber -GptType $EspType }

        $root = New-RecordedPartition $Plan $State 'root' ($Plan.FreeStart + 1GB) ([int64]($Plan.LinuxGB - 1) * 1GB)
        # A placeholder file system: it gives the partition a recognisable label in the
        # Linux installer and stops Windows offering to format a blank partition.
        # The installer replaces it with ext4.
        Format-NewPartition $root exFAT $RootLabel
        Remove-DriveLetter $root
    }

    if ($Plan.LiveSize) {
        Set-Status 'Creating the partition for the live system...'
        $live = New-RecordedPartition $Plan $State 'live' $Plan.LiveOffset $Plan.LiveSize
        Format-NewPartition $live exFAT $LiveLabel
    }

    Set-Status 'Creating the installer partition...'
    $installer = New-RecordedPartition $Plan $State 'installer' $Plan.InstallerOffset $Plan.InstallerSize
    Format-NewPartition $installer FAT32 $InstallerLabel
    $installer
}

# Runs robocopy, showing how far it's got from how much room is left on the drive it's filling.
function Invoke-CopyWatched([string[]]$Arguments, [string]$Target, [int64]$Total, [string]$What) {
    $startFree = (Get-Volume -DriveLetter $Target).SizeRemaining
    $proc = Start-Process -FilePath (Get-SystemTool 'robocopy.exe') -PassThru -WindowStyle Hidden -ArgumentList $Arguments
    $null = $proc.Handle
    $pollFailed = $false
    try {
        while (-not $proc.HasExited) {
            # Only the progress: not being able to read it says nothing about the copy.
            try {
                $copied = $startFree - (Get-Volume -DriveLetter $Target).SizeRemaining
                $Sync.Status = 'Copying {0}... {1:N1} of {2:N1} GB' -f $What, ($copied / 1GB), ($Total / 1GB)
                Set-ByteProgress ([math]::Max([int64]0, [int64]$copied)) $Total
            } catch {
                if (-not $pollFailed) { Write-Log "Could not read how far the copy has got: $($_.Exception.Message)" }
                $pollFailed = $true
            }
            Start-Sleep -Milliseconds 700
        }
    } finally {
        # Being stopped mustn't leave it writing to a partition that's about to be removed.
        if (-not $proc.HasExited) {
            $proc.Kill()
            [void]$proc.WaitForExit(10000)
        }
    }
    if ($proc.ExitCode -ge 8) { throw "Copying $What failed (robocopy code $($proc.ExitCode))." }
}

# The same size can still be damaged, which only shows up as the installer failing after the restart. The copy is read
# from the disk itself: read the ordinary way, it would come back from Windows' memory, just as it was written.
function Assert-SameFile([string]$Source, [string]$Copy) {
    if ((Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash -ne (Get-DiskSha256 $Copy)) {
        throw "$(Split-Path $Source -Leaf) copied with damage. The drive may be failing. Check it for errors, then try again."
    }
}

function Get-DiskSha256([string]$Path) {
    if (-not $Sync.CacheReadsOnly) {
        try { return [Hop.FileCheck]::Sha256FromDisk($Path) } catch {
            # Checking it the ordinary way is still worth something.
            Write-Log "Could not read the copy from the disk itself, so hop checks it the ordinary way: $($_.Exception.Message)"
            $Sync.CacheReadsOnly = $true
        }
    }
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

# Says how far the check has got, by size, without the copy's own byte count, which would read as copying again.
function Set-CheckProgress([int64]$Done, [int64]$Total) {
    $Sync.Status = 'Checking the copy... {0:N1} of {1:N1} GB' -f ($Done / 1GB), ($Total / 1GB)
    $Sync.Percent = if ($Total -gt 0) { [int][math]::Min([double]100, 100.0 * $Done / $Total) } else { -1 }
}

# The files that went on the second partition instead of the installer's, where the ISO has them.
function Copy-LiveFiles($Iso, [string]$Target) {
    $sourceRoot = "$($Iso.Letter):\"
    $targetRoot = "$Target`:\"
    $folder = Split-Path $Iso.LiveFiles[0].FullName.Substring($sourceRoot.Length) -Parent
    $names = @($Iso.LiveFiles | ForEach-Object { $_.Name })
    Invoke-CopyWatched (@((Join-Path $sourceRoot $folder), (Join-Path $targetRoot $folder)) + $names + @('/R:2', '/W:2', '/NP', '/NFL', '/NDL', '/NJH', '/NJS')) $Target $Iso.LiveBytes 'the live system'
    Set-ByteProgress 0 0
    [int64]$checked = 0
    foreach ($file in $Iso.LiveFiles) {
        $copy = Get-Item -LiteralPath (Join-Path $targetRoot $file.FullName.Substring($sourceRoot.Length)) -Force -ErrorAction SilentlyContinue
        if (-not $copy -or $copy.Length -ne $file.Length) { throw "$($file.Name) did not copy to the second installer partition." }
        Set-CheckProgress $checked $Iso.LiveBytes
        Assert-SameFile $file.FullName $copy.FullName
        $checked += $file.Length
    }
    Write-Log 'Live system copied and checked.'
}

function Copy-Installer($Iso, [string]$Target) {
    # robocopy instead of Copy-Item: it keeps hidden folders like .disk that the live system needs.
    $arguments = @("$($Iso.Letter):\", "$Target`:\", '/E', '/R:2', '/W:2', '/NP', '/NFL', '/NDL', '/NJH', '/NJS')
    $live = @($Iso.LiveFiles | Where-Object { $_ } | ForEach-Object { $_.FullName })
    if ($live.Count) { $arguments += @('/XF') + $live }
    Invoke-CopyWatched $arguments $Target $Iso.Bytes 'the installer'

    # Check file by file. Comparing totals doesn't work: Windows adds its own
    # "System Volume Information" folder to every drive with a letter.
    $sourceRoot = "$($Iso.Letter):\"
    $targetRoot = "$Target`:\"
    $missing = New-Object System.Collections.Generic.List[string]
    Set-ByteProgress 0 0
    [int64]$checked = 0
    foreach ($file in Get-ChildItem -LiteralPath $sourceRoot -Recurse -Force -File) {
        if ($file.FullName -in $live) { continue }
        $relative = $file.FullName.Substring($sourceRoot.Length)
        $copy = Get-Item -LiteralPath (Join-Path $targetRoot $relative) -Force -ErrorAction SilentlyContinue
        if (-not $copy -or $copy.Length -ne $file.Length) { $missing.Add($relative) }
        else {
            Set-CheckProgress $checked $Iso.Bytes
            Assert-SameFile $file.FullName $copy.FullName
            $checked += $file.Length
        }
    }
    if ($missing.Count) {
        foreach ($name in $missing) { Write-Log "Not copied: $name" }
        throw "$($missing.Count) installer file(s) did not copy, for example $($missing[0]). The full list is under Show details."
    }
    Write-Log 'Installer files copied and checked.'
    # Offline packages are a convenience: a problem here must not cost a finished copy.
    try { Repair-ShortenedNames $targetRoot } catch { Write-Log "Could not check package names: $($_.Exception.Message)" }
}

# The files the ISO's package indexes say it has, as paths from its root.
function Get-PackagePaths([string]$Root) {
    $dists = Join-Path $Root 'dists'
    if (-not (Test-Path -LiteralPath $dists)) { return }
    $indexes = Get-ChildItem -LiteralPath $dists -Recurse -Force -File | Where-Object { $_.Name -in @('Packages', 'Packages.gz') }
    $paths = foreach ($index in $indexes) {
        $stream = [IO.File]::OpenRead($index.FullName)
        try {
            $input_ = if ($index.Extension -eq '.gz') { New-Object IO.Compression.GZipStream($stream, [IO.Compression.CompressionMode]::Decompress) } else { $stream }
            $text = (New-Object IO.StreamReader($input_)).ReadToEnd()
        } finally { $stream.Dispose() }
        [regex]::Matches($text, '(?m)^Filename:\s*(\S+)') | ForEach-Object { $_.Groups[1].Value -replace '^\./', '' }
    }
    $paths | Sort-Object -Unique
}

# Windows reads an ISO through its Joliet names, which stop at 103 characters, so a very
# long package name arrives shortened (Pop!_OS has two). The indexes still use the real
# name, which FAT32 can hold, so the installer wouldn't find the file until it is renamed.
function Repair-ShortenedNames([string]$Root) {
    $known = @(Get-PackagePaths $Root)
    foreach ($relative in $known) {
        $path = Join-Path $Root ($relative -replace '/', '\')
        if (Test-Path -LiteralPath $path) { continue }
        $folder = Split-Path $path -Parent
        if (-not (Test-Path -LiteralPath $folder)) { continue }
        $name = Split-Path $path -Leaf
        $extension = [IO.Path]::GetExtension($name)
        $matches_ = @(Get-ChildItem -LiteralPath $folder -Force -File | Where-Object {
                $_.Extension -eq $extension -and $name.StartsWith($_.BaseName) -and $_.BaseName.Length -ge 40 -and
                (($relative.Substring(0, $relative.Length - $name.Length) + $_.Name) -notin $known)
            })
        # More than one candidate would be a guess.
        if ($matches_.Count -eq 1) {
            Rename-Item -LiteralPath $matches_[0].FullName -NewName $name
            Write-Log "Restored the full name of $name."
        }
    }
}
