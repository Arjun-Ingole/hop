# A plain-text report to paste into a GitHub issue: the PC, the disk layout, the startup
# menu and the log. No serial numbers, and the user and computer names are taken out.

function Add-ReportSection($Lines, [string]$Title, [scriptblock]$Read) {
    $Lines.Add('')
    $Lines.Add("## $Title")
    try { foreach ($line in @(& $Read)) { $Lines.Add([string]$line) } }
    catch { $Lines.Add("(could not read: $($_.Exception.Message))") }
}

function Remove-PersonalNames([string]$Text) {
    # The person signed in can be someone else from the account hop runs as, when an administrator's password was typed.
    $signedIn = try { [string](Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).UserName } catch { '' }
    # The name and its domain each on their own too, as either can appear without the other.
    $names = @($env:USERPROFILE, $signedIn, $env:USERNAME, $env:USERDOMAIN, $env:COMPUTERNAME) + @($signedIn -split '\\')
    # Longest first, so a profile path goes before the name inside it. Very short names would hide ordinary words.
    foreach ($name in @($names | Where-Object { $_ -and $_.Length -ge 2 } | Sort-Object -Unique | Sort-Object Length -Descending)) {
        $Text = $Text -ireplace [regex]::Escape($name), '<hidden>'
    }
    # A work OneDrive is named after the organisation, and Microsoft accounts can shorten the Users folder name.
    $Text = $Text -ireplace 'OneDrive - [^\\/\r\n]+', 'OneDrive - <hidden>'
    $Text = $Text -ireplace '(?m)(?<=\\Users\\)(?!(?:Public|Default|Default User|All Users)(?:[\\/"'')\s]|$))[^\\/\r\n"'')]+', '<hidden>'
    # A folder a Linux names after its machine ID, on the EFI partition.
    $Text = $Text -ireplace '\b[0-9a-f]{32}\b', '<id>'
    # Credentials or expiring tokens in logged download and proxy addresses.
    $Text = $Text -ireplace '(https?://)[^/\s@]+@', '$1<hidden>@'
    $Text -ireplace '(https?://[^\s?"'')]+)\?[^\s"'')]+', '$1?<hidden>'
}

