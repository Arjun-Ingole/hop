# What earlier systems left behind: startup files, entries, downloads and kept partitions. Everything on the PC is
# mocked; the EFI partition is a folder in TestDrive.

BeforeAll {
    . (Join-Path $PSScriptRoot 'Load-Engine.ps1') -WithHop
    Mock Write-Log { }
    $espGuid = '{11111111-1111-1111-1111-111111111111}'
    $here = '{22222222-2222-2222-2222-222222222222}'
    $gone = '{99999999-9999-9999-9999-999999999999}'
    $uuidHere = 'aaaaaaaa-1111-2222-3333-444444444444'
    $uuidGone = 'bbbbbbbb-1111-2222-3333-444444444444'

    function New-EspFile([string]$Root, [string]$Relative, [int]$KB = 1, [string]$Text) {
        $path = Join-Path $Root $Relative
        New-Item -ItemType Directory -Path (Split-Path $path -Parent) -Force | Out-Null
        if ($Text) { Set-Content -LiteralPath $path -Value $Text -Encoding ASCII; return }
        $file = [IO.File]::Create($path); $file.SetLength($KB * 1KB); $file.Dispose()
    }
    function New-Entry-Of([int]$Number, [string]$Description, [string]$Path, [string]$Guid) {
        [pscustomobject]@{ Number = $Number; Description = $Description; Path = $Path; PartitionGuid = $Guid }
    }
    # The first bytes of a partition, as the real thing has them.
    function New-Head([string]$Kind, [string]$Uuid) {
        $h = New-Object byte[] 131072
        $put = { param($at, $text) [Text.Encoding]::ASCII.GetBytes($text).CopyTo($h, $at) }
        $id = { param($at) if ($Uuid) { $hex = $Uuid -replace '-'; for ($i = 0; $i -lt 16; $i++) { $h[$at + $i] = [Convert]::ToByte($hex.Substring($i * 2, 2), 16) } } }
        switch ($Kind) {
            'ntfs' { & $put 3 'NTFS    ' }
            'exfat' { & $put 3 'EXFAT   ' }
            'bitlocker' { & $put 3 '-FVE-FS-' }
            'fat' { & $put 82 'FAT32'; $h[510] = 0x55; $h[511] = 0xAA }
            'ext' { $h[1080] = 0x53; $h[1081] = 0xEF; $h[1024] = 1; & $id 1128 }
            'btrfs' { & $put 65600 '_BHRfS_M'; & $id 65568 }
            'luks' { & $put 0 'LUKS'; $h[4] = 0xBA; $h[5] = 0xBE }
            'lvm' { & $put 512 'LABELONE' }
            'swap' { & $put 4086 'SWAPSPACE2' }
            'f2fs' { $h[1024] = 0x10; $h[1025] = 0x20; $h[1026] = 0xF5; $h[1027] = 0xF2 }
        }
        ,$h
    }
    function New-Presence([bool]$Any, [bool]$Certain, [string[]]$Uuids = @()) { [pscustomobject]@{ Any = $Any; Certain = $Certain; Uuids = $Uuids } }
}

