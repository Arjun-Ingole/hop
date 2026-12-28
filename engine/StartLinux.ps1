# --- Starting the Linux that's here ------------------------------------------
# Some firmware keeps only the startup entries it made itself. On an Acer, Linux's own entry was gone after the install,
# and neither its BIOS nor its boot menu listed Linux (issue #41). Its boot loader is still on the disk, though, and
# such a PC does follow a one-time start. So hop finds the loader, adds the entry back if it's missing, and restarts into it once.

$LoaderNames = @{
    arch = 'Arch Linux'; cachyos = 'CachyOS'; debian = 'Debian'; elementary = 'elementary OS'; fedora = 'Fedora'; kali = 'Kali Linux'
    limine = 'Linux'; linuxmint = 'Linux Mint'; nixos = 'NixOS'; pop = 'Pop!_OS'; ubuntu = 'Linux'; zorin = 'Zorin OS'
}

# The file in an \EFI folder that starts Linux: the signed shim first, which loads the rest, then the boot loader itself.
function Select-LoaderFile([string[]]$Names) {
    $able = @($Names | Where-Object { $_ -match $LinuxLoaderPattern -and $_ -notmatch '(ia32|aa64|arm64|riscv64)' })
    foreach ($first in '^shim', '^grub', '^systemd-boot', '^refind', '^limine') {
        $found = $able | Where-Object { $_ -match $first } | Sort-Object Length, { $_ } | Select-Object -First 1
        if ($found) { return $found }
    }
}

# Every folder under \EFI at $Root with a Linux boot loader in it, other than Windows' and hop's own. $Own is for an EFI
# partition that only Linux uses: there, the loader any firmware starts by itself is Linux's too.
function Get-LoaderFolders([string]$Root, [switch]$Own) {
    $skip = @('Microsoft', 'Boot') + @($EspFolders + $ShrinkFolder | ForEach-Object { Split-Path $_ -Leaf })
    $efi = [IO.Path]::Combine($Root, 'EFI')
    if (-not [IO.Directory]::Exists($efi)) { return }
    $found = @(foreach ($path in [IO.Directory]::GetDirectories($efi)) {
        $folder = [IO.Path]::GetFileName($path)
        if ($folder -in $skip) { continue }
        $file = Select-LoaderFile @([IO.Directory]::GetFiles($path) | ForEach-Object { [IO.Path]::GetFileName($_) })
        if (-not $file) { continue }
        $config = [IO.Path]::Combine($path, 'grub.cfg')
        $ids = @(if ([IO.File]::Exists($config)) { [regex]::Matches([IO.File]::ReadAllText($config), '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}') | ForEach-Object { $_.Value } })
        [pscustomobject]@{ Folder = $folder; Path = "\EFI\$folder\$file"; Ids = $ids; Time = [IO.File]::GetLastWriteTimeUtc([IO.Path]::Combine($path, $file)) }
    })
    if (-not $found.Count -and $Own) {
        $fallback = [IO.Path]::Combine($efi, 'BOOT', 'BOOTX64.EFI')
        if ([IO.File]::Exists($fallback)) { $found = @([pscustomobject]@{ Folder = 'Boot'; Path = '\EFI\BOOT\BOOTX64.EFI'; Ids = @(); Time = [IO.File]::GetLastWriteTimeUtc($fallback) }) }
    }
    $found
}

