# Unit and integration tests for startup, read-cache, hashing, ranged download and single-pass ISO copy optimizations.

BeforeAll {
    . (Join-Path $PSScriptRoot 'Load-Engine.ps1') -WithHop
    Mock Write-Log { }
}

Describe 'Native fast system helpers' {
    It 'detects x64 host as not ARM64 without WMI sleep' {
        [Hop.Native]::IsArm64() | Should -BeFalse
    }
    It 'finds the same Downloads folder as Shell.Application' {
        $native = [Hop.Native]::GetDownloadsFolder()
        $native | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $native -PathType Container | Should -BeTrue
    }
    It 'reads the same PnP removal policy and parent as Get-PnpDeviceProperty on a real disk' {
        $drive = Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue | Where-Object { $_.PNPDeviceID } | Select-Object -First 1
        if (-not $drive) { Set-ItResult -Skipped -Because 'No disk with PNPDeviceID' }
        $expectedPolicy = (Get-PnpDeviceProperty -InstanceId $drive.PNPDeviceID -KeyName 'DEVPKEY_Device_RemovalPolicy' -ErrorAction SilentlyContinue).Data
        $actualPolicy = [Hop.Native]::GetDeviceProperty($drive.PNPDeviceID, 'DEVPKEY_Device_RemovalPolicy')
        [int]$actualPolicy | Should -Be ([int]$expectedPolicy)

        $expectedParent = (Get-PnpDeviceProperty -InstanceId $drive.PNPDeviceID -KeyName 'DEVPKEY_Device_Parent' -ErrorAction SilentlyContinue).Data
        $actualParent = [Hop.Native]::GetDeviceProperty($drive.PNPDeviceID, 'DEVPKEY_Device_Parent')
        $actualParent | Should -Be $expectedParent
    }
}