Describe 'What on the EFI partition is only ever Linux''s' {
    BeforeEach { $esp = Join-Path $TestDrive ([guid]::NewGuid()); New-Item -ItemType Directory -Path (Join-Path $esp 'EFI') -Force | Out-Null }

    It 'finds boot loader folders, and kernels at the top of the partition' {
        New-EspFile $esp 'EFI/ubuntu/shimx64.efi'
        New-EspFile $esp 'EFI/limine/limine_x64.efi'
        New-EspFile $esp 'EFI/Linux/arch-linux.efi'
        New-EspFile $esp 'vmlinuz-linux' 2048
        New-EspFile $esp 'initramfs-linux.img' 4096
        New-EspFile $esp 'intel-ucode.img'
        New-EspFile $esp 'limine.conf'
        New-EspFile $esp 'loader/loader.conf'
        New-EspFile $esp 'grub/grub.cfg'
        New-EspFile $esp '0123456789abcdef0123456789abcdef/linux-cachyos/vmlinuz-linux-cachyos'
        $found = @(Get-EspLinuxItems $esp)
        ($found.Path | Sort-Object) -join ',' | Should -Be ((@('EFI\ubuntu', 'EFI\limine', 'EFI\Linux', 'vmlinuz-linux', 'initramfs-linux.img', 'intel-ucode.img', 'limine.conf', 'loader', 'grub', '0123456789abcdef0123456789abcdef') | Sort-Object) -join ',')
        ($found | Where-Object Path -eq 'initramfs-linux.img').Bytes | Should -Be 4MB
    }
    It 'never offers Windows'', the PC maker''s, hop''s, or a tool that starts Windows too' {
        foreach ($folder in 'Microsoft', 'Boot', 'hop', 'linuxhop', 'hop-shrink', 'refind', 'grub2win', 'ventoy', 'Dell', 'HP', 'Lenovo', 'OEM') { New-EspFile $esp "EFI/$folder/grubx64.efi" }
        New-EspFile $esp 'EFI/Unknown/start.efi'
        New-EspFile $esp 'bootmgr'
        New-EspFile $esp 'BOOTSECT.BAK'
        New-EspFile $esp 'loader/something.txt'
        New-EspFile $esp 'grub/notes.txt'
        New-EspFile $esp '0123456789abcdef0123456789abcdef/photo.jpg'
        New-EspFile $esp 'linux-notes.txt'
        New-EspFile $esp 'initial.txt'
        @(Get-EspLinuxItems $esp).Count | Should -Be 0
    }
}

