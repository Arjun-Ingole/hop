<#
    hop engine. Loaded into an in-process PowerShell runspace by hop.exe,
    which passes $Sync (a synchronized hashtable) for progress: Status, Percent,
    Stage and Log.

    How it works (what a USB installer does, but on the internal disk):
      1. Download the official ISO and check its checksum.
      2. Shrink the chosen drive and make room for Linux plus a small FAT32 "HOPINSTALL" partition.
      3. Copy the ISO's files onto HOPINSTALL.
      4. Add a UEFI boot entry for HOPINSTALL and boot it once on the next restart.
    The Linux installer then runs from HOPINSTALL and installs into the room made.

    The catalog says how each system's live ISO finds its files, and a chosen ISO has
    to be Ubuntu-style ("casper"). No file in the ISO may be 4 GB or larger (FAT32
    limit). Both are checked before the disk is touched.
#>

$ErrorActionPreference = 'Stop'

# This app used to be called LinuxHop. What those builds left on a PC is still
# recognised, so it can be used or undone; only the new names are ever written.
# Not $env:ProgramData, because the account's own settings can change that for an elevated process too.
$ProgramData = [Environment]::GetFolderPath('CommonApplicationData')
$StateDir = Join-Path $ProgramData 'hop'
$StatePath = Join-Path $StateDir 'state.json'
$LogDir = Join-Path $StateDir 'logs'
$LogPath = Join-Path $LogDir ('hop-{0:yyyy-MM-dd}.log' -f (Get-Date))
$LegacyStatePath = Join-Path $ProgramData 'LinuxHop\state.json'
$InstallerLabel = 'HOPINSTALL'
$InstallerLabels = @($InstallerLabel, 'LINUXHOP')
$LiveLabel = 'HOPLIVE'     # the second partition, for a live image FAT32 can't hold
$BootLabel = 'LINUXBOOT'
$RootLabel = 'LINUXROOT'
$SharedLabel = 'SHARED'   # an installer partition kept for Linux's sake, emptied, and no longer hop's
$EspFolder = 'EFI\hop'   # on Windows' EFI partition
$HiddenLoader = 'HOPX64.EFI'   # what BOOTX64.EFI on the installer partition is called once hop has its own copy
$EspFolders = @($EspFolder, 'EFI\linuxhop')
$EntryMarker = '(hop)'
$EntryMarkers = @($EntryMarker, '(LinuxHop)')
$EntryPattern = '\((hop|LinuxHop)\)'
$WindowsReserve = 8GB    # free space Windows keeps on top of what it already uses
$MinLinuxGB = 25
$ShrinkMargin = 1GB       # kept between what's planned and how far Windows says it can shrink a drive

# Whatever this Windows offers, which on Windows 11 includes TLS 1.3. Get-WebText falls back on TLS 1.2 alone if that fails.
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::SystemDefault } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 }
# Work proxies usually want the Windows sign-in, which isn't sent unless asked for.
try { [Net.WebRequest]::DefaultWebProxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials } catch { }

# --- Progress reporting -------------------------------------------------
# Stages match the checklist in the app: 0 check PC, 1 download, 2 check
# download, 3 make room, 4 copy installer, 5 startup menu.

function Write-Log([string]$Message) {
    $line = '{0:HH:mm:ss}  {1}' -f (Get-Date), $Message
    [void]$Sync.Log.Add($line)
    # The log outlives the app, for bug reports. Failing to write it must never stop an install.
    try {
        if (-not (Test-Path -LiteralPath $LogDir)) {
            # hop.exe made the folder as it started, so this is only if it's been deleted since.
            if (-not (Test-Path -LiteralPath $StateDir)) { [void][Hop.StateFolder]::Protect($StateDir, $true) }
            New-Item -ItemType Directory -Path $LogDir | Out-Null
        }
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
    } catch { }
}

function Set-Status([string]$Message, [int]$Percent = -1) {
    $Sync.Status = $Message
    $Sync.Percent = $Percent
    Write-Log $Message
}

function Set-Stage([int]$Stage) {
    $Sync.Stage = $Stage
    $Sync.Percent = -1
    $Sync.Bytes = 0
    $Sync.TotalBytes = 0
}

function Set-ByteProgress([int64]$Done, [int64]$Total) {
    $Sync.Bytes = $Done
    $Sync.TotalBytes = $Total
    $Sync.Percent = if ($Total -gt 0) { [int][math]::Min([double]100, 100.0 * $Done / $Total) } else { -1 }
}

