# --- Shrinking a drive from outside Windows ------------------------------------
# Windows can't move some of its own files, $Mft::$BITMAP among them, so on some PCs it can release almost none of a
# drive with plenty free. Outside Windows, nothing has them open, and ntfsresize moves them, as GParted does. hop's
# shrink image, built by tools/shrink, is Fedora's signed shim, GRUB and kernel with a small initramfs that does only
# that: it's started once, through BootNext, shrinks the drive, writes what happened to the EFI partition and restarts
# into Windows, which checks the drive as it starts. hop then finds the space after the drive, as Make room leaves it.
#
# Everything that can be checked from Windows is checked before the restart, and the image checks again before it
# writes anything. A refusal at either point changes nothing.

$ShrinkFolder = 'EFI\hop-shrink'   # on Windows' EFI partition
$ShrinkFiles = @('shimx64.efi', 'grubx64.efi', 'vmlinuz', 'initrd.img')
$ShrinkStatePath = Join-Path $StateDir 'shrink.json'
$ShrinkLeftPath = Join-Path $StateDir 'shrink-left'   # its folder couldn't be taken off the EFI partition, so hop tries again when it opens
$ShrinkCache = Join-Path $StateDir 'shrink-image'
# Not hop's install marker, so nothing that tidies the installer's entries mistakes it for one, or leaves it.
$ShrinkEntryMarker = '(hop shrink)'
# The release asset (the shrink-1 pre-release), and each file's checksum, as tools/shrink/build.sh wrote them in
# manifest.txt; tools/shrink/pin.py writes this block. A test build can name a local zip here: see tools/vm.
$ShrinkImage = [pscustomobject]@{
    Url    = 'https://github.com/Arjun-Ingole/hop/releases/download/shrink-1/hop-shrink.zip'
    Sha256 = '0643FBC16905D26719C090F2A52AB64B9AF6EA8BF6C95CE438492CF5BF4F483A'
    Files  = @{
        'shimx64.efi' = '351E131D3C4A636704E9CAE7D1296BAF8A05BECA9922CFEBBFA48933C9BF1AD3'
        'grubx64.efi' = '937365096BCB96B6A1FD79C772D11460E0A8CC0031B6596AF7A9AD28C7DCD02F'
        'vmlinuz' = 'CF54563ED16A752EAF7D458026A8D654D4B775D923A018270EF348AB204D9503'
        'initrd.img' = 'B0882D34580D220339788F853006304F1C99734D8A7E5E17D5D5649F13EA21F9'
    }
}

function Test-ShrinkAvailable {
    $ShrinkImage.Url -and $ShrinkImage.Sha256 -and $ShrinkImage.Files.Count -eq $ShrinkFiles.Count -and (Test-Uefi)
}

# The menu Fedora's GRUB reads next to itself. It starts the one entry at once. The line says exactly what to shrink:
# its ID, the sector it starts at, which a cloned disk's copy can share only by chance, and its size, so a drive that
# changed since can't be shrunk by an old plan. Partition IDs in lower case, as blkid has them. A superuser with no
# password means nobody at the PC can edit the line or reach GRUB's prompt, while the one entry still starts.
function Get-ShrinkGrubConfig([string]$PartitionGuid, [int64]$Start, [int64]$Was, [int64]$NewSize, [string]$EspGuid, [string]$Id, [string]$Drive = 'C:', [string]$Extra = '') {
    $part = $PartitionGuid.Trim('{}').ToLowerInvariant()
    $esp = $EspGuid.Trim('{}').ToLowerInvariant()
    # The letter is only for what the tool says on screen.
    $letter = ($Drive -replace '[^A-Za-z]', '').ToUpperInvariant()
    $line = "hop.part=$part hop.start=$Start hop.was=$Was hop.size=$NewSize hop.esp=$esp hop.id=$Id hop.drive=$letter quiet loglevel=3$(if ($Extra) { " $Extra" })"
    $folder = $ShrinkFolder -replace '\\', '/'
    @(
        'set superusers="hop"'
        'set timeout=0'
        "menuentry 'hop: make room for Linux' --unrestricted {"
        "    linux /$folder/vmlinuz $line"
        "    initrd /$folder/initrd.img"
        '}'
    )
}

