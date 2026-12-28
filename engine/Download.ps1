# --- Official download sources -----------------------------------------

# The Omarchy versions seen installing next to Windows in a virtual PC: see docs/TESTING.md.
$OmarchyTried = @('4.0.*', '4.5.0-rc3', '4.5.0')
# The newest of those, which omarchy.org keeps, for when it offers one hop hasn't tried yet.
$OmarchyKnown = @{ Version = '4.5.0'; Url = 'https://iso.omarchy.org/omarchy-4.5.0-x86.iso'; Sha256 = '5d6288bc57f96f6231719830457582c846a2291985201c36a9a7d1216978b00f' }

# The Linux Mint releases seen installing next to Windows. 27 came with a new installer, and hop went on giving the steps for
# the old one until someone tried it (issue #45), so a new release waits here until it's been tried.
$MintTried = @('27', '27.*')

function Get-WebText([string]$Url, [int]$Seconds = 60, [int]$Attempts = 3) {
    for ($attempt = 1; ; $attempt++) {
        try {
            $content = (Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $Seconds).Content
            if ($content -is [byte[]]) { $content = [Text.Encoding]::UTF8.GetString($content) }
            return $content
        } catch {
            # A Windows whose own choice of TLS a server turns down can still speak plain TLS 1.2.
            $tlsFailed = "$($_.Exception.Message)" -match 'SSL/TLS|secure channel' -or
                ($_.Exception -is [Net.WebException] -and $_.Exception.Status -eq [Net.WebExceptionStatus]::SecureChannelFailure) -or
                ($_.Exception.InnerException -is [Security.Authentication.AuthenticationException])
            if ([Net.ServicePointManager]::SecurityProtocol -eq [Net.SecurityProtocolType]::SystemDefault -and $tlsFailed) {
                Write-Log 'The secure connection failed, so hop uses TLS 1.2 from now on.'
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            }
            if ($attempt -ge $Attempts) { throw }
            Write-Log "Trying $Url again: $($_.Exception.Message)"
            Start-Sleep -Seconds 3
        }
    }
}

# The user's Downloads folder, wherever they have moved it, or a folder on the drive asked for.
function Get-DownloadFolder([string]$Drive) {
    $folder = try { [Hop.Native]::GetDownloadsFolder() } catch { $null }
    if (-not $folder) { $folder = try { (New-Object -ComObject Shell.Application).Namespace('shell:Downloads').Self.Path } catch { $null } }
    if (-not $folder -or -not (Test-Path -LiteralPath $folder)) { $folder = Join-Path $env:USERPROFILE 'Downloads' }
    if ($Drive -and -not $folder.StartsWith("$Drive`:", [StringComparison]::OrdinalIgnoreCase)) { $folder = "$Drive`:\hop" }
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $folder
}

function ConvertTo-Version([string]$Text) {
    if ($Text -notmatch '\.') { $Text += '.0' }
    [version]$Text
}

