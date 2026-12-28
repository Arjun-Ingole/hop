function Invoke-Bcdedit {
    # Windows PowerShell turns a native program's stderr into a terminating error under 'Stop'.
    $ErrorActionPreference = 'Continue'
    $output = & (Get-SystemTool 'bcdedit.exe') @args 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { throw "bcdedit $($args -join ' ') failed: $output" }
    $output
}

# Only a partition marked as the EFI system partition, and the one this Windows uses.
function Add-EspLetter([string]$Letter) {
    $esp = Get-WindowsEsp
    # Not a guess from the startup menu: a second Windows, or a cloned disk, has one that looks just the same.
    if (-not $esp.IsSystem) { throw "Windows doesn't say partition $($esp.PartitionNumber) on disk $($esp.DiskNumber) is the one it starts from." }
    Add-PartitionAccessPath -DiskNumber $esp.DiskNumber -PartitionNumber $esp.PartitionNumber -AccessPath "$($Letter):\"
    $esp
}

# Why it can't be opened, in plain words. Security software is the usual reason, but not the only one.
function Get-EspTrouble {
    $marked = try { Find-MistypedEsp } catch { $null }
    if ($marked) { return "Windows' startup partition is marked as the wrong kind of partition, so Windows can't open it. A Linux installer or a partition tool can do that. hop can repair it: nothing on it changes." }
    'Could not open the EFI system partition. Security software may be blocking it: turn that off for a moment and try again.'
}