function Read-ShrinkState {
    if (-not (Test-Path -LiteralPath $ShrinkStatePath)) { return }
    try { Get-Content -LiteralPath $ShrinkStatePath -Raw | ConvertFrom-Json } catch { Write-Log "Could not read the shrink's record: $($_.Exception.Message)"; $null }
}

function Remove-ShrinkState { Remove-Item -LiteralPath $ShrinkStatePath -Force -ErrorAction SilentlyContinue }

# The new size for a drive, so that $WantedBytes lies after it, counting free space already there. Whole MiB, as the image wants.
function Get-ShrinkTarget($Partition, [int64]$WantedBytes) {
    $need = [int64]$WantedBytes - [int64](Get-TailFree $Partition)
    if ($need -le 0) { return [int64]$Partition.Size }
    [int64]([math]::Floor(([int64]$Partition.Size - $need) / 1MB) * 1MB)
}

# Why this drive can't be shrunk from outside Windows, in plain words, or nothing. Only what's known before downloading.
function Get-OfflineShrinkProblem([string]$Drive, [int64]$WantedBytes, [int64]$KeepFreeBytes = 0) {
    $room = Get-RoomDrive $Drive
    if (-not (Test-Uefi)) { return 'This PC starts in legacy BIOS mode, which hop can''t start its shrink tool from.' }
    $c = Get-Partition -DriveLetter $room.TrimEnd(':') -ErrorAction SilentlyContinue
    $volume = if ($c) { Get-VolumeOf $c }
    if (-not $c -or -not $volume) { return "hop can't find drive $room." }
    if ($volume.FileSystemType -ne 'NTFS') { return "Drive $room isn't NTFS, which is all hop's shrink tool knows." }
    $disk = Get-Disk -Number $c.DiskNumber
    # The tool finds the drive by its GPT ID, and has no USB drivers.
    if ($disk.PartitionStyle -ne 'GPT' -or -not $c.Guid) { return "Drive $room is on a disk that isn't GPT, which hop's shrink tool can't find it on." }
    if ($disk.BusType -eq 'USB') { return "Drive $room is on a USB disk, which hop's shrink tool can't reach." }
    if ((Get-PartitionSignature $c) -eq 'bitlocker' -or (Test-BitLockerChanging $room.TrimEnd(':'))) {
        return "Drive $room is encrypted, and Linux can't shrink an encrypted drive. Turn off **Device encryption** or **BitLocker** for it in Settings, wait until it says it's decrypted, which can take an hour or more, then try again. You can turn it back on afterwards."
    }
    if (Test-RestartPending) { return 'Windows is waiting to restart for an update. Restart and let it finish first, so the update isn''t in the middle of something when the drive shrinks.' }
    if (Test-VolumeDirty $room) { return "Windows has marked drive $room to be checked. Run chkdsk $room /f in an administrator terminal, agree to check it at the next start, restart, then try again." }
    if (Test-OnBattery) { return 'Plug in the charger first. Losing power while the drive shrinks could damage it.' }
    $new = Get-ShrinkTarget $c $WantedBytes
    if ($new -ge [int64]$c.Size) { return "Drive $room already has that much free after it, so there's nothing to shrink." }
    $used = [int64]$volume.Size - [int64]$volume.SizeRemaining
    $reserve = if ($room -eq $env:SystemDrive) { $WindowsReserve } else { $DataReserve }
    $least = $used + $reserve + $KeepFreeBytes + $ShrinkMargin
    if ($new -lt $least) { return ('Drive {0} has {1:N0} GB of files, and needs {2:N0} GB more free for that much Linux.' -f $room, [math]::Ceiling($used / 1GB), [math]::Ceiling(($least - $new) / 1GB)) }
}

function Test-OnBattery {
    $battery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
    [bool]($battery -and $battery.BatteryStatus -eq 1)
}