function Assert-HttpsUrl([string]$Url) {
    $uri = $null
    if (-not $Url -or $Url -match '[\s"''\x00-\x1f]' -or -not [uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https') {
        throw 'Refusing to download from an unexpected address.'
    }
}

function New-Download([string]$Url, [string]$Sha256, [int64]$Size) {
    Assert-HttpsUrl $Url
    [pscustomobject]@{ Url = $Url; Sha256 = $Sha256; Size = $Size; FileName = ([uri]$Url).Segments[-1] }
}

function Resolve-Download($Distro) {
    switch ($Distro.Kind) {
        'ubuntu' {
            # SHA256SUMS lists every point release; take the newest desktop ISO.
            $sums = Get-WebText ($Distro.Base + 'SHA256SUMS')
            $pattern = '(?m)^([0-9a-fA-F]{64}) \*?(' + [regex]::Escape($Distro.Prefix) + '-([\d.]+)-desktop-amd64\.iso)\s*$'
            $best = $null
            foreach ($m in [regex]::Matches($sums, $pattern)) {
                $v = ConvertTo-Version $m.Groups[3].Value
                if (-not $best -or $v -gt $best.Version) { $best = @{ Version = $v; Sha = $m.Groups[1].Value; File = $m.Groups[2].Value } }
            }
            if (-not $best) { throw "Could not find the $($Distro.Name) ISO on $($Distro.Source)." }
            return New-Download ($Distro.Base + $best.File) $best.Sha 0
        }
        'mint' {
            $base = 'https://mirrors.edge.kernel.org/linuxmint/stable/'
            $versions = [regex]::Matches((Get-WebText $base), 'href="(\d+(?:\.\d+)?)/"') |
                ForEach-Object { $_.Groups[1].Value } |
                Sort-Object { ConvertTo-Version $_ } -Descending
            $untried = $null
            foreach ($v in $versions) {
                if (-not @($MintTried | Where-Object { $v -like $_ }).Count) { if (-not $untried) { $untried = $v }; continue }
                try { $sums = Get-WebText "$base$v/sha256sum.txt" } catch { continue }
                $m = [regex]::Match($sums, "(?m)^([0-9a-fA-F]{64}) \*?(linuxmint-[\d.]+-$($Distro.Edition)-64bit\.iso)")
                if (-not $m.Success) { continue }
                $download = New-Download "$base$v/$($m.Groups[2].Value)" $m.Groups[1].Value 0
                if ($untried -and (ConvertTo-Version $untried) -gt (ConvertTo-Version $v)) {
                    Write-Log "Linux Mint $untried is out, which hop hasn't tried, so it gets $v."
                    $download | Add-Member Untried $untried
                }
                return $download
            }
            throw 'Could not find the Linux Mint ISO on the mirror.'
        }
        'pop' {
            # Through Get-WebText, which tries again when the connection drops.
            $build = Get-WebText 'https://api.pop-os.org/builds/24.04/generic' | ConvertFrom-Json
            if ("$($build.sha_sum)" -notmatch '^[0-9a-fA-F]{64}$') { throw 'Could not find the checksum for the Pop!_OS ISO.' }
            return New-Download $build.url $build.sha_sum ([int64]$build.size)
        }
        'elementary' {
            # The link carries an expiring token, so read it from the site each time.
            # elementary does not publish a checksum; the download is HTTPS from their server.
            $m = [regex]::Match((Get-WebText 'https://elementary.io/'), 'https://dl\.elementaryos\.org/[^"''\s<>]+-amd64[^"''\s<>]*\.iso')
            if (-not $m.Success) { throw 'Could not find the download link on elementary.io.' }
            return New-Download $m.Value $null 0
        }
        'zorin' {
            $base = 'https://mirrors.edge.kernel.org/zorinos-isos/'
            $majors = [regex]::Matches((Get-WebText $base), 'href="(\d+)/"') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Descending
            foreach ($major in $majors) {
                try { $sums = Get-WebText "$base$major/SHA256SUMS.txt" } catch { continue }
                # Rereleases of a version are named -r1, -r2 and so on.
                $best = $null
                foreach ($m in [regex]::Matches($sums, '(?m)^([0-9a-fA-F]{64})\s+\*?(Zorin-OS-([\d.]+)-Core-64-bit(?:-r(\d+))?\.iso)\s*$')) {
                    $v = ConvertTo-Version $m.Groups[3].Value
                    $r = if ($m.Groups[4].Success) { [int]$m.Groups[4].Value } else { 0 }
                    if (-not $best -or $v -gt $best.Version -or ($v -eq $best.Version -and $r -gt $best.Revision)) {
                        $best = @{ Version = $v; Revision = $r; Sha = $m.Groups[1].Value; File = $m.Groups[2].Value }
                    }
                }
                if ($best) { return New-Download "$base$major/$($best.File)" $best.Sha 0 }
            }
            throw 'Could not find the Zorin OS ISO on the mirror.'
        }
        'debian' {
            $base = 'https://cdimage.debian.org/debian-cd/current-live/amd64/iso-hybrid/'
            $m = [regex]::Match((Get-WebText ($base + 'SHA256SUMS')), '(?m)^([0-9a-fA-F]{64}) \*?\s*(debian-live-[\d.]+-amd64-gnome\.iso)\s*$')
            if (-not $m.Success) { throw 'Could not find the Debian live ISO on cdimage.debian.org.' }
            return New-Download ($base + $m.Groups[2].Value) $m.Groups[1].Value 0
        }
        'kali' {
            $base = 'https://cdimage.kali.org/current/'
            $m = [regex]::Match((Get-WebText ($base + 'SHA256SUMS')), '(?m)^([0-9a-fA-F]{64}) [ *](kali-linux-[\w.]+-installer-amd64\.iso)\s*$')
            if (-not $m.Success) { throw 'Could not find the Kali Linux installer ISO on cdimage.kali.org.' }
            return New-Download ($base + $m.Groups[2].Value) $m.Groups[1].Value 0
        }
        'fedora' {
            # Fedora's own list has beta releases too, whose version isn't a plain number.
            $best = @(Get-WebText 'https://fedoraproject.org/releases.json' | ConvertFrom-Json) |
                ForEach-Object { $_ } |
                Where-Object { $_.variant -eq $Distro.Edition -and $_.arch -eq 'x86_64' -and $_.version -match '^\d+$' -and $_.link -like '*.iso' } |
                Sort-Object { [int]$_.version } -Descending | Select-Object -First 1
            if (-not $best) { throw "Could not find $($Distro.Name) in the list on fedoraproject.org." }
            if ("$($best.sha256)" -notmatch '^[0-9a-fA-F]{64}$') { throw 'Could not find the checksum for the Fedora ISO.' }
            return New-Download $best.link $best.sha256 ([int64]$best.size)
        }
        'ultramarine' {
            $base = 'https://images.fyralabs.com/isos/ultramarine/'
            $versions = [regex]::Matches((Get-WebText $base), 'href="(\d+)/"') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Descending
            foreach ($v in $versions) {
                $file = "ultramarine-$($Distro.Edition)-$v-live-anaconda-x86_64.iso"
                try { $sums = Get-WebText "$base$v/$file.sha256sum" } catch { continue }
                $m = [regex]::Match($sums, '^[0-9a-fA-F]{64}')
                if ($m.Success) { return New-Download "$base$v/$file" $m.Value 0 }
            }
            throw 'Could not find the Ultramarine ISO on images.fyralabs.com.'
        }
        'cachyos' {
            # cachyos.org and its main mirror only speak TLS 1.3, which Windows 10 can't. Their CDN has
            # the files and the checksums but no folder list, so the first mirror on their download page says which builds exist.
            $builds = [regex]::Matches((Get-WebText 'https://mirror.zyner.org/cachyos/ISO/desktop/'), 'href="(\d{6})/"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Descending
            foreach ($build in $builds) {
                # Their CDN can't be reached from some places (issue #41). The mirror has the same files.
                foreach ($server in 'https://cdn77.cachyos.org/ISO/desktop', 'https://mirror.zyner.org/cachyos/ISO/desktop') {
                    $url = "$server/$build/cachyos-desktop-linux-$build.iso"
                    try { $sums = Get-WebText "$url.sha256" 20 2 } catch { Write-Log "No answer from $(([uri]$server).Host)."; continue }
                    $m = [regex]::Match($sums, '^[0-9a-fA-F]{64}')
                    if ($m.Success) { return New-Download $url $m.Value 0 }
                }
            }
            throw "Could not find the CachyOS ISO on CachyOS's download servers."
        }
        'omarchy' {
            # From 4.5 the name ends in -x86, next to an -aarch64 one.
            $m = [regex]::Match((Get-WebText 'https://omarchy.org/'), 'https://iso\.omarchy\.org/omarchy-(\d+\.\d+\.\d+(?:-rc\d+)?)(?:-x86)?\.iso')
            if (-not $m.Success) { throw 'Could not find the Omarchy ISO on omarchy.org.' }
            # Each version has changed its installer, so only those seen installing next to Windows are taken.
            $version = $m.Groups[1].Value
            if (-not @($OmarchyTried | Where-Object { $version -like $_ }).Count) {
                # A new version can come out any day, so until it's been tried, the last one that was is what installs.
                Write-Log "omarchy.org now offers version $version, which hop hasn't tried, so it gets $($OmarchyKnown.Version)."
                $download = New-Download $OmarchyKnown.Url $OmarchyKnown.Sha256 0
                $download | Add-Member Untried $version
                return $download
            }
            $sum = [regex]::Match((Get-WebText "$($m.Value).sha256"), '^[0-9a-fA-F]{64}')
            if (-not $sum.Success) { throw 'Could not find the checksum for the Omarchy ISO.' }
            return New-Download $m.Value $sum.Value 0
        }
        'nixos' {
            # nixos.org's download page names the channel of the current stable release, and that
            # changes with every release. The channel's .sha256 is at
            # channels.nixos.org/nixos-<release>/latest-nixos-graphical-x86_64-linux.iso.sha256.
            $page = Get-WebText 'https://nixos.org/download/'
            $channels = [regex]::Matches($page, 'https://channels\.nixos\.org/nixos-(\d+\.\d+)/latest-nixos-graphical-x86_64-linux\.iso\.sha256') |
                ForEach-Object { [pscustomobject]@{ Url = $_.Value; Version = [version]$_.Groups[1].Value } } |
                Sort-Object Version -Descending | Select-Object -First 1
            if (-not $channels) { throw 'Could not find the NixOS graphical ISO on nixos.org.' }
            # That file names the current snapshot: <64 hex>  nixos-graphical-<rev>-x86_64-linux.iso.
            # The snapshot itself is at releases.nixos.org/nixos/<release>/nixos-<rev>/, under the same name.
            $sums = Get-WebText $channels.Url
            $m = [regex]::Match($sums, '(?m)^([0-9a-fA-F]{64})[ \t]+\*?(\S+\.iso)[ \t]*$')
            if (-not $m.Success) { throw "Could not parse NixOS ISO checksum from $($channels.Url)." }
            $sha = $m.Groups[1].Value
            $fileName = $m.Groups[2].Value
            $fileMatch = [regex]::Match($fileName, '^nixos-graphical-(\d+\.\d+\.[0-9A-Za-z._-]+)-x86_64-linux\.iso$')
            if (-not $fileMatch.Success) { throw "Could not parse NixOS version from filename $fileName." }
            $fullRev = $fileMatch.Groups[1].Value
            $shortRev = $channels.Version.ToString()
            $url = "https://releases.nixos.org/nixos/$shortRev/nixos-$fullRev/nixos-graphical-$fullRev-x86_64-linux.iso"
            try {
                $check = Get-WebText "$url.sha256"
                $checkMatch = [regex]::Match($check, '(?m)^([0-9a-fA-F]{64})[ \t]+\*?(\S+\.iso)[ \t]*$')
                if (-not $checkMatch.Success) { throw "The NixOS release checksum file at $url.sha256 could not be read." }
                if ($checkMatch.Groups[2].Value -ne $fileName -or $checkMatch.Groups[1].Value -ine $sha) {
                    throw "The NixOS release checksum at $url.sha256 doesn't match the channel's checksum for $fileName."
                }
            } catch {
                if ($_.Exception.Message -like 'The NixOS release checksum*') { throw }
                Write-Log "Could not check the NixOS release checksum at releases.nixos.org: $($_.Exception.Message)"
            }
            return New-Download $url $sha 0
        }
        'arch' {
            $base = 'https://geo.mirror.pkgbuild.com/iso/latest/'
            $m = [regex]::Match((Get-WebText ($base + 'sha256sums.txt')), '(?m)^([0-9a-fA-F]{64}) \*?\s*(archlinux-\d{4}\.\d{2}\.\d{2}-x86_64\.iso)\s*$')
            if (-not $m.Success) { throw 'Could not find the Arch Linux ISO on the mirror.' }
            return New-Download ($base + $m.Groups[2].Value) $m.Groups[1].Value 0
        }
    }
    throw "Unknown system '$($Distro.Id)'."
}

# --- Download ------------------------------------------------------------

function Test-Sha256([string]$Path, [string]$Expected, [IO.Stream]$Stream) {
    Set-Stage 2
    Set-Status 'Checking the download against the official checksum (takes a minute)...'
    # From the handle that holds the file, when there is one: what's checked is then what gets used.
    if ($Stream) { return (Get-StreamSha256 $Stream) -eq $Expected.ToUpperInvariant() }
    try { return ([Hop.FileCheck]::Sha256File($Path)) -eq $Expected.ToUpperInvariant() } catch [Management.Automation.RuntimeException] {
        if ($_.Exception.Message -notlike '*Unable to find type*') { throw }
    }
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Expected.ToUpperInvariant()
}

function Get-StreamSha256([IO.Stream]$Stream) {
    try { return [Hop.FileCheck]::Sha256Stream($Stream) } catch [Management.Automation.RuntimeException] {
        if ($_.Exception.Message -notlike '*Unable to find type*') { throw }
    }
    [void]$Stream.Seek(0, 'Begin')
    $sha = [Security.Cryptography.SHA256]::Create()
    try { ([BitConverter]::ToString($sha.ComputeHash($Stream)) -replace '-', '') } finally { $sha.Dispose() }
}

# The downloaded ISO sits in the Downloads folder, where anything this user runs can write. Held open from the
# checksum until the copy is done, others can still read it, but nothing can change or replace it meanwhile.
function Open-IsoHold([string]$Path) {
    @{ Stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read); Dropped = $false }
}

function Close-IsoHold($Hold) {
    if ($Hold -and $Hold.Stream) { try { $Hold.Stream.Dispose() } catch { }; $Hold.Stream = $null }
}

# Refuses early rather than filling the drive and failing an hour in.
function Assert-DownloadRoom([string]$Path, [int64]$Total, [int64]$Done) {
    $needed = $(if ($Total) { $Total } else { 7GB }) - $Done + 1GB
    $root = [IO.Path]::GetPathRoot($Path)
    $free = ([IO.DriveInfo]$root).AvailableFreeSpace
    if ($free -lt $needed) {
        throw ('The download needs {0:N0} GB free on {1} and only {2:N0} GB is free. Free up some space, choose another drive for the download, or download the ISO yourself and pick "Use an ISO file".' -f ($needed / 1GB), $root, ($free / 1GB))
    }
}

# curl.exe ignores Windows' proxy setting, so pass it on.
function Get-CurlProxy([string]$Url) {
    try {
        $proxy = [Net.WebRequest]::GetSystemWebProxy().GetProxy([uri]$Url)
        if ($proxy -and $proxy.AbsoluteUri -ne ([uri]$Url).AbsoluteUri) { $proxy.AbsoluteUri }
    } catch { }
}

function Get-CurlMessage([int]$Code) {
    switch ($Code) {
        5 { return "Couldn't reach the proxy set in Windows. Check its settings, or try another network, and click Install again; it will pick up where it left off." }
        { $_ -in 6, 7 } { return "Couldn't reach the download server. Check the internet connection and click Install again; it will pick up where it left off." }
        56 { return "The connection dropped, or a work network's proxy refused it. Try another network, or download the ISO yourself and pick ""Use an ISO file""." }
        23 { return "Couldn't save the download. Check the drive has free space and click Install again." }
        28 { return 'The download stalled. Check the internet connection and click Install again; it will pick up where it left off.' }
        { $_ -in 35, 60 } { return "A secure connection to the download server failed. Check this PC's date and time are correct, then click Install again." }
    }
    if ($Code -eq 22) { return 'The download server returned an error. It may be busy, or a proxy may be blocking it. Click Install again later; it will pick up where it left off.' }
    "The download stopped (curl error $Code). Check the internet connection and click Install again; it will pick up where it left off."
}

function Invoke-Curl([string]$Url, [string]$Part, [int64]$Total, [string]$Name, [switch]$NoRevocationCheck) {
    Assert-HttpsUrl $Url
    # -C - resumes a half-finished download if Install is clicked again. The speed limit
    # ends a connection that has quietly died, which --retry then reopens.
    # Its own error message is read straight from stderr, with no file in the user's temp folder.
    $curlArgs = @('-L', '--proto', '=https', '--fail', '--silent', '--show-error', '--retry', '5', '--retry-delay', '5',
        '--connect-timeout', '30', '--speed-limit', '1024', '--speed-time', '120',
        '-C', '-', '-o', "`"$Part`"", '--', "`"$Url`"")
    if ($NoRevocationCheck) { $curlArgs = @('--ssl-no-revoke') + $curlArgs }
    $proxy = Get-CurlProxy $Url
    # An empty -U : means sign in to the proxy as the current Windows user.
    if ($proxy -and $proxy -match '[\s"\x00-\x1f]') { Write-Log "Not using Windows' proxy for this download: its address has a space or quote in it."; $proxy = $null }
    if ($proxy) { $curlArgs = @('--proxy', "`"$proxy`"", '--proxy-anyauth', '-U', ':') + $curlArgs }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = Get-SystemTool 'curl.exe'
    $psi.Arguments = $curlArgs -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardError = $true
    $proc = [Diagnostics.Process]::Start($psi)
    $null = $proc.Handle   # keeps ExitCode readable after the process exits
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $Sync.ChildProcess = $proc   # lets the app stop this exact process if it is closed
    $Sync.ChildPid = $proc.Id
    Set-Status "Downloading $Name..."
    try {
        while (-not $proc.HasExited) {
            if (Test-Path -LiteralPath $Part) {
                $done = (Get-Item -LiteralPath $Part).Length
                # In MB for something small, which in GB would read 0.0 of 0.0. A server that doesn't say the size still gets how far it's got.
                $Sync.Status = if (-not $Total) { 'Downloading {0}... {1:N1} GB so far' -f $Name, ($done / 1GB) }
                    elseif ($Total -lt 1GB) { 'Downloading {0}... {1:N0} of {2:N0} MB' -f $Name, ($done / 1MB), ($Total / 1MB) }
                    else { 'Downloading {0}... {1:N1} of {2:N1} GB' -f $Name, ($done / 1GB), ($Total / 1GB) }
                Set-ByteProgress $done $Total
            }
            Start-Sleep -Milliseconds 700
        }
        $proc.WaitForExit()
        $code = $proc.ExitCode
        if ($code -ne 0) {
            $stderr = try { if ($stderrTask.Wait(2000)) { $stderrTask.Result } else { '' } } catch { '' }
            $said = @($stderr -split '\r?\n' | Where-Object { $_.Trim() }) | Select-Object -Last 1
            if ($said) { Write-Log "curl: $($said.Trim())" }
        }
        $code
    } finally {
        $Sync.ChildProcess = $null
        $Sync.ChildPid = $null   # that number can go to another process now
        try { $proc.Dispose() } catch { }
    }
}

function Test-ServerAnswers([string]$Url) {
    try { [void](Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing -TimeoutSec 60); $true } catch { $false }
}

function Invoke-FastDownload([string]$Url, [string]$Part, [int64]$Total, [string]$Name) {
    try {
        $ok = [Hop.FastDownload]::Download($Url, $Part, $Total, $Name, $Sync)
        if ($ok) { Write-Log "Downloaded $Name over parallel HTTPS connections." }
        elseif ([Hop.FastDownload]::LastProblem) { Write-Log "Nothing arrived over parallel connections ($([Hop.FastDownload]::LastProblem)), so curl takes over." }
        $ok
    } catch {
        $why = $_.Exception.GetBaseException()
        for ($e = $_.Exception; $e; $e = $e.InnerException) {
            if ($e -is [OperationCanceledException]) { throw }
            # What's there stays for the next try, so curl mustn't start over it.
            if ($e -is [Hop.DownloadInterruptedException]) { throw $e.Message }
        }
        Write-Log "Parallel download fell back to curl: $($why.Message)"
        $false
    }
}

function Get-FileSize([string]$Path) {
    if (Test-Path -LiteralPath $Path) { [int64](Get-Item -LiteralPath $Path).Length } else { [int64]0 }
}

# Runs curl until the file is whole. A connection that breaks off is opened again for as long as each try brings in
# more; curl's own --retry covers only some of the ways that happens, and it can even call a short file finished (issue #45).
function Invoke-CurlToEnd($Download, [string]$Part, [int64]$Total) {
    $noRevocation = $false
    $restarted = $false
    $arrived = $false
    $idle = 0
    while ($true) {
        $before = Get-FileSize $Part
        $code = Invoke-Curl $Download.Url $Part $Total $Download.FileName -NoRevocationCheck:$noRevocation
        $size = Get-FileSize $Part
        if ($code -eq 0 -and (-not $Total -or $size -ge $Total)) { return 0 }
        # 22 and 33: the server refused to resume, usually because the partial file is already
        # whole or is from an older link. Start from zero once, but only if the server is
        # answering: 22 is also any HTTP error, and that shouldn't cost gigabytes of progress.
        if ($code -in 22, 33 -and -not $restarted -and $size -gt 0 -and (Test-ServerAnswers $Download.Url)) {
            Write-Log "The server would not resume the download (curl error $code); starting again."
            Remove-Item -LiteralPath $Part -Force
            $restarted = $true
            continue
        }
        # Antivirus and work networks that look inside HTTPS often leave a certificate whose revocation
        # can't be checked. The certificate is still checked, and so is the checksum afterwards.
        if ($code -eq 35 -and -not $noRevocation) {
            Write-Log 'The secure connection failed (curl error 35); trying once without the revocation check.'
            $noRevocation = $true
            continue
        }
        if ($size -gt $before) { $arrived = $true; $idle = 0 } else { $idle++ }
        # 0 with a short file, and the errors of a connection that was lost or can't be made for the moment.
        if ($code -notin 0, 6, 7, 18, 28, 52, 55, 56, 92) { return $code }
        # Nothing has come in at all, so this isn't a connection that comes and goes.
        if (($code -ne 0 -and -not $arrived) -or $idle -ge 4) { return $code }
        Write-Log ('The download broke off at {0:N0} bytes (curl {1}); carrying on from there.' -f $size, $code)
        Set-Status 'The connection dropped. Carrying on from where it was...'
        Start-Sleep -Seconds (5 + 10 * $idle)
    }
}

function Invoke-Download($Download, [string]$Path) {
    Set-Stage 1
    $part = "$Path.part"
    $total = $Download.Size
    $probe = $null
    if ($total -ge 16MB -or -not $total) {
        $probe = try { [Hop.FastDownload]::Probe($Download.Url) } catch { $null }
        if (-not $total -and $probe -and $probe.ContentLength -gt 0) { $total = [int64]$probe.ContentLength }
    }
    if (-not $total) {
        try {
            $head = Invoke-WebRequest -Uri $Download.Url -Method Head -UseBasicParsing -TimeoutSec 60
            $total = [int64]($head.Headers['Content-Length'] | Select-Object -First 1)
        } catch { $total = 0 }
    }
    $hasChunks = Test-Path -LiteralPath "$part.chunks"
    # Part of it is here already, and only this way can carry on with it. Nobody should lose that to a moment offline.
    if ($hasChunks -and -not $probe) { throw "Could not reach $(([uri]$Download.Url).Host). Check the internet connection and click Install again. The download carries on from where it was." }
    $partSize = if (Test-Path -LiteralPath $part) { (Get-Item -LiteralPath $part).Length } else { 0 }
    $done = if ($hasChunks) { 0 } else { $partSize }
    # Bigger than the real file means it came from a different release.
    if ($total -and $partSize -gt $total) {
        Remove-Item -LiteralPath $part -Force
        Remove-Item -LiteralPath "$part.chunks" -Force -ErrorAction SilentlyContinue
        $partSize = 0; $done = 0; $hasChunks = $false
    }
    Assert-DownloadRoom $Path $total $partSize

    $parallelDone = $false
    if ($total -and $done -eq $total -and -not $hasChunks) {
        Write-Log 'Download already complete.'
        $parallelDone = $true
    } elseif ($probe -and $probe.AcceptsRanges -and $total -ge 16MB -and ($done -eq 0 -or $hasChunks)) {
        $fetchUrl = if ($probe.FinalUrl) { $probe.FinalUrl } else { $Download.Url }
        Set-Status "Downloading $($Download.FileName)..."
        $parallelDone = Invoke-FastDownload $fetchUrl $part $total $Download.FileName
    }

    if (-not $parallelDone) {
        # A part made for several connections is its full size from the start, which curl would take for finished.
        if (Test-Path -LiteralPath "$part.chunks") { Remove-Item -LiteralPath "$part.chunks", $part -Force -ErrorAction SilentlyContinue }
        if (-not (Test-Path (Join-Path $env:SystemRoot 'System32\curl.exe'))) {
            Set-Status "Downloading $($Download.FileName)..."
            Start-BitsTransfer -Source $Download.Url -Destination $part
        } else {
            $code = Invoke-CurlToEnd $Download $part $total
            if ($code -ne 0) { throw (Get-CurlMessage $code) }
        }
    }

    $size = (Get-Item -LiteralPath $part).Length
    # Too short is a connection that broke off, and what arrived is still good: the next try carries on from it.
    if ($total -and $size -lt $total) {
        throw ('The connection to the download server keeps breaking off: {0:N1} of {1:N1} GB has arrived. Click Install again; it will pick up where it left off.' -f ($size / 1GB), ($total / 1GB))
    }
    if ($total -and $size -ne $total) {
        Remove-Item -LiteralPath $part -Force
        Remove-Item -LiteralPath "$part.chunks" -Force -ErrorAction SilentlyContinue
        throw ('The download came out the wrong size ({0:N0} bytes, expected {1:N0}). Click Install to download it again.' -f $size, $total)
    }
    Move-Item -LiteralPath $part -Destination $Path -Force
}

# With no checksum to go on, this is what stops a web page saved as an ISO being used again and again.
function Test-IsoFile([string]$Path, [IO.Stream]$Stream = $null) {
    $opened = $null
    $source = if ($Stream) { $Stream } else { $opened = [IO.File]::OpenRead($Path); $opened }
    try {
        if ($source.Length -lt 32774) { return $false }
        [void]$source.Seek(32769, 'Begin')
        $bytes = New-Object byte[] 5
        $source.Read($bytes, 0, 5) -eq 5 -and [Text.Encoding]::ASCII.GetString($bytes) -ceq 'CD001'
    } finally { if ($opened) { $opened.Dispose() } }
}

# Returns the ISO held open (see Open-IsoHold), checked through that same handle. The caller closes it.
function Get-Iso($Download, [string]$Path) {
    if (Test-Path -LiteralPath $Path) {
        $hold = Open-IsoHold $Path
        try {
            $good = if ($Download.Sha256) { Test-Sha256 $Path $Download.Sha256 $hold.Stream } else { Test-IsoFile $Path $hold.Stream }
            if ($good) {
                Write-Log "Using the copy already in $Path"
                return $hold
            }
            Close-IsoHold $hold
        } catch {
            Close-IsoHold $hold
            throw
        }
        Write-Log 'The file already downloaded is damaged; downloading it again.'
        Remove-Item -LiteralPath $Path -Force
    }
    Invoke-Download $Download $Path
    $hold = Open-IsoHold $Path
    try {
        if ($Download.Sha256) {
            if (-not (Test-Sha256 $Path $Download.Sha256 $hold.Stream)) {
                Close-IsoHold $hold
                Remove-Item -LiteralPath $Path -Force
                throw 'The downloaded file is damaged (checksum does not match). Click Install to download it again.'
            }
            Write-Log 'Checksum matches the official one.'
        } else {
            if (-not (Test-IsoFile $Path $hold.Stream)) {
                Close-IsoHold $hold
                Remove-Item -LiteralPath $Path -Force
                throw 'What downloaded isn''t an ISO. A network filter or a busy server may have sent a web page instead. Click Install to try again.'
            }
            Write-Log 'This project does not publish a checksum. The file came over a secure HTTPS connection from its official server.'
        }
    } catch {
        Close-IsoHold $hold
        throw
    }
    $hold
}