# Always by full path in System32, so a file of the same name in Downloads or PATH is never run elevated.
function Get-SystemTool([string]$Name) { Join-Path $env:SystemRoot "System32\$Name" }

$LinuxSignatures = @('ext', 'btrfs', 'xfs', 'luks', 'lvm', 'swap')   # from [Hop.DiskProbe]
$EspType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
$BasicDataType = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'

# --- Request-scoped read-only snapshot cache -----------------------------
# Caches Storage/CIM/firmware reads within a single read-only query (such as Get-StartupInfo or
# Get-Warnings). Cleared in finally so cached disk facts are never used to decide a write or delete.
$script:ReadCache = $null

function Use-ReadCache([scriptblock]$Action) {
    if ($null -ne $script:ReadCache) { return (& $Action) }
    $script:ReadCache = @{}
    try { & $Action } finally { $script:ReadCache = $null }
}

function Get-CachedDisks {
    if ($null -eq $script:ReadCache) { return @(Get-Disk) }
    if (-not $script:ReadCache.ContainsKey('Disks')) { $script:ReadCache['Disks'] = @(Get-Disk) }
    $script:ReadCache['Disks']
}

function Get-CachedDisk([int]$Number) {
    if ($null -ne $script:ReadCache) {
        $found = @(Get-CachedDisks | Where-Object Number -eq $Number) | Select-Object -First 1
        if ($found) { return $found }
    }
    Get-Disk -Number $Number
}

function Get-CachedPartitions([int]$DiskNumber) {
    if ($null -eq $script:ReadCache) { return @(Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue) }
    $key = "Parts:$DiskNumber"
    if (-not $script:ReadCache.ContainsKey($key)) {
        $script:ReadCache[$key] = @(Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue)
    }
    $script:ReadCache[$key]
}

function Get-CachedAllPartitions {
    if ($null -eq $script:ReadCache) { return @(Get-Partition -ErrorAction SilentlyContinue) }
    if (-not $script:ReadCache.ContainsKey('AllParts')) {
        $script:ReadCache['AllParts'] = @(Get-Partition -ErrorAction SilentlyContinue)
    }
    $script:ReadCache['AllParts']
}

function New-VolumeIndex($Volumes) {
    $byLetter = @{}
    $byPath = @{}
    $real = $false
    foreach ($v in @($Volumes)) {
        if (-not $v) { continue }
        if ($v.Path -and $v.Path -like '\\?\Volume*') { $real = $true }
        if ($v.DriveLetter -and $v.DriveLetter -ne [char]0) { $byLetter[([string]$v.DriveLetter).ToUpperInvariant()] = $v }
        foreach ($p in @($v.Path, $v.UniqueId)) {
            if ($p) { $byPath[($p.TrimEnd('\') + '\').ToLowerInvariant()] = $v }
        }
    }
    [pscustomobject]@{ All = @($Volumes); ByLetter = $byLetter; ByPath = $byPath; IsReal = $real }
}

function Get-CachedVolumeIndex {
    if ($null -eq $script:ReadCache) { return New-VolumeIndex @(Get-Volume -ErrorAction SilentlyContinue) }
    if (-not $script:ReadCache.ContainsKey('Volumes')) {
        $script:ReadCache['Volumes'] = New-VolumeIndex @(Get-Volume -ErrorAction SilentlyContinue)
    }
    $script:ReadCache['Volumes']
}

function Find-VolumeInIndex($Index, $Partition) {
    if (-not $Partition) { return $null }
    if ($Index -and $Index.IsReal -and $Partition.PSObject.Properties['AccessPaths']) {
        $letter = if ($Partition.DriveLetter -and $Partition.DriveLetter -ne [char]0) { ([string]$Partition.DriveLetter).ToUpperInvariant() } else { '' }
        if ($letter -and $Index.ByLetter.ContainsKey($letter)) { return $Index.ByLetter[$letter] }
        foreach ($ap in @($Partition.AccessPaths)) {
            if (-not $ap) { continue }
            $norm = ($ap.TrimEnd('\') + '\').ToLowerInvariant()
            if ($Index.ByPath.ContainsKey($norm)) { return $Index.ByPath[$norm] }
        }
        return $null
    }
    try { $Partition | Get-Volume -ErrorAction SilentlyContinue } catch { $null }
}

function Get-CachedBootEntries {
    if ($null -eq $script:ReadCache) { return @(Get-BootEntries) }
    if (-not $script:ReadCache.ContainsKey('BootEntries')) { $script:ReadCache['BootEntries'] = @(Get-BootEntries) }
    $script:ReadCache['BootEntries']
}
