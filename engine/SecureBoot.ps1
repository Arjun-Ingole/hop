# --- Will Secure Boot let this system start? -----------------------------
# Firmware that refuses a boot loader says nothing and starts Windows instead, so this is
# worked out before the disk changes, from the ISO's own files and the PC's trusted list.

function Test-SecureBoot {
    try { [bool](Confirm-SecureBootUEFI) } catch { $false }
}

# An EFI program's signature table as text, where certificate names can be read. Empty when unsigned.
function Get-EfiSignature([string]$Path) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 64 -or $bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { return '' }
    [int64]$pe = [BitConverter]::ToInt32($bytes, 0x3C)
    [int64]$header = $pe + 24
    if ($pe -lt 0 -or $header + 2 -gt $bytes.Length) { return '' }
    # The certificate table is the fifth data directory, which starts later in 64-bit programs.
    [int64]$directories = $header + $(if ([BitConverter]::ToUInt16($bytes, [int]$header) -eq 0x20B) { 112 } else { 96 })
    if ($directories + 40 -gt $bytes.Length) { return '' }
    [int64]$offset = [BitConverter]::ToUInt32($bytes, [int]($directories + 32))
    [int64]$size = [BitConverter]::ToUInt32($bytes, [int]($directories + 36))
    if ($size -le 0 -or $offset -lt 0 -or $offset + $size -gt $bytes.Length) { return '' }
    [Text.Encoding]::GetEncoding(28591).GetString($bytes, [int]$offset, [int]$size)
}

# Microsoft's third-party certificates named in a signature or the PC's list: the 2011 one, the 2023 one, or both.
function Get-UefiAuthorities([string]$Text) {
    @([regex]::Matches($Text, 'Microsoft (?:Corporation )?UEFI CA \d{4}') | ForEach-Object { $_.Value } | Sort-Object -Unique)
}

# The certificates this PC's firmware trusts, as text. Null if it won't say.
function Get-SecureBootDb {
    try { [Text.Encoding]::GetEncoding(28591).GetString((Get-SecureBootUEFI -Name db).Bytes) } catch { $null }
}

# Where the ISO's menu says the first kernel is. Memory testers also use the linux command.
function Get-IsoKernelPath([string]$Root) {
    # Fedora keeps its menu in grub2, and writes ($root) before its paths. NixOS's menu is in EFI\BOOT instead.
    $menu = @('boot\grub\grub.cfg', 'boot\grub2\grub.cfg', 'EFI\BOOT\grub.cfg') | ForEach-Object { Join-Path $Root $_ } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $menu) { return }
    $text = Get-Content -LiteralPath $menu -Raw
    $m = [regex]::Match($text, '(?m)^\s*linux(?:efi)?\s+(?:\(\$root\))?(/(?!boot/memtest)\S+)')
    if (-not $m.Success) { return }
    # Omarchy 4.5 names its kernel through a variable, vmlinuz-${live_kernel}, which its menu sets first and changes only on a Mac.
    $path = $m.Groups[1].Value
    foreach ($set in [regex]::Matches($text, '(?m)^\s*set\s+(\w+)=["'']?([^"''\s]+)')) {
        $path = $path.Replace('${' + $set.Groups[1].Value + '}', $set.Groups[2].Value)
    }
    Join-Path $Root ($path.TrimStart('/') -replace '/', '\')
}

# The kernel the ISO's menu starts first.
function Get-IsoKernel([string]$Root) {
    $path = Get-IsoKernelPath $Root
    if ($path -and (Test-Path -LiteralPath $path)) { $path }
}

function Get-SecureBootAdvice {
    $advice = "Turn off Secure Boot in this PC's BIOS settings, then open hop and install again."
    if (Test-BitLockerOn) { $advice += ' Have your BitLocker recovery key ready first, because Windows may ask for it.' }
    $advice
}