function Get-Report {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("hop $($Sync.Version)")

    Add-ReportSection $lines 'PC' {
        $os = Get-CimInstance Win32_OperatingSystem
        $pc = Get-CimInstance Win32_ComputerSystem
        "Windows: $($os.Caption) build $($os.BuildNumber)"
        "Model: $($pc.Manufacturer) $($pc.Model)"
        "Memory: $([math]::Round($pc.TotalPhysicalMemory / 1GB)) GB"
        "Firmware: $(if (Test-Uefi) { 'UEFI' } else { 'Legacy BIOS' }), Secure Boot $(if (Test-SecureBoot) { 'on' } else { 'off or unknown' })"
    }
    Add-ReportSection $lines 'hop' {
        "Status: $(Get-InstallStatus)"
        $state = Read-State
        if ($state) {
            "Distro: $($state.DistroId), $($state.LinuxGB) GB, copied: $($state.Copied), restarted: $($state.RestartedAt)"
            "Target: $($state.TargetKind) $($state.TargetLetter) at $($state.TargetOffset), on the Windows disk: $($state.OnWindowsDisk), alongside finds it: $($state.AlongsideOk)"
        }
    }
    Add-ReportSection $lines 'Disk' {
        $c = Get-WindowsPartition
        $disk = Get-Disk -Number $c.DiskNumber
        "$($disk.FriendlyName), $($disk.BusType), $($disk.PartitionStyle), $([math]::Round($disk.Size / 1GB)) GB, $($disk.LogicalSectorSize)-byte sectors"
        # On the PCs where this can't be worked out, the partitions below matter most.
        try {
            # A report has to come quickly, so it takes Windows' answer only if it's there.
            $space = Get-SpaceInfo '' 10 -Join
            "$env:SystemDrive free $([math]::Floor((Get-Volume -DriveLetter $env:SystemDrive.TrimEnd(':')).SizeRemaining / 1GB)) GB, can shrink to $([math]::Ceiling($space.MinSize / 1GB)) GB, usable $($space.UsableGB) GB"
        } catch { "(could not measure C: $($_.Exception.Message))" }
        "Storage controllers: $(@(Get-StorageControllers) -join ', ')"
        "Last file Windows can't move: $(Get-ShrinkBlocker $null 10 -Reuse). Make room: $(Get-RoomPhase)"
        foreach ($p in Get-Partition -DiskNumber $c.DiskNumber | Sort-Object Offset) {
            $volume = try { $p | Get-Volume -ErrorAction SilentlyContinue } catch { $null }
            $signature = try { [Hop.DiskProbe]::ReadSignature($p.DiskNumber, [int64]$p.Offset) } catch { 'unread' }
            '{0,2}  {1,8:N1} GB at {2,8:N1} GB  {3}  {4} {5} {6}' -f $p.PartitionNumber, ($p.Size / 1GB), ($p.Offset / 1GB), $p.GptType, $volume.FileSystemType, $volume.FileSystemLabel, $signature
        }
    }
    Add-ReportSection $lines 'Drives' {
        foreach ($row in Get-DriveTargets) {
            "$($row.Title), $($row.DiskName), $($row.DiskGB) GB disk, about $($row.UsableGB) GB usable. $($row.Blocker)"
        }
        foreach ($disk in Get-Disk | Where-Object Number -ne (Get-WindowsPartition).DiskNumber) {
            "Disk $($disk.Number): $($disk.BusType), $($disk.PartitionStyle), $([math]::Round($disk.Size / 1GB)) GB, $($disk.HealthStatus)"
        }
    }
    Add-ReportSection $lines 'EFI partition' {
        Use-Esp {
            param($root)
            $volume = [IO.DriveInfo]$root
            "$([math]::Round($volume.TotalSize / 1MB)) MB, $([math]::Floor($volume.AvailableFreeSpace / 1MB)) MB free"
            foreach ($item in @(@(Get-EspFolderSizes $root) + @(Get-EspTopSizes $root) | Where-Object { $_ } | Sort-Object Bytes -Descending | Select-Object -First 20)) { '{0}  {1:N1} MB' -f $item.Name, ($item.Bytes / 1MB) }
        }
    }
    Add-ReportSection $lines 'Every disk' {
        foreach ($disk in Get-Disk) { "Disk $($disk.Number): $($disk.BusType), $($disk.PartitionStyle), $([math]::Round($disk.Size / 1GB)) GB, $(@(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue).Count) partitions, $($disk.HealthStatus)" }
    }
    Add-ReportSection $lines 'Secure Boot' {
        "Trusted: $((Get-UefiAuthorities (Get-SecureBootDb)) -join ', ')"
    }
    Add-ReportSection $lines 'Startup menu' {
        $order = ([Hop.Firmware]::BootOrderNumbers() | ForEach-Object { '{0:X4}' -f $_ }) -join ' '
        $next = [Hop.Firmware]::BootNext()
        "BootCurrent $('{0:X4}' -f [Hop.Firmware]::BootCurrent()), BootNext $(if ($null -eq $next) { 'not set' } else { '{0:X4}' -f $next }), BootOrder $order"
        # Where each one starts from, so whose it is shows at a glance.
        $where = @{}
        foreach ($p in @(Get-Partition -ErrorAction SilentlyContinue)) {
            if (-not $p.Guid) { continue }
            $label = try { ($p | Get-Volume -ErrorAction SilentlyContinue).FileSystemLabel } catch { $null }
            $where[[string]$p.Guid] = "disk $($p.DiskNumber) partition $($p.PartitionNumber)$(if ($label) { " $label" })"
        }
        foreach ($entry in [Hop.Firmware]::ListEntries()) {
            $on = if (-not $entry.PartitionGuid) { '' } elseif ($where[$entry.PartitionGuid]) { "  on $($where[$entry.PartitionGuid])" } else { "  on $($entry.PartitionGuid), not on this PC's disks" }
            'Boot{0:X4}  {1}  {2}{3}' -f $entry.Number, $entry.Description, $entry.Path, $on
        }
    }
    Add-ReportSection $lines 'Log' {
        if (Test-Path -LiteralPath $LogPath) { Get-Content -LiteralPath $LogPath -Tail 200 } else { @($Sync.Log) }
    }
    Remove-PersonalNames ($lines -join [Environment]::NewLine)
}