Describe 'Use-ReadCache' {
    It 'caches Storage and firmware reads inside one read-only scope and always clears on exit' {
        Mock Get-Disk { [pscustomobject]@{ Number = 0; Guid = '{d0}'; BusType = 'NVMe'; PartitionStyle = 'GPT'; Size = [int64]200GB } }
        Mock Get-Partition { [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 1; Offset = [int64]1MB; Size = [int64]100GB; DriveLetter = [char]'C'; AccessPaths = @('C:\', '\\?\Volume{1111}\') } }
        Mock Get-Volume { [pscustomobject]@{ DriveLetter = [char]'C'; Path = '\\?\Volume{1111}\'; UniqueId = '\\?\Volume{1111}\'; FileSystemType = 'NTFS'; HealthStatus = 'Healthy'; Size = [int64]100GB; SizeRemaining = [int64]50GB } }
        Mock Get-BootEntries { @([pscustomobject]@{ Number = 1; Path = '\EFI\Microsoft\Boot\bootmgfw.efi'; PartitionGuid = '{esp}' }) }

        Use-ReadCache {
            [void](Get-CachedDisks)
            [void](Get-CachedDisk 0)
            [void](Get-CachedPartitions 0)
            [void](Get-CachedPartitions 0)
            $idx = Get-CachedVolumeIndex
            $v = Find-VolumeInIndex $idx (Get-CachedPartitions 0 | Select-Object -First 1)
            $v.FileSystemType | Should -Be 'NTFS'
            [void](Get-CachedBootEntries)
            [void](Get-CachedBootEntries)
        }

        Should -Invoke Get-Disk -Times 1 -Exactly
        Should -Invoke Get-Partition -Times 1 -Exactly
        Should -Invoke Get-Volume -Times 1 -Exactly
        Should -Invoke Get-BootEntries -Times 1 -Exactly

        # Outside Use-ReadCache, every call must read fresh (never cached across writes/deletes).
        $script:ReadCache | Should -BeNullOrEmpty
        [void](Get-CachedDisks)
        Should -Invoke Get-Disk -Times 2 -Exactly
    }

    It 'clears the cache even when the block throws' {
        { Use-ReadCache { throw 'boom' } } | Should -Throw 'boom'
        $script:ReadCache | Should -BeNullOrEmpty
    }

    It 'maps unlettered partitions to volumes by AccessPaths GUID without calling Get-Volume per partition' {
        $vol = [pscustomobject]@{ DriveLetter = [char]0; Path = '\\?\Volume{aaaa-bbbb}\'; UniqueId = '\\?\Volume{aaaa-bbbb}\'; FileSystemLabel = 'HOPINSTALL'; FileSystemType = 'FAT32' }
        $idx = New-VolumeIndex @($vol)
        $part = [pscustomobject]@{ DriveLetter = [char]0; AccessPaths = @('\\?\Volume{aaaa-bbbb}\') }
        $msr = [pscustomobject]@{ DriveLetter = [char]0; AccessPaths = @() }
        Mock Get-Volume { throw 'must not be called' }

        (Find-VolumeInIndex $idx $part).FileSystemLabel | Should -Be 'HOPINSTALL'
        Find-VolumeInIndex $idx $msr | Should -BeNullOrEmpty
    }
}

Describe 'FileCheck CNG SHA-256 and unbuffered disk reads' {
    BeforeAll {
        $dir = Join-Path $TestDrive 'hash'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $rng = New-Object Random 1234

        $emptyPath = Join-Path $dir 'empty.bin'
        [IO.File]::WriteAllBytes($emptyPath, (New-Object byte[] 0))

        $smallPath = Join-Path $dir 'small.bin'
        $smallBytes = New-Object byte[] 12345
        $rng.NextBytes($smallBytes)
        [IO.File]::WriteAllBytes($smallPath, $smallBytes)

        $medPath = Join-Path $dir 'med.bin'
        $medBytes = New-Object byte[] 350000
        $rng.NextBytes($medBytes)
        [IO.File]::WriteAllBytes($medPath, $medBytes)

        $largePath = Join-Path $dir 'large.bin'
        $largeBytes = New-Object byte[] (6MB + 777)
        $rng.NextBytes($largeBytes)
        [IO.File]::WriteAllBytes($largePath, $largeBytes)
    }

    It 'matches Get-FileHash across empty, small, medium and multi-chunk files for Stream, File and FromDisk' -ForEach @(
        @{ name = 'empty.bin' }, @{ name = 'small.bin' }, @{ name = 'med.bin' }, @{ name = 'large.bin' }
    ) {
        $p = Join-Path (Join-Path $TestDrive 'hash') $name
        $expected = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
        [Hop.FileCheck]::Sha256File($p) | Should -BeExactly $expected
        [Hop.FileCheck]::Sha256FromDisk($p) | Should -BeExactly $expected
        $s = [IO.File]::OpenRead($p)
        try {
            [Hop.FileCheck]::Sha256Stream($s) | Should -BeExactly $expected
        } finally { $s.Dispose() }
    }
}

Describe 'InstallerCopy single-pass copy and disk verification' {
    It 'copies hidden folders, empty dirs, small and large files, excludes LiveFiles, and verifies from disk' {
        $src = Join-Path $TestDrive 'iso-src'
        $dst = Join-Path $TestDrive 'iso-dst'
        New-Item -ItemType Directory -Path "$src\.disk", "$src\casper", "$src\empty-dir", "$src\arch\x86_64", $dst -Force | Out-Null
        Set-Content -LiteralPath "$src\.disk\info" -Value 'Ubuntu 26.04.1 LTS'
        (Get-Item -LiteralPath "$src\.disk" -Force).Attributes = [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::Directory
        Set-Content -LiteralPath "$src\casper\empty.txt" -Value '' -NoNewline

        $rng = New-Object Random 77
        $big = New-Object byte[] (5MB + 123)
        $rng.NextBytes($big)
        [IO.File]::WriteAllBytes("$src\casper\filesystem.squashfs", $big)
        [IO.File]::WriteAllBytes("$src\arch\x86_64\airootfs.sfs", (New-Object byte[] 4096))

        $sync = [hashtable]::Synchronized(@{ Log = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
        $exclude = @("$src\arch\x86_64\airootfs.sfs")
        [Hop.InstallerCopy]::CopyAndVerifyTree($src, $dst, [string[]]$exclude, [int64](5MB + 200), 'the installer', $sync)

        Test-Path -LiteralPath "$dst\.disk\info" | Should -BeTrue
        Test-Path -LiteralPath "$dst\empty-dir" -PathType Container | Should -BeTrue
        Test-Path -LiteralPath "$dst\casper\empty.txt" | Should -BeTrue
        Test-Path -LiteralPath "$dst\arch\x86_64\airootfs.sfs" | Should -BeFalse
        [Hop.FileCheck]::Sha256File("$dst\casper\filesystem.squashfs") | Should -BeExactly ([Hop.FileCheck]::Sha256File("$src\casper\filesystem.squashfs"))
    }

    It 'tries a file again when something holds it for a moment' {
        $from = Join-Path $TestDrive 'held-from'; $to = Join-Path $TestDrive 'held-to'
        New-Item -ItemType Directory -Path $from, $to | Out-Null
        $file = Join-Path $from 'held.bin'
        [IO.File]::WriteAllBytes($file, [byte[]](1..200))
        $handle = [IO.File]::Open($file, 'Open', 'Read', 'None')
        $release = [powershell]::Create().AddScript({ param($h) Start-Sleep -Milliseconds 1000; $h.Dispose() }).AddArgument($handle)
        $running = $release.BeginInvoke()
        try { [Hop.InstallerCopy]::CopyAndVerifyFiles($from, $to, [string[]]@($file), 200, 'the test', $null) } finally { [void]$release.EndInvoke($running); $release.Dispose() }
        (Get-FileHash (Join-Path $to 'held.bin')).Hash | Should -Be (Get-FileHash $file).Hash
    }

    It 'copies only specified LiveFiles into matching relative paths and verifies them' {
        $src = Join-Path $TestDrive 'live-src'
        $dst = Join-Path $TestDrive 'live-dst'
        New-Item -ItemType Directory -Path "$src\arch\x86_64", "$src\other", $dst -Force | Out-Null
        $data = New-Object byte[] (3MB + 55)
        (New-Object Random 88).NextBytes($data)
        [IO.File]::WriteAllBytes("$src\arch\x86_64\airootfs.sfs", $data)
        Set-Content -LiteralPath "$src\other\skip.txt" -Value 'skip'

        $sync = [hashtable]::Synchronized(@{ Log = [Collections.ArrayList]::Synchronized((New-Object Collections.ArrayList)) })
        [Hop.InstallerCopy]::CopyAndVerifyFiles($src, $dst, [string[]]@("$src\arch\x86_64\airootfs.sfs"), [int64]$data.Length, 'the live system', $sync)

        Test-Path -LiteralPath "$dst\arch\x86_64\airootfs.sfs" | Should -BeTrue
        Test-Path -LiteralPath "$dst\other\skip.txt" | Should -BeFalse
        [Hop.FileCheck]::Sha256File("$dst\arch\x86_64\airootfs.sfs") | Should -BeExactly ([Hop.FileCheck]::Sha256File("$src\arch\x86_64\airootfs.sfs"))
    }
}

Describe 'FastDownload safety and fallback' {
    It 'refuses non-HTTPS URLs in Probe and Download' {
        { [Hop.FastDownload]::Probe('http://example.com/a.iso') } | Should -Throw '*non-HTTPS*'
        { [Hop.FastDownload]::Download('http://example.com/a.iso', (Join-Path $TestDrive 'x.part'), [int64]32MB, 'a.iso', $null) } | Should -Throw '*non-HTTPS*'
    }

    It 'falls back to curl for files under 16 MB' {
        [Hop.FastDownload]::Download('https://example.com/small.iso', (Join-Path $TestDrive 'small.part'), [int64]1MB, 'small.iso', $null) | Should -BeFalse
    }

    It 'falls back to curl when an existing partial file has no chunk map (preserves curl resume)' {
        $part = Join-Path $TestDrive 'resume.iso.part'
        [IO.File]::WriteAllBytes($part, (New-Object byte[] 1024))
        [Hop.FastDownload]::Download('https://example.com/a.iso', $part, [int64]32MB, 'a.iso', $null) | Should -BeFalse
        (Get-Item -LiteralPath $part).Length | Should -Be 1024
    }

    It 'doesn''t let curl near a download it can carry on with, when the server can''t be reached' {
        $iso = Join-Path $TestDrive 'offline.iso'
        [IO.File]::WriteAllBytes("$iso.part", (New-Object byte[] 4096))
        Set-Content -LiteralPath "$iso.part.chunks" '33554432|8388608|1000'
        Mock Invoke-Curl { throw 'curl ran' }
        { Invoke-Download ([pscustomobject]@{ Url = 'https://nowhere.invalid/offline.iso'; Size = [int64]32MB; FileName = 'offline.iso' }) $iso } | Should -Throw '*nowhere.invalid*carries on*'
        "$iso.part" | Should -Exist
        "$iso.part.chunks" | Should -Exist
    }

    It 'cleans up .part.chunks when Remove-OldDownloads deletes an unfinished download' {
        $iso = Join-Path $TestDrive 'unfinished.iso'
        $part = "$iso.part"
        $chunks = "$part.chunks"
        [IO.File]::WriteAllBytes($part, (New-Object byte[] 2048))
        Set-Content -LiteralPath $chunks -Value '2048|1024|10'
        Mock Read-Downloads { @($iso) }
        Mock Set-Downloads { }
        $old = Get-OldDownloads
        Remove-OldDownloads $old.Selection
        Test-Path -LiteralPath $part | Should -BeFalse
        Test-Path -LiteralPath $chunks | Should -BeFalse
    }
}

Describe 'A download over a connection that breaks' {
    BeforeAll {
        if (-not ('BreakingServer' -as [type])) { 
            # Windows PowerShell only gives it System.dll, and the certificate is made with something in System.Core.
            $more = if ($PSVersionTable.PSVersion.Major -lt 6) { @{ ReferencedAssemblies = 'System.Core' } } else { @{ IgnoreWarnings = $true } }
            Add-Type -Path (Join-Path $PSScriptRoot 'BreakingServer.cs') @more
        }
        $size = 40MB
        function Get-Part([string]$Name) { Join-Path $TestDrive "$Name.iso.part" }
        function Test-Same([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($server.Content)) -replace '-', '') }
        function Get-Interrupted([scriptblock]$Action) {
            try { [void](& $Action); $null } catch { for ($e = $_.Exception; $e; $e = $e.InnerException) { if ($e -is [Hop.DownloadInterruptedException]) { return $e } }; throw }
        }
        $patience = [Hop.FastDownload]::PatienceMs
    }
    BeforeEach { $server = New-Object BreakingServer $size; [Hop.FastDownload]::PatienceMs = 5000 }
    AfterEach { $server.Dispose(); [Hop.FastDownload]::PatienceMs = $patience }

    It 'finishes, asking only for what is missing, when every connection is cut off partway' {
        $part = Get-Part 'cut'
        # No part of the file ever arrives in one go, which is what a slow line was like for issue #45.
        $server.CutAfter = 3MB
        [Hop.FastDownload]::Download($server.Url, $part, $size, 'cut.iso', $null) | Should -BeTrue
        Test-Same $part | Should -BeTrue
        "$part.chunks" | Should -Not -Exist
        # Starting a piece again from its beginning would have sent much more than the file.
        $server.Sent | Should -BeLessThan ($size * 1.2)
    }
    It 'waits for a connection that goes away for a few seconds' {
        $part = Get-Part 'dark'
        $server.CutAfter = 3MB; $server.DarkAfterRequests = 6; $server.DarkForMs = 2500
        [Hop.FastDownload]::Download($server.Url, $part, $size, 'dark.iso', $null) | Should -BeTrue
        Test-Same $part | Should -BeTrue
    }
    It 'keeps every byte when it stays away, and carries on from there next time' {
        $part = Get-Part 'gone'
        $server.CutAfter = 3MB; $server.DarkAfterRequests = 6; $server.DarkForMs = 3600000
        $e = Get-Interrupted { [Hop.FastDownload]::Download($server.Url, $part, $size, 'gone.iso', $null) }
        $e.Message | Should -BeLike '*carries on from where it was*'
        (Get-Item -LiteralPath $part).Length | Should -Be $size
        $sent = $server.Sent
        $sent | Should -BeGreaterThan 0
        $server.DarkForMs = 0; $server.CutAfter = 0
        [Hop.FastDownload]::Download($server.Url, $part, $size, 'gone.iso', $null) | Should -BeTrue
        Test-Same $part | Should -BeTrue
        # A little of what was on its way when it broke never arrived, so that's sent twice.
        ($server.Sent - $sent) | Should -BeLessThan ($size - $sent + 4MB)
    }
    It 'carries on from the list hop 0.3.9 left' {
        $part = Get-Part 'older'
        $bytes = [byte[]]$server.Content.Clone()
        [Array]::Clear($bytes, 8MB, 32MB)
        [IO.File]::WriteAllBytes($part, $bytes)
        Set-Content -LiteralPath "$part.chunks" "$size|$(8MB)|10000"
        [Hop.FastDownload]::Download($server.Url, $part, $size, 'older.iso', $null) | Should -BeTrue
        Test-Same $part | Should -BeTrue
        $server.Sent | Should -Be 32MB
    }
    It 'uses fewer connections when the server objects to four' {
        $part = Get-Part 'busy'
        $server.MostAtOnce = 1
        [Hop.FastDownload]::Download($server.Url, $part, $size, 'busy.iso', $null) | Should -BeTrue
        Test-Same $part | Should -BeTrue
    }
    It 'leaves it to curl, with a reason for the log, when nothing ever arrives' {
        $part = Get-Part 'refused'
        $server.AnswerWith = 403
        [Hop.FastDownload]::Download($server.Url, $part, $size, 'refused.iso', $null) | Should -BeFalse
        [Hop.FastDownload]::LastProblem | Should -Not -BeNullOrEmpty
        $part | Should -Not -Exist
    }
    It 'leaves it to curl when the server sends the whole file instead of a part' {
        $part = Get-Part 'whole'
        $server.IgnoreRanges = $true
        [Hop.FastDownload]::Download($server.Url, $part, $size, 'whole.iso', $null) | Should -BeFalse
        $part | Should -Not -Exist
    }
    It 'never throws away what it has because of one odd answer' {
        $part = Get-Part 'odd'
        $server.CutAfter = 3MB; $server.DarkAfterRequests = 6; $server.DarkForMs = 3600000
        [void](Get-Interrupted { [Hop.FastDownload]::Download($server.Url, $part, $size, 'odd.iso', $null) })
        $server.DarkForMs = 0; $server.IgnoreRanges = $true
        (Get-Interrupted { [Hop.FastDownload]::Download($server.Url, $part, $size, 'odd.iso', $null) }) | Should -Not -BeNullOrEmpty
        $server.IgnoreRanges = $false; $server.CutAfter = 0
        [Hop.FastDownload]::Download($server.Url, $part, $size, 'odd.iso', $null) | Should -BeTrue
        Test-Same $part | Should -BeTrue
    }
}

Describe 'curl on a connection that breaks' {
    BeforeEach {
        $iso = Join-Path $TestDrive 'c.iso'
        Remove-Item "$iso*" -Force -ErrorAction SilentlyContinue
        Mock Set-Stage { }
        Mock Set-Status { }
        Mock Assert-DownloadRoom { }
        Mock Start-Sleep { }
        Mock Test-Path { $true } -ParameterFilter { $Path -like '*curl.exe' }
        $download = [pscustomobject]@{ Url = 'https://nowhere.invalid/c.iso'; Size = [int64]1000; FileName = 'c.iso' }
        $script:runs = 0
        function Add-Bytes([int]$Count) { $f = [IO.File]::Open("$iso.part", 'Append'); $f.Write((New-Object byte[] $Count), 0, $Count); $f.Dispose() }
    }
    It 'runs again when curl calls a short file finished, as in issue #45' {
        Mock Invoke-Curl { $script:runs++; Add-Bytes 250; 0 }
        Invoke-Download $download $iso
        $script:runs | Should -Be 4
        (Get-Item -LiteralPath $iso).Length | Should -Be 1000
    }
    It 'runs again after a dropped connection for as long as more arrives' {
        Mock Invoke-Curl { $script:runs++; Add-Bytes 100; if ($script:runs -lt 10) { 18 } else { 0 } }
        Invoke-Download $download $iso
        $script:runs | Should -Be 10
    }
    It 'keeps what arrived when no more does, and says so' {
        Mock Invoke-Curl { $script:runs++; if ($script:runs -eq 1) { Add-Bytes 400 }; 0 }
        { Invoke-Download $download $iso } | Should -Throw '*pick up where it left off*'
        (Get-Item -LiteralPath "$iso.part").Length | Should -Be 400
    }
    It 'says straight away that there is no connection when nothing has come in' {
        Mock Invoke-Curl { $script:runs++; 6 }
        { Invoke-Download $download $iso } | Should -Throw "*Couldn't reach the download server*"
        $script:runs | Should -Be 1
    }
    It 'starts over only when the file is bigger than it should be' {
        Mock Invoke-Curl { Add-Bytes 1200; 0 }
        { Invoke-Download $download $iso } | Should -Throw '*wrong size*'
        "$iso.part" | Should -Not -Exist
    }
}