# From WMI, not fsutil, whose words change with Windows' language. Not being able to tell isn't dirty: the image checks again.
function Test-VolumeDirty([string]$Drive) {
    $volume = Get-CimInstance Win32_Volume -Filter "DriveLetter='$(Get-RoomDrive $Drive)'" -ErrorAction SilentlyContinue | Select-Object -First 1
    [bool]($volume -and $volume.DirtyBitSet)
}

# The image, downloaded once and checked file by file. Throws if it can't be had or doesn't match.
function Get-ShrinkImageFolder {
    $folder = Join-Path $ShrinkCache 'hop-shrink'
    if (Test-ShrinkImage $folder) { return $folder }
    if (-not (Test-ShrinkAvailable)) { throw "This build of hop doesn't include its shrink tool." }
    if (Test-Path -LiteralPath $ShrinkCache) { Remove-Item -LiteralPath $ShrinkCache -Recurse -Force }
    New-Item -ItemType Directory -Path $ShrinkCache -Force | Out-Null
    $zip = Join-Path $ShrinkCache 'hop-shrink.zip'
    Set-Status 'Downloading hop''s shrink tool...'
    # A test build names a file on the PC itself. Anything else has to come over HTTPS.
    if ($ShrinkImage.Url -match '^[A-Za-z]:\\') { Copy-Item -LiteralPath $ShrinkImage.Url -Destination $zip }
    elseif ($ShrinkImage.Url -notmatch '^https://') { throw "hop's shrink tool has to come over HTTPS." }
    else { Invoke-Download ([pscustomobject]@{ Url = $ShrinkImage.Url; Sha256 = $ShrinkImage.Sha256; FileName = "hop's shrink tool" }) $zip }
    if (-not (Test-FileSha256 $zip $ShrinkImage.Sha256)) { throw 'hop''s shrink tool downloaded damaged. Try again.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $ShrinkCache)
    Remove-Item -LiteralPath $zip -Force
    if (-not (Test-ShrinkImage $folder)) { throw 'hop''s shrink tool isn''t what this build of hop expects.' }
    $folder
}

function Test-ShrinkImage([string]$Folder) {
    if (-not $ShrinkImage.Files.Count) { return $false }
    foreach ($name in $ShrinkFiles) {
        $path = Join-Path $Folder $name
        if (-not (Test-Path -LiteralPath $path) -or -not (Test-FileSha256 $path $ShrinkImage.Files[$name])) { return $false }
    }
    $true
}

function Test-FileSha256([string]$Path, [string]$Expected) {
    if (-not $Expected) { return $false }
    $hash = try { [Hop.FileCheck]::Sha256File($Path) } catch { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
    $hash -eq $Expected.ToUpperInvariant()
}

# The tasks the restart needed. While Make room's settings are off, its restore task still needs the copy both share,
# and Make room removes them together once the settings are back.
function Clear-ShrinkTasks($State) {
    Unregister-ResumeTask
    if (Read-RoomState) { return }
    Remove-RoomTask $RestoreTaskName
    if ($State) { Remove-RestartCopy $State.CopyFolder }
}

# The firmware's entries for the shrink tool.
function Get-ShrinkEntries { @([Hop.Firmware]::FindEntries($ShrinkEntryMarker)) }

# Takes away what the shrink left: its entries, its folder on the EFI partition and the one-time start, if it's still ours.
function Clear-OfflineShrink {
    foreach ($number in Get-ShrinkEntries) {
        try {
            if ([Hop.Firmware]::BootNext() -eq $number) { [Hop.Firmware]::ClearBootNext() }
            [Hop.Firmware]::DeleteBootEntry($number)
            Write-Log ('Removed the shrink tool''s startup entry Boot{0:X4}.' -f $number)
        } catch { Write-Log ('Could not remove startup entry Boot{0:X4}: {1}' -f $number, $_.Exception.Message) }
    }
    try {
        Use-Esp {
            param($root)
            $path = Join-Path $root $ShrinkFolder
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force; Write-Log "Removed \$ShrinkFolder." }
        }
        Remove-Item -LiteralPath $ShrinkLeftPath -Force -ErrorAction SilentlyContinue
    } catch {
        Write-Log "Could not remove \$ShrinkFolder from the EFI partition: $($_.Exception.Message)"
        try { Write-StateFile $ShrinkLeftPath (Get-Date).ToString('s') } catch { }
    }
}

# The image's words, as a sentence of hop's.
function ConvertTo-Sentence([string]$Text) {
    $text = $Text.Trim().TrimEnd('.')
    if (-not $text) { return '' }
    $text.Substring(0, 1).ToUpperInvariant() + $text.Substring(1) + '.'
}

# What the image wrote to the EFI partition: its first line is the attempt's ID, then ok or why not, then its log.
function Read-ShrinkResult {
    try {
        Use-Esp {
            param($root)
            $path = Join-Path (Join-Path $root $ShrinkFolder) 'result.txt'
            if (Test-Path -LiteralPath $path) { [IO.File]::ReadAllText($path) }
        }
    } catch { Write-Log "Could not read what the shrink tool wrote: $($_.Exception.Message)" }
}

# Puts the image on the EFI partition, with a menu for this drive and size, adds its startup entry and sets it for the
# next start only. Then restarts. Says 'restarting'. The record is written before anything else, so whatever happens
# from there, hop finds what to take away.
function Start-OfflineShrink([string]$Drive, [int]$WantedLinuxGB, [int64]$WantedBytes, [int64]$KeepFreeBytes = 0) {
    $room = Get-RoomDrive $Drive
    Restore-RoomBeforeShrink
    $problem = Get-OfflineShrinkProblem $room $WantedBytes $KeepFreeBytes
    if ($problem) { throw $problem }
    Assert-FirmwareAccess
    $image = Get-ShrinkImageFolder
    if (Test-SecureBoot) {
        $signedBy = @(Get-UefiAuthorities (Get-EfiSignature (Join-Path $image 'shimx64.efi')))
        $db = Get-SecureBootDb
        if ($signedBy.Count -and $db -and $db.Contains('Microsoft') -and -not @($signedBy | Where-Object { $db.Contains($_) }).Count) {
            throw "This PC's Secure Boot doesn't trust Microsoft's third-party certificate, which hop's shrink tool is signed with. Some BIOS settings have an option to allow it. Otherwise turn off Secure Boot, then try again."
        }
    }
    $c = Get-Partition -DriveLetter $room.TrimEnd(':')
    $new = Get-ShrinkTarget $c $WantedBytes
    if ($new -ge [int64]$c.Size) { throw "Drive $room already has that much free after it, so there's nothing to shrink." }
    $esp = Get-WindowsEsp
    $id = [guid]::NewGuid().ToString('N').Substring(0, 12)
    $sector = (Get-Disk -Number $c.DiskNumber).LogicalSectorSize
    $menu = Get-ShrinkGrubConfig ([string]$c.Guid) ([int64]($c.Offset / $sector)) ([int64]$c.Size) $new ([string]$esp.Guid) $id $room

    $state = [pscustomobject]@{
        Id = $id; Drive = $room; DiskNumber = [int]$c.DiskNumber; Offset = [int64]$c.Offset; PartitionGuid = [string]$c.Guid
        Was = [int64]$c.Size; NewSize = $new; WantedLinuxGB = $WantedLinuxGB; BootNumber = $null; CopyFolder = $null
        Saved = (Get-Date).ToString('s'); BootedBefore = (Get-LastBoot).ToUniversalTime().ToString('o', [Globalization.CultureInfo]::InvariantCulture)
    }
    Write-StateFile $ShrinkStatePath ($state | ConvertTo-Json)
    try {
        Set-Status 'Putting hop''s shrink tool on the EFI partition...'
        Clear-OfflineShrink
        Use-Esp {
            param($root)
            $bytes = [int64](Get-ChildItem -LiteralPath $image -File | Measure-Object -Property Length -Sum).Sum + 2MB
            $free = ([IO.DriveInfo]$root).AvailableFreeSpace
            if ($free -lt $bytes) { throw ('The EFI system partition is too full: hop''s shrink tool needs {0:N0} MB there and {1:N0} MB is free.' -f [math]::Ceiling($bytes / 1MB), [math]::Floor($free / 1MB)) }
            $folder = Join-Path $root $ShrinkFolder
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            foreach ($name in $ShrinkFiles) { Copy-Item -LiteralPath (Join-Path $image $name) -Destination (Join-Path $folder $name) -Force }
            Set-Content -LiteralPath (Join-Path $folder 'grub.cfg') -Encoding ASCII -Value $menu
            # What the firmware will read has to be what was checked.
            if (-not (Test-ShrinkImage $folder)) { throw 'hop''s shrink tool didn''t copy to the EFI partition intact.' }
        }
        $espSector = (Get-Disk -Number $esp.DiskNumber).LogicalSectorSize
        $state.BootNumber = [Hop.Firmware]::CreateBootEntry("Make room for Linux $ShrinkEntryMarker", $esp.PartitionNumber,
            [int64]($esp.Offset / $espSector), [int64]($esp.Size / $espSector), $esp.Guid, "\$ShrinkFolder\shimx64.efi")
        Write-StateFile $ShrinkStatePath ($state | ConvertTo-Json)
        Write-Log ('Added startup entry Boot{0:X4} for the shrink tool.' -f $state.BootNumber)
        $state.CopyFolder = Register-RunAfterRestart
        Write-StateFile $ShrinkStatePath ($state | ConvertTo-Json)
        [Hop.Firmware]::SetBootNext([int]$state.BootNumber)
        Write-Log ('Shrinking drive {0} from {1:N1} GB to {2:N1} GB at the next start, from outside Windows.' -f $room, ($c.Size / 1GB), ($new / 1GB))
        $Sync.RoomRestarting = $true
        Set-Status 'Restarting...'
        Invoke-Shutdown '/r', '/t', '0'
    } catch {
        $Sync.RoomRestarting = $false
        Clear-OfflineShrink
        Clear-ShrinkTasks $state
        Remove-ShrinkState
        throw
    }
    'restarting'
}

# After the restart: what happened, from the drive's real size and the image's own words. A drive that shrank keeps
# the space after it for Linux, recorded as Make room records it, so the install takes it and Undo gives it back.
# Says a short result: 'shrunk', or why not in plain words.
function Complete-OfflineShrink {
    $state = Read-ShrinkState
    if (-not $state) { return }
    $Sync.ShrinkNote = $null
    $text = Read-ShrinkResult
    if ($text) { foreach ($line in ($text -split "`r?`n" | Where-Object { $_ })) { Write-Log "shrink tool: $line" } }
    $lines = @($text -split "`r?`n")
    $mine = $lines.Count -gt 1 -and $lines[0] -eq "id $($state.Id)"
    $said = if ($mine) { $lines[1] } else { $null }
    $c = Find-ShrinkPartition $state
    $size = if ($c) { [int64]$c.Size } else { $null }
    Clear-OfflineShrink
    Clear-ShrinkTasks $state
    Remove-ShrinkState
    $drive = $state.Drive
    if ($null -eq $size) {
        return "hop can't find drive $drive to see what its shrink tool did$(if ($said) { ", which said: $(ConvertTo-Sentence ($said -replace '^\w+:\s*', ''))" } else { '.' }) Copy the report and send it to hop's GitHub page."
    }
    if ($said -like 'partial:*') {
        Test-ShrunkDrive $drive
        return "hop's shrink tool stopped part way through drive $drive. $(ConvertTo-Sentence $said.Substring(8)) Copy the report and send it to hop's GitHub page."
    }
    if ($size -eq [int64]$state.NewSize) {
        # The earliest size is what Undo gives back, if Make room shrank it before this.
        $earlier = Read-RoomAside
        $before = if ($earlier -and [int64]$earlier.Offset -eq [int64]$state.Offset -and (Get-AsideDiskNumber $earlier) -eq [int]$c.DiskNumber) { [int64]$earlier.SizeBefore } else { [int64]$state.Was }
        Write-StateFile $AsidePath (ConvertTo-Json -InputObject ([pscustomobject]@{
            DiskNumber = [int]$c.DiskNumber; DiskGuid = (Get-DiskGuidOf $c.DiskNumber); Offset = [int64]$c.Offset; SizeBefore = $before; Drive = $drive
            WantedLinuxGB = [int]$state.WantedLinuxGB; Saved = (Get-Date).ToString('s')
        }))
        Write-Log ('Drive {0} is {1:N1} GB now, and the space after it is set aside for Linux.' -f $drive, ($size / 1GB))
        Test-ShrunkDrive $drive
        Remove-Item -LiteralPath $TriedPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $ShrinkCache -Recurse -Force -ErrorAction SilentlyContinue
        return 'shrunk'
    }
    if ($size -ne [int64]$state.Was) {
        # Neither what it was nor what was planned: say so plainly, and leave it for a person to look at.
        Write-Log ('Drive {0} is {1:N1} GB, which is neither the size it was nor the one planned.' -f $drive, ($size / 1GB))
        Test-ShrunkDrive $drive
        return "Drive $drive changed size, but not to what hop planned. Copy the report and send it to hop's GitHub page."
    }
    if ($said -like 'failed:*') { return "hop's shrink tool left drive $drive as it was. $(ConvertTo-Sentence $said.Substring(7))" }
    if ($said -like 'ok *') { return "hop's shrink tool said it shrank drive $drive, but Windows still sees it at its old size. Copy the report and send it to hop's GitHub page." }
    if (-not $text) { return "This PC started Windows without hop's shrink tool saying what it did, and drive $drive is the size it was. Secure Boot or the BIOS may have stopped the tool starting." }
    "hop's shrink tool didn't say it finished, and drive $drive is the size it was."
}

# By its GPT ID, which stays the same when another disk changes the disks' numbers, then where it was.
function Find-ShrinkPartition($State) {
    if ($State.PartitionGuid) {
        $found = @(Get-Partition -ErrorAction SilentlyContinue | Where-Object { [string]$_.Guid -eq [string]$State.PartitionGuid })
        if ($found.Count -eq 1) { return $found[0] }
    }
    Get-PartitionAt ([int]$State.DiskNumber) ([int64]$State.Offset)
}

# 'waiting' when the restart hasn't happened yet, 'done' once it has, or nothing. Windows' boot time can move by
# seconds when the clock is set, and is compared in UTC, so a new time zone isn't a new start. A shutdown with Fast
# Startup keeps the boot time though the tool ran, and the tool's own result says so.
function Get-ShrinkPhase {
    $state = Read-ShrinkState
    if (-not $state) { return }
    # hop was stopped while setting it up, before its startup entry was made. Nothing on the drive has changed,
    # and there's nothing to restart into, so what's there goes.
    if ($null -eq $state.BootNumber) {
        Write-Log 'The shrink tool was only part set up, so hop took it away.'
        Clear-OfflineShrink
        Clear-ShrinkTasks $state
        Remove-ShrinkState
        return
    }
    $before = [datetime]::MinValue
    $parsed = [datetime]::TryParse([string]$state.BootedBefore, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$before)
    $booted = try { (Get-LastBoot).ToUniversalTime() } catch { $null }
    # Either way: Windows reading a clock Linux kept in UTC can put it hours earlier.
    if (-not $parsed -or -not $booted -or [math]::Abs(($booted - $before.ToUniversalTime()).TotalMinutes) -gt 2) { return 'done' }
    $text = Read-ShrinkResult
    if ($text -and ($text -split "`r?`n")[0] -eq "id $($state.Id)") { return 'done' }
    'waiting'
}

# Restarts into the shrink tool that's already set up, after checking again what can have changed since.
function Restart-IntoShrink {
    $state = Read-ShrinkState
    if (-not $state -or $null -eq $state.BootNumber) { throw 'hop''s shrink tool isn''t set up any more. Click Make room again.' }
    if (Test-RestartPending) { throw 'Windows is waiting to restart for an update. Call off the shrink, let the update finish, then try again.' }
    if (Test-OnBattery) { throw 'Plug in the charger first. Losing power while the drive shrinks could damage it.' }
    if ((Test-BitLockerChanging $state.Drive.TrimEnd(':'))) { throw "Drive $($state.Drive) is being encrypted, and Linux can't shrink an encrypted drive. Call off the shrink." }
    Set-BootOnce ([int]$state.BootNumber)
    $Sync.RoomRestarting = $true
    try { Invoke-Shutdown '/r', '/t', '0' } catch {
        $Sync.RoomRestarting = $false
        try { Clear-BootOnce } catch { Write-Log "Could not forget the one-time start: $($_.Exception.Message)" }
        throw
    }
}

# Windows' own disk check, online, of a drive the tool shrank. It found nothing in testing, but it's Windows' view that
# counts. Should it find something, hop can't book the repair for the next start: Repair-Volume -OfflineScanAndFix
# fails on the drive Windows runs from, and chkdsk asks its question in Windows' own language. So it says how.
function Test-ShrunkDrive([string]$Drive) {
    $Sync.ShrinkNote = $null
    $letter = (Get-RoomDrive $Drive).TrimEnd(':')
    Set-Status "Having Windows check drive $letter`:..."
    $scan = try { [string](Repair-Volume -DriveLetter $letter -Scan -ErrorAction Stop) } catch { "couldn't: $($_.Exception.Message)" }
    Write-Log "Windows' disk check of drive $letter`: after the shrink: $scan"
    if ($scan -eq 'NoErrorsFound') { return }
    $Sync.ShrinkNote = "Windows' disk check wants a look at drive $letter`: after the shrink. Run chkdsk $letter`: /f in an administrator terminal, agree to check it at the next start, and restart."
}

# Calls it off before the restart: nothing has changed on the drive.
function Stop-OfflineShrink {
    $state = Read-ShrinkState
    $Sync.RoomRestarting = $false
    Clear-OfflineShrink
    Clear-ShrinkTasks $state
    Remove-ShrinkState
    Write-Log 'Called off shrinking the drive from outside Windows.'
}

# Windows' own way has been and fell short, so what Make room turned off has nothing left to wait for. It goes back
# first, so the hibernation file counts among the drive's files: shrunk without it, the drive could be left with
# no room for it to come back into.
function Restore-RoomBeforeShrink {
    try { Restore-RoomSettings } catch { Write-Log "Could not put Make room's settings back before the shrink: $($_.Exception.Message)" }
}

# What the screen lists before the restart. Throws why not, when it can't.
function Get-OfflineShrinkSteps([string]$Drive, [int64]$WantedBytes, [int64]$KeepFreeBytes = 0) {
    $room = Get-RoomDrive $Drive
    Restore-RoomBeforeShrink
    $problem = Get-OfflineShrinkProblem $room $WantedBytes $KeepFreeBytes
    if ($problem) { throw $problem }
    $c = Get-Partition -DriveLetter $room.TrimEnd(':')
    $new = Get-ShrinkTarget $c $WantedBytes
    # Whole GB down, as the drive bar shows them.
    $sizes = '{0} GB to {1} GB' -f [math]::Floor($c.Size / 1GB), [math]::Floor($new / 1GB)
    $steps = @(
        "Puts hop's shrink tool on the EFI partition. It's Fedora Linux's signed startup files and **ntfsresize**, which GParted uses, and nothing else."
        "Restarts into it. It shrinks drive $room from $sizes from outside Windows, where every file can move. That can take from a few minutes to half an hour. Don't turn off the PC."
        $(if (Test-OpensAgainByItself) { "Restarts into Windows. hop opens again with the space set aside for Linux." } else { "Restarts into Windows. Open hop again after signing in, and it finds the space set aside for Linux." })
    )
    $notes = @(
        'Save your work first.'
        'Back up anything important, and keep the charger in. Losing power while a drive shrinks can damage it.'
        'If anything looks wrong before it starts, it changes nothing and goes back to Windows.'
    )
    if (Test-SecureBoot) { $notes += 'It starts with Secure Boot on.' }
    [pscustomobject]@{ Steps = $steps; Notes = $notes; Restart = $true }
}