# Where each maker tends to keep it. Models differ, so these only say where to look first.
function Get-SecureBootPlace {
    $maker = try { (Get-CimInstance Win32_ComputerSystem).Manufacturer } catch { '' }
    switch -Regex ($maker) {
        'Micro-Star|MSI' { return 'On MSI PCs it''s usually under **Settings**, then **Security**.' }
        'ASUS' { return 'On ASUS PCs it''s usually under **Boot**. If you can''t turn it off, set **OS Type** to **Other OS**.' }
        'Acer' { return 'On Acer PCs it''s usually under **Boot**, and you may have to set a supervisor password under **Security** first.' }
        'Lenovo' { return 'On Lenovo PCs it''s usually under **Security**.' }
        'Hewlett|HP' { return 'On HP PCs it''s usually under **Security** or **Advanced**, in **Secure Boot Configuration**.' }
        'Dell' { return 'On Dell PCs it''s usually under **Boot Configuration** or **Secure Boot**.' }
        'Gigabyte' { return 'On Gigabyte PCs it''s usually under **Boot** or **BIOS**.' }
    }
    'It''s usually under **Security** or **Boot**.'
}

function Get-SecureBootSteps {
    $notes = @('Save your work first. Nothing on your disk changes.')
    if (Test-BitLockerOn) { $notes += 'hop pauses BitLocker for this restart. Have your recovery key ready anyway, at account.microsoft.com/devices/recoverykey.' }
    [pscustomobject]@{
        Steps = @(
            '**Restart to BIOS** opens this PC''s settings.'
            "Find **Secure Boot** and set it to **Disabled**. $(Get-SecureBootPlace)"
            '**Save and exit**, often with **F10**. Windows starts again.'
            'Open hop again and carry on.'
        )
        Notes = $notes
    }
}

# Turning Secure Boot off makes BitLocker ask for its key, unless it's paused first.
function Restart-ToBios {
    if (Test-BitLockerOn) { [void](Suspend-BitLockerForSetup) }
    # Not all firmware lets Windows do this, as in a virtual PC, where it fails straight away with error 203.
    try { Invoke-Shutdown '/r', '/fw', '/t', '0' } catch {
        Write-Log $_.Exception.Message
        throw "Windows can't open the BIOS on this PC."
    }
}

# Why Secure Boot would stop the ISO mounted at $Root, or nothing if it shouldn't.
function Get-SecureBootProblem([string]$Root) {
    if (-not (Test-SecureBoot)) { return }
    $signature = Get-EfiSignature (Join-Path $Root 'EFI\BOOT\BOOTX64.EFI')
    if (-not $signature) { return "This ISO's boot loader isn't signed, so Secure Boot won't start it. $(Get-SecureBootAdvice)" }

    $authorities = @(Get-UefiAuthorities $signature)
    $db = Get-SecureBootDb
    # Only a list that names Microsoft is one this was able to read. Stopping an install on anything less would be a guess.
    if ($authorities.Count -and $db -and $db.Contains('Microsoft') -and -not @($authorities | Where-Object { $db.Contains($_) }).Count) {
        # The newer certificate, which this PC hasn't been given yet. That isn't a BIOS option: an update adds it.
        $trusted = @(Get-UefiAuthorities $db)
        if (@($authorities | Where-Object { $_ -match '2023' }).Count -and @($trusted | Where-Object { $_ -match '2011' }).Count -and -not @($trusted | Where-Object { $_ -match '2023' }).Count) {
            return "This ISO's boot loader is signed with Microsoft's newer 2023 certificate, and this PC's Secure Boot only has the older 2011 one so far. Install the latest Windows updates and restart, or update this PC's BIOS, which adds the new one, then open hop again. Otherwise: $(Get-SecureBootAdvice)"
        }
        return "This PC's Secure Boot doesn't trust this ISO's boot loader, which is signed by $($authorities -join ' and '). Some BIOS settings have an option to allow Microsoft's third-party certificate; turn it on if yours does. Otherwise: $(Get-SecureBootAdvice)"
    }

    $kernel = Get-IsoKernel $Root
    if ($kernel -and -not (Get-EfiSignature $kernel)) {
        return "This system's Linux kernel isn't signed, so it won't start with Secure Boot on. $(Get-SecureBootAdvice)"
    }
}

# Before a long download, for systems known not to start with Secure Boot on.
function Assert-SecureBootAllows($Distro) {
    if ($Distro.SecureBootOff -and (Test-SecureBoot)) {
        throw "$($Distro.Name) doesn't start with Secure Boot on. $(Get-SecureBootAdvice)"
    }
}