Describe 'Which Linux this PC still has' {
    BeforeAll {
        $linuxType = $LinuxPartitionTypes[0]
        # Offset says which head Read-PartitionHead gives back.
        function New-Part([string]$Type, [string]$Kind, [string]$Uuid, [string]$Letter, $MbrType) {
            $script:heads += , (New-Head $Kind $Uuid)
            [pscustomobject]@{ GptType = $(if ($Type) { $Type }); MbrType = $MbrType; DriveLetter = $Letter; DiskNumber = 0; PartitionNumber = $script:heads.Count; Offset = $script:heads.Count - 1; IsBoot = $false; IsSystem = $false }
        }
    }
    BeforeEach {
        $script:heads = @()
        Mock Get-Disk { [pscustomobject]@{ Number = 0; Guid = 'disk0'; PartitionStyle = 'GPT'; Size = 500GB; IsOffline = $false } }
        Mock Get-Volume { }
        Mock Get-LinuxDisks { }
        Mock Read-PartitionHead { , $script:heads[[int]$Partition.Offset] }
        Mock Get-Partition { $script:parts }
    }
    It 'says none with only Windows'' partitions, lettered or not' {
        $script:parts = @((New-Part $EspType 'fat'), (New-Part $BasicDataType 'ntfs' '' 'C'), (New-Part $BasicDataType 'ntfs'), (New-Part $BasicDataType 'bitlocker' '' 'D'), (New-Part $BasicDataType 'exfat' '' 'E'), (New-Part $BasicDataType 'fat'), (New-Part '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}' 'ntfs'))
        $r = Get-LinuxPresence
        $r.Any | Should -BeFalse
        $r.Certain | Should -BeTrue
    }
    It 'knows <kind> by its file system''s ID, whatever its type says' -ForEach @(@{ kind = 'ext' }, @{ kind = 'btrfs' }) {
        foreach ($type in $linuxType, $BasicDataType) {
            $script:heads = @()
            $script:parts = @((New-Part $type $kind $uuidHere 'F'), (New-Part $linuxType 'swap'))
            $r = Get-LinuxPresence
            $r.Any | Should -BeTrue
            $r.Certain | Should -BeTrue
            $r.Uuids | Should -Be $uuidHere
        }
    }
    It 'can''t be certain with <what>' -ForEach @(
        @{ what = 'an encrypted one under the usual type'; type = '{0fc63daf-8483-4772-8e79-3d69d8477de4}'; kind = 'luks' }
        @{ what = 'an encrypted one under its own type'; type = '{ca7d7ccb-63ed-4c53-861c-1742536059cc}'; kind = 'luks' }
        @{ what = 'LVM'; type = '{e6d6d379-f507-44c2-a23c-238f2a3df928}'; kind = 'lvm' }
        @{ what = 'ZFS, or any type hop has never heard of'; type = '{6a898cc3-1dd2-11b2-99a6-080020736631}'; kind = 'none' }
        @{ what = 'a file system hop doesn''t know'; type = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'; kind = 'f2fs' }) {
        # Next to one it can identify, which mustn't make up for it.
        $script:parts = @((New-Part $linuxType 'ext' $uuidHere), (New-Part $type $kind))
        $r = Get-LinuxPresence
        $r.Any | Should -BeTrue
        $r.Certain | Should -BeFalse
    }
    It 'can''t be certain about a partition, a disk or a list it can''t read' {
        $script:parts = @(New-Part $BasicDataType 'ntfs')
        Mock Read-PartitionHead { throw 'Access is denied.' }
        (Get-LinuxPresence).Certain | Should -BeFalse
        Mock Get-Partition { Write-Error 'The storage service is busy' -Category NotSpecified -ErrorAction Stop }
        (Get-LinuxPresence).Certain | Should -BeFalse
        Mock Get-Disk { [pscustomobject]@{ Number = 0; Guid = 'disk0'; PartitionStyle = 'GPT'; Size = 500GB; IsOffline = $true } }
        (Get-LinuxPresence).Certain | Should -BeFalse
    }
    It 'can''t be certain about a whole disk with no partition table' {
        Mock Get-Partition { Write-Error 'No objects found' -Category ObjectNotFound -ErrorAction Stop }
        Mock Get-Disk { [pscustomobject]@{ Number = 9999; Guid = ''; PartitionStyle = 'RAW'; Size = 500GB; IsOffline = $false } }
        (Get-LinuxPresence).Certain | Should -BeFalse
    }
    It 'doesn''t mind an empty disk, or a card reader with no card' {
        Mock Get-Partition { Write-Error 'No objects found' -Category ObjectNotFound -ErrorAction Stop }
        (Get-LinuxPresence).Any | Should -BeFalse
        Mock Get-Disk { [pscustomobject]@{ Number = 1; Guid = ''; PartitionStyle = 'RAW'; Size = 0; IsOffline = $false } }
        (Get-LinuxPresence).Any | Should -BeFalse
    }
    It 'counts a Linux on an old MBR disk, and not Windows'' partitions there' {
        $script:parts = @((New-Part '' 'ntfs' '' 'D' 7), (New-Part '' 'none' '' '' 5))
        (Get-LinuxPresence).Any | Should -BeFalse
        $script:parts += New-Part '' 'ext' $uuidHere '' 131
        (Get-LinuxPresence).Uuids | Should -Be $uuidHere
    }
    It 'counts one kept in files on a Windows drive, and one on a disk that isn''t plugged in' {
        $script:parts = @(New-Part $BasicDataType 'ntfs' '' 'C')
        Mock Get-Volume { [pscustomobject]@{ DriveLetter = 'C'; DriveType = 'Fixed' } }
        Mock Test-LinuxInFiles { $true }
        (Get-LinuxPresence).Certain | Should -BeFalse
        Mock Test-LinuxInFiles { $false }
        (Get-LinuxPresence).Any | Should -BeFalse
        Mock Get-LinuxDisks { 'disk7' }
        (Get-LinuxPresence).Certain | Should -BeFalse
    }
}

Describe 'Old startup files and entries' {
    BeforeEach {
        $espRoot = Join-Path $TestDrive ([guid]::NewGuid())
        New-EspFile $espRoot 'EFI/Microsoft/Boot/bootmgfw.efi'
        New-EspFile $espRoot 'EFI/ubuntu/shimx64.efi' 1500
        New-EspFile $espRoot 'EFI/ubuntu/grub.cfg' -Text "search.fs_uuid $uuidGone root"
        New-EspFile $espRoot 'EFI/fedora/shimx64.efi' 900
        New-EspFile $espRoot 'EFI/fedora/grub.cfg' -Text "search --fs-uuid $uuidHere"
        New-EspFile $espRoot 'EFI/arch/grubx64.efi' 200
        New-EspFile $espRoot 'vmlinuz-linux' 15000
        Mock Use-Esp { & $Action $espRoot }
        Mock Get-WindowsEsp { [pscustomobject]@{ Guid = $espGuid; IsSystem = $true } }
        Mock Get-BootCurrent { 0 }
        Mock Get-BootOrder { @(0, 1, 2) }
        Mock Suspend-BitLockerForSetup { $false }
        Mock Test-CopyRoom { $true }
        Mock Write-StateFile { Set-Content -LiteralPath $Path -Value $Text }
        $OldStartupDir = Join-Path $TestDrive ([guid]::NewGuid())
        Mock Get-Partition { @([pscustomobject]@{ Guid = $espGuid }, [pscustomobject]@{ Guid = $here }) }
        Mock Get-BootEntries { @(
            New-Entry-Of 0 'Windows Boot Manager' '\EFI\Microsoft\Boot\bootmgfw.efi' $espGuid
            New-Entry-Of 1 'ubuntu' '\EFI\ubuntu\shimx64.efi' $espGuid
            New-Entry-Of 2 'Fedora' '\EFI\fedora\shimx64.efi' $espGuid
            New-Entry-Of 3 'cachyos' '\EFI\cachyos\grubx64.efi' $espGuid
            New-Entry-Of 4 'Limine' '\EFI\limine\limine_x64.efi' $gone
            New-Entry-Of 5 'Windows' '\EFI\hop\bootx64.efi' $gone
            New-Entry-Of 6 'Another disk' '\EFI\Boot\bootx64.efi' $gone
            New-Entry-Of 7 'Old Windows' '\EFI\Microsoft\Boot\bootmgfw.efi' $gone
            New-Entry-Of 8 'elementary OS installer (hop)' '\EFI\hop\BOOTX64.EFI' $espGuid
            New-Entry-Of 9 'Second' '\EFI\second\grubx64.efi' $here) }
        Mock Remove-FirmwareEntry { }
    }
    It 'with no Linux left, offers everything only Linux uses, and never Windows''' {
        Mock Get-LinuxPresence { New-Presence $false $true }
        $old = Get-OldStartup
        ($old.Paths | Sort-Object) -join ',' | Should -Be 'EFI\arch,EFI\fedora,EFI\ubuntu,vmlinuz-linux'
        ($old.Entries.Number | Sort-Object) -join ',' | Should -Be '1,2,3,4,5'
        $old.MB | Should -Be 18
        $old.Items[0] | Should -BeLike '*vmlinuz-linux*15 MB*'
    }
    It 'with another Linux, offers only a folder whose Linux is gone' {
        Mock Get-LinuxPresence { New-Presence $true $true @($uuidHere) }
        $old = Get-OldStartup
        $old.Paths | Should -Be 'EFI\ubuntu'
        # 3 names a file that isn't there. 4 could be a drive that isn't plugged in. 5 is hop's own.
        ($old.Entries.Number | Sort-Object) -join ',' | Should -Be '1,3,5'
    }
    It 'with a Linux it can''t identify, leaves every folder alone' {
        Mock Get-LinuxPresence { New-Presence $true $false }
        $old = Get-OldStartup
        $old.Paths.Count | Should -Be 0
        ($old.Entries.Number | Sort-Object) -join ',' | Should -Be '3,5'
    }
    It 'offers nothing on a tidy PC' {
        Mock Get-LinuxPresence { New-Presence $true $true @($uuidHere, $uuidGone) }
        Mock Get-BootEntries { New-Entry-Of 0 'Windows Boot Manager' '\EFI\Microsoft\Boot\bootmgfw.efi' $espGuid }
        Get-OldStartup | Should -BeNullOrEmpty
    }
    It 'offers nothing unless Windows starts by itself, from this partition' {
        Mock Get-LinuxPresence { New-Presence $false $true }
        Mock Get-BootCurrent { 1 }
        Get-OldStartup | Should -BeNullOrEmpty
        Mock Get-BootCurrent { 7 }
        Get-OldStartup | Should -BeNullOrEmpty
        Mock Get-BootCurrent { }
        Get-OldStartup | Should -BeNullOrEmpty
        Mock Get-BootCurrent { 0 }
        Mock Get-BootOrder { @(1, 2) }
        Get-OldStartup | Should -BeNullOrEmpty
        Mock Get-BootOrder { @(1, 0) }
        Get-OldStartup | Should -Not -BeNullOrEmpty
        Mock Get-WindowsEsp { [pscustomobject]@{ Guid = $espGuid; IsSystem = $false } }
        Get-OldStartup | Should -BeNullOrEmpty
        Mock Get-WindowsEsp { [pscustomobject]@{ Guid = $espGuid; IsSystem = $true } }
        Remove-Item (Join-Path $espRoot 'EFI/Microsoft/Boot/bootmgfw.efi')
        Get-OldStartup | Should -BeNullOrEmpty
    }
    It 'removes what was shown and nothing else' {
        Mock Get-LinuxPresence { New-Presence $true $true @($uuidHere) }
        Remove-OldStartup (Get-OldStartup).Selection
        Join-Path $espRoot 'EFI/ubuntu' | Should -Not -Exist
        foreach ($kept in 'EFI/fedora/shimx64.efi', 'EFI/arch/grubx64.efi', 'EFI/Microsoft/Boot/bootmgfw.efi', 'vmlinuz-linux') { Join-Path $espRoot $kept | Should -Exist }
        Should -Invoke Remove-FirmwareEntry -Times 3 -Exactly
        Should -Invoke Remove-FirmwareEntry -Times 0 -Exactly -ParameterFilter { $Number -in 0, 2, 4, 6, 7, 8, 9 }
    }
    It 'removes nothing once anything has changed since it was shown' {
        Mock Get-LinuxPresence { New-Presence $false $true }
        $shown = (Get-OldStartup).Selection
        New-EspFile $espRoot 'EFI/debian/grubx64.efi'
        { Remove-OldStartup $shown } | Should -Throw '*have changed*'
        Join-Path $espRoot 'EFI/ubuntu' | Should -Exist
        Should -Invoke Remove-FirmwareEntry -Times 0 -Exactly
    }
    It 'carries on past an entry the firmware refuses, and says which' {
        Mock Get-LinuxPresence { New-Presence $true $false }
        Mock Remove-FirmwareEntry { throw 'refused' } -ParameterFilter { $Number -eq 3 }
        { Remove-OldStartup (Get-OldStartup).Selection } | Should -Throw '*cachyos*'
        Should -Invoke Remove-FirmwareEntry -Times 1 -Exactly -ParameterFilter { $Number -eq 5 }
    }
}

Describe 'The copy hop keeps of what it clears' {
    BeforeEach {
        $espRoot = Join-Path $TestDrive ([guid]::NewGuid())
        New-EspFile $espRoot 'EFI/Microsoft/Boot/bootmgfw.efi'
        New-EspFile $espRoot 'EFI/ubuntu/shimx64.efi' 1500
        New-EspFile $espRoot 'EFI/ubuntu/grub.cfg' -Text "search.fs_uuid $uuidGone root"
        New-EspFile $espRoot 'vmlinuz-linux' 3000
        $OldStartupDir = Join-Path $TestDrive ([guid]::NewGuid())
        Mock Use-Esp { & $Action $espRoot }
        Mock Get-WindowsEsp { [pscustomobject]@{ Guid = $espGuid; IsSystem = $true } }
        Mock Get-Partition { [pscustomobject]@{ Guid = $espGuid } }
        Mock Get-BootCurrent { 0 }
        Mock Get-BootOrder { @(0, 1) }
        Mock Get-BootEntries { @((New-Entry-Of 0 'Windows Boot Manager' '\EFI\Microsoft\Boot\bootmgfw.efi' $espGuid), (New-Entry-Of 1 'ubuntu' '\EFI\ubuntu\shimx64.efi' $espGuid)) }
        Mock Remove-FirmwareEntry { }
        Mock Add-FirmwareEntry { 9 }
        Mock Suspend-BitLockerForSetup { $false }
        Mock Test-CopyRoom { $true }
        Mock Write-StateFile { Set-Content -LiteralPath $Path -Value $Text }
        Mock Get-LinuxPresence { New-Presence $false $true }
    }
    It 'comes back whole when its Linux is there after all' {
        Remove-OldStartup (Get-OldStartup).Selection
        Join-Path $espRoot 'vmlinuz-linux' | Should -Not -Exist
        Get-StartupToRestore | Should -BeNullOrEmpty
        Mock Get-LinuxPresence { New-Presence $true $true @($uuidGone) }
        Mock Get-BootEntries { New-Entry-Of 0 'Windows Boot Manager' '\EFI\Microsoft\Boot\bootmgfw.efi' $espGuid }
        $copy = Get-StartupToRestore
        ($copy.Items -join ' ') | Should -BeLike '*EFI\ubuntu*'
        Restore-OldStartup $copy.Selection
        (Get-Item -LiteralPath (Join-Path $espRoot 'EFI/ubuntu/shimx64.efi')).Length | Should -Be 1500KB
        (Get-Item -LiteralPath (Join-Path $espRoot 'vmlinuz-linux')).Length | Should -Be 3000KB
        Should -Invoke Add-FirmwareEntry -Times 1 -Exactly -ParameterFilter { $Description -eq 'ubuntu' -and $Path -eq '\EFI\ubuntu\shimx64.efi' }
        Get-StartupToRestore | Should -BeNullOrEmpty
    }
    It 'leaves what a newer system has put there since' {
        Remove-OldStartup (Get-OldStartup).Selection
        New-EspFile $espRoot 'vmlinuz-linux' 7
        Mock Get-LinuxPresence { New-Presence $true $true @($uuidGone) }
        Restore-OldStartup (Get-StartupToRestore).Selection
        (Get-Item -LiteralPath (Join-Path $espRoot 'vmlinuz-linux')).Length | Should -Be 7KB
    }
    It 'comes before anything is removed, or nothing is' {
        $shown = (Get-OldStartup).Selection
        Mock Write-StateFile { throw 'The disk is full.' }
        { Remove-OldStartup $shown } | Should -Throw '*nothing was removed*'
        Mock Write-StateFile { Set-Content -LiteralPath $Path -Value $Text }
        Mock Test-CopyRoom { $false }
        { Remove-OldStartup $shown } | Should -Throw '*nothing was removed*'
        Join-Path $espRoot 'EFI/ubuntu/shimx64.efi' | Should -Exist
        Join-Path $espRoot 'vmlinuz-linux' | Should -Exist
        Should -Invoke Remove-FirmwareEntry -Times 0 -Exactly
    }
    It 'goes after 30 days' {
        Remove-OldStartup (Get-OldStartup).Selection
        @(Get-StartupCopies).Count | Should -Be 1
        Mock Get-Date { [datetime]::Now.AddDays(31) }
        @(Get-StartupCopies).Count | Should -Be 0
        @(Get-ChildItem -LiteralPath $OldStartupDir -ErrorAction SilentlyContinue).Count | Should -Be 0
    }
    It 'isn''t started when BitLocker can''t be paused' {
        $shown = (Get-OldStartup).Selection
        Mock Suspend-BitLockerForSetup { throw 'Could not pause BitLocker.' }
        { Remove-OldStartup $shown } | Should -Throw '*BitLocker*'
        Join-Path $espRoot 'EFI/ubuntu/shimx64.efi' | Should -Exist
    }
}

Describe 'A full EFI partition' {
    It 'names the kernels at the top of it, not only what''s in \EFI (issue #41)' {
        $esp = Join-Path $TestDrive 'full'
        New-EspFile $esp 'EFI/Microsoft/Boot/bootmgfw.efi' 32000
        New-EspFile $esp 'vmlinuz-linux' 15360
        New-EspFile $esp 'initramfs-linux-fallback.img' 102400
        Mock Test-SmallVolume { $true }
        $err = try { Assert-EspFree $esp ([int64]::MaxValue); $null } catch { $_.Exception.Message }
        $err | Should -BeLike '*initramfs-linux-fallback.img (100 MB), vmlinuz-linux (15 MB)*'
        $err | Should -Not -BeLike '*Windows'' own startup files*'
    }
    It 'doesn''t add up a whole drive' {
        Mock Test-SmallVolume { $false }
        Mock Get-ChildItem { throw 'It looked.' }
        Get-EspTopSizes 'C:\' | Should -BeNullOrEmpty
    }
    It 'is found before the download, by the least any system needs' {
        Mock Use-Esp { & $Action 'esp' }
        Mock Assert-EspWritable { }
        Mock Assert-EspFree { }
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Assert-EspReady (Get-Catalog | Where-Object Id -eq 'fedora') ''
        Should -Invoke Assert-EspFree -Times 1 -Exactly -ParameterFilter { $Needed -eq 27MB }
        Assert-EspReady (Get-Catalog | Where-Object Id -eq 'fedora') '' -FullDisk
        Should -Invoke Assert-EspFree -Times 1 -Exactly -ParameterFilter { $Needed -eq 2MB }
    }
}

Describe 'A startup partition marked as something else (issue #36)' {
    BeforeEach {
        $fat = New-Object byte[] 131072
        $fat[510] = 0x55; $fat[511] = 0xAA
        [Text.Encoding]::ASCII.GetBytes('FAT32').CopyTo($fat, 82)
        $script:esp = [pscustomobject]@{ GptType = $BiosBootType; Guid = $espGuid; DiskNumber = 0; PartitionNumber = 1; Offset = 1MB; Size = 200MB; IsBoot = $false; IsSystem = $false }
        Mock Get-Partition { $script:esp }
        Mock Get-BootCurrent { 2 }
        Mock Get-BootEntries { New-Entry-Of 2 'Windows Boot Manager' '\efi\microsoft\boot\bootmgfw.efi' $espGuid }
        Mock Read-PartitionHead { $fat }
    }
    It 'finds the one this Windows started from' { (Find-MistypedEsp).Guid | Should -Be $espGuid }
    It 'finds nothing when the real one is marked right' {
        Mock Get-Partition { @($script:esp, [pscustomobject]@{ GptType = $EspType; IsSystem = $true; Guid = $here }) }
        Find-MistypedEsp | Should -BeNullOrEmpty
    }
    It 'leaves alone one that isn''t FAT, is huge, or is another kind of partition' {
        Mock Read-PartitionHead { New-Object byte[] 131072 }
        Find-MistypedEsp | Should -BeNullOrEmpty
        Mock Read-PartitionHead { $fat }
        $script:esp.Size = 100GB
        Find-MistypedEsp | Should -BeNullOrEmpty
        $script:esp.Size = 200MB; $script:esp.GptType = $LinuxPartitionTypes[0]
        Find-MistypedEsp | Should -BeNullOrEmpty
    }
    It 'doesn''t guess when Windows was started by another entry, or none' {
        Mock Get-BootCurrent { 5 }
        Find-MistypedEsp | Should -BeNullOrEmpty
        Mock Get-BootCurrent { }
        Mock Get-BootEntries { New-Entry-Of 0 'Windows Boot Manager' '\EFI\Microsoft\Boot\bootmgfw.efi' $espGuid }
        Find-MistypedEsp | Should -BeNullOrEmpty
    }
    It 'doesn''t guess between two disks with the same IDs' {
        Mock Get-Partition { @($script:esp, $script:esp) }
        Find-MistypedEsp | Should -BeNullOrEmpty
    }
    It 'is what the error says, instead of blaming security software' {
        Get-EspTrouble | Should -BeLike '*marked as the wrong kind*'
        Mock Find-MistypedEsp { }
        Get-EspTrouble | Should -BeLike '*Security software*'
    }
}

Describe 'ISOs hop downloaded' {
    BeforeEach {
        $folder = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $folder | Out-Null
        $DownloadsPath = Join-Path $folder 'downloads.json'
        $iso = Join-Path $folder 'ubuntu.iso'
        Mock Write-StateFile { Set-Content -LiteralPath $Path -Value $Text }
    }
    It 'offers a finished one and an unfinished one' {
        $other = Join-Path $folder 'debian.iso'
        Add-Download $iso; Add-Download $other
        Set-Content -LiteralPath $iso -Value 'x'; Set-Content -LiteralPath "$other.part" -Value 'x'
        $old = Get-OldDownloads
        ($old.Paths | Sort-Object) -join ',' | Should -Be ((@("$other.part", $iso) | Sort-Object) -join ',')
        ($old.Items -join ' ') | Should -BeLike '*debian.iso*unfinished*'
        Remove-OldDownloads $old.Selection
        $iso | Should -Not -Exist
        "$other.part" | Should -Not -Exist
        $DownloadsPath | Should -Not -Exist
    }
    It 'never offers someone''s own ISO, even with the name hop''s would have' {
        Set-Content -LiteralPath $iso -Value 'mine'
        Add-Download $iso
        Get-OldDownloads | Should -BeNullOrEmpty
    }
    It 'forgets one whose file has gone, so the same name from a browser is never hop''s' {
        Add-Download $iso
        Get-OldDownloads | Should -BeNullOrEmpty
        Set-Content -LiteralPath $iso -Value 'mine, later'
        Get-OldDownloads | Should -BeNullOrEmpty
    }
    It 'deletes nothing once a file has changed since it was shown' {
        Add-Download $iso
        Set-Content -LiteralPath $iso -Value 'x'
        $shown = (Get-OldDownloads).Selection
        Set-Content -LiteralPath $iso -Value 'something longer'
        { Remove-OldDownloads $shown } | Should -Throw '*have changed*'
        $iso | Should -Exist
    }
    It 'only ever takes .iso files from its list' {
        Set-Content -LiteralPath $DownloadsPath -Value '["C:\\Windows\\System32\\config\\SYSTEM", "C:\\x.exe"]'
        Read-Downloads | Should -BeNullOrEmpty
    }
}

Describe 'The installer partition Undo left for a Linux' {
    BeforeEach {
        $DownloadsPath = Join-Path $TestDrive 'none.json'
        $KeptPath = Join-Path $TestDrive "$([guid]::NewGuid()).json"
        Mock Write-StateFile { Set-Content -LiteralPath $Path -Value $Text }
        Mock Get-DiskGuidOf { 'disk0' }
        Mock Get-VolumeOf { [pscustomobject]@{ FileSystemLabel = $SharedLabel } }
        Mock Test-EmptyPartition { $true }
        $kept = [pscustomobject]@{ Guid = $here; DiskNumber = 0; Size = 8GB; Offset = 5GB }
        Add-KeptPartition $kept
    }
    It 'goes with that Linux while it''s still empty' { (Get-KeptPartitions 0 @($kept)).Guid | Should -Be $here }
    It 'stays once someone has put something in it, or renamed or resized it' {
        Mock Test-EmptyPartition { $false }
        Get-KeptPartitions 0 @($kept) | Should -BeNullOrEmpty
        Mock Test-EmptyPartition { $true }
        Mock Get-VolumeOf { [pscustomobject]@{ FileSystemLabel = 'PHOTOS' } }
        Get-KeptPartitions 0 @($kept) | Should -BeNullOrEmpty
        Mock Get-VolumeOf { [pscustomobject]@{ FileSystemLabel = $SharedLabel } }
        Get-KeptPartitions 0 @([pscustomobject]@{ Guid = $here; DiskNumber = 0; Size = 9GB }) | Should -BeNullOrEmpty
    }
    It 'isn''t anyone else''s partition called SHARED' {
        Get-KeptPartitions 0 @([pscustomobject]@{ Guid = $gone; DiskNumber = 0; Size = 8GB }) | Should -BeNullOrEmpty
    }
}

Describe 'A Windows drive Windows can''t place (issue #37)' {
    It 'says so in plain words, not PowerShell''s' {
        Mock Get-Partition { Write-Error 'No MSFT_Partition objects found' -Category ObjectNotFound -ErrorAction Stop } -ParameterFilter { $DriveLetter }
        Mock Get-Partition { }
        { Get-WindowsPartition } | Should -Throw '*can''t say which disk*'
    }
    It 'names a dynamic disk' {
        Mock Get-Partition { Write-Error 'No MSFT_Partition objects found' -Category ObjectNotFound -ErrorAction Stop } -ParameterFilter { $DriveLetter }
        Mock Get-Partition { [pscustomobject]@{ GptType = $DynamicTypes[1] } }
        { Get-WindowsPartition } | Should -Throw '*dynamic disk*'
    }
}

Describe 'Why something stopped (issue #26)' {
    It 'leaves out PowerShell''s own account of it, which is in Windows'' language' {
        $record = New-Object Management.Automation.ErrorRecord (New-Object InvalidOperationException 'Invalid property'), 'x', 'NotSpecified', $null
        $stopped = try { & { $ErrorActionPreference = 'Stop'; Get-Item -LiteralPath (Join-Path $TestDrive 'not-there') } } catch { $_.Exception }
        [Hop.Engine]::Explain($stopped) | Should -Not -BeLike '*ErrorActionPreference*'
        [Hop.Engine]::Explain((New-Object Exception 'plain')) | Should -Be 'plain'
        $record | Should -Not -BeNullOrEmpty
    }
}
