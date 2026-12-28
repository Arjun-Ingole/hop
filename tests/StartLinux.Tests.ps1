# Finding how the Linux on this PC starts, and restarting into it once.

BeforeAll {
    . (Join-Path $PSScriptRoot 'Load-Engine.ps1')
    # hop.exe's own type, in the parts this file needs, so what would be written to the firmware is kept here instead.
    if (-not ('Hop.Firmware' -as [type])) {
        Add-Type -TypeDefinition @'
namespace Hop {
    public static class Firmware {
        public static string Made; public static int? Next; public static bool Forgets;
        public static int CreateBootEntry(string description, int number, long start, long size, string guid, string path) { Made = description + "|" + number + "|" + start + "|" + size + "|" + guid + "|" + path; return 9; }
        public static void SetBootNext(int number) { Next = Forgets ? (int?)null : number; }
        public static int? BootNext() { return Next; }
        public static void ClearBootNext() { Next = null; }
    }
}
'@
    }
    Mock Write-Log { }
    Mock Set-Status { }
    $here = 'aaaaaaaa-1111-4222-8333-444444444444'
    $gone = 'bbbbbbbb-1111-4222-8333-444444444444'
    function New-Loader([string]$Folder, [string]$File, [string]$Id, [int]$DaysOld = 0) {
        $path = Join-Path $root "EFI/$Folder"
        New-Item -ItemType Directory -Force $path | Out-Null
        Set-Content -LiteralPath (Join-Path $path $File) 'loader'
        (Get-Item -LiteralPath (Join-Path $path $File)).LastWriteTimeUtc = [datetime]::UtcNow.AddDays(-$DaysOld)
        if ($Id) { Set-Content -LiteralPath (Join-Path $path 'grub.cfg') "search.fs_uuid $Id root" }
    }
}

Describe 'Finding how Linux starts' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $root | Out-Null
        foreach ($folder in 'Microsoft', 'Boot', 'hop', 'hop-shrink') { New-Loader $folder 'grubx64.efi' }
        $esp = [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 1; Guid = '{esp}'; Offset = [int64]1MB; Size = [int64]100MB; GptType = $EspType }
        $linux = [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 6; Guid = '{linux}'; Offset = [int64]50GB; Size = [int64]40GB; GptType = $LinuxPartitionTypes[0] }
        $script:entries = @([pscustomobject]@{ Number = 0; Description = 'Windows Boot Manager'; PartitionGuid = '{esp}'; Path = '\EFI\Microsoft\Boot\bootmgfw.efi' })
        $script:state = $null
        $script:uuid = $here
        Mock Read-State { $script:state }
        Mock Get-CasperPartition { }
        Mock Get-CachedDisks { [pscustomobject]@{ Number = 0 } }
        Mock Get-CachedPartitions { $esp; $linux }
        Mock Get-FileSystemUuid { $script:uuid }
        Mock Get-CachedBootEntries { $script:entries }
        Mock Get-WindowsEsp { $esp }
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Get-HopPartitions { }
        Mock Get-VolumeOf { }
        Mock Use-Esp { & $Action $root }
    }
    It 'finds a loader the startup menu has lost, as on the Acer in issue #41' {
        New-Loader 'cachyos' 'grubx64.efi'
        $found = @(Get-LinuxStarts)
        $found.Count | Should -Be 1
        $found[0].Name | Should -Be 'CachyOS'
        $found[0].Path | Should -Be '\EFI\cachyos\grubx64.efi'
        $found[0].Listed | Should -BeFalse
    }
    It 'never offers what is Windows'' or hop''s' {
        @(Get-LinuxStarts).Count | Should -Be 0
    }
    It 'uses the entry the installer made when it is there' {
        New-Loader 'debian' 'grubx64.efi' $here
        New-Loader 'debian' 'shimx64.efi' $here
        $script:entries += [pscustomobject]@{ Number = 3; Description = 'debian'; PartitionGuid = '{esp}'; Path = '\EFI\debian\shimx64.efi' }
        $found = @(Get-LinuxStarts)
        $found.Count | Should -Be 1
        $found[0].Number | Should -Be 3
        $found[0].Listed | Should -BeTrue
    }
    It 'starts the signed shim, not GRUB on its own, when both are there' {
        New-Loader 'fedora' 'grubx64.efi'; New-Loader 'fedora' 'shimx64.efi'; New-Loader 'fedora' 'shimia32.efi'; New-Loader 'fedora' 'mmx64.efi'
        @(Get-LinuxStarts)[0].Path | Should -Be '\EFI\fedora\shimx64.efi'
    }
    It 'leaves out one whose Linux is gone' {
        New-Loader 'ubuntu' 'shimx64.efi' $gone
        New-Loader 'cachyos' 'grubx64.efi' -DaysOld 5
        @(Get-LinuxStarts).Path | Should -Be '\EFI\cachyos\grubx64.efi'
    }
    It 'keeps it, but not first, when an encrypted Linux could be the one' {
        $script:uuid = $null
        New-Loader 'ubuntu' 'shimx64.efi' $gone
        @(Get-LinuxStarts).Count | Should -Be 1
    }
    It 'puts the one that names this Linux first, however old' {
        New-Loader 'fedora' 'shimx64.efi' $here -DaysOld 30
        New-Loader 'cachyos' 'grubx64.efi'
        @(Get-LinuxStarts).Name | Should -Be @('Fedora', 'CachyOS')
    }
    It 'calls a new one by the name of what hop installed' {
        $script:state = [pscustomobject]@{ Distro = 'Linux Mint'; LoadersBefore = @() }
        New-Loader 'ubuntu' 'shimx64.efi' $here
        @(Get-LinuxStarts)[0].Name | Should -Be 'Linux Mint'
    }
    It 'looks on the EFI partition hop makes for some systems, where the loader any firmware starts counts too' {
        $own = [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 5; Guid = '{own}'; Offset = [int64]49GB; Size = [int64]1GB; GptType = $EspType }
        Mock Get-CachedPartitions { $esp; $own; $linux }
        $second = Join-Path $TestDrive 'own'
        New-Item -ItemType Directory -Force (Join-Path $second 'EFI/BOOT') | Out-Null
        Set-Content (Join-Path $second 'EFI/BOOT/BOOTX64.EFI') 'x'
        Mock Get-VolumeOf { if ($Partition.Guid -eq '{own}') { [pscustomobject]@{ FileSystemLabel = $BootLabel; Path = $second } } }
        $found = @(Get-LinuxStarts)
        $found.Count | Should -Be 1
        $found[0].Partition.Guid | Should -Be '{own}'
    }
    It 'says nothing without a Linux partition' {
        New-Loader 'cachyos' 'grubx64.efi'
        Mock Get-CachedPartitions { $esp }
        @(Get-LinuxStarts).Count | Should -Be 0
        Should -Invoke Use-Esp -Times 0
    }
    It 'still finds what the startup menu knows when the EFI partition cannot be opened' {
        Mock Use-Esp { throw 'blocked' }
        { @(Get-LinuxStarts) } | Should -Not -Throw
    }
}

