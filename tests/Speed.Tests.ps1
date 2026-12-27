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

    It 'keeps what it has when the connection drops, and starts clean only with nothing downloaded' {
        $giveUp = [Hop.FastDownload].GetMethod('GiveUp', [Reflection.BindingFlags]'NonPublic,Static')
        $part = Join-Path $TestDrive 'dropped.part'
        foreach ($some in $true, $false) {
            [IO.File]::WriteAllBytes($part, (New-Object byte[] 4096))
            Set-Content -LiteralPath "$part.chunks" 'old'
            $call = { $giveUp.Invoke($null, [object[]]@([string]$part, [string]"$part.chunks", [int64]4096, [int]1024, [bool[]]@($some, $false, $false, $false), [IO.IOException]::new('gone'))) }
            if ($some) {
                $caught = try { & $call; $null } catch { $_.Exception.GetBaseException() ; $_.Exception }
                ($caught | Out-String) | Should -BeLike '*carries on from where it was*'
                Get-Content -LiteralPath "$part.chunks" | Should -Be '4096|1024|1000'
                (Get-Item -LiteralPath $part).Length | Should -Be 4096
            } else {
                & $call | Should -BeFalse
                $part | Should -Not -Exist
                "$part.chunks" | Should -Not -Exist
            }
        }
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