# Opens Windows' EFI system partition for a moment.
function Use-Esp([scriptblock]$Action) {
    # It can have a letter already: someone gave it one, or hop was stopped while it had it open. Windows won't
    # give it a second, so that one is used, and stays.
    $has = try { Get-LetterOf (Get-WindowsEsp) } catch { '' }
    if ($has -and (Test-Path "$($has):\EFI")) { return (& $Action "$($has):\") }
    # A drive with nothing in it, such as an empty card reader, has a letter even though its path isn't there.
    $taken = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name[0] })
    $letter = [char[]](90..68) | Where-Object { $_ -notin $taken -and -not (Test-Path "$($_):\") } | Select-Object -First 1
    if (-not $letter) { throw 'Every drive letter is in use, so the EFI system partition cannot be opened. Remove a network drive or USB drive and try again.' }
    $mountvol = Get-SystemTool 'mountvol.exe'
    & $mountvol "$($letter):" /s | Out-Null
    $mounted = $LASTEXITCODE -eq 0
    if (-not $mounted) {
        # Windows can lose track of which partition it is, though it's still there and marked as one.
        $added = try { Add-EspLetter $letter } catch { Write-Log "Could not give the EFI system partition a letter: $($_.Exception.Message)"; $null }
        if ($added) {
            try {
                if (-not (Test-Path "$($letter):\EFI")) { throw (Get-EspTrouble) }
                return (& $Action "$($letter):\")
            } finally {
                try { Remove-PartitionAccessPath -DiskNumber $added.DiskNumber -PartitionNumber $added.PartitionNumber -AccessPath "$($letter):\" }
                catch { Write-Log "Could not take the letter $($letter): off the EFI system partition: $($_.Exception.Message)" }
            }
        }
    }
    # Something else, such as a USB stick plugged in just then, can take the letter. Only the EFI partition will do.
    $partition = if ($mounted) { Get-Partition -DriveLetter $letter -ErrorAction SilentlyContinue }
    $foreign = $partition -and $partition.GptType -and $partition.GptType -ne '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
    if (-not $mounted -or $foreign -or -not (Test-Path "$($letter):\EFI")) {
        # Under 'Stop', a native program's stderr would replace this message. Someone else's drive keeps its letter.
        if (-not $foreign) { try { & $mountvol "$($letter):" /d 2>$null | Out-Null } catch { } }
        throw (Get-EspTrouble)
    }
    try { & $Action "$($letter):\" } finally {
        # Its own error mustn't replace the action's, but a partition left with a letter should be in the log.
        try { & $mountvol "$($letter):" /d 2>$null | Out-Null; if ($LASTEXITCODE -ne 0) { Write-Log "Could not take the letter $($letter): off the EFI system partition (mountvol said $LASTEXITCODE)." } }
        catch { Write-Log "Could not take the letter $($letter): off the EFI system partition: $($_.Exception.Message)" }
    }
}

# The partition numbers Linux's boot files on the EFI partition name, for those that find Linux by its number rather than
# its ID: CachyOS's GRUB has (,gpt6)/boot/grub built in, and a kernel line can say root=/dev/nvme0n1p6. Debian's and
# Ubuntu's search for an ID. $null when it can't tell: no Linux boot files there, or no way to look.
function Get-LinuxBootNumbers {
    $patterns = @('\((?:hd\d+)?,gpt(\d+)\)', '\bhd\d+,gpt(\d+)\b', '\bhdd\(\d+:(\d+)\)', '/dev/(?:nvme\d+n\d+p|mmcblk\d+p|[shv]d[a-z])(\d+)\b')
    try {
        Use-Esp {
            param($root)
            $skip = @(@('EFI\Microsoft', 'EFI\Boot', $ShrinkFolder) + $EspFolders | ForEach-Object { (Join-Path $root $_) + '\' })
            $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.efi', '.cfg', '.conf' -and $_.Length -le 32MB })
            $own = @($files | Where-Object { $path = $_.FullName; -not @($skip | Where-Object { $path.StartsWith($_, 'OrdinalIgnoreCase') }).Count })
            # The fallback loader in EFI\Boot can be Linux's too, but it's Windows' as often, so it alone can't say Linux is here.
            if (-not $own.Count) { return }
            $numbers = New-Object Collections.ArrayList
            foreach ($file in @($own + @($files | Where-Object { $_.FullName.StartsWith((Join-Path $root 'EFI\Boot\'), 'OrdinalIgnoreCase') }))) {
                $text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($file.FullName))
                # A menu that searches for its partition only falls back on the number it names, but a kernel line doesn't search.
                $searches = $file.Extension -ne '.efi' -and $text -match '(?m)^\s*search(\.fs_uuid|\.fs_label|\s)'
                foreach ($pattern in $patterns) {
                    if ($searches -and $pattern -notlike '/dev/*') { continue }
                    foreach ($m in [regex]::Matches($text, $pattern)) { [void]$numbers.Add([int]$m.Groups[1].Value) }
                }
            }
            [pscustomobject]@{ Numbers = @($numbers | Sort-Object -Unique) }
        }
    } catch {
        Write-Log "Could not read Linux's boot files: $($_.Exception.Message)"
        $null
    }
}

function Get-BootEntries { [Hop.Firmware]::ListEntries() }

# A startup entry for a file on this partition. Returns its number.
function New-BootEntry([string]$Name, $Partition, [string]$Path) {
    $sector = (Get-Disk -Number $Partition.DiskNumber).LogicalSectorSize
    [Hop.Firmware]::CreateBootEntry($Name, $Partition.PartitionNumber, [int64]($Partition.Offset / $sector), [int64]($Partition.Size / $sector), $Partition.Guid, $Path)
}

function Get-BootOnce { [Hop.Firmware]::BootNext() }

function Remove-FirmwareEntry([int]$Number) { [Hop.Firmware]::DeleteBootEntry($Number) }

# Looks on every disk: Windows on a second drive often starts from the first drive's EFI partition.
# The one this Windows started from comes first, which is the one Use-Esp opens, so the boot loader
# and its startup entry can't end up on different partitions. A PC can have two Windows Boot Manager
# entries, from a second Windows or a cloned disk, and the first of them may not be this Windows'.
function Get-WindowsEsp {
    $partitions = @(Get-Partition | Where-Object GptType -eq $EspType)
    $esp = $partitions | Where-Object IsSystem | Select-Object -First 1
    if (-not $esp) {
        $windows = @(try { Get-BootEntries } catch { @() }) |
            Where-Object { $_.Path -like '\EFI\Microsoft\*' } | Select-Object -First 1
        if ($windows) { $esp = $partitions | Where-Object Guid -eq $windows.PartitionGuid | Select-Object -First 1 }
    }
    if (-not $esp) {
        $disk = (Get-WindowsPartition).DiskNumber
        $esp = $partitions | Where-Object DiskNumber -eq $disk | Select-Object -First 1
    }
    if (-not $esp) { throw 'Could not find the EFI system partition.' }
    $esp
}

# Windows' EFI partition is small, and other systems may have filled it. $LinuxMB is what the Linux
# installer will add there later, for those whose installer doesn't notice when it runs out. hop's own
# boot loader doesn't count against it, because it's replaced by what's about to be copied.
function Get-OwnLoaderBytes([string]$Root) {
    [int64]$bytes = 0
    foreach ($name in $EspFolders) {
        $own = Join-Path $Root $name
        if (Test-Path -LiteralPath $own) { $bytes += [int64](Get-ChildItem -LiteralPath $own -Recurse -Force -File | Measure-Object -Property Length -Sum).Sum }
    }
    $bytes
}

function Assert-EspRoom([string]$Root, [string]$Source, [int]$LinuxMB = 0, $Distro = $null) {
    Assert-EspFree $Root ([int64](Get-EspLoaderFiles $Distro $Source | Measure-Object -Property Length -Sum).Sum + 1MB + [int64]$LinuxMB * 1MB)
}

function Assert-EspFree([string]$Root, [int64]$Needed) {
    $free = ([IO.DriveInfo]$Root).AvailableFreeSpace + (Get-OwnLoaderBytes $Root)
    if ($free -ge $Needed) { return }
    # Kernels at the top of the partition fill it far more often than anything in \EFI (issue #41).
    $folders = @(@(Get-EspFolderSizes $Root) + @(Get-EspTopSizes $Root) | Where-Object { $_ } | Sort-Object Bytes -Descending)
    Write-Log ('EFI partition: ' + (@($folders | ForEach-Object { '{0} {1:N1} MB' -f $_.Name, ($_.Bytes / 1MB) }) -join ', '))
    $others = @($folders | Where-Object { $_.Name -notin @('EFI\Microsoft', 'EFI\Boot') -and $_.Name -notin $EspFolders } | Select-Object -First 3)
    # A folder may be the PC maker's and not a system's, so this says what's there and not whose it is.
    $advice = if ($others.Count) {
        ' The biggest other things there: ' + (@($others | ForEach-Object { '{0} ({1:N0} MB)' -f $_.Name, [math]::Ceiling($_.Bytes / 1MB) }) -join ', ') + '. If one belongs to a system that''s no longer installed, removing it makes room.'
    } else { ' What fills it is Windows'' own startup files, so there are no other systems'' files to remove.' }
    throw ('The EFI system partition is too full: the startup files need at least {0:N0} MB and {1:N0} MB is free.{2}' -f [math]::Ceiling($Needed / 1MB), [math]::Floor($free / 1MB), $advice)
}

# Each folder in \EFI with what its files take, largest first, for saying what fills the partition.
function Get-EspFolderSizes([string]$Root) {
    $efi = Join-Path $Root 'EFI'
    if (-not (Test-Path -LiteralPath $efi)) { return }
    @(foreach ($dir in @(Get-ChildItem -LiteralPath $efi -Directory -Force -ErrorAction SilentlyContinue)) {
        $bytes = [int64](Get-ChildItem -LiteralPath $dir.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        [pscustomobject]@{ Name = "EFI\$($dir.Name)"; Bytes = $bytes }
    }) | Sort-Object Bytes -Descending
}

# Security software can block this partition. Finding out now costs nothing; after the disk has changed it costs a lot.
function Assert-EspWritable([string]$Root) {
    $probe = Join-Path $Root 'EFI\hop-write-test.tmp'
    try {
        Set-Content -LiteralPath $probe -Value 'hop'
        Remove-Item -LiteralPath $probe -Force
    } catch {
        throw "Couldn't write to the EFI system partition ($($_.Exception.Message)). Security software may be blocking it: turn that off for a moment and try again."
    }
}

# The boot config files a system's boot loader reads, on the ISO or the installer partition.
function Get-BootConfigFiles($Distro, [string]$Root, [switch]$FullDisk) {
    $patterns = @($Distro.BootConfigs)
    if ($FullDisk) { $patterns = @($patterns + @($Distro.FullDisk.Configs) | Where-Object { $_ } | Select-Object -Unique) }
    foreach ($pattern in $patterns) { if ($pattern) { Get-Item -Path (Join-Path $Root $pattern) -Force -ErrorAction SilentlyContinue } }
}

# Latin-1 keeps every byte as it was. GRUB chokes on a byte order mark, and menu titles aren't always ASCII.
function Read-BootConfig([string]$Path) { [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($Path)) }

function Get-EditedBootConfig($Distro, [string]$Text, [switch]$FullDisk) {
    if ($Distro.BootEdits) {
        foreach ($edit in $Distro.BootEdits.GetEnumerator()) { $Text = $Text -replace $edit.Key, $edit.Value }
    }
    if ($FullDisk) {
        foreach ($edit in $Distro.FullDisk.Edits.GetEnumerator()) { $Text = $Text -replace $edit.Key, $edit.Value }
    }
    $Text
}

# Whether this ISO's boot files are the ones hop knows how to edit. The first edit is what points the
# live system at the installer partition, or stops casper taking Linux's space, so hop can't do without it.
# A new release could change this, and it's better found before the disk changes.
function Test-BootConfigKnown($Distro, [string]$Root, [switch]$FullDisk) {
    if ($Distro.GrubPrefix -and $null -eq (Find-GrubPrefix ([IO.File]::ReadAllBytes((Join-Path $Root "EFI/BOOT/$($Distro.GrubFile)"))) $Distro.GrubPrefix)) { return $false }
    $known = -not $Distro.BootEdits
    if ($Distro.BootEdits) {
        $first = @($Distro.BootEdits.Keys)[0]
        foreach ($file in @(Get-BootConfigFiles $Distro $Root)) {
            if ((Read-BootConfig $file.FullName) -match $first) { $known = $true; break }
        }
    }
    if (-not $known -or -not $FullDisk) { return $known }
    # On the ISO, whose config has none of hop's changes yet, so the result is what really counts.
    foreach ($file in @(Get-BootConfigFiles $Distro $Root -FullDisk)) {
        $edited = Get-EditedBootConfig $Distro (Read-BootConfig $file.FullName) -FullDisk
        if ($edited -match "(^|\s)$([regex]::Escape($Distro.FullDisk.Word))(\s|$)") { return $true }
    }
    $false
}

# Whether the installer partition's menu really does ask for the copy to memory. Without it, the
# steps would send someone to an installer that can't do what they've been told it will.
function Test-FullDiskConfig($Distro, [string]$Root) {
    foreach ($file in @(Get-BootConfigFiles $Distro $Root -FullDisk)) {
        if ((Read-BootConfig $file.FullName) -match "(^|\s)$([regex]::Escape($Distro.FullDisk.Word))(\s|$)") { return $true }
    }
    $false
}

# Live systems that look for their USB stick by name wouldn't find the installer partition,
# whose FAT32 label is short and fixed. So the copied config, per the catalog, names that
# label instead. Casper's gets the word that stops it making a partition. Shim only checks the
# signatures of programs, so this is safe with Secure Boot.
# With -FullDisk it also asks the live system to copy itself to memory, per the catalog.
function Update-BootConfig($Distro, [string]$Root, [switch]$FullDisk) {
    if ($Distro.BootFiles) {
        foreach ($file in $Distro.BootFiles.GetEnumerator()) { [IO.File]::WriteAllText((Join-Path $Root $file.Key), $file.Value, [Text.Encoding]::ASCII) }
    }
    if (-not $Distro.BootEdits -and -not $FullDisk) { return }
    foreach ($file in @(Get-BootConfigFiles $Distro $Root -FullDisk:$FullDisk)) {
        $text = Read-BootConfig $file.FullName
        $edited = Get-EditedBootConfig $Distro $text -FullDisk:$FullDisk
        if ($edited -ceq $text) { continue }
        # Copied from a read-only ISO, so it may have come out read-only.
        $file.IsReadOnly = $false
        [IO.File]::WriteAllBytes($file.FullName, [Text.Encoding]::GetEncoding(28591).GetBytes($edited))
        Write-Log "Changed $($file.Name) for starting from the installer partition."
    }
}

# Where in a GRUB the folder it reads its menu from is written, as text with room after it, or nothing unless it's there
# exactly once. NixOS's says /EFI/BOOT, on whichever partition it started from. On Windows' EFI partition that's the
# folder of the PC's own fallback loader, which isn't hop's to write in, so hop's copy looks in \EFI\hop instead.
function Find-GrubPrefix([byte[]]$Bytes, [string]$Prefix) {
    $text = [Text.Encoding]::GetEncoding(28591).GetString($Bytes)
    $at = $text.IndexOf("$Prefix`0", [StringComparison]::Ordinal)
    if ($at -lt 0 -or $text.IndexOf("$Prefix`0", $at + 1, [StringComparison]::Ordinal) -ge 0) { return }
    $at
}

# The same length or shorter, so nothing else in the file moves. Only for a system that needs Secure Boot off anyway.
function Set-GrubPrefix([string]$Path, [string]$Prefix) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    $at = Find-GrubPrefix $bytes $Prefix
    $own = '/' + ($EspFolder -replace '\\', '/')
    if ($null -eq $at -or $own.Length -gt $Prefix.Length) { throw "This system's boot loader isn't one hop knows, so it couldn't start from the installer partition." }
    [Text.Encoding]::ASCII.GetBytes($own.PadRight($Prefix.Length, [char]0)).CopyTo($bytes, $at)
    (Get-Item -LiteralPath $Path -Force).IsReadOnly = $false
    [IO.File]::WriteAllBytes($Path, $bytes)
}

# What goes in grub.cfg next to the boot loader, which is how it finds the installer partition.
function Get-EspGrubConfig($Distro) {
    if ($Distro.GrubDir) {
        return @(
            "search --no-floppy --label --set=root $InstallerLabel"
            "set prefix=(`$root)/$($Distro.GrubDir)"
            'configfile $prefix/grub.cfg')
    }
    @(
        'search --no-floppy --file --set=root /.disk/info'
        'set prefix=($root)/boot/grub'
        'configfile $prefix/grub.cfg')
}

# systemd-boot only reads its menu and kernels from its own partition, and they don't fit on
# Windows' EFI partition. So what starts first is the ISO's EFI Shell, whose script finds the
# installer partition and starts systemd-boot there. Neither is signed: these need Secure Boot off.
function Get-EspShellScript($Distro) {
    $marker = $Distro.Live -replace '/', '\'
    @(
        '@echo -off'
        'for %a in 0 1 2 3 4 5 6 7 8 9 A B C D E F 10 11 12 13 14 15 16 17 18 19 1A 1B 1C 1D 1E 1F'
        "  if exist fs%a:\$marker then"
        '    fs%a:'
        "    if exist \EFI\BOOT\$HiddenLoader then"
        "      \EFI\BOOT\$HiddenLoader"
        '    endif'
        '    \EFI\BOOT\BOOTx64.EFI'
        '  endif'
        'endfor')
}

# The ISO's own loader in \EFI\BOOT at $Source, under either name. See Hide-IsoLoader.
function Get-IsoLoader([string]$Source) {
    foreach ($name in 'BOOTX64.EFI', $HiddenLoader) {
        # Not Join-Path, which fails on a drive letter PowerShell hasn't noticed yet.
        $path = [IO.Path]::Combine($Source, $name)
        if (Test-Path -LiteralPath $path) { return $path }
    }
}

# Firmware starts any disk by the first \EFI\BOOT\BOOTX64.EFI it finds, and some make a startup entry for that by themselves.
# With the ISO's own there, an Acer put its "HDD0" entry for HOPINSTALL ahead of the Linux just installed, so every restart
# opened the installer again (issue #41). The installer starts from hop's copy, so this one goes under another name.
# It ends in .efi because Arch's EFI Shell starts it from here, and the shell only starts those.
function Hide-IsoLoader([string]$Source) {
    $path = Join-Path $Source 'BOOTX64.EFI'
    if (-not (Test-Path -LiteralPath $path)) { return }
    $hidden = Join-Path $Source $HiddenLoader
    if (Test-Path -LiteralPath $hidden) { Remove-Item -LiteralPath $hidden -Force }
    Rename-Item -LiteralPath $path -NewName $HiddenLoader -Force
}

function Show-IsoLoader([string]$Source) {
    $hidden = Join-Path $Source $HiddenLoader
    if ((Test-Path -LiteralPath $hidden) -and -not (Test-Path -LiteralPath (Join-Path $Source 'BOOTX64.EFI'))) { Rename-Item -LiteralPath $hidden -NewName 'BOOTX64.EFI' -Force }
}

# What Copy-EspLoader puts on the EFI partition from the installer partition's \EFI\BOOT at $Source, so
# Assert-EspRoom counts the same files. The startup entry starts BOOTX64.EFI, which never loads a 32-bit
# file such as BOOTIA32.EFI or grubia32.efi, so those stay behind: the partition is small.
function Get-EspLoaderFiles($Distro, [string]$Source) {
    if ($Distro -and $Distro.GrubPrefix) {
        Get-Item -LiteralPath (Get-IsoLoader $Source) -Force
        if ($Distro.GrubFile -ne 'BOOTX64.EFI') { Get-Item -LiteralPath (Join-Path $Source $Distro.GrubFile) -Force }
        return
    }
    if ($Distro -and $Distro.EspShell) { return Get-Item -LiteralPath (Join-Path (Split-Path (Split-Path $Source -Parent) -Parent) $Distro.EspShell) -Force }
    Get-ChildItem -LiteralPath $Source -Force -File | Where-Object { $_.Extension -eq '.efi' -and $_.Name -notmatch 'ia32' }
}

# Fills \EFI\hop from the installer partition's \EFI\BOOT at $Source.
function Copy-EspLoader($Distro, [string]$Source, [string]$Folder) {
    New-Item -ItemType Directory -Path $Folder -Force | Out-Null
    if ($Distro.EspShell) {
        Copy-Item -LiteralPath (Get-EspLoaderFiles $Distro $Source).FullName -Destination (Join-Path $Folder 'BOOTX64.EFI') -Force
        Set-Content -LiteralPath (Join-Path $Folder 'startup.nsh') -Encoding ASCII -Value (Get-EspShellScript $Distro)
        return
    }
    foreach ($file in Get-EspLoaderFiles $Distro $Source) {
        Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $Folder $(if ($file.Name -eq $HiddenLoader) { 'BOOTX64.EFI' } else { $file.Name })) -Force
    }
    if ($Distro.GrubPrefix) { Set-GrubPrefix (Join-Path $Folder $Distro.GrubFile) $Distro.GrubPrefix }
    Set-Content -LiteralPath (Join-Path $Folder 'grub.cfg') -Encoding ASCII -Value (Get-EspGrubConfig $Distro)
}

# GRUB starts the first partition it finds with /.disk/info, and hop can't choose the order, so
# a USB installer left plugged in, or another tool's leftovers, could start instead of hop's.
function Get-OtherInstallers {
    foreach ($volume in @(Get-Volume)) {
        if ($volume.DriveType -eq 'CD-ROM' -or $volume.FileSystemLabel -in $InstallerLabels -or -not $volume.Path) { continue }
        $found = try { [IO.File]::Exists("$($volume.Path).disk\info") } catch { $false }
        if (-not $found) { continue }
        $usb = $volume.DriveType -eq 'Removable' -or $(try { ($volume | Get-Partition | Get-Disk).BusType -eq 'USB' } catch { $false })
        $name = if ($volume.DriveLetter) { "drive $($volume.DriveLetter):" } elseif ($volume.FileSystemLabel) { "the $($volume.FileSystemLabel) partition" } else { 'an unnamed partition' }
        [pscustomobject]@{ Name = $name; Usb = $usb }
    }
}

# Puts the installer in the startup menu. Many firmwares (MSI's included) only start
# files from the EFI system partition, and some delete entries that point anywhere
# else, so the installer's signed boot loader is copied to \EFI\hop there. The config
# built into Ubuntu's signed GRUB finds the installer partition by its /.disk/info file,
# on any disk the firmware has started; grub.cfg here is only its last resort, though
# Fedora's GRUB does read it first. So the loader stays on Windows' EFI partition, the one
# this firmware is known to start, wherever Linux goes. Safe to run again: old hop entries
# are replaced. With -HideLoader the firmware can only start it through hop's entry.
function Register-Installer([string]$Name, $Distro, [switch]$HideLoader) {
    Set-Status 'Adding the installer to the startup menu...'
    $installer = Get-HopPartitions | Where-Object { $_.Label -in $InstallerLabels } | Select-Object -First 1
    $letter = if (-not $installer) { $null } elseif ($installer.Letter) { $installer.Letter } else { Get-DriveLetter $installer.Partition }
    if (-not $letter -or -not (Get-IsoLoader "$($letter):\EFI\BOOT")) {
        throw 'The installer partition is missing or incomplete. Undo the changes and install again.'
    }
    # An installer copied by an older build gets what's changed since.
    Update-BootConfig $Distro "$($letter):\"
    $source = "$($letter):\EFI\BOOT"
    Use-Esp {
        param($root)
        Assert-EspRoom $root $source 0 $Distro
        foreach ($old in $EspFolders -ne $EspFolder) {
            $path = Join-Path $root $old
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
        }
        Copy-EspLoader $Distro $source (Join-Path $root $EspFolder)
    }
    Write-Log "Copied the installer's boot loader to \$EspFolder on the EFI system partition."

    foreach ($number in @(Get-FirmwareEntries)) { [Hop.Firmware]::DeleteBootEntry($number) }
    $esp = Get-WindowsEsp
    $sector = (Get-Disk -Number $esp.DiskNumber).LogicalSectorSize
    $number = [Hop.Firmware]::CreateBootEntry("$Name installer $EntryMarker", $esp.PartitionNumber,
        [int64]($esp.Offset / $sector), [int64]($esp.Size / $sector), $esp.Guid, "\$EspFolder\BOOTX64.EFI")
    Write-Log ('Added startup entry Boot{0:X4}.' -f $number)
    # Last, once nothing else can fail. Not managing it isn't worth stopping for.
    try { if ($HideLoader) { Hide-IsoLoader $source } else { Show-IsoLoader $source } } catch { Write-Log "Could not rename the installer's own boot loader: $($_.Exception.Message)" }
    $number
}

function Clear-BootOnce { [Hop.Firmware]::ClearBootNext() }

function Test-FirmwareAccess { [Hop.Firmware]::CheckAccess() }

# The startup entry is added after the disk has changed, so find out now if it can't be.
function Assert-FirmwareAccess {
    try { Test-FirmwareAccess } catch {
        throw "hop can't change this PC's startup menu, so it couldn't start a Linux installer. Nothing has been changed. $($_.Exception.GetBaseException().Message)"
    }
}

# Find out before the disk changes, not at the restart. Anything that gets in the way of trying isn't a refusal.
function Test-BootNextSticks {
    try { [Hop.Firmware]::BootNextSticks() } catch { Write-Log "Could not test the startup menu: $($_.Exception.Message)"; $true }
}

function Set-BootOnce([int]$Number) {
    # Only the next restart goes to the installer; after that Windows is the default again.
    [Hop.Firmware]::SetBootNext($Number)
    Write-Log ('The next restart starts Boot{0:X4}.' -f $Number)
}
