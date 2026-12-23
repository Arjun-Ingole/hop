# --- NixOS ---------------------------------------------------------------
# NixOS's live initrd mounts the ISO by its own volume label, which isn't
# HOPINSTALL. It comes zstd-compressed, so hop unpacks it, rewrites the one
# fstab line that names the label, and compresses it again. One that isn't
# compressed is changed in place instead, keeping its size.

# The initrd files the copied boot menu starts. If the menu can't be read,
# it looks for them in the boot store instead.
function Get-NixosInitrdFiles([string]$Root) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $files = New-Object 'System.Collections.Generic.List[string]'
    $menu = Join-Path $Root 'EFI\BOOT\grub.cfg'
    if (Test-Path -LiteralPath $menu) {
        $text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($menu))
        foreach ($match in [regex]::Matches($text, '(?m)^\s*initrd(?:efi)?\s+(?:\(\$root\))?[\/\\]?(\S+)')) {
            $relative = ($match.Groups[1].Value.Trim('"', "'") -replace '/', '\').TrimStart('\')
            if (-not $relative) { continue }
            $path = Join-Path $Root $relative
            if ($seen.Add($path)) { [void]$files.Add($path) }
        }
    }
    if (-not $files.Count) {
        $store = Join-Path $Root 'boot\nix\store'
        if (Test-Path -LiteralPath $store) {
            foreach ($item in @(Get-ChildItem -LiteralPath $store -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*-initrd-linux-*' })) {
                $path = if ($item.PSIsContainer) { Join-Path $item.FullName 'initrd' } else { $item.FullName }
                if ((Test-Path -LiteralPath $path) -and $seen.Add($path)) { [void]$files.Add($path) }
            }
        }
    }
    @($files)
}

# Rewrites the line that mounts the live ISO, in every *-initrd-fstab entry.
# Returns $true if it changed anything, and $false if it already pointed at hop.
function Update-NixosInitrdFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { throw "NixOS's initrd is missing: $Path" }
    $raw = [IO.File]::ReadAllBytes($Path)
    # A zstd frame starts with these magic numbers: the cpio archive inside is what changes.
    $zstd = $raw.Length -ge 4 -and $raw[0] -eq 0x28 -and $raw[1] -eq 0xB5 -and $raw[2] -eq 0x2F -and $raw[3] -eq 0xFD
    # Not written as an if expression: that would unroll the array into millions of single bytes.
    $bytes = $raw
    if ($zstd) { $bytes = [Hop.Zstd]::Decompress($raw) }
    $length = [int64]$bytes.Length
    # The ISO's own label changes with each release, so the pattern only fixes what's around it.
    $isoMount = '(?m)^/dev/disk/by-label/\S+ /iso iso9660 x-initrd\.mount 0 0$'
    $newLine = "/dev/disk/by-label/$InstallerLabel /iso vfat x-initrd.mount 0 0"
    $position = [int64]0
    $fstabCount = 0
    $changed = $false
    $alignMask = [int64](-4)

    while ($true) {
        # The initrd is several cpio archives joined together, with zero padding between them.
        while ($position -lt $length -and $bytes[[int]$position] -eq 0) { $position++ }
        if ($position -ge $length) { break }
        if ($length - $position -lt 110) {
            throw "NixOS's initrd has a damaged archive header at byte $position."
        }
        $magic = [Text.Encoding]::ASCII.GetString($bytes, [int]$position, 6)
        if ($magic -ne '070701' -and $magic -ne '070702') {
            throw "NixOS's initrd has an unexpected archive header at byte $position."
        }
        $header = [Text.Encoding]::ASCII.GetString($bytes, [int]$position, 110)
        try {
            $fileSize = [Convert]::ToInt64($header.Substring(54, 8), 16)
            $nameSize = [Convert]::ToInt64($header.Substring(94, 8), 16)
        } catch {
            throw "NixOS's initrd has a damaged archive header at byte $position."
        }
        if ($nameSize -lt 1 -or $nameSize -gt 4096 -or $fileSize -lt 0) {
            throw "NixOS's initrd has a damaged archive header at byte $position."
        }
        $nameStart = $position + 110
        $dataStart = ($nameStart + $nameSize + 3) -band $alignMask
        $dataEnd = $dataStart + $fileSize
        if (($nameStart + $nameSize) -gt $length -or $dataStart -gt $length -or $dataEnd -gt $length) {
            throw "NixOS's initrd is cut short at byte $position."
        }
        $name = [Text.Encoding]::GetEncoding(28591).GetString($bytes, [int]$nameStart, [int]($nameSize - 1)).TrimEnd([char]0)
        if ($name -ne 'TRAILER!!!' -and $name -like '*-initrd-fstab') {
            $fstabCount++
            $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes, [int]$dataStart, [int]$fileSize)
            if ($text.Contains($newLine)) {
                # It already points at hop's installer partition, so there's nothing to do.
            } elseif ($text -match $isoMount) {
                $updated = $text -replace $isoMount, $newLine
                $pad = [int]($fileSize - $updated.Length)
                if ($pad -lt 0) { throw "NixOS's initrd fstab entry no longer fits its archive slot." }
                if ($pad -gt 0) { $updated += [string]::new([char]10, $pad) }
                $encoded = [Text.Encoding]::GetEncoding(28591).GetBytes($updated)
                if ($encoded.Length -ne $fileSize) { throw "NixOS's initrd fstab entry no longer fits its archive slot." }
                [Array]::Copy($encoded, 0, $bytes, [int]$dataStart, $encoded.Length)
                $changed = $true
            } else {
                throw "NixOS's initrd fstab entry doesn't have the live ISO mount line hop knows, so hop can't point it at the installer partition."
            }
        }
        $next = ($dataEnd + 3) -band $alignMask
        # The last archive doesn't always carry its final alignment padding.
        if ($next -gt $length) { $next = $length }
        if ($next -le $position) { throw "NixOS's initrd has a damaged archive at byte $position." }
        $position = $next
    }
    if ($fstabCount -eq 0) {
        throw "NixOS's initrd has no fstab entry to adjust, so hop can't point it at the installer partition."
    }
    if ($changed) {
        $item = Get-Item -LiteralPath $Path -Force
        $item.IsReadOnly = $false
        # Kept out of an if expression, which would unroll the array into millions of single bytes.
        if ($zstd) { [IO.File]::WriteAllBytes($Path, [Hop.Zstd]::Compress($bytes)) }
        else { [IO.File]::WriteAllBytes($Path, $bytes) }
        Write-Log "Adjusted NixOS's initrd to mount the installer partition ($(Split-Path $Path -Leaf))."
    }
    $changed
}

# Updates every initrd the copied NixOS boot menu starts. Returns how many
# files changed; any failure throws so the install rolls back.
function Update-NixosInitrd([string]$Root) {
    $files = @(Get-NixosInitrdFiles $Root)
    if (-not $files.Count) {
        throw "hop couldn't find NixOS's initrd on the installer partition."
    }
    $changed = 0
    foreach ($path in $files) {
        if (-not (Test-Path -LiteralPath $path)) {
            throw "NixOS's boot menu needs $($path.Substring($Root.Length).TrimStart('\')), which isn't on the installer partition."
        }
        if (Update-NixosInitrdFile $path) { $changed++ }
    }
    $changed
}