Describe 'Restarting into Linux' {
    BeforeEach {
        [Hop.Firmware]::Made = $null; [Hop.Firmware]::Next = $null; [Hop.Firmware]::Forgets = $false
        $esp = [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 1; Guid = '{esp}'; Offset = [int64]1MB; Size = [int64]100MB }
        $script:number = $null
        Mock Get-LinuxStarts { [pscustomobject]@{ Name = 'CachyOS'; Path = '\EFI\cachyos\grubx64.efi'; Number = $script:number; Partition = $esp; Selection = '0:{esp}|\EFI\cachyos\grubx64.efi' } }
        Mock Suspend-BitLockerForSetup { $false }
        Mock Get-Disk { [pscustomobject]@{ LogicalSectorSize = 512 } }
        Mock Get-BootMenuKey { 'F12' }
        Mock Invoke-Shutdown { }
    }
    It 'adds the entry back when it is missing, and starts it once' {
        Start-Linux '0:{esp}|\EFI\cachyos\grubx64.efi'
        [Hop.Firmware]::Made | Should -Be 'CachyOS|1|2048|204800|{esp}|\EFI\cachyos\grubx64.efi'
        [Hop.Firmware]::Next | Should -Be 9
        Should -Invoke Suspend-BitLockerForSetup -Times 1
        Should -Invoke Invoke-Shutdown -Times 1
    }
    It 'makes no second entry when there is one' {
        $script:number = 0
        Start-Linux '0:{esp}|\EFI\cachyos\grubx64.efi'
        [Hop.Firmware]::Made | Should -BeNullOrEmpty
        [Hop.Firmware]::Next | Should -Be 0
    }
    It 'does nothing when it is not what was on the screen' {
        { Start-Linux '0:{esp}|\EFI\other\grubx64.efi' } | Should -Throw '*has changed*'
        [Hop.Firmware]::Next | Should -BeNullOrEmpty
        Should -Invoke Invoke-Shutdown -Times 0
    }
    It 'does not restart when the firmware forgets the request' {
        [Hop.Firmware]::Forgets = $true
        { Start-Linux '0:{esp}|\EFI\cachyos\grubx64.efi' } | Should -Throw '*F12*'
        Should -Invoke Invoke-Shutdown -Times 0
    }
    It 'forgets the one-time start when Windows does not restart' {
        Mock Invoke-Shutdown { throw 'no' }
        { Start-Linux '0:{esp}|\EFI\cachyos\grubx64.efi' } | Should -Throw 'no'
        [Hop.Firmware]::Next | Should -BeNullOrEmpty
    }
}

Describe 'If Windows opens instead' {
    It 'tells an Acer''s owner which file to trust' {
        Mock Get-ComputerSystemInfo { [pscustomobject]@{ Manufacturer = 'Acer' } }
        Mock Test-SecureBoot { $false }
        (Get-LinuxStartHelp ([pscustomobject]@{ Name = 'CachyOS'; Path = '\EFI\cachyos\grubx64.efi' })) -join ' ' | Should -BeLike '*UEFI file as trusted*EFI** > **cachyos** > **grubx64.efi*'
    }
    It 'does not on other makes' {
        Mock Get-ComputerSystemInfo { [pscustomobject]@{ Manufacturer = 'LENOVO' } }
        Mock Test-SecureBoot { $true }
        $help = (Get-LinuxStartHelp ([pscustomobject]@{ Name = 'Debian'; Path = '\EFI\debian\shimx64.efi' })) -join ' '
        $help | Should -Not -BeLike '*trusted*'
        $help | Should -BeLike '*Secure Boot*'
    }
}