# How each Linux on this PC starts, the likeliest first. Only read when someone asks: it opens Windows' EFI partition.
function Get-LinuxStarts {
    $state = Read-State
    $casper = @()
    $linux = @(foreach ($disk in @(Get-CachedDisks)) {
        $partitions = @(Get-CachedPartitions $disk.Number)
        if ($state) { $casper = @(Get-CasperPartition $state $partitions | ForEach-Object { $_.Guid }) }
        Get-LinuxPartitions $partitions | Where-Object { $_.Guid -notin $casper }
    })
    if (-not $linux.Count) { return }
    # An encrypted one's own ID says nothing about the system inside it.
    $here = @($linux | ForEach-Object { Get-FileSystemUuid $_ })
    $allKnown = $here -notcontains $null
    $entries = @(try { Get-CachedBootEntries } catch { Write-Log "Could not read startup entries: $($_.Exception.Message)" })
    $entries = @($entries | Where-Object { $_.PartitionGuid -and $_.Path -and $_.Description -notmatch $EntryPattern -and $_.Path -notlike '\EFI\Microsoft\*' })
    $before = @(if ($state) { $state.LoadersBefore })

    $places = New-Object Collections.ArrayList
    $windowsEsp = try { Get-WindowsEsp } catch { $null }
    if ($windowsEsp) {
        $folders = try { @(Use-Esp { param($root) Get-LoaderFolders $root }) } catch { Write-Log "Could not look for Linux on the EFI system partition: $($_.Exception.Message)"; @() }
        foreach ($folder in $folders) { [void]$places.Add(@{ Partition = $windowsEsp; Loader = $folder }) }
    }
    # The EFI partition hop makes for some systems, by its name.
    foreach ($disk in @(Get-CachedDisks)) {
        foreach ($partition in @(Get-CachedPartitions $disk.Number)) {
            if ($windowsEsp -and $partition.Guid -eq $windowsEsp.Guid) { continue }
            $volume = Get-VolumeOf $partition
            if (-not $volume -or $volume.FileSystemLabel -ne $BootLabel -or -not $volume.Path) { continue }
            $folders = try { @(Get-LoaderFolders $volume.Path -Own) } catch { Write-Log "Could not look inside ${BootLabel}: $($_.Exception.Message)"; @() }
            foreach ($folder in $folders) { [void]$places.Add(@{ Partition = $partition; Loader = $folder }) }
        }
    }

    $found = @(foreach ($place in $places) {
        $loader = $place.Loader
        # Left by a Linux that's gone: its menu looks for a partition that isn't here.
        $belongs = @($loader.Ids | Where-Object { $_ -in $here }).Count -gt 0
        if ($loader.Ids.Count -and -not $belongs -and $allKnown) { continue }
        # The installer's own entry knows best which file it starts.
        $entry = $entries | Where-Object { $_.PartitionGuid -eq $place.Partition.Guid -and (Get-EspFolderName $_.Path) -eq $loader.Folder -and ($_.Path -match $LinuxLoaderPattern -or $_.Path -eq $loader.Path) } | Select-Object -First 1
        $path = if ($entry) { $entry.Path } else { $loader.Path }
        $isNew = $state -and $state.PSObject.Properties.Name -contains 'LoadersBefore' -and $path -notin $before
        $name = if ($isNew -and $state.Distro) { [string]$state.Distro } elseif ($entry) { $entry.Description } elseif ($LoaderNames[$loader.Folder]) { $LoaderNames[$loader.Folder] } else { 'Linux' }
        [pscustomobject]@{ Name = $name; Path = $path; Partition = $place.Partition; Number = $(if ($entry) { [int]$entry.Number }); Sure = $belongs; New = [bool]$isNew; Time = $loader.Time }
    })
    # On an EFI partition hop doesn't look into, such as the one on a disk Linux has to itself.
    $esps = @(foreach ($disk in @(Get-CachedDisks)) { Get-CachedPartitions $disk.Number })
    foreach ($entry in @(Get-LinuxLoaders @(Get-CachedDisks | ForEach-Object { $_.Number }))) {
        if ($places | Where-Object { $_.Partition.Guid -eq $entry.PartitionGuid }) { continue }
        if ($windowsEsp -and $entry.PartitionGuid -eq $windowsEsp.Guid) { continue }
        $partition = $esps | Where-Object Guid -eq $entry.PartitionGuid | Select-Object -First 1
        if ($partition) { $found += [pscustomobject]@{ Name = $entry.Description; Path = $entry.Path; Partition = $partition; Number = [int]$entry.Number; Sure = $false; New = $false; Time = [datetime]::MinValue } }
    }
    $found | Sort-Object @{ e = 'Sure'; Descending = $true }, @{ e = 'New'; Descending = $true }, @{ e = 'Time'; Descending = $true } | ForEach-Object {
        [pscustomobject]@{
            Name = $_.Name; Path = $_.Path; Number = $_.Number; Partition = $_.Partition
            Listed = $null -ne $_.Number
            Selection = "$($_.Partition.DiskNumber):$($_.Partition.Guid)|$($_.Path)"
        }
    }
}

# What to try if Windows opens again instead.
function Get-LinuxStartHelp($Start) {
    $key = Get-BootMenuKey
    $maker = "$((Get-ComputerSystemInfo).Manufacturer)"
    $steps = @("Restart and keep tapping **$key** as the PC powers on, then choose **$($Start.Name)** if it's there.")
    if ($maker -match 'Acer|Gateway|Packard Bell') {
        $shown = ($Start.Path.TrimStart('\') -split '\\') -join '** > **'
        $steps += "In the BIOS (**F2** as it powers on), set a **Supervisor Password** under **Security**. Then **Select an UEFI file as trusted for executing** can be chosen: pick **$shown**, give it a name, and save. That's what puts Linux in an Acer's boot menu for good."
    } else {
        $steps += 'In the BIOS, look for **Boot Order Lock** and turn it off, and put Linux first in the boot order if it''s listed.'
    }
    if (Test-SecureBoot) { $steps += 'If a security error shows, Linux may need **Secure Boot** off, which is in the BIOS too.' }
    $steps
}

function Get-LinuxStartInfo {
    Use-ReadCache {
        $starts = @(Get-LinuxStarts)
        [pscustomobject]@{
            Starts = @($starts | Select-Object Name, Listed, Selection)
            Help   = @(if ($starts.Count) { Get-LinuxStartHelp $starts[0] })
        }
    }
}

# Restarts into Linux once. The startup order stays as it is, so the restart after that goes where it goes now.
function Start-Linux([string]$Selection) {
    $start = @(Get-LinuxStarts | Where-Object { $_.Selection -ceq $Selection }) | Select-Object -First 1
    if (-not $start) { throw 'What starts Linux on this PC has changed, so nothing was done. Go back and try again.' }
    Set-Status "Getting ready to start $($start.Name)..."
    [void](Suspend-BitLockerForSetup)
    $number = $start.Number
    if ($null -eq $number) {
        $sector = (Get-Disk -Number $start.Partition.DiskNumber).LogicalSectorSize
        $number = [Hop.Firmware]::CreateBootEntry($start.Name, $start.Partition.PartitionNumber,
            [int64]($start.Partition.Offset / $sector), [int64]($start.Partition.Size / $sector), $start.Partition.Guid, $start.Path)
        Write-Log ('Added startup entry Boot{0:X4} for {1}, which was missing: {2}.' -f $number, $start.Name, $start.Path)
    }
    Set-BootOnce $number
    if ([Hop.Firmware]::BootNext() -ne $number) {
        try { Clear-BootOnce } catch { Write-Log "Could not forget the one-time start: $($_.Exception.Message)" }
        throw "This PC's firmware didn't keep hop's request to start $($start.Name). Restart and keep tapping $(Get-BootMenuKey) as the PC powers on, then choose it."
    }
    try { Invoke-Shutdown '/r', '/t', '0' } catch {
        # With no restart, the one-time start would wait for whichever came next, however much later.
        try { Clear-BootOnce } catch { Write-Log "Could not forget the one-time start: $($_.Exception.Message)" }
        throw
    }
}
