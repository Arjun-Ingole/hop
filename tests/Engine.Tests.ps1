# Unit tests for the engine, run by CI on Windows PowerShell 5.1 (Pester 5).
# Everything that touches the disk, the firmware or the network is mocked: these must be
# safe to run on any PC. Build first, because they load hop.exe for its C# types.
#
#   dotnet build -c Release
#   Invoke-Pester tests

BeforeAll {
    . (Join-Path $PSScriptRoot 'Load-Engine.ps1') -WithHop
    Mock Write-Log { }
    Mock Get-DiskAttachment { 'internal' }
}

Describe 'Catalog' {
    BeforeAll { $catalog = @(Get-Catalog) }

    It 'marks the systems that need Secure Boot off' {
        @($catalog | Where-Object SecureBootOff).Id | Should -Be @('pop', 'cachyos', 'arch', 'omarchy', 'kali', 'nixos')
    }
    It 'has unique ids' {
        ($catalog.Id | Sort-Object -Unique).Count | Should -Be $catalog.Count
    }
    It 'gives every system what the app needs' {
        foreach ($distro in $catalog) {
            $distro.Name | Should -Not -BeNullOrEmpty
            $distro.Source | Should -Not -BeNullOrEmpty
            $distro.Note | Should -Not -BeNullOrEmpty
            $distro.Color | Should -Match '^#[0-9A-Fa-f]{6}$'
            $distro.Strategy | Should -BeIn @('freespace', 'prepared')
            $distro.Kind | Should -BeIn @('ubuntu', 'mint', 'pop', 'elementary', 'zorin', 'debian', 'fedora', 'ultramarine', 'cachyos', 'arch', 'omarchy', 'nixos', 'kali')
        }
    }
    It 'has a logo file for every system' {
        foreach ($distro in $catalog) {
            Join-Path $root "assets\logos\$($distro.Logo).png" | Should -Exist
        }
    }
    It 'tells people what to click, whichever installer it is' {
        foreach ($distro in $catalog) {
            if ($distro.Strategy -eq 'prepared') { $distro.Mode | Should -Not -BeNullOrEmpty }
            else { $distro.Manual | Should -Not -BeNullOrEmpty }
        }
    }
    It 'makes an entry for a custom ISO from its file name' {
        (Get-Distro 'custom' 'C:\isos\zorin-17.iso').Name | Should -Be 'zorin-17'
    }
    It 'leaves out the systems whose ISO has a file FAT32 cannot hold, without a second partition' {
        $catalog.Id | Should -Not -Contain 'kubuntu'
    }
    It 'only gives Omarchy a second partition' {
        @($catalog | Where-Object LiveFiles).Id | Should -Be @('omarchy')
    }
    It 'lets Omarchy replace Windows with BitLocker on: its installer only checks that for free space' {
        $omarchy = $catalog | Where-Object Id -eq 'omarchy'
        $omarchy.NoBitLocker | Should -BeTrue
        $omarchy.FullDisk | Should -Not -BeNullOrEmpty
    }
    It 'edits the boot files of the systems that need it, with the edit they cannot start without first' {
        foreach ($distro in $catalog | Where-Object BootEdits) {
            $distro.BootConfigs | Should -Not -BeNullOrEmpty
            $label = if ($distro.LiveFiles) { $LiveLabel } else { $InstallerLabel }
            # NixOS's names a file of hop's, and that has the label in it.
            if ($distro.Live) { ((@($distro.BootEdits.Values)[0], ($distro.BootFiles.Values -join ' ')) -join ' ') | Should -Match "[=/`"]$label([\s`"]|$)" }
        }
    }
    It 'stops casper making a partition for everything that starts with it, including a chosen ISO' {
        foreach ($distro in @($catalog | Where-Object Kind -in @('ubuntu', 'mint', 'pop', 'elementary', 'zorin')) + (Get-Distro 'custom' 'C:\isos\x.iso')) {
            $distro.Live | Should -BeNullOrEmpty
            $distro.BootConfigs | Should -Be @('boot/grub/grub.cfg')
            @($distro.BootEdits.Values)[0] | Should -BeLike '* nopersistent'
            $distro.GrubDir | Should -BeNullOrEmpty
            $distro.EspShell | Should -BeNullOrEmpty
        }
    }
    It 'leaves live-boot and the others alone, which make no partition' {
        foreach ($distro in $catalog | Where-Object Kind -in @('debian', 'fedora', 'ultramarine', 'arch', 'cachyos', 'omarchy')) {
            ($distro.BootEdits.Values -join ' ') | Should -Not -BeLike '*nopersistent*'
        }
    }
}

Describe 'Resolve-Download' {
    BeforeAll { $hash = 'a' * 64 }

    It 'picks the newest point release of an Ubuntu flavour' {
        Mock Get-WebText { "$hash *ubuntu-26.04-desktop-amd64.iso`n$hash *ubuntu-26.04.1-desktop-amd64.iso`n$hash *ubuntu-26.04-live-server-amd64.iso`n" }
        $distro = Get-Catalog | Where-Object Id -eq 'ubuntu'
        $download = Resolve-Download $distro
        $download.FileName | Should -Be 'ubuntu-26.04.1-desktop-amd64.iso'
        $download.Sha256 | Should -Be $hash
    }
    It 'fails clearly when the ISO is not listed' {
        Mock Get-WebText { "$hash *other.iso`n" }
        { Resolve-Download (Get-Catalog | Where-Object Id -eq 'ubuntu') } | Should -Throw '*Could not find*'
    }
    It 'skips a Mint version that has no ISO yet' {
        Mock Get-WebText { 'href="27/" href="27.1/"' } -ParameterFilter { $Url -like '*/stable/' }
        Mock Get-WebText { throw 'not there' } -ParameterFilter { $Url -like '*/27.1/*' }
        Mock Get-WebText { "$hash *linuxmint-27-cinnamon-64bit.iso`n" } -ParameterFilter { $Url -like '*/27/*' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'mint-cinnamon')
        $download.FileName | Should -Be 'linuxmint-27-cinnamon-64bit.iso'
        $download.Untried | Should -BeNullOrEmpty
    }
    It 'leaves a Mint release nobody has tried alone, and says so to whoever checks' {
        Mock Get-WebText { 'href="22.3/" href="27/" href="28/"' } -ParameterFilter { $Url -like '*/stable/' }
        Mock Get-WebText { "$hash *linuxmint-28-xfce-64bit.iso`n" } -ParameterFilter { $Url -like '*/28/*' }
        Mock Get-WebText { "$hash *linuxmint-27-xfce-64bit.iso`n" } -ParameterFilter { $Url -like '*/27/*' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'mint-xfce')
        $download.FileName | Should -Be 'linuxmint-27-xfce-64bit.iso'
        $download.Untried | Should -Be '28'
    }
    It 'reads the elementary link from the site, with no checksum' {
        Mock Get-WebText { '<a href="https://dl.elementaryos.org/release/8.0/elementaryos-8.0-stable-amd64.20250101.iso?token=x">' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'elementary')
        $download.Url | Should -BeLike 'https://dl.elementaryos.org/*'
        $download.Sha256 | Should -BeNullOrEmpty
    }
    It 'picks the newest Zorin OS, counting rereleases, and skips other editions' {
        Mock Get-WebText { 'href="17/" href="18/" href="public/"' } -ParameterFilter { $Url -like '*/zorinos-isos/' }
        Mock Get-WebText {
            "$('1' * 64)  Zorin-OS-18-Core-64-bit-r3.iso`n$('2' * 64)  Zorin-OS-18.1-Core-64-bit.iso`n$('3' * 64)  Zorin-OS-18.1-Core-64-bit-r1.iso`n$('4' * 64)  Zorin-OS-18.1-Education-64-bit-r9.iso`n"
        } -ParameterFilter { $Url -like '*/18/SHA256SUMS.txt' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'zorin')
        $download.Url | Should -Be 'https://mirrors.edge.kernel.org/zorinos-isos/18/Zorin-OS-18.1-Core-64-bit-r1.iso'
        $download.Sha256 | Should -Be ('3' * 64)
    }
    It 'takes the GNOME ISO from Debian''s live checksums, not the files beside it' {
        Mock Get-WebText { "$('1' * 64)  debian-live-13.7.0-amd64-cinnamon.iso`n$('2' * 64)  debian-live-13.7.0-amd64-gnome.iso.contents`n$('3' * 64)  debian-live-13.7.0-amd64-gnome.iso`n" }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'debian')
        $download.FileName | Should -Be 'debian-live-13.7.0-amd64-gnome.iso'
        $download.Sha256 | Should -Be ('3' * 64)
    }
    It 'picks Kali''s full installer, not the network, live or ARM one' {
        Mock Get-WebText { "$('1' * 64)  kali-linux-2026.4-installer-arm64.iso`n$('2' * 64)  kali-linux-2026.4-installer-amd64.iso`n$('3' * 64)  kali-linux-2026.4-installer-amd64.iso.torrent`n$('4' * 64)  kali-linux-2026.4-installer-netinst-amd64.iso`n$('5' * 64)  kali-linux-2026.4-live-amd64.iso`n" }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'kali')
        $download.Url | Should -Be 'https://cdimage.kali.org/current/kali-linux-2026.4-installer-amd64.iso'
        $download.Sha256 | Should -Be ('2' * 64)
    }
    It 'gets CachyOS from its mirror when its CDN doesn''t answer' {
        Mock Write-Log { }
        Mock Get-WebText { '<a href="261123/">' } -ParameterFilter { $Url -like '*/desktop/' }
        Mock Get-WebText { throw 'The operation has timed out.' } -ParameterFilter { $Url -like 'https://cdn77*' }
        Mock Get-WebText { "$('c' * 64)  cachyos-desktop-linux-261123.iso" } -ParameterFilter { $Url -like 'https://mirror.zyner.org/*.sha256' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'cachyos')
        $download.Url | Should -Be 'https://mirror.zyner.org/cachyos/ISO/desktop/261123/cachyos-desktop-linux-261123.iso'
        $download.Sha256 | Should -Be ('c' * 64)
    }
    It 'picks the newest final Fedora Workstation for this kind of PC, not a beta' {
        # Through Get-WebText, which tries again when the connection drops.
        Mock Get-WebText {
            ConvertTo-Json @(
                [pscustomobject]@{ version = '45 Beta'; arch = 'x86_64'; variant = 'Workstation'; link = 'https://x/beta.iso'; sha256 = 'b'; size = '1' }
                [pscustomobject]@{ version = '44'; arch = 'aarch64'; variant = 'Workstation'; link = 'https://x/arm.iso'; sha256 = 'c'; size = '1' }
                [pscustomobject]@{ version = '44'; arch = 'x86_64'; variant = 'KDE'; link = 'https://x/kde.iso'; sha256 = 'd'; size = '1' }
                [pscustomobject]@{ version = '9'; arch = 'x86_64'; variant = 'Workstation'; link = 'https://x/old.iso'; sha256 = 'e'; size = '1' }
                [pscustomobject]@{ version = '44'; arch = 'x86_64'; variant = 'Workstation'; link = 'https://x/44.iso'; sha256 = ('f' * 64); size = '2851612672' }
            )
        } -ParameterFilter { $Url -eq 'https://fedoraproject.org/releases.json' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'fedora')
        $download.Url | Should -Be 'https://x/44.iso'
        $download.Sha256 | Should -Be ('f' * 64)
        $download.Size | Should -Be 2851612672
    }
    It 'picks Fedora KDE from the same list' {
        Mock Get-WebText {
            ConvertTo-Json @(
                [pscustomobject]@{ version = '45'; arch = 'x86_64'; variant = 'Workstation'; link = 'https://x/ws.iso'; sha256 = ('a' * 64); size = '1' }
                [pscustomobject]@{ version = '45'; arch = 'x86_64'; variant = 'KDE'; link = 'https://x/kde.iso'; sha256 = ('b' * 64); size = '2' })
        } -ParameterFilter { $Url -eq 'https://fedoraproject.org/releases.json' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'fedora-kde')
        $download.Url | Should -Be 'https://x/kde.iso'
        $download.Sha256 | Should -Be ('b' * 64)
    }
    It 'stops when Fedora''s list has no checksum for it, and doesn''t go on without one' {
        Mock Get-WebText { ConvertTo-Json @([pscustomobject]@{ version = '44'; arch = 'x86_64'; variant = 'Workstation'; link = 'https://x/44.iso'; size = '2851612672' }) }
        { Resolve-Download (Get-Catalog | Where-Object Id -eq 'fedora') } | Should -Throw '*checksum*'
    }
    It 'skips an Ultramarine version with no ISO yet, and reads its checksum file''s odd path' {
        Mock Get-WebText { 'href="../" href="44/" href="45/"' } -ParameterFilter { $Url -like '*/isos/ultramarine/' }
        Mock Get-WebText { throw 'not there' } -ParameterFilter { $Url -like '*/45/*' }
        Mock Get-WebText { "$hash  artifacts/gnome-gnome-live-anaconda-x86_64-iso/ultramarine-gnome-44-live-anaconda-x86_64.iso`n" } -ParameterFilter { $Url -like '*/44/*' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'ultramarine')
        $download.FileName | Should -Be 'ultramarine-gnome-44-live-anaconda-x86_64.iso'
        $download.Sha256 | Should -Be $hash
    }
    It 'picks the newest CachyOS build with a checksum, from the host that works on Windows 10' {
        Mock Get-WebText { '<a href="../">x</a><a href="260628/">a</a> <a href="260809/">b</a> <a href="261001/">c</a>' } -ParameterFilter { $Url -like '*/ISO/desktop/' }
        Mock Get-WebText { throw 'not yet' } -ParameterFilter { $Url -like '*/261001/*' }
        Mock Get-WebText { "$hash  cachyos-desktop-linux-260809.iso`n" } -ParameterFilter { $Url -like '*/260809/*.sha256' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'cachyos')
        $download.Url | Should -Be 'https://cdn77.cachyos.org/ISO/desktop/260809/cachyos-desktop-linux-260809.iso'
        $download.Sha256 | Should -Be $hash
    }
    It 'takes Omarchy 4.0 from its site, with its checksum' {
        Mock Get-WebText { '<a href="https://iso.omarchy.org/omarchy-4.0.6.iso">ISO</a> <a href="https://iso.omarchy.org/omarchy-4.0.6.iso.sha256">sum</a>' } -ParameterFilter { $Url -eq 'https://omarchy.org/' }
        Mock Get-WebText { "$hash  omarchy-4.0.6.iso`n" } -ParameterFilter { $Url -like '*.sha256' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'omarchy')
        $download.Url | Should -Be 'https://iso.omarchy.org/omarchy-4.0.6.iso'
        $download.Sha256 | Should -Be $hash
    }
    It 'takes Omarchy 4.5.0-rc3, by its x86 name, and not the ARM one before it' {
        Mock Get-WebText { '<a href="https://iso.omarchy.org/omarchy-4.5.0-rc3-aarch64.iso">ARM</a> <a href="https://iso.omarchy.org/omarchy-4.5.0-rc3-x86.iso">ISO</a>' } -ParameterFilter { $Url -eq 'https://omarchy.org/' }
        Mock Get-WebText { "$hash  omarchy-4.5.0-rc3-x86.iso`n" } -ParameterFilter { $Url -like '*.sha256' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'omarchy')
        $download.Url | Should -Be 'https://iso.omarchy.org/omarchy-4.5.0-rc3-x86.iso'
        $download.Sha256 | Should -Be $hash
        Should -Invoke Get-WebText -ParameterFilter { $Url -eq 'https://iso.omarchy.org/omarchy-4.5.0-rc3-x86.iso.sha256' }
    }
    It 'takes Omarchy 4.5.0' {
        Mock Get-WebText { '<a href="https://iso.omarchy.org/omarchy-4.5.0-aarch64.iso">ARM</a> <a href="https://iso.omarchy.org/omarchy-4.5.0-x86.iso">ISO</a>' } -ParameterFilter { $Url -eq 'https://omarchy.org/' }
        Mock Get-WebText { "$hash  omarchy-4.5.0-x86.iso`n" } -ParameterFilter { $Url -like '*.sha256' }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'omarchy')
        $download.Url | Should -Be 'https://iso.omarchy.org/omarchy-4.5.0-x86.iso'
        $download.Sha256 | Should -Be $hash
        $download.Untried | Should -BeNullOrEmpty
    }
    It 'gets the last Omarchy it tried, with its own checksum, when omarchy.org offers <file>' -ForEach @(
        @{ file = 'omarchy-4.5.0-rc2-x86.iso'; version = '4.5.0-rc2' }, @{ file = 'omarchy-4.5.0-rc30-x86.iso'; version = '4.5.0-rc30' }
        @{ file = 'omarchy-4.5.1-x86.iso'; version = '4.5.1' }, @{ file = 'omarchy-4.6.0.iso'; version = '4.6.0' }
    ) {
        Mock Get-WebText { "<a href=`"https://iso.omarchy.org/$file`">ISO</a>" }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'omarchy')
        $download.Url | Should -Be 'https://iso.omarchy.org/omarchy-4.5.0-x86.iso'
        $download.Sha256 | Should -Be '5d6288bc57f96f6231719830457582c846a2291985201c36a9a7d1216978b00f'
        $download.Untried | Should -Be $version
        Should -Invoke Get-WebText -Times 0 -ParameterFilter { $Url -like '*.sha256' }
    }
    It 'takes the dated Arch ISO, whose name is the same on every mirror' {
        Mock Get-WebText { "$hash  archlinux-2026.10.01-x86_64.iso`n$hash  archlinux-x86_64.iso`n$('1' * 64)  archlinux-bootstrap-2026.10.01-x86_64.tar.zst`n" }
        $download = Resolve-Download (Get-Catalog | Where-Object Id -eq 'arch')
        $download.Url | Should -Be 'https://geo.mirror.pkgbuild.com/iso/latest/archlinux-2026.10.01-x86_64.iso'
        $download.Sha256 | Should -Be $hash
    }
}

Describe 'Download helpers' {
    It 'explains common curl failures' {
        Get-CurlMessage 6 | Should -BeLike '*internet*'
        Get-CurlMessage 60 | Should -BeLike '*date and time*'
        Get-CurlMessage 23 | Should -BeLike '*free space*'
        Get-CurlMessage 22 | Should -BeLike '*server returned an error*'
        Get-CurlMessage 99 | Should -BeLike '*curl error 99*'
    }
    Context 'when the server refuses to resume' {
        BeforeEach {
            Set-Content -LiteralPath 'TestDrive:\a.iso.part' -Value 'partial'
            Mock Assert-DownloadRoom { }
            Mock Invoke-WebRequest { throw 'no' }
            Mock Invoke-Curl { 22 }
        }
        It 'keeps the partial file when the server is not answering' {
            { Invoke-Download ([pscustomobject]@{ Url = 'https://x/a.iso'; Size = 100; FileName = 'a.iso' }) 'TestDrive:\a.iso' } | Should -Throw '*server returned an error*'
            'TestDrive:\a.iso.part' | Should -Exist
        }
        It 'starts again when the server is answering' {
            Mock Test-ServerAnswers { $true }
            { Invoke-Download ([pscustomobject]@{ Url = 'https://x/a.iso'; Size = 100; FileName = 'a.iso' }) 'TestDrive:\a.iso' } | Should -Throw
            Should -Invoke Invoke-Curl -Times 2
        }
    }
    It 'compares versions numerically' {
        (ConvertTo-Version '26') | Should -BeLessThan (ConvertTo-Version '26.04')
        (ConvertTo-Version '9.1') | Should -BeLessThan (ConvertTo-Version '22')
    }
    It 'refuses non-HTTPS or malformed download addresses' -ForEach @(
        @{ url = 'http://example.com/a.iso' }, @{ url = 'file:///C:/a.iso' }, @{ url = 'https://example.com/a.iso" --next' }, @{ url = 'https://example.com/a b.iso' }
    ) {
        { New-Download $url '' 0 } | Should -Throw '*unexpected address*'
    }
}

Describe 'Get-Plan' {
    BeforeAll {
        function New-Space([int64]$TailFree, [int]$UsableGB) {
            [pscustomobject]@{
                Partition = [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 3; Offset = [int64]1GB; Size = [int64]200GB }
                TailFree = $TailFree; UsableGB = $UsableGB
            }
        }
    }
    It 'puts a second partition straight after the installer, and takes its room from what Linux can have' {
        Mock Get-SpaceInfo { New-Space ([int64]100GB) 150 }
        $plan = Get-Plan 60 4 '' 7
        $plan.Shrink | Should -BeFalse
        $plan.LiveOffset | Should -Be ($plan.InstallerOffset + 4GB)
        $plan.LiveSize | Should -Be ([int64]7GB)
        $plan.LiveOffset + $plan.LiveSize | Should -Be $plan.FreeStart
        { Get-Plan 140 4 '' 7 } | Should -Throw
        { Get-Plan 139 4 '' 7 } | Should -Not -Throw
    }
    It 'has no second partition unless asked' {
        Mock Get-SpaceInfo { New-Space ([int64]100GB) 150 }
        (Get-Plan 60 8).LiveSize | Should -Be 0
    }
    It 'leaves C: alone when the free space after it is enough' {
        Mock Get-SpaceInfo { New-Space ([int64]100GB) 150 }
        $plan = Get-Plan 60 8
        $plan.Shrink | Should -BeFalse
        $plan.NewWindowsSize | Should -Be ([int64]200GB)
    }
    It 'shrinks C: by only what the free space cannot cover' {
        Mock Get-SpaceInfo { New-Space ([int64]10GB) 150 }
        $plan = Get-Plan 60 8
        $plan.Shrink | Should -BeTrue
        $plan.NewWindowsSize | Should -Be ([int64]142GB)
    }
    It 'puts Linux last and the installer straight before it, on megabyte boundaries' {
        Mock Get-SpaceInfo { New-Space ([int64]10GB + 123456) 150 }
        $plan = Get-Plan 60 8
        $plan.InstallerOffset % 1MB | Should -Be 0
        $plan.FreeStart % 1MB | Should -Be 0
        $plan.InstallerOffset + 8GB | Should -Be $plan.FreeStart
        $plan.FreeStart + 60GB | Should -Be ([int64]211GB)
    }
    It 'keeps what is left over next to C:' {
        Mock Get-SpaceInfo { New-Space ([int64]100GB) 150 }
        (Get-Plan 60 8).InstallerOffset | Should -Be ([int64]233GB)
    }
    It 'refuses a size that does not fit, and says how much does' {
        Mock Get-SpaceInfo { New-Space ([int64]0) 50 }
        { Get-Plan 60 8 } | Should -Throw '*42 GB or less*'
    }
    It 'refuses when too little is free for any Linux' {
        Mock Get-SpaceInfo { New-Space ([int64]0) 20 }
        { Get-Plan 25 8 } | Should -Throw '*GB more*plenty free*Make room*'
    }
}

Describe 'Get-StuckGB' {
    BeforeAll {
        function New-Space([int64]$TailFree, [int]$UsableGB) { [pscustomobject]@{ TailFree = $TailFree; UsableGB = $UsableGB } }
    }
    It 'finds free space that can not be released, as in issue 4' {
        Get-StuckGB ([int64]239GB) (New-Space ([int64]0) 0) | Should -Be 231
    }
    It 'treats a negative usable size as nothing released' {
        Get-StuckGB ([int64]239GB) (New-Space ([int64]0) -5) | Should -Be 231
    }
    It 'finds nothing stuck when Windows can release it all' {
        Get-StuckGB ([int64]100GB) (New-Space ([int64]0) 92) | Should -Be 0
    }
    It 'does not count free space after C: as released from it' {
        Get-StuckGB ([int64]100GB) (New-Space ([int64]50GB) 50) | Should -Be 92
    }
    It 'finds nothing stuck on a nearly full drive' {
        Get-StuckGB ([int64]2GB) (New-Space ([int64]0) 0) | Should -Be 0
    }
}

Describe 'Make room' {
    BeforeAll {
        Mock Get-SignedInUser { 'PC\\someone' }
        $RoomPath = Join-Path $TestDrive 'make-room.json'
        $Logged = @'
A volume shrink analysis was initiated on volume Windows (C:).
 Diagnostic details:
 - The last unmovable file appears to be: \$Extend\$UsnJrnl:$J:$DATA
 - The last cluster of the file is: 0x25716c4
 To find more details please use the "fsutil volume querycluster \\?\Volume{bc7f279c} 0x25716c4" command.
'@
    }
    BeforeEach {
        Remove-Item $RoomPath -ErrorAction SilentlyContinue
        Mock Test-HibernationOn { $true }
        Mock Test-EnoughMemoryWithoutPaging { $true }
        Mock Get-PagingSettings { @('?:\pagefile.sys') }
        Mock Set-Hibernation { }
        Mock Clear-ChangeJournal { }
        Mock New-ChangeJournal { }
        Mock Set-PagingOff { }
        Mock Restore-Paging { }
        Mock Register-RunAfterRestart { }
        Mock Unregister-RunAfterRestart { }
        Mock Unregister-ResumeTask { }
        Mock Invoke-Shutdown { }
        Mock Invoke-Defrag { }
        Mock Get-LastBoot { [datetime]'2030-01-01' }
    }
    It 'reads the file from the message Windows logs' {
        Get-BlockerFile $Logged | Should -Be '\$Extend\$UsnJrnl:$J:$DATA'
    }
    It 'leaves off the name of the default stream, for showing to people' {
        Get-BlockerFile "The last unmovable file appears to be: \pagefile.sys::`$DATA" | Should -Be '\pagefile.sys'
    }
    It 'sorts blockers by what can be done about them' {
        Get-BlockerKind '\hiberfil.sys' | Should -Be 'hibernation'
        Get-BlockerKind '\pagefile.sys' | Should -Be 'paging'
        Get-BlockerKind '\swapfile.sys' | Should -Be 'paging'
        Get-BlockerKind '\System Volume Information\{a}' | Should -Be 'restore'
        Get-BlockerKind '\$Extend\$UsnJrnl:$J:$DATA' | Should -Be 'journal'
        Get-BlockerKind '\$MFT::$DATA' | Should -Be 'ntfs'
        Get-BlockerKind '\Users\a\b.txt' | Should -Be 'file'
        Get-BlockerKind '' | Should -Be 'unknown'
    }
    It 'saves what it changes before changing it, then restarts' {
        Mock Set-Hibernation { Test-Path $RoomPath | Should -BeTrue }
        Start-MakeRoom
        (Read-RoomState).Phase | Should -Be 'restarting'
        Should -Invoke Set-PagingOff -Times 1
        Should -Invoke Invoke-Shutdown -Times 1
    }
    It 'says the restart is its own before asking Windows for it, so the window lets it through' {
        $Sync.RoomRestarting = $false
        Mock Invoke-Shutdown { $Sync.RoomRestarting | Should -BeTrue }
        Start-MakeRoom
        Should -Invoke Invoke-Shutdown -Times 1
    }
    It 'stops saying so when the restart could not be asked for' {
        Mock Invoke-Shutdown { throw 'no' }
        { Start-MakeRoom } | Should -Throw 'no'
        $Sync.RoomRestarting | Should -BeFalse
    }
    It 'can ask again after a restart was cancelled, with its settings still saved' {
        Start-MakeRoom
        Request-RoomRestart
        Should -Invoke Invoke-Shutdown -Times 2
        Should -Invoke Set-Hibernation -ParameterFilter { $On } -Times 0
        Get-RoomPhase | Should -Be 'continue'
    }
    It 'stops saying so once its settings have gone back' {
        Start-MakeRoom
        Restore-RoomSettings
        $Sync.RoomRestarting | Should -BeFalse
    }
    It 'puts an earlier run on C: back before starting on another drive' {
        Mock Get-PagingSettings { @('?:\pagefile.sys') }
        Start-MakeRoom
        Start-MakeRoom 'Y' | Should -Be 'done'
        Should -Invoke Set-Hibernation -ParameterFilter { $On } -Times 1
        Should -Invoke Restore-Paging -ParameterFilter { ($Saved -join '|') -eq '?:\pagefile.sys' } -Times 1
        $state = Read-RoomState
        $state.Drive | Should -Be 'Y:'
        $state.Hibernation | Should -BeFalse
        $state.PagingOff | Should -BeFalse
    }
    It 'only says it turned back on what it did' {
        $script:logged = @()
        Mock Write-Log { $script:logged += $Message }
        Mock Test-HibernationOn { $false }
        Start-MakeRoom
        Restore-RoomSettings
        ($script:logged -join ' ') | Should -BeLike '*Turned the paging file back on.*'
        ($script:logged -join ' ') | Should -Not -BeLike '*hibernation back on*'
    }
    It 'says nothing was turned back on when another drive changed neither' {
        $script:logged = @()
        Mock Write-Log { $script:logged += $Message }
        Start-MakeRoom 'Y'
        Restore-RoomSettings
        ($script:logged -join ' ') | Should -Not -BeLike '*back on*'
    }
    It 'only takes paging off the system drive' {
        $files = Get-PagingWithoutSystemDrive @("$env:SystemDrive\pagefile.sys 0 0", 'Z:\pagefile.sys 0 0', '?:\pagefile.sys')
        $files | Should -Be @('Z:\pagefile.sys 0 0')
    }
    It 'gets back the exact paging settings it saved' {
        Mock Get-PagingSettings { @('Z:\pagefile.sys 0 0', '?:\pagefile.sys') }
        Start-MakeRoom
        Restore-RoomSettings
        Should -Invoke Restore-Paging -ParameterFilter { ($Saved -join '|') -eq 'Z:\pagefile.sys 0 0|?:\pagefile.sys' } -Times 1
    }
    It 'leaves the paging file on when memory is low' {
        Mock Test-EnoughMemoryWithoutPaging { $false }
        Start-MakeRoom
        Should -Invoke Set-PagingOff -Times 0
    }
    It 'puts everything back if the restart fails' {
        Mock Invoke-Shutdown { throw 'no' }
        { Start-MakeRoom } | Should -Throw 'no'
        Should -Invoke Set-Hibernation -ParameterFilter { $On } -Times 1
        Should -Invoke Restore-Paging -Times 1
        Test-Path $RoomPath | Should -BeFalse
    }
    It 'continues after the restart' {
        Start-MakeRoom
        Get-RoomPhase | Should -Be 'continue'
        Complete-MakeRoom
        Should -Invoke Invoke-Defrag -Times 1
        (Read-RoomState).Phase | Should -Be 'ready'
    }
    It 'puts everything back and lets hop open when the drive has gone by the restart' {
        Start-MakeRoom
        Mock Invoke-Defrag { throw 'No MSFT_Partition objects found with property DriveLetter equal to E.' }
        Complete-MakeRoom | Should -Be 'failed'
        Should -Invoke Set-Hibernation -ParameterFilter { $On } -Times 1
        Should -Invoke Restore-Paging -Times 1
        Test-Path $RoomPath | Should -BeFalse
        Get-RoomPhase | Should -BeNullOrEmpty
    }
    It 'says so when it finished' {
        Start-MakeRoom
        Complete-MakeRoom | Should -Be 'done'
    }
    It 'restores if the restart never happened' {
        Start-MakeRoom
        Mock Get-LastBoot { [datetime]'2000-01-01' }
        Get-RoomPhase | Should -Be 'restore'
    }
    It 'restores after a crash once it had finished' {
        Start-MakeRoom
        Complete-MakeRoom
        Get-RoomPhase | Should -Be 'restore'
    }
    It 'has nothing to do when it never ran' {
        Get-RoomPhase | Should -BeNullOrEmpty
        Restore-RoomSettings
        Should -Invoke Restore-Paging -Times 0
    }
    It 'only turns hibernation back on if it was on' {
        Mock Test-HibernationOn { $false }
        Start-MakeRoom
        Restore-RoomSettings
        Should -Invoke Set-Hibernation -ParameterFilter { $On } -Times 0
    }
    It 'keeps the task that puts things back until they are back' {
        Start-MakeRoom
        Complete-MakeRoom
        Should -Invoke Unregister-ResumeTask -Times 1
        Should -Invoke Unregister-RunAfterRestart -Times 0
    }
    It 'finishes restoring when one part fails' {
        Mock Set-Hibernation { if ($On) { throw 'no' } }
        Start-MakeRoom
        Restore-RoomSettings
        Should -Invoke Restore-Paging -Times 1
        Test-Path $RoomPath | Should -BeFalse
    }
}

Describe 'Make room setting the space aside' {
    BeforeAll {
        Mock Get-SignedInUser { 'PC\\someone' }
        $RoomPath = Join-Path $TestDrive 'make-room-aside.json'
        $AsidePath = Join-Path $TestDrive 'room-aside.json'
    }
    BeforeEach {
        Remove-Item $RoomPath, $AsidePath -ErrorAction SilentlyContinue
        $script:size = [int64]470GB
        $script:tail = [int64]0
        $script:shrinkable = [int64]200GB
        Mock Test-HibernationOn { $true }
        Mock Test-EnoughMemoryWithoutPaging { $true }
        Mock Get-PagingSettings { @('?:\pagefile.sys') }
        Mock Set-Hibernation { }
        Mock Clear-ChangeJournal { }
        Mock New-ChangeJournal { }
        Mock Set-PagingOff { }
        Mock Restore-Paging { }
        Mock Register-RunAfterRestart { }
        Mock Unregister-RunAfterRestart { }
        Mock Unregister-ResumeTask { }
        Mock Invoke-Shutdown { }
        Mock Invoke-Defrag { }
        Mock Get-LastBoot { [datetime]'2030-01-01' }
        Mock Get-Partition { [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 3; Offset = [int64]1GB; Size = $script:size } }
        Mock Get-TailFree { $script:tail }
        Mock Get-SupportedSize { [pscustomobject]@{ SizeMin = [int64]100GB; SizeMax = $script:size } }
        Mock Get-ShrinkableBytes { $script:shrinkable }
        Mock Resize-Partition { $script:tail += $script:size - $Size; $script:size = $Size }
    }
    It 'sets aside what Linux asked for once files have moved, then turns everything back on' {
        Start-MakeRoom '' 60 ([int64]72GB) 0
        Complete-MakeRoom | Should -Be 'done'
        Should -Invoke Resize-Partition -ParameterFilter { $Size -eq [int64]398GB } -Times 1
        $script:tail | Should -Be ([int64]72GB)
        (Read-RoomAside).SizeBefore | Should -Be ([int64]470GB)
        (Read-RoomAside).WantedLinuxGB | Should -Be 60
        # Nothing is left to keep them off for, so closing hop or restarting again loses nothing.
        Should -Invoke Restore-Paging -Times 1
        Should -Invoke Set-Hibernation -ParameterFilter { $On } -Times 1
        Test-Path $RoomPath | Should -BeFalse
    }
    It 'sets aside as far as Windows can, and keeps the settings off for the install' {
        $script:shrinkable = [int64]30GB
        Start-MakeRoom '' 60 ([int64]72GB) 0
        Complete-MakeRoom | Should -Be 'done'
        Should -Invoke Resize-Partition -ParameterFilter { $Size -eq [int64]440GB } -Times 1
        Should -Invoke Restore-Paging -Times 0
        (Read-RoomState).Phase | Should -Be 'ready'
    }
    It 'counts free space already after the drive' {
        $script:tail = [int64]72GB
        Start-MakeRoom '' 60 ([int64]72GB) 0
        Complete-MakeRoom
        Should -Invoke Resize-Partition -Times 0
        Should -Invoke Restore-Paging -Times 1
    }
    It 'keeps room inside the drive for the download' {
        Start-MakeRoom '' 60 ([int64]72GB) ([int64]8GB)
        Complete-MakeRoom
        Should -Invoke Get-ShrinkableBytes -ParameterFilter { $Reserve -eq $WindowsReserve + 8GB }
    }
    It 'sets nothing aside when it wasn''t asked to, as before' {
        Start-MakeRoom
        Complete-MakeRoom
        Should -Invoke Resize-Partition -Times 0
        Should -Invoke Restore-Paging -Times 0
        Test-Path $AsidePath | Should -BeFalse
    }
    It 'loses nothing when Windows refuses the shrink' {
        Mock Resize-Partition { throw 'The size of the extent is less than the minimum.' }
        Start-MakeRoom '' 60 ([int64]72GB) 0
        Complete-MakeRoom | Should -Be 'done'
        Test-Path $AsidePath | Should -BeFalse
        Should -Invoke Restore-Paging -Times 0
        (Read-RoomState).Phase | Should -Be 'ready'
    }
    It 'remembers the size the drive had before the first time, when it runs again' {
        $script:shrinkable = [int64]30GB
        Start-MakeRoom '' 60 ([int64]72GB) 0
        Complete-MakeRoom
        $script:shrinkable = [int64]200GB
        Restore-RoomSettings
        Start-MakeRoom '' 60 ([int64]72GB) 0
        Complete-MakeRoom
        $script:size | Should -Be ([int64]398GB)
        (Read-RoomAside).SizeBefore | Should -Be ([int64]470GB)
    }
    It 'says what is set aside, and forgets it once the space has gone' {
        Start-MakeRoom '' 60 ([int64]72GB) 0
        Complete-MakeRoom
        $aside = Get-RoomAside
        $aside.GB | Should -Be 72
        $aside.WantedLinuxGB | Should -Be 60
        $script:tail = [int64]0
        Get-RoomAside | Should -BeNullOrEmpty
        Test-Path $AsidePath | Should -BeFalse
    }
    It 'says how it sets the space aside, and that it can be given back' {
        ((Get-MakeRoomSteps '').Steps -join ' ') | Should -BeLike '*Sets the space aside for Linux*you can give it back*'
    }
}

Describe 'Get-InstallStatus' {
    BeforeAll {
        $installer = [pscustomobject]@{ Partition = $null; Label = 'HOPINSTALL'; Letter = 'H' }
    }
    BeforeEach {
        Mock Read-State { $null }
        Mock Get-HopPartitions { }
        Mock Get-FirmwareEntries { }
        Mock Get-BcdEntries { }
        Mock Test-LinuxInstalled { $false }
        Mock Test-Path { $true } -ParameterFilter { $LiteralPath -like '*BOOTX64.EFI' }
    }
    It 'is none on a clean PC' {
        Get-InstallStatus | Should -Be 'none'
    }
    It 'is ready once the copy has finished, even with no startup entry' {
        Mock Read-State { [pscustomobject]@{ Copied = $true; BootNumber = $null } }
        Mock Get-HopPartitions { $installer }
        Get-InstallStatus | Should -Be 'ready'
    }
    It 'keeps a setup made by an older build ready' {
        Mock Read-State { [pscustomobject]@{ BootNumber = 5 } }
        Mock Get-HopPartitions { [pscustomobject]@{ Partition = $null; Label = 'LINUXHOP'; Letter = 'H' } }
        Get-InstallStatus | Should -Be 'ready'
    }
    It 'gets the drive letter back instead of calling it a failed attempt' {
        Mock Read-State { [pscustomobject]@{ Copied = $true } }
        Mock Get-HopPartitions { [pscustomobject]@{ Partition = $null; Label = 'HOPINSTALL'; Letter = $null } }
        Mock Get-DriveLetter { 'H' }
        Get-InstallStatus | Should -Be 'ready'
    }
    It 'is installed when a new Linux boot loader appeared' {
        Mock Read-State { [pscustomobject]@{ Copied = $true } }
        Mock Get-HopPartitions { $installer }
        Mock Test-NewLinuxLoader { $true }
        Get-InstallStatus | Should -Be 'installed'
    }
    It 'is leftover when the copy never finished' {
        Mock Read-State { [pscustomobject]@{ Copied = $false; BootNumber = $null } }
        Mock Get-HopPartitions { $installer }
        Get-InstallStatus | Should -Be 'leftover'
    }
    It 'is leftover when only a startup entry remains' {
        Mock Get-FirmwareEntries { 7 }
        Get-InstallStatus | Should -Be 'leftover'
    }
}

Describe 'Test-LinuxInstalled' {
    BeforeEach { Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } } }
    It 'does not guess for a setup made before this was recorded' {
        Mock Get-LinuxLoaders { [pscustomobject]@{ Path = '\EFI\ubuntu\shimx64.efi' } }
        Test-LinuxInstalled ([pscustomobject]@{ Copied = $true }) | Should -BeFalse
    }
    It 'ignores a boot loader that was already there' {
        Mock Get-LinuxLoaders { [pscustomobject]@{ Path = '\EFI\pond\shimx64.efi' } }
        Test-LinuxInstalled ([pscustomobject]@{ LoadersBefore = @('\EFI\pond\shimx64.efi') }) | Should -BeFalse
    }
    It 'notices a new one' {
        Mock Get-LinuxLoaders { [pscustomobject]@{ Path = '\EFI\ubuntu\shimx64.efi' } }
        Test-LinuxInstalled ([pscustomobject]@{ LoadersBefore = @() }) | Should -BeTrue
    }
    Context 'when the firmware has dropped the startup entry' {
        BeforeEach {
            Mock Get-LinuxLoaders { }
            Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
            Mock Get-Partition { }
            Mock Get-LinuxPartitions { [pscustomobject]@{ Guid = '{new}' } }
        }
        It 'notices a new Linux partition' {
            Test-LinuxInstalled ([pscustomobject]@{ LoadersBefore = @(); LinuxBefore = @('{old}') }) | Should -BeTrue
        }
        It 'ignores a partition that was already there' {
            Test-LinuxInstalled ([pscustomobject]@{ LoadersBefore = @(); LinuxBefore = @('{new}') }) | Should -BeFalse
        }
        It 'does not guess for a setup made before partitions were recorded' {
            Test-LinuxInstalled ([pscustomobject]@{ LoadersBefore = @() }) | Should -BeFalse
        }
    }
}

Describe 'Get-CasperPartition' {
    BeforeAll {
        # The layout seen in QEMU: 512-byte sectors, and casper starting at sector 16986112.
        $sector = 512
        function New-Disk {
            @(
                [pscustomobject]@{ DiskNumber = 0; Offset = [int64]2048 * $sector; Size = [int64]204800 * $sector; GptType = $EspType; Guid = '{esp}'; PartitionNumber = 1 }
                [pscustomobject]@{ DiskNumber = 0; Offset = [int64]206848 * $sector; Size = [int64]2097152 * $sector; GptType = $BasicDataType; Guid = '{c}'; PartitionNumber = 2 }
                [pscustomobject]@{ DiskNumber = 0; Offset = [int64]2304000 * $sector; Size = [int64]14680064 * $sector; GptType = $BasicDataType; Guid = '{hop}'; PartitionNumber = 3 }
                [pscustomobject]@{ DiskNumber = 0; Offset = [int64]16986112 * $sector; Size = [int64]150784000 * $sector; GptType = $LinuxPartitionTypes[0]; Guid = '{casper}'; PartitionNumber = 4 }
            )
        }
        function New-State {
            [pscustomobject]@{
                RestartedAt = '2026-10-31T10:00:00'; LinuxBefore = @(); LoadersBefore = @()
                Partitions = @([pscustomobject]@{ Role = 'installer'; Offset = [int64]2304000 * $sector; Size = [int64]14680064 * $sector })
            }
        }
    }
    BeforeEach {
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Get-Disk { [pscustomobject]@{ Number = 0; LogicalSectorSize = 512 } }
        Mock Test-CasperContents { $true }
        Mock Get-LinuxLoaders { }
    }
    It 'finds what casper made' {
        (Get-CasperPartition (New-State) (New-Disk)).Guid | Should -Be '{casper}'
    }
    It 'finds it after a recovery partition too' {
        $disk = New-Disk
        $disk[3].Offset = [int64]163577856 * $sector
        $recovery = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]161478656 * $sector; Size = [int64]2099167 * $sector; GptType = $RecoveryType; Guid = '{re}'; PartitionNumber = 5 }
        (Get-CasperPartition (New-State) @($disk + $recovery)).Guid | Should -Be '{casper}'
    }
    It 'is not fooled by <why>' -ForEach @(
        @{ why = 'a state file from before the restart'; state = { $s = New-State; $s.RestartedAt = $null; $s }; disk = { New-Disk } }
        @{ why = 'a setup that did not record what was there'; state = { [pscustomobject]@{ RestartedAt = 'x'; Partitions = (New-State).Partitions } }; disk = { New-Disk } }
        @{ why = 'a partition that was there before hop'; state = { $s = New-State; $s.LinuxBefore = @('{casper}'); $s }; disk = { New-Disk } }
        @{ why = 'a partition before the installer'; state = { $s = New-State; $s.Partitions[0].Offset = [int64]166000000 * 512; $s }; disk = { New-Disk } }
        @{ why = 'a partition of another type'; state = { New-State }; disk = { $d = New-Disk; $d[3].GptType = $BasicDataType; $d } }
        @{ why = 'a partition not where casper starts one'; state = { New-State }; disk = { $d = New-Disk; $d[3].Offset = [int64]16984064 * 512; $d } }
        @{ why = 'a partition with another after it'; state = { New-State }; disk = { @(New-Disk) + [pscustomobject]@{ DiskNumber = 0; Offset = [int64]167700000 * 512; Size = 1MB; GptType = $BasicDataType; Guid = '{after}'; PartitionNumber = 5 } } }
    ) {
        Get-CasperPartition (& $state) (& $disk) | Should -BeNullOrEmpty
    }
    It 'leaves a partition holding something else' {
        Mock Test-CasperContents { $false }
        Get-CasperPartition (New-State) (New-Disk) | Should -BeNullOrEmpty
    }
    It 'leaves a partition on another disk' {
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 1 } }
        Get-CasperPartition (New-State) (New-Disk) | Should -BeNullOrEmpty
    }
    It 'does not make hop say Linux is installed' {
        Mock Get-Partition { New-Disk }
        Mock Get-LinuxPartitions { (New-Disk)[3] }
        Test-LinuxInstalled (New-State) | Should -BeFalse
    }
    It 'still says Linux is installed if another Linux partition is there' {
        Mock Get-Partition { New-Disk }
        Mock Test-CasperContents { $false }
        Mock Get-LinuxPartitions { (New-Disk)[3] }
        Test-LinuxInstalled (New-State) | Should -BeTrue
    }
    It 'still says Linux is installed when a new boot loader says so' {
        Mock Get-LinuxLoaders { [pscustomobject]@{ Path = '\EFI\ubuntu\shimx64.efi' } }
        Test-LinuxInstalled (New-State) | Should -BeTrue
    }
    It 'removes it, and nothing else' {
        Mock Get-Partition { New-Disk }
        Mock Remove-PartitionAt { }
        Remove-CasperPartition (New-State)
        Should -Invoke Remove-PartitionAt -Times 1 -Exactly -ParameterFilter { $Offset -eq [int64]16986112 * 512 }
    }
    It 'removes nothing it cannot tie to this setup' {
        Mock Get-Partition { New-Disk }
        Mock Test-CasperContents { $false }
        Mock Remove-PartitionAt { }
        Remove-CasperPartition (New-State)
        Should -Invoke Remove-PartitionAt -Times 0 -Exactly
    }
}

Describe 'Test-CasperContents' {
    BeforeAll {
        function New-ExtHead([string]$Label) {
            $head = New-Object byte[] (128KB)
            [BitConverter]::GetBytes([uint32]1000).CopyTo($head, 1024)
            $head[1080] = 0x53; $head[1081] = 0xEF
            [Text.Encoding]::ASCII.GetBytes($Label).CopyTo($head, 1144)
            , $head
        }
    }
    It 'reads the name of an ext file system, and only of one' {
        [Hop.DiskProbe]::ExtLabel((New-ExtHead 'writable')) | Should -BeExactly 'writable'
        [Hop.DiskProbe]::ExtLabel((New-Object byte[] (128KB))) | Should -BeNullOrEmpty
    }
    It 'knows an empty partition from one with anything on it' {
        [Hop.DiskProbe]::IsBlank((New-Object byte[] (128KB))) | Should -BeTrue
        [Hop.DiskProbe]::IsBlank((New-ExtHead 'writable')) | Should -BeFalse
    }
}

Describe 'Test-LinuxSignature' {
    It 'never picks a system or boot partition' {
        Test-LinuxSignature ([pscustomobject]@{ IsSystem = $true; IsBoot = $false; DiskNumber = 0; Offset = 0 }) | Should -BeFalse
        Test-LinuxSignature ([pscustomobject]@{ IsSystem = $false; IsBoot = $true; DiskNumber = 0; Offset = 0 }) | Should -BeFalse
    }
}

Describe 'Get-IsoKernelPath' {
    BeforeEach {
        $iso = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path "$iso\boot\grub" | Out-Null
    }
    It 'skips a memory tester listed first' {
        Set-Content "$iso\boot\grub\grub.cfg" "menuentry 'a' {`n  linux /boot/memtest.efi`n}`nmenuentry 'b' {`n  linux /casper/vmlinuz quiet`n}"
        Get-IsoKernelPath $iso | Should -Be "$iso\casper\vmlinuz"
    }
    It 'says nothing without a menu' {
        Get-IsoKernelPath (Join-Path $TestDrive 'none') | Should -BeNullOrEmpty
    }
    It 'reads Fedora''s menu, which is elsewhere and writes ($root) before its paths' {
        New-Item -ItemType Directory -Path "$iso\boot\grub2" -Force | Out-Null
        Remove-Item "$iso\boot\grub" -Recurse
        Set-Content "$iso\boot\grub2\grub.cfg" "menuentry 'a' {`n`tlinux (`$root)/boot/x86_64/loader/linux quiet`n}"
        Get-IsoKernelPath $iso | Should -Be "$iso\boot\x86_64\loader\linux"
    }
    It 'reads Omarchy 4.5''s kernel through the variable its menu sets first, not the one for Macs' {
        Set-Content "$iso\boot\grub\grub.cfg" @'
set live_kernel=linux-omarchy
if [ -f '/arch/boot/x86_64/vmlinuz-linux-t2' ]; then
            if [ "${sys_vendor}" == 'Apple Inc.' ]; then
                set live_kernel=linux-t2
            fi
fi
menuentry "Omarchy (x86_64, ${archiso_platform})" --id 'archlinux' {
    set gfxpayload=keep
    linux /arch/boot/x86_64/vmlinuz-${live_kernel} archisobasedir=arch archisosearchuuid=2026-11-02-03-43-50-00 copytoram=n quiet splash
    initrd /arch/boot/x86_64/initramfs-${live_kernel}.img
}
'@
        Get-IsoKernelPath $iso | Should -Be "$iso\arch\boot\x86_64\vmlinuz-linux-omarchy"
    }
    It 'leaves a variable the menu never sets, so the kernel is not found' {
        Set-Content "$iso\boot\grub\grub.cfg" 'linux /k-${unknown} quiet'
        Get-IsoKernelPath $iso | Should -Be "$iso\k-`${unknown}"
    }
    It 'reads NixOS''s menu, which is in EFI/BOOT' {
        New-Item -ItemType Directory -Path "$iso\EFI\BOOT" -Force | Out-Null
        Set-Content "$iso\EFI\BOOT\grub.cfg" "menuentry 'NixOS' {`n  linux /boot/nix/store/aaa-linux-6.18.68/kernel`n  initrd /boot/nix/store/bbb-initrd-linux-6.18.68/initrd`n}"
        Get-IsoKernelPath $iso | Should -Be "$iso\boot\nix\store\aaa-linux-6.18.68\kernel"
    }
}

Describe 'Boot config' {
    BeforeAll {
        function Get-CatalogEntry([string]$Id) { Get-Distro $Id '' }
        function Get-Edited([string]$Id, [string]$Text) { Get-EditedBootConfig (Get-CatalogEntry $Id) $Text }
    }
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path "$root\boot\grub2", "$root\boot\grub", "$root\loader\entries" -Force | Out-Null
    }
    It 'points Fedora at the installer partition, as in Fedora 44''s menu' {
        $text = Get-Edited 'fedora' "search --file --set=root /boot/0xf20784ad`n`tlinux (`$root)/boot/x86_64/loader/linux quiet rhgb  root=live:CDLABEL=Fedora-WS-Live-44 rd.live.image rd.live.check`n"
        $text | Should -BeLike "*root=live:LABEL=$InstallerLabel *rd.live.image*"
        $text | Should -BeLike "search --no-floppy --label --set=root $InstallerLabel*"
        $text | Should -Not -BeLike '*CDLABEL*'
        $text | Should -Not -BeLike '*rd.live.check*'
    }
    It 'points Ultramarine at the installer partition, as in Ultramarine 44''s menu' {
        $text = Get-Edited 'ultramarine' "search --no-floppy --set=root --label 'UM-Gn-Live-Anaconda'`n`tlinux /boot/vmlinuz root=live:CDLABEL=UM-Gn-Live-Anaconda rd.live.image rd.live.check enforcing=0 quiet rhgb`n"
        $text | Should -BeLike "*root=live:LABEL=$InstallerLabel *rd.live.image enforcing=0 quiet rhgb*"
        $text | Should -BeLike "search --no-floppy --label --set=root $InstallerLabel*"
        $text | Should -Not -BeLike '*UM-Gn*'
    }
    It 'frees the installer''s drive for Anaconda without losing the desktop, as tested in Fedora 44' {
        foreach ($id in 'fedora', 'ultramarine') {
            $text = Get-Edited $id 'linux /x root=live:CDLABEL=X rd.live.image'
            # Quoted for GRUB, so that it stays one argument. Each of the others stops systemd.run replacing the normal start.
            $text | Should -BeLike '*"systemd.run=/usr/bin/umount -l /run/initramfs/live" *'
            foreach ($needed in 'systemd.run_success_action=none', 'systemd.run_failure_action=none', 'systemd.unit=graphical.target', 'systemd.wants=kernel-command-line.service') {
                $text | Should -BeLike "* $needed *"
            }
        }
    }
    It 'points Omarchy at its second partition and frees its disk, the same however often it runs' {
        $omarchy = Get-CatalogEntry 'omarchy'
        $text = Get-EditedBootConfig $omarchy 'linux /arch/boot/x86_64/vmlinuz-linux-t2 archisobasedir=arch archisosearchuuid=2026-10-19-22-18-53-00 quiet splash'
        $text | Should -BeLike "linux /arch/boot/x86_64/vmlinuz-linux-t2 archisobasedir=arch archisolabel=$LiveLabel `"systemd.run=mkdir -p /run/hop`" *systemd.unit=multi-user.target* quiet splash"
        Get-EditedBootConfig $omarchy $text | Should -BeExactly $text
    }
    It 'lets go of Omarchy''s disk, then puts back the folder 4.5''s installer reads its image from' {
        $text = Get-Edited 'omarchy' 'linux /k archisobasedir=arch archisosearchuuid=2026-11-02-03-43-50-00 copytoram=n quiet'
        @([regex]::Matches($text, '"systemd\.run=([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) | Should -Be @(
            'mkdir -p /run/hop'
            'mount --bind /run/archiso/bootmnt/arch /run/hop'
            'umount -l /run/archiso/bootmnt'
            'mkdir -p /run/archiso/bootmnt/arch'
            'mount --bind /run/hop /run/archiso/bootmnt/arch')
        # GRUB escapes a quote inside quotes, so the kernel would pass on \' and a shell would get it wrong. That's why there's none.
        $text | Should -Not -Match "'"
        $text | Should -Not -Match '[$%\\]'
        $text | Should -BeLike '*copytoram=n quiet'
    }
    It 'points CachyOS and Arch at the installer partition, and keeps their other settings' {
        Get-Edited 'cachyos' 'linux /arch/boot/x86_64/vmlinuz-linux-cachyos archisobasedir=arch archisosearchuuid=2026-08-09-15-47-03-00 cow_spacesize=10G' |
            Should -Be "linux /arch/boot/x86_64/vmlinuz-linux-cachyos archisobasedir=arch archisolabel=$InstallerLabel cow_spacesize=10G"
        Get-Edited 'arch' 'options  archisobasedir=arch archisosearchuuid=2026-10-01-14-49-03-00 ' |
            Should -Be "options  archisobasedir=arch archisolabel=$InstallerLabel "
    }
    It 'changes every Arch boot entry, and leaves the memory tester alone' {
        Set-Content "$root\loader\entries\01-archiso-linux.conf" 'options  archisobasedir=arch archisosearchuuid=2026 '
        Set-Content "$root\loader\entries\02-archiso-speech-linux.conf" 'options  archisobasedir=arch archisosearchuuid=2026 accessibility=on'
        Set-Content "$root\loader\entries\03-archiso-memtest86+x64.conf" 'efi /boot/memtest86+/memtest.efi'
        Update-BootConfig (Get-CatalogEntry 'arch') $root
        Get-Content "$root\loader\entries\01-archiso-linux.conf" | Should -BeLike "*archisolabel=$InstallerLabel*"
        Get-Content "$root\loader\entries\02-archiso-speech-linux.conf" | Should -BeLike "*archisolabel=$InstallerLabel accessibility=on"
        Get-Content "$root\loader\entries\03-archiso-memtest86+x64.conf" | Should -Be 'efi /boot/memtest86+/memtest.efi'
    }
    It 'keeps every other byte, adds no byte order mark and copes with a read-only copy' {
        $path = "$root\boot\grub2\grub.cfg"
        # A menu title in UTF-8, and Unix line endings GRUB relies on.
        $before = [Text.Encoding]::UTF8.GetBytes("menuentry 'Dévelop' {`n`troot=live:CDLABEL=X quiet`n}`n")
        [IO.File]::WriteAllBytes($path, $before)
        Set-ItemProperty -LiteralPath $path -Name IsReadOnly -Value $true
        Update-BootConfig (Get-CatalogEntry 'fedora') $root
        $edited = (Get-CatalogEntry 'fedora').BootEdits['root=live:CDLABEL=\S+']
        $expected = [Text.Encoding]::UTF8.GetBytes("menuentry 'Dévelop' {`n`t$edited quiet`n}`n")
        ([IO.File]::ReadAllBytes($path) -join ',') | Should -Be ($expected -join ',')
    }
    It 'tells casper not to take the space, before anything the installed system would copy' -ForEach @(
        @{ id = 'ubuntu'; line = '    linux  /casper/vmlinuz  --- quiet splash'; want = '    linux  /casper/vmlinuz nopersistent  --- quiet splash' }
        @{ id = 'zorin'; line = "`tlinux /casper/vmlinuz maybe-ubiquity quiet splash ---"; want = "`tlinux /casper/vmlinuz nopersistent maybe-ubiquity quiet splash ---" }
        @{ id = 'mint-cinnamon-22'; line = "`tlinux`t/casper/vmlinuz  boot=casper uuid=6e72f523 username=mint"; want = "`tlinux`t/casper/vmlinuz nopersistent  boot=casper uuid=6e72f523 username=mint" }
        @{ id = 'elementary'; line = ' linux /casper/vmlinuz boot=casper maybe-ubiquity quiet splash'; want = ' linux /casper/vmlinuz nopersistent boot=casper maybe-ubiquity quiet splash' }
        @{ id = 'pop'; line = "`tlinux /casper_pop-os_24.04_amd64/vmlinuz.efi boot=casper live-media-path=/casper_pop-os_24.04_amd64"; want = "`tlinux /casper_pop-os_24.04_amd64/vmlinuz.efi nopersistent boot=casper live-media-path=/casper_pop-os_24.04_amd64" }
    ) {
        Get-Edited $id $line | Should -Be $want
    }
    It 'changes every entry but the memory tester, and changes nothing else' {
        $path = "$root\boot\grub\grub.cfg"
        [IO.File]::WriteAllBytes($path, [Text.Encoding]::ASCII.GetBytes("menuentry 'Try' {`n linux /casper/vmlinuz --- quiet`n}`nmenuentry 'Safe' {`n linux /casper/vmlinuz nomodeset --- quiet`n}`nmenuentry 'Test' {`n linux /boot/memtest.efi`n}`n"))
        Update-BootConfig (Get-CatalogEntry 'ubuntu') $root
        [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($path)) |
            Should -Be "menuentry 'Try' {`n linux /casper/vmlinuz nopersistent --- quiet`n}`nmenuentry 'Safe' {`n linux /casper/vmlinuz nopersistent nomodeset --- quiet`n}`nmenuentry 'Test' {`n linux /boot/memtest.efi`n}`n"
    }
    It 'does nothing the second time, even with the copy to memory there' {
        $path = "$root\boot\grub\grub.cfg"
        [IO.File]::WriteAllBytes($path, [Text.Encoding]::ASCII.GetBytes("linux /casper/vmlinuz toram nopersistent --- quiet`n"))
        $before = [IO.File]::ReadAllBytes($path)
        Update-BootConfig (Get-CatalogEntry 'ubuntu') $root
        ([IO.File]::ReadAllBytes($path) -join ',') | Should -Be ($before -join ',')
    }
    It 'copes with both changes together when replacing Windows' {
        $distro = Get-CatalogEntry 'ubuntu'
        Get-EditedBootConfig $distro 'linux /casper/vmlinuz --- quiet' -FullDisk | Should -Be 'linux /casper/vmlinuz toram nopersistent --- quiet'
    }
    It 'knows a menu it can edit, and says so when a new release changes it' {
        $fedora = Get-CatalogEntry 'fedora'
        Test-BootConfigKnown $fedora $root | Should -BeFalse
        Set-Content "$root\boot\grub2\grub.cfg" 'linux /x root=UUID=abc'
        Test-BootConfigKnown $fedora $root | Should -BeFalse
        Set-Content "$root\boot\grub2\grub.cfg" 'linux /x root=live:CDLABEL=abc'
        Test-BootConfigKnown $fedora $root | Should -BeTrue
    }
    It 'needs a casper line in Ubuntu''s menu, and accepts one' {
        $ubuntu = Get-CatalogEntry 'ubuntu'
        Test-BootConfigKnown $ubuntu $root | Should -BeFalse
        Set-Content "$root\boot\grub\grub.cfg" 'linux /boot/memtest.efi'
        Test-BootConfigKnown $ubuntu $root | Should -BeFalse
        Set-Content "$root\boot\grub\grub.cfg" 'linux /casper/vmlinuz --- quiet'
        Test-BootConfigKnown $ubuntu $root | Should -BeTrue
    }
}

Describe 'Copy-EspLoader' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        $source = "$root\EFI\BOOT"
        $folder = "$root\esp\EFI\hop"
        New-Item -ItemType Directory -Path $source | Out-Null
        Set-Content "$source\BOOTx64.EFI" 'shim'
        Set-Content "$source\grubx64.efi" 'grub'
        Set-Content "$source\grub.cfg" 'from the iso'
    }
    It 'writes Ubuntu''s files exactly as builds before this one did' {
        Copy-EspLoader (Get-Catalog | Where-Object Id -eq 'ubuntu') $source $folder
        @(Get-ChildItem $folder | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('BOOTx64.EFI', 'grub.cfg', 'grubx64.efi')
        [IO.File]::ReadAllText("$folder\grub.cfg") | Should -BeExactly "search --no-floppy --file --set=root /.disk/info`r`nset prefix=(`$root)/boot/grub`r`nconfigfile `$prefix/grub.cfg`r`n"
    }
    It 'writes the same for a chosen ISO, Zorin OS and Debian, which have /.disk/info' {
        foreach ($distro in (Get-Distro 'custom' 'a.iso'), (Get-Catalog | Where-Object Id -eq 'zorin'), (Get-Catalog | Where-Object Id -eq 'debian')) {
            (Get-EspGrubConfig $distro) -join '|' | Should -BeExactly 'search --no-floppy --file --set=root /.disk/info|set prefix=($root)/boot/grub|configfile $prefix/grub.cfg'
        }
    }
    It 'finds the installer by label for systems without /.disk/info' {
        foreach ($case in @(@('fedora', 'boot/grub2'), @('ultramarine', 'boot/grub'), @('cachyos', 'boot/grub'))) {
            (Get-EspGrubConfig (Get-Catalog | Where-Object Id -eq $case[0])) -join '|' |
                Should -BeExactly "search --no-floppy --label --set=root $InstallerLabel|set prefix=(`$root)/$($case[1])|configfile `$prefix/grub.cfg"
        }
    }
    It 'leaves the 32-bit files behind, which BOOTX64.EFI never starts, and counts what it copies' {
        foreach ($name in 'BOOTIA32.EFI', 'grubia32.efi', 'mmia32.efi', 'mmx64.efi') { Set-Content "$source\$name" $name }
        $fedora = Get-Catalog | Where-Object Id -eq 'fedora'
        Copy-EspLoader $fedora $source $folder
        @(Get-ChildItem $folder -Filter '*.efi' | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('BOOTx64.EFI', 'grubx64.efi', 'mmx64.efi')
        @(Get-EspLoaderFiles $fedora $source | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('BOOTx64.EFI', 'grubx64.efi', 'mmx64.efi')
    }
    It 'counts the EFI Shell for Arch, which is what it copies' {
        $arch = Get-Catalog | Where-Object Id -eq 'arch'
        Set-Content "$root\shellx64.efi" 'shell'
        @(Get-EspLoaderFiles $arch $source | ForEach-Object { $_.Name }) | Should -Be @('shellx64.efi')
    }
    It 'starts Arch through the ISO''s EFI Shell, because systemd-boot cannot leave its partition' {
        $arch = Get-Catalog | Where-Object Id -eq 'arch'
        Set-Content "$root\shellx64.efi" 'shell'
        Copy-EspLoader $arch $source $folder
        (Get-Content "$folder\BOOTX64.EFI") | Should -Be 'shell'
        "$folder\grub.cfg" | Should -Not -Exist
        "$folder\grubx64.efi" | Should -Not -Exist
        $script = (Get-Content "$folder\startup.nsh") -join "`n"
        $script | Should -BeLike '*if exist fs%a:\arch\x86_64\airootfs.sfs then*'
        $script | Should -BeLike "*if exist \EFI\BOOT\$HiddenLoader then*\EFI\BOOT\$HiddenLoader*\EFI\BOOT\BOOTx64.EFI*"
    }
}

Describe 'Read-Iso' {
    BeforeAll {
        function New-IsoFiles([hashtable]$Files) {
            foreach ($name in $Files.Keys) {
                $path = Join-Path $isoRoot $name
                New-Item -ItemType Directory -Path (Split-Path $path -Parent) -Force | Out-Null
                Set-Content -LiteralPath $path -Value $Files[$name]
            }
        }
    }
    BeforeEach {
        $isoRoot = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $isoRoot | Out-Null
        New-PSDrive -Name HOPISO -PSProvider FileSystem -Root $isoRoot -Scope Global | Out-Null
        Mock Mount-Iso { 'HOPISO' }
        Mock Get-SecureBootProblem { }
        Mock Set-Status { }
    }
    AfterEach { Remove-PSDrive -Name HOPISO -Scope Global }
    It 'still wants casper and /.disk/info for a chosen ISO' {
        New-IsoFiles @{ 'EFI\BOOT\BOOTX64.EFI' = 'x'; 'LiveOS\squashfs.img' = 'x' }
        { Read-Iso 'a.iso' (Get-Distro 'custom' 'a.iso') } | Should -Throw "*hasn't learned yet*"
    }
    It 'says what it can use when it doesn''t know an ISO at all' {
        New-IsoFiles @{ 'EFI\BOOT\BOOTX64.EFI' = 'x'; 'other\thing.img' = 'x' }
        { Read-Iso 'a.iso' (Get-Distro 'custom' 'a.iso') } | Should -Throw '*Ubuntu-style*'
    }
    It 'says an ARM64 ISO is for another kind of PC, not that it isn''t UEFI' {
        New-IsoFiles @{ 'EFI\BOOT\BOOTAA64.EFI' = 'x' }
        { Read-Iso 'a.iso' (Get-Distro 'nixos' 'a.iso') } | Should -Throw '*ARM64*Intel or AMD*'
    }
    It 'accepts Fedora, whose ISO has neither' {
        New-IsoFiles @{ 'EFI\BOOT\BOOTX64.EFI' = 'x'; 'LiveOS\squashfs.img' = 'x'; 'boot\grub2\grub.cfg' = 'linux ($root)/boot/x root=live:CDLABEL=a'; 'boot\x' = 'x' }
        (Read-Iso 'a.iso' (Get-Catalog | Where-Object Id -eq 'fedora')).Letter | Should -Be 'HOPISO'
    }
    It 'refuses the wrong file for the system picked' {
        New-IsoFiles @{ 'EFI\BOOT\BOOTX64.EFI' = 'x'; 'boot\grub2\grub.cfg' = 'root=live:CDLABEL=a' }
        { Read-Iso 'a.iso' (Get-Catalog | Where-Object Id -eq 'fedora') } | Should -Throw "*doesn't look like Fedora*"
    }
    Context 'Omarchy' {
        BeforeEach {
            $omarchy = Get-Catalog | Where-Object Id -eq 'omarchy'
            $menu = 'linux /arch/boot/x86_64/vmlinuz-linux-t2 archisobasedir=arch archisosearchuuid=2026-10-19-22-18-53-00 quiet'
        }
        It 'keeps its live image apart from what goes on FAT32' {
            New-IsoFiles @{ 'EFI\BOOT\BOOTX64.EFI' = 'x'; 'arch\x86_64\airootfs.sfs' = 'x' * 1000; 'arch\x86_64\airootfs.sha512' = 'x'; 'arch\boot\x86_64\vmlinuz-linux-t2' = 'x'; 'boot\grub\grub.cfg' = $menu }
            $iso = Read-Iso 'a.iso' $omarchy
            @($iso.LiveFiles.Name | Sort-Object) | Should -Be @('airootfs.sfs', 'airootfs.sha512')
            $iso.LiveBytes | Should -BeGreaterThan 1000
            $iso.Bytes | Should -BeLessThan 1000
            $iso.LiveGB | Should -Be 1
            $iso.InstallerGB | Should -Be 4
        }
        It 'puts 4.5''s root image next to its live image, where its installer looks, and the kernel on FAT32' {
            # Its menu names the kernel through a variable, as the real one does.
            $menu45 = "set live_kernel=linux-omarchy`nmenuentry 'Omarchy' {`n    linux /arch/boot/x86_64/vmlinuz-`${live_kernel} archisobasedir=arch archisosearchuuid=2026-11-02-03-43-50-00 copytoram=n quiet`n}"
            New-IsoFiles @{ 'EFI\BOOT\BOOTX64.EFI' = 'x'; 'arch\x86_64\airootfs.sfs' = 'x'; 'arch\x86_64\airootfs.sha512' = 'x'; 'arch\x86_64\omarchy-root.img.zst' = 'x' * 2000
                'arch\x86_64\omarchy-root.img.zst.sha256' = 'x'; 'arch\boot\x86_64\vmlinuz-linux-omarchy' = 'x'; 'arch\pkglist.x86_64.txt' = 'x'; 'boot\grub\grub.cfg' = $menu45 }
            $iso = Read-Iso 'a.iso' $omarchy
            @($iso.LiveFiles.Name | Sort-Object) | Should -Be @('airootfs.sfs', 'airootfs.sha512', 'omarchy-root.img.zst', 'omarchy-root.img.zst.sha256')
            $iso.LiveBytes | Should -BeGreaterThan 2000
            $iso.Bytes | Should -BeLessThan 1000
        }
        It 'sizes the partitions for the real ISOs as the virtual PC had them' {
            # 4.5.0-rc3: 249 MB for FAT32, and its live and root images, 6.3 GB, for exFAT. 4.0.6: 294 MB and 6.1 GB.
            Get-InstallerGB 249367835 | Should -Be 4
            Get-LiveGB 6262326139 | Should -Be 7
            Get-InstallerGB 293878842 | Should -Be 4
            Get-LiveGB 6129025167 | Should -Be 7
            Get-LiveGB 0 | Should -Be 0
        }
        It 'lets 4.5 replace Windows, and refuses it a second disk, which hop has only tried with 4.0' {
            New-IsoFiles @{ 'arch\x86_64\omarchy-root.img.zst' = 'x' }
            $iso = [pscustomobject]@{ Letter = 'HOPISO' }
            { Assert-IsoTriedThere $omarchy $iso -FullDisk } | Should -Not -Throw
            { Assert-IsoTriedThere $omarchy $iso -SecondDisk } | Should -Throw "hop hasn't tried this version of Omarchy on a second disk*Nothing has been changed*disk Windows is on."
            { Assert-IsoTriedThere $omarchy $iso } | Should -Not -Throw
        }
        It 'refuses 4.6, whose root image is another kind, both ways' {
            New-IsoFiles @{ 'arch\x86_64\omarchy-root.sfs' = 'x' }
            $iso = [pscustomobject]@{ Letter = 'HOPISO' }
            { Assert-IsoTriedThere $omarchy $iso -FullDisk } | Should -Throw "hop hasn't tried replacing Windows*"
            { Assert-IsoTriedThere $omarchy $iso -SecondDisk } | Should -Throw "hop hasn't tried this version of Omarchy on a second disk*"
        }
        It 'lets 4.0 go on a second disk, and refuses it replacing Windows, which is now made for 4.5''s root image' {
            New-IsoFiles @{ 'arch\x86_64\airootfs.sfs' = 'x' }
            $iso = [pscustomobject]@{ Letter = 'HOPISO' }
            { Assert-IsoTriedThere $omarchy $iso -FullDisk } | Should -Throw "hop hasn't tried replacing Windows with this version of Omarchy*Nothing has been changed*next to Windows."
            { Assert-IsoTriedThere $omarchy $iso -SecondDisk } | Should -Not -Throw
        }
    }
    It 'has no second partition for anything else' {
        New-IsoFiles @{ 'EFI\BOOT\BOOTX64.EFI' = 'x'; 'arch\x86_64\airootfs.sfs' = 'x'; 'k' = 'x'; 'boot\grub\grub.cfg' = 'linux /k archisobasedir=arch archisosearchuuid=2026' }
        $iso = Read-Iso 'a.iso' (Get-Catalog | Where-Object Id -eq 'cachyos')
        $iso.LiveGB | Should -Be 0
        $iso.Bytes | Should -BeGreaterThan 0
    }
    It 'refuses a release that starts in a way hop cannot edit, before the disk changes' {
        New-IsoFiles @{ 'EFI\BOOT\BOOTX64.EFI' = 'x'; 'arch\x86_64\airootfs.sfs' = 'x'; 'boot\grub\grub.cfg' = 'linux /k archisodevice=/dev/x' }
        { Read-Iso 'a.iso' (Get-Catalog | Where-Object Id -eq 'cachyos') } | Should -Throw "*doesn't know yet*Nothing has been changed*"
    }
}

Describe 'The window''s figure for the installer' {
    It 'matches Read-Iso for an ISO of <gb> GB' -ForEach @(
        @{ gb = 1; expected = 4 }, @{ gb = 3.5; expected = 4 }, @{ gb = 6; expected = 7 }, @{ gb = 6.5; expected = 7 }, @{ gb = 12; expected = 13 }
    ) {
        [Hop.Engine]::InstallerGBFor([int64]($gb * 1GB)) | Should -Be $expected
        [int][math]::Max([double]4, [math]::Ceiling(([int64]($gb * 1GB) + 512MB) / 1GB)) | Should -Be $expected
    }
}

Describe 'Get-StateDistro' {
    It 'finds the system an install was for' {
        (Get-StateDistro ([pscustomobject]@{ DistroId = 'fedora'; Distro = 'Fedora Workstation' })).GrubDir | Should -Be 'boot/grub2'
    }
    It 'treats one no longer in the catalog as a chosen ISO, which starts as Ubuntu does' {
        $distro = Get-StateDistro ([pscustomobject]@{ DistroId = 'gone'; Distro = 'Gone' })
        $distro.Name | Should -Be 'Gone'
        $distro.GrubDir | Should -BeNullOrEmpty
    }
}

Describe 'Repair-ShortenedNames' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path "$root\dists\noble\main\binary-amd64", "$root\pool\main" | Out-Null
        $long = 'system76-firmware-daemon_1.0.77~1784843200~24.04~0337bd4_amd64.deb'
    }
    It 'gives a shortened package its real name back' {
        Set-Content "$root\dists\noble\main\binary-amd64\Packages" "Package: a`nFilename: ./pool/main/$long`n"
        Set-Content "$root\pool\main\system76-firmware-daemon_1.0.77~1784843200~24.04~0337bd4_amd6.deb" 'x'
        Repair-ShortenedNames $root
        "$root\pool\main\$long" | Should -Exist
    }
    It 'reads a compressed index' {
        $file = [IO.File]::Create("$root\dists\noble\main\binary-amd64\Packages.gz")
        $zip = New-Object IO.Compression.GZipStream($file, [IO.Compression.CompressionMode]::Compress)
        $bytes = [Text.Encoding]::ASCII.GetBytes("Filename: pool/main/$long`n")
        $zip.Write($bytes, 0, $bytes.Length)
        $zip.Dispose()
        Set-Content "$root\pool\main\system76-firmware-daemon_1.0.77~1784843200~24.04~0337bd4_amd6.deb" 'x'
        Repair-ShortenedNames $root
        "$root\pool\main\$long" | Should -Exist
    }
    It 'never renames a file the index also lists' {
        $short = 'system76-firmware-daemon_1.0.77~1784843200~24.04~0337bd4_amd6.deb'
        Set-Content "$root\dists\noble\main\binary-amd64\Packages" "Filename: pool/main/$long`nFilename: pool/main/$short`n"
        Set-Content "$root\pool\main\$short" 'x'
        Repair-ShortenedNames $root
        "$root\pool\main\$short" | Should -Exist
        "$root\pool\main\$long" | Should -Not -Exist
    }
    It 'does not guess between two candidates' {
        Set-Content "$root\dists\noble\main\binary-amd64\Packages" "Filename: pool/main/$long`n"
        Set-Content "$root\pool\main\system76-firmware-daemon_1.0.77~1784843200~24.04~0337bd4_amd6.deb" 'x'
        Set-Content "$root\pool\main\system76-firmware-daemon_1.0.77~1784843200~24.04~0337bd4_a.deb" 'x'
        Repair-ShortenedNames $root
        "$root\pool\main\$long" | Should -Not -Exist
    }
    It 'copes with an ISO that has no package indexes' {
        { Repair-ShortenedNames (Join-Path $TestDrive 'empty') } | Should -Not -Throw
    }
}

Describe 'Get-RecordedPartitions' {
    BeforeEach {
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Get-Partition {
            [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 4; Offset = [int64]500GB; Size = [int64]8GB; IsSystem = $false; IsBoot = $false }
            [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 5; Offset = [int64]400GB; Size = [int64]60GB; IsSystem = $false; IsBoot = $false }
        }
        Mock Read-PartitionHead { New-Object byte[] 16 }
        Mock Get-Volume { $null }
    }
    It 'finds a recorded partition that was never formatted' {
        $state = [pscustomobject]@{ Partitions = @([pscustomobject]@{ Role = 'installer'; Offset = [int64]500GB; Size = [int64]8GB }) }
        @(Get-RecordedPartitions $state @('installer')).PartitionNumber | Should -Be 4
    }
    It 'only looks at the roles asked for' {
        $state = [pscustomobject]@{ Partitions = @([pscustomobject]@{ Role = 'root'; Offset = [int64]400GB; Size = [int64]60GB }) }
        @(Get-RecordedPartitions $state @('installer')).Count | Should -Be 0
    }
    It 'leaves it alone once Linux has been installed there' {
        Mock Read-PartitionHead { [byte[]](0, 1, 0) }
        $state = [pscustomobject]@{ Partitions = @([pscustomobject]@{ Role = 'root'; Offset = [int64]400GB; Size = [int64]60GB }) }
        @(Get-RecordedPartitions $state @('root')).Count | Should -Be 0
    }
    It 'copes with no state' {
        @(Get-RecordedPartitions $null @('installer')).Count | Should -Be 0
    }
}

Describe 'Firmware' {
    It 'can tell how this PC started' {
        [Hop.Firmware]::IsUefi() | Should -BeOfType [bool]
    }
}

Describe 'Get-StartupInfo' {
    BeforeEach {
        Mock Test-System { throw 'blocked' }
        Mock Read-State { $null }
        Mock Test-CameBack { $false }
        Mock Test-SecureBoot { $false }
        Mock Get-BootMenuKey { 'F12' }
        Mock Get-OtherSystem { $null }
        Mock Get-SpaceInfo { [pscustomobject]@{ UsableGB = 100; TailFree = 0; Partition = [pscustomobject]@{ DiskNumber = 0; Size = [int64]200GB } } }
        Mock Get-Volume { [pscustomobject]@{ Size = [int64]200GB; SizeRemaining = [int64]100GB } }
        Mock Get-Disk { [pscustomobject]@{ FriendlyName = 'Disk' } }
        Mock Get-DriveTargets { }
        Mock Get-DownloadDrives { }
    }
    It 'stops a new install on a PC with a blocker' {
        Mock Get-InstallStatus { 'none' }
        { Get-StartupInfo } | Should -Throw 'blocked'
    }
    It 'still lets someone undo on that PC' {
        Mock Get-InstallStatus { 'leftover' }
        (Get-StartupInfo).Status | Should -Be 'leftover'
    }
    It 'says which drive a setup took its space from, for Undo to report on' {
        Mock Get-InstallStatus { 'ready' }
        Mock Get-StateDisk { 0 }
        Mock Read-State { [pscustomobject]@{ TargetOffset = [int64]1GB; TargetLetter = 'D' } }
        (Get-StartupInfo).StateLetter | Should -Be 'D'
    }
    It 'takes a setup from before that was recorded to mean C:' {
        Mock Get-InstallStatus { 'ready' }
        Mock Get-StateDisk { 0 }
        Mock Read-State { [pscustomobject]@{ Copied = $true } }
        (Get-StartupInfo).StateLetter | Should -Be $env:SystemDrive.TrimEnd(':')
    }
}

Describe 'Get-WindowsEsp' {
    BeforeEach {
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 1 } }
        Mock Get-Partition {
            [pscustomobject]@{ Guid = '{other}'; DiskNumber = 1; GptType = $EspType; IsSystem = $false }
            [pscustomobject]@{ Guid = '{first}'; DiskNumber = 0; GptType = $EspType; IsSystem = $true }
            [pscustomobject]@{ Guid = '{data}'; DiskNumber = 1; GptType = $BasicDataType; IsSystem = $false }
        }
    }
    It 'finds the one Windows starts from, even on another disk' {
        (Get-WindowsEsp).Guid | Should -Be '{first}'
    }
    It 'takes the one Use-Esp opens over the lowest Windows Boot Manager entry, when there are two' {
        Mock Get-BootEntries {
            [pscustomobject]@{ Number = 0; Path = '\EFI\Microsoft\Boot\bootmgfw.efi'; PartitionGuid = '{other}' }
            [pscustomobject]@{ Number = 1; Path = '\EFI\Microsoft\Boot\bootmgfw.efi'; PartitionGuid = '{first}' }
        }
        (Get-WindowsEsp).Guid | Should -Be '{first}'
    }
    It 'goes by the startup entry when Windows does not say which it started from' {
        Mock Get-Partition {
            [pscustomobject]@{ Guid = '{other}'; DiskNumber = 1; GptType = $EspType; IsSystem = $false }
            [pscustomobject]@{ Guid = '{first}'; DiskNumber = 0; GptType = $EspType; IsSystem = $false }
        }
        Mock Get-BootEntries { [pscustomobject]@{ Number = 0; Path = '\EFI\Microsoft\Boot\bootmgfw.efi'; PartitionGuid = '{first}' } }
        (Get-WindowsEsp).Guid | Should -Be '{first}'
    }
    It 'falls back to the Windows disk' {
        Mock Get-BootEntries { }
        Mock Get-Partition { [pscustomobject]@{ Guid = '{other}'; DiskNumber = 1; GptType = $EspType; IsSystem = $false } }
        (Get-WindowsEsp).Guid | Should -Be '{other}'
    }
    It 'says so when there is none' {
        Mock Get-Partition { }
        { Get-WindowsEsp } | Should -Throw '*EFI system partition*'
    }
}

Describe 'Invoke-Cleanup' {
    BeforeEach {
        Mock Test-RemovalRenumbersLinux { $false }   # these disks can't be read for their GPT
        Mock Get-LinuxLoaders { }
        Mock Test-LinuxStays { $true }
        Mock Get-BootEntries { }
        Mock Remove-FirmwareEntry { $script:entriesRemoved += $Number }
        $script:entriesRemoved = @()
        $script:removed = @()
        $script:cleared = @()
        $state = [pscustomobject]@{ Partitions = @(); WindowsShrunk = $true; FastStartupWasOn = $false; BitLockerPaused = $false }
        Mock Read-State { $state }
        Mock Get-BcdEntries { }
        Mock Get-FirmwareEntries { }
        Mock Use-Esp { }
        Mock Get-RecordedPartitions { }
        Mock Remove-PartitionAt { $script:removed += $Offset }
        Mock Get-HopPartitions {
            [pscustomobject]@{ Label = 'LINUXBOOT'; Partition = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]100GB } }
            [pscustomobject]@{ Label = 'HOPINSTALL'; Partition = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]160GB } }
        }
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 3; Size = [int64]100GB } }
        Mock Get-SupportedSize { [pscustomobject]@{ SizeMax = [int64]100GB } }
    }
    It 'removes the second installer partition too, with Linux staying or not' {
        Mock Get-HopPartitions {
            [pscustomobject]@{ Label = 'HOPINSTALL'; Partition = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]160GB } }
            [pscustomobject]@{ Label = $LiveLabel; Partition = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]164GB } }
        }
        Mock Test-LinuxInstalled { $true }
        Invoke-Cleanup
        $script:removed | Should -Be @([int64]160GB, [int64]164GB)
    }
    It 'removes every partition hop made when Linux is not installed' {
        Mock Test-LinuxInstalled { $false }
        Invoke-Cleanup
        $script:removed | Should -Be @([int64]100GB, [int64]160GB)
    }
    It 'gives space back to C: when hop shrank it' {
        Mock Test-LinuxInstalled { $false }
        Mock Get-SupportedSize { [pscustomobject]@{ SizeMax = [int64]160GB } }
        Mock Resize-Partition { }
        Invoke-Cleanup
        Should -Invoke Resize-Partition -Times 1
    }
    It 'leaves free space alone when hop never shrank C:' {
        Mock Test-LinuxInstalled { $false }
        Mock Read-State { [pscustomobject]@{ Partitions = @(); WindowsShrunk = $false } }
        Mock Get-SupportedSize { [pscustomobject]@{ SizeMax = [int64]160GB } }
        Mock Resize-Partition { }
        Invoke-Cleanup
        Should -Invoke Resize-Partition -Times 0
    }
    It 'only removes the installer when Linux turns out to be installed' {
        Mock Test-LinuxInstalled { $true }
        Invoke-Cleanup
        $script:removed | Should -Be @([int64]160GB)
    }
    It 'keeps the installer, emptied, and says why, when removing it would renumber Linux' {
        Mock Test-LinuxInstalled { $true }
        Mock Test-RemovalRenumbersLinux { $true }
        Mock Clear-KeptPartition { $script:cleared += $Partition.Offset; 'E' }
        Invoke-Cleanup -InstallerOnly
        @($script:removed).Count | Should -Be 0
        $script:cleared | Should -Be @([int64]160GB)
        # Not a failure: Linux starts, and the screen says so.
        @($Sync.CleanupProblems).Count | Should -Be 0
        $Sync.KeptForLinux | Should -BeTrue
        $Sync.SpaceNote | Should -BeLike '*change the number of a Linux partition*E:*SHARED*Windows and Linux can both use*'
    }
    It 'guards a Linux that stays when there is no record of the install' {
        Mock Read-State { $null }
        Mock Test-RemovalRenumbersLinux { $true }
        Mock Clear-KeptPartition { $script:cleared += $Partition.Offset }
        Invoke-Cleanup
        @($script:removed).Count | Should -Be 0
        $script:cleared | Should -Be @([int64]100GB, [int64]160GB)
        $Sync.SpaceNote | Should -BeLike '*empty partition called SHARED*'
    }
    It 'says so when a kept partition cannot be emptied' {
        Mock Test-LinuxInstalled { $true }
        Mock Test-RemovalRenumbersLinux { $true }
        Mock Clear-KeptPartition { throw 'busy' }
        Invoke-Cleanup -InstallerOnly
        @($script:removed).Count | Should -Be 0
        (@($Sync.CleanupProblems) -join ' ') | Should -BeLike "*couldn't empty it*"
    }
    It 'leaves the installer as it is when Linux was told to start from it' {
        Mock Test-LinuxInstalled { $true }
        Mock Get-HopPartitions { [pscustomobject]@{ Label = 'HOPINSTALL'; Partition = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]160GB; Size = [int64]8GB; Guid = '{inst}' } } }
        Mock Get-LinuxLoaders { [pscustomobject]@{ PartitionGuid = '{INST}'; Path = '\EFI\arch\grubx64.efi' } }
        Mock Clear-KeptPartition { $script:cleared += $Partition.Offset }
        Invoke-Cleanup -InstallerOnly
        @($script:removed).Count | Should -Be 0
        @($script:cleared).Count | Should -Be 0
        (@($Sync.CleanupProblems) -join ' ') | Should -BeLike "*8 GB installer partition holds Linux's boot loader*"
    }
    It 'takes it, and the entries that start from it, once no Linux is left to start (issue #21)' {
        Mock Test-LinuxInstalled { $false }
        Mock Test-LinuxStays { $false }
        Mock Get-HopPartitions { [pscustomobject]@{ Label = 'HOPINSTALL'; Partition = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]160GB; Size = [int64]8GB; Guid = '{inst}' } } }
        Mock Get-LinuxLoaders { [pscustomobject]@{ PartitionGuid = '{inst}'; Path = '\EFI\ubuntu\shimx64.efi' } }
        Mock Get-BootEntries {
            [pscustomobject]@{ Number = 0; Description = 'ubuntu'; PartitionGuid = '{inst}'; Path = '\EFI\ubuntu\shimx64.efi' }
            [pscustomobject]@{ Number = 2; Description = 'Linpus lite'; PartitionGuid = '{inst}'; Path = '\EFI\Boot\grubx64.efi' }
            [pscustomobject]@{ Number = 5; Description = 'Windows Boot Manager'; PartitionGuid = '{esp}'; Path = '\EFI\Microsoft\Boot\bootmgfw.efi' }
        }
        Invoke-Cleanup
        $script:removed | Should -Be @([int64]160GB)
        $script:entriesRemoved | Should -Be @(0, 2)
        (@($Sync.CleanupProblems) -join ' ') | Should -Not -BeLike "*holds Linux's boot loader*"
    }
    Context 'when the space cannot go back' {
        BeforeEach {
            Mock Test-LinuxInstalled { $false }
            Mock Read-State { [pscustomobject]@{ Partitions = @(); WindowsShrunk = $true; FastStartupWasOn = $true; BitLockerPaused = $true } }
            Mock Restore-FastStartup { }
            Mock Resume-BitLockerAfterUndo { }
            Mock Remove-Item { }
            Mock Test-Path { $true } -ParameterFilter { $Path -eq $StatePath }
            Mock Get-SupportedSize { [pscustomobject]@{ SizeMax = [int64]160GB } }
        }
        It 'finishes the rest and reports it when the resize fails' {
            Mock Resize-Partition { throw 'Size Not Supported' }
            { Invoke-Cleanup } | Should -Not -Throw
            Should -Invoke Restore-FastStartup -Times 1
            Should -Invoke Resume-BitLockerAfterUndo -Times 1
            Should -Invoke Remove-Item -ParameterFilter { $LiteralPath -eq $StatePath } -Times 1
            $Sync.SpaceNote | Should -BeLike '*stays free*'
        }
        It 'finishes the rest and reports it when the drive has gone' {
            Mock Read-State { [pscustomobject]@{ Partitions = @(); WindowsShrunk = $true; FastStartupWasOn = $true; BitLockerPaused = $false; DiskGuid = '{disk-4}'; TargetKind = 'volume'; TargetOffset = [int64]1GB; OnWindowsDisk = $false } }
            Mock Get-StateDisk { 4 }
            Mock Get-PartitionAt { $null }
            Mock Resize-Partition { }
            { Invoke-Cleanup } | Should -Not -Throw
            Should -Invoke Resize-Partition -Times 0
            Should -Invoke Restore-FastStartup -Times 1
            Should -Invoke Remove-Item -ParameterFilter { $LiteralPath -eq $StatePath } -Times 1
            $Sync.SpaceNote | Should -BeLike '*stays free*'
        }
        It 'still forgets the setup when a setting cannot go back' {
            Mock Get-SupportedSize { [pscustomobject]@{ SizeMax = [int64]100GB } }
            Mock Restore-FastStartup { throw 'no' }
            { Invoke-Cleanup } | Should -Not -Throw
            Should -Invoke Resume-BitLockerAfterUndo -Times 1
            Should -Invoke Remove-Item -ParameterFilter { $LiteralPath -eq $StatePath } -Times 1
        }
        It 'has nothing to report when the space went back' {
            Mock Resize-Partition { }
            Invoke-Cleanup
            $Sync.SpaceNote | Should -BeNullOrEmpty
        }
        It 'still stops when a partition could not be removed, because trying again can help' {
            Mock Remove-PartitionAt { throw 'in use' }
            { Invoke-Cleanup } | Should -Throw 'in use'
            Should -Invoke Remove-Item -Times 0
        }
    }
}

Describe 'Removing one Linux when another shares Windows'' EFI partition' {
    BeforeAll {
        $linuxType = '{0fc63daf-8483-4772-8e79-3d69d8477de4}'
        function New-PondEntry { [pscustomobject]@{ Number = 3; Description = 'Pond'; PartitionGuid = '{esp}'; Path = '\EFI\pond\shimx64.efi' } }
        function New-MintEntry { [pscustomobject]@{ Number = 4; Description = 'Linux Mint'; PartitionGuid = '{esp}'; Path = '\EFI\ubuntu\shimx64.efi' } }
    }
    BeforeEach {
        $script:esp = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path "$esp\EFI\pond", "$esp\EFI\ubuntu" -Force | Out-Null
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Get-WindowsEsp { [pscustomobject]@{ Guid = '{esp}' } }
        Mock Use-Esp { & $Action $script:esp }
        Mock Get-LinuxDisks { }
        Mock Get-Disk {
            if ($null -ne $Number) { [pscustomobject]@{ Number = $Number[0]; Guid = "{disk-$($Number[0])}" } }
            else { [pscustomobject]@{ Number = 0; Guid = '{disk-0}' }; [pscustomobject]@{ Number = 1; Guid = '{disk-1}' } }
        }
        Mock Get-Partition {
            if ($DiskNumber -contains 0) {
                [pscustomobject]@{ Guid = '{esp}'; DiskNumber = 0; GptType = $EspType; Size = [int64]100MB; Offset = [int64]1MB }
                [pscustomobject]@{ Guid = '{pond}'; DiskNumber = 0; GptType = $linuxType; Size = [int64]40GB; Offset = [int64]200GB }
            } else {
                [pscustomobject]@{ Guid = '{mint}'; DiskNumber = 1; GptType = $linuxType; Size = [int64]60GB; Offset = [int64]1GB }
            }
        }
        Mock Get-FileSystemUuid { if ($Partition.Guid -eq '{pond}') { '11111111-1111-1111-1111-111111111111' } else { '22222222-2222-2222-2222-222222222222' } }
        Mock Get-BootEntries {
            [pscustomobject]@{ Number = 0; Description = 'Windows Boot Manager'; PartitionGuid = '{esp}'; Path = '\EFI\Microsoft\Boot\bootmgfw.efi' }
            New-MintEntry
            New-PondEntry
        }
    }
    It 'takes only the loader that names the system being removed, and the right name' {
        Set-Content "$esp\EFI\pond\grub.cfg" "search.fs_uuid 11111111-1111-1111-1111-111111111111 root hd0,gpt3"
        Set-Content "$esp\EFI\ubuntu\grub.cfg" "search.fs_uuid 22222222-2222-2222-2222-222222222222 root hd1,gpt1"
        $found = Find-OtherSystem 0
        $found.Name | Should -Be 'Pond'
        @($found.Entries).Number | Should -Be @(3)
        $found.Kept | Should -Be 'Linux Mint'
        @($found.Partitions).Guid | Should -Be @('{pond}')
    }
    It 'keeps every loader and says so when it cannot tie them to the system' {
        $found = Find-OtherSystem 0
        @($found.Entries).Count | Should -Be 0
        $found.Kept | Should -Be @('Linux Mint', 'Pond')
        $found.Name | Should -Be 'the other Linux'
    }
    It 'keeps them too when the EFI partition cannot be read' {
        Mock Use-Esp { throw 'blocked' }
        @((Find-OtherSystem 0).Entries).Count | Should -Be 0
    }
    It 'needs nothing from the EFI partition when there is no other Linux they could belong to' {
        Mock Get-Disk { [pscustomobject]@{ Number = 0; Guid = '{disk-0}' } }
        Mock Get-BootEntries { New-PondEntry }
        $found = Find-OtherSystem 0
        $found.Name | Should -Be 'Pond'
        @($found.Entries).Number | Should -Be @(3)
        Should -Invoke Use-Esp -Times 0
    }
    It 'keeps them when a disk hop put Linux on is not connected' {
        Mock Get-Disk { [pscustomobject]@{ Number = 0; Guid = '{disk-0}' } }
        Mock Get-LinuxDisks { '{disk-gone}' }
        Mock Get-BootEntries { New-PondEntry }
        (Find-OtherSystem 0).Kept | Should -Be 'Pond'
    }
    It 'leaves kept loaders on the EFI partition and in the startup menu when removing' {
        Mock Suspend-BitLockerForSetup { $false }
        Mock Remove-PartitionByGuid { }
        Mock Set-Status { }
        Mock Get-OtherSystem { [pscustomobject]@{ Name = 'the other Linux'; Entries = @(); Kept = @('Linux Mint'); WindowsEsp = '{esp}'; OnWindowsDisk = $true; Selection = 'what was shown'; Partitions = @([pscustomobject]@{ Guid = '{pond}'; DiskNumber = 0; Size = [int64]40GB }) } }
        Remove-OtherSystem 'what was shown'
        Should -Invoke Use-Esp -Times 0
        Test-Path "$esp\EFI\ubuntu" | Should -BeTrue
        Should -Invoke Remove-PartitionByGuid -ParameterFilter { $Guid -eq '{pond}' -and $DiskNumber -eq 0 } -Times 1
    }
    It 'removes nothing if the partitions changed since they were shown' {
        Mock Remove-PartitionByGuid { }
        Mock Get-OtherSystem { [pscustomobject]@{ Name = 'Pond'; Entries = @(); Kept = @(); Selection = 'a=1,b=2'; Partitions = @([pscustomobject]@{ Guid = 'b'; DiskNumber = 0; Size = [int64]2 }) } }
        { Remove-OtherSystem 'a=1' } | Should -Throw '*changed*'
        Should -Invoke Remove-PartitionByGuid -Times 0
    }
    It 'takes the startup partition hop made for it, even with no entry left that starts it, unless it''s empty' {
        Mock Get-Partition {
            [pscustomobject]@{ Guid = '{esp}'; DiskNumber = 0; GptType = $EspType; Size = [int64]100MB; Offset = [int64]1MB }
            [pscustomobject]@{ Guid = '{linuxboot}'; DiskNumber = 0; GptType = $EspType; Size = [int64]1GB; Offset = [int64]199GB }
            [pscustomobject]@{ Guid = '{someones}'; DiskNumber = 0; GptType = $EspType; Size = [int64]1GB; Offset = [int64]300GB }
            [pscustomobject]@{ Guid = '{pond}'; DiskNumber = 0; GptType = $linuxType; Size = [int64]40GB; Offset = [int64]200GB }
        }
        Mock Get-BootEntries { [pscustomobject]@{ Number = 0; Description = 'Windows Boot Manager'; PartitionGuid = '{esp}'; Path = '\EFI\Microsoft\Boot\bootmgfw.efi' } }
        # Windows' own is never taken, whatever it's called.
        Mock Get-VolumeOf { [pscustomobject]@{ FileSystemLabel = $(if ($Partition.Guid -in '{esp}', '{linuxboot}') { 'LINUXBOOT' } else { 'EFI' }) } }
        Mock Test-EmptyPartition { $false }
        @((Find-OtherSystem 0).Partitions).Guid | Should -Be @('{pond}', '{linuxboot}')
        Mock Test-EmptyPartition { $true }
        @((Find-OtherSystem 0).Partitions).Guid | Should -Be @('{pond}')
    }
    It 'lists every partition Remove would delete, whatever system is named' {
        Set-Content "$esp\EFI\pond\grub.cfg" "search.fs_uuid 11111111-1111-1111-1111-111111111111 root hd0,gpt3"
        Set-Content "$esp\EFI\ubuntu\grub.cfg" "search.fs_uuid 22222222-2222-2222-2222-222222222222 root hd1,gpt1"
        $found = Find-OtherSystem 0
        @($found.PartitionList).Count | Should -Be @($found.Partitions).Count
        $found.Selection | Should -Match ([regex]::Escape(@($found.Partitions)[0].Guid))
    }
}

Describe 'How much a drive can give up' {
    BeforeEach {
        $partition = [pscustomobject]@{ Size = [int64]500GB }
    }
    It 'is the reserve that limits a drive with nothing in the way' {
        Mock Get-VolumeOf { [pscustomobject]@{ Size = [int64]500GB; SizeRemaining = [int64]100GB } }
        Get-ShrinkableBytes $partition ([pscustomobject]@{ SizeMin = [int64]395GB }) ([int64]8GB) | Should -Be ([int64]92GB)
    }
    It 'does not take the reserve off a file stuck near the end, with plenty still free inside' {
        Mock Get-VolumeOf { [pscustomobject]@{ Size = [int64]500GB; SizeRemaining = [int64]300GB } }
        Get-ShrinkableBytes $partition ([pscustomobject]@{ SizeMin = [int64]493GB }) ([int64]8GB) | Should -Be ([int64]6GB)
    }
    It 'is never less than nothing' {
        Mock Get-VolumeOf { [pscustomobject]@{ Size = [int64]500GB; SizeRemaining = [int64]3GB } }
        Get-ShrinkableBytes $partition ([pscustomobject]@{ SizeMin = [int64]499GB }) ([int64]8GB) | Should -Be ([int64]0)
    }
    It 'keeps the reserve off the limit if the volume cannot be read' {
        Mock Get-VolumeOf { $null }
        Get-ShrinkableBytes $partition ([pscustomobject]@{ SizeMin = [int64]100GB }) ([int64]8GB) | Should -Be ([int64]392GB)
    }
}

Describe 'Moving system files Windows left in the way' {
    It 'stops at the time limit' {
        Mock Get-VolumeOf { $null }
        Mock Get-ShrinkBlocker { throw 'should not ask' }
        Move-SystemFiles 'C:' ([pscustomobject]@{}) (Get-Date).AddMinutes(-1) | Should -BeFalse
    }
    It 'knows the ones Microsoft lists as movable' -ForEach @(
        @{ file = '\$Mft::$BITMAP' }, @{ file = '\$MFT' }, @{ file = '\$Secure:$SDH:$INDEX_ALLOCATION' }, @{ file = '\$Extend\$Quota:$Q:$INDEX_ALLOCATION' }
    ) { Test-MovableSystemFile $file | Should -BeTrue }
    It 'leaves the rest alone' -ForEach @(
        @{ file = '\$MFTMirr' }, @{ file = '\$LogFile' }, @{ file = '\$Bitmap' }, @{ file = '\$BadClus' }, @{ file = '\$Extend\$UsnJrnl:$J:$DATA' }, @{ file = '\pagefile.sys' }, @{ file = '' }
    ) { Test-MovableSystemFile $file | Should -BeFalse }
    It 'moves an ordinary file too, but not the ones Make room handles its own way' {
        Test-MovableFile '\Users\a\Games\content.bin' | Should -BeTrue
        Test-MovableFile '\$Mft::$BITMAP' | Should -BeTrue
        foreach ($file in '\pagefile.sys', '\hiberfil.sys', '\System Volume Information\{a}', '\$Extend\$UsnJrnl:$J:$DATA', '\$LogFile', '') { Test-MovableFile $file | Should -BeFalse }
    }
    It 'carries on when Windows has nothing movable to name' {
        Mock Get-ShrinkBlocker { '\pagefile.sys' }
        Move-SystemFiles 'C:' ([pscustomobject]@{}) | Should -BeFalse
    }
}

Describe 'A download with no checksum' {
    BeforeEach {
        $path = Join-Path $TestDrive 'a.iso'
        Remove-Item $path -ErrorAction SilentlyContinue
        $iso = New-Object byte[] 40000
        [Text.Encoding]::ASCII.GetBytes('CD001').CopyTo($iso, 32769)
        $page = [Text.Encoding]::ASCII.GetBytes('<html>blocked</html>')
        $download = [pscustomobject]@{ Sha256 = $null }
    }
    It 'knows an ISO from a web page' {
        [IO.File]::WriteAllBytes($path, $iso); Test-IsoFile $path | Should -BeTrue
        [IO.File]::WriteAllBytes($path, $page); Test-IsoFile $path | Should -BeFalse
    }
    It 'uses a good copy again' {
        Mock Invoke-Download { }
        [IO.File]::WriteAllBytes($path, $iso)
        Close-IsoHold (Get-Iso $download $path)
        Should -Invoke Invoke-Download -Times 0
    }
    It 'replaces a saved web page rather than using it for ever' {
        [IO.File]::WriteAllBytes($path, $page)
        Mock Invoke-Download { [IO.File]::WriteAllBytes($Path, $iso) }
        Close-IsoHold (Get-Iso $download $path)
        Should -Invoke Invoke-Download -Times 1
        Test-IsoFile $path | Should -BeTrue
    }
    It 'does not keep a web page it just downloaded' {
        Mock Invoke-Download { [IO.File]::WriteAllBytes($Path, $page) }
        { Get-Iso $download $path } | Should -Throw "*isn't an ISO*"
        Test-Path $path | Should -BeFalse
    }
}

Describe 'A secure connection that fails' {
    BeforeEach {
        $path = Join-Path $TestDrive 'b.iso'
        Mock Set-Stage { }
        Mock Assert-DownloadRoom { }
        Mock Test-Path { $true } -ParameterFilter { $Path -like '*curl.exe' }
    }
    It 'tries once more without the revocation check' {
        Mock Invoke-Curl { [IO.File]::WriteAllBytes("$path.part", (New-Object byte[] 1)); 0 } -ParameterFilter { $NoRevocationCheck }
        Mock Invoke-Curl { 35 } -ParameterFilter { -not $NoRevocationCheck }
        Invoke-Download ([pscustomobject]@{ Url = 'https://x/a.iso'; Size = [int64]1; FileName = 'a.iso' }) $path
        Should -Invoke Invoke-Curl -ParameterFilter { $NoRevocationCheck } -Times 1
        Test-Path $path | Should -BeTrue
    }
    It 'gives the usual advice if that fails too' {
        Mock Invoke-Curl { 35 }
        { Invoke-Download ([pscustomobject]@{ Url = 'https://x/a.iso'; Size = [int64]1; FileName = 'a.iso' }) $path } | Should -Throw '*date and time*'
        Should -Invoke Invoke-Curl -Times 2
    }
}

Describe 'Turning off Secure Boot' {
    BeforeEach {
        Mock Test-BitLockerOn { $false }
        Mock Invoke-Shutdown { }
        Mock Suspend-BitLockerForSetup { $true }
        Mock Get-SecureBootPlace { 'Look here.' }
    }
    It 'says what to do, and where to look' {
        $steps = Get-SecureBootSteps
        $steps.Steps -join ' ' | Should -BeLike '*Restart to BIOS*Disabled*Look here*Save and exit*Open hop*'
        $steps.Notes | Should -Be @('Save your work first. Nothing on your disk changes.')
    }
    It 'warns about BitLocker only when it is on' {
        Mock Test-BitLockerOn { $true }
        (Get-SecureBootSteps).Notes -join ' ' | Should -BeLike '*recovery key*'
    }
    It 'restarts into the firmware, without pausing BitLocker when it is off' {
        Restart-ToBios
        Should -Invoke Invoke-Shutdown -ParameterFilter { $Arguments -contains '/fw' } -Times 1
        Should -Invoke Suspend-BitLockerForSetup -Times 0
    }
    It 'pauses BitLocker first when it is on, because the change would ask for the key' {
        Mock Test-BitLockerOn { $true }
        Restart-ToBios
        Should -Invoke Suspend-BitLockerForSetup -Times 1
    }
    It 'says so plainly when the firmware will not do it' {
        Mock Invoke-Shutdown { throw 'shutdown.exe : The system could not find the environment option that was entered.(203)' }
        Mock Write-Log { }
        { Restart-ToBios } | Should -Throw "Windows can't open the BIOS on this PC."
    }
    It 'needs no state, because nothing has been installed yet' {
        Mock Read-State { throw 'should not read it' }
        { Restart-ToBios } | Should -Not -Throw
    }
}

Describe 'Spotting RAID controllers' {
    It 'finds <name>' -ForEach @(
        @{ name = 'Intel(R) Chipset SATA/PCIe RST Premium Controller' }, @{ name = 'Intel(R) RST VMD Controller 9A0B' }, @{ name = 'Intel Volume Management Device NVMe RAID Controller' }, @{ name = 'AMD-RAID Bottom Device' }, @{ name = 'LSI MegaRAID SAS 9361' }
    ) { Test-RaidController @($name) | Should -BeTrue }
    It 'leaves <name> alone' -ForEach @(
        @{ name = 'Standard NVM Express Controller' }, @{ name = 'Microsoft Storage Spaces Controller' }, @{ name = 'Intel(R) 600 Series Chipset SATA AHCI Controller' }, @{ name = 'AMD SATA Controller' }
    ) { Test-RaidController @($name) | Should -BeFalse }
    It 'copes with none' { Test-RaidController @() | Should -BeFalse }
}

Describe 'Putting the installer first' {
    BeforeEach {
        $state = [pscustomobject]@{ BootNumber = 7; Distro = 'Ubuntu' }
        Mock Read-State { $state }
        Mock Save-State { }
        Mock Set-InstallerForNextStart { }
        Mock Invoke-InstallerRestart { }
        Mock Get-BootMenuKey { 'F11' }
        Mock Test-EntryDropped { $false }
        Mock Test-BootNextIgnored { $true }
        Mock Test-SecureBoot { $false }
    }
    It 'restarts once the firmware has kept it' {
        Mock Move-InstallerInOrder { $true }
        Restart-IntoInstallerFirst
        Should -Invoke Move-InstallerInOrder -ParameterFilter { $First } -Times 1
        Should -Invoke Invoke-InstallerRestart -Times 1
        $state.InstallerFirst | Should -BeTrue
    }
    It 'does not restart if the firmware refuses' {
        Mock Move-InstallerInOrder { $false }
        { Restart-IntoInstallerFirst } | Should -Throw '*wouldn''t change its startup order*F11*'
        Should -Invoke Invoke-InstallerRestart -Times 0
    }
    It 'is offered once, when the firmware ignored the one-time start' {
        (Get-ReturnedHelp).CanPutFirst | Should -BeTrue
        $state | Add-Member -NotePropertyName InstallerFirst -NotePropertyValue $true -Force
        (Get-ReturnedHelp).CanPutFirst | Should -BeFalse
    }
    It 'is offered with no clue what happened' {
        Mock Test-BootNextIgnored { $false }
        (Get-ReturnedHelp).CanPutFirst | Should -BeTrue
    }
    It 'is not offered when Secure Boot is the likely cause, or the entry keeps being removed' {
        Mock Test-BootNextIgnored { $false }
        Mock Test-SecureBoot { $true }
        (Get-ReturnedHelp).CanPutFirst | Should -BeFalse
        Mock Test-EntryDropped { $true }
        (Get-ReturnedHelp).CanPutFirst | Should -BeFalse
    }
    It 'always gives the app real lists, in every case' {
        foreach ($ignored in $true, $false) {
            foreach ($secure in $true, $false) {
                foreach ($dropped in $true, $false) {
                    Mock Test-BootNextIgnored { $ignored }
                    Mock Test-SecureBoot { $secure }
                    Mock Test-EntryDropped { $dropped }
                    $help = Get-ReturnedHelp
                    $help.PSObject.Properties['Notes'].Value -is [array] -or $help.PSObject.Properties['Notes'].Value -is [string] | Should -BeTrue
                    $help.Steps.Count | Should -BeGreaterThan 0
                }
            }
        }
    }
    It 'tells them how to reach Windows meanwhile' {
        (Get-ReturnedHelp).Steps -join ' ' | Should -BeLike '*F11*Windows Boot Manager*'
    }
}

Describe 'Get-LinuxLoaders' {
    BeforeEach {
        Mock Get-DiskGuids { '{inst}', '{esp}', '{root}' }
        Mock Get-HopInstallerGuids { '{inst}' }
        Mock Get-BootEntries {
            [pscustomobject]@{ Number = 0; Description = 'ubuntu'; PartitionGuid = '{inst}'; Path = '\EFI\ubuntu\shimx64.efi' }
            [pscustomobject]@{ Number = 2; Description = 'Linpus lite'; PartitionGuid = '{inst}'; Path = '\EFI\Boot\grubx64.efi' }
            [pscustomobject]@{ Number = 3; Description = 'debian'; PartitionGuid = '{esp}'; Path = '\EFI\debian\shimx64.efi' }
            [pscustomobject]@{ Number = 4; Description = 'Ubuntu installer (hop)'; PartitionGuid = '{esp}'; Path = '\EFI\hop\BOOTX64.EFI' }
            [pscustomobject]@{ Number = 5; Description = 'Windows Boot Manager'; PartitionGuid = '{esp}'; Path = '\EFI\Microsoft\Boot\bootmgfw.efi' }
        }
    }
    It 'ignores the entry firmware makes by itself for the ISO''s fallback loader on hop''s partition, as Acer''s does' {
        @(Get-LinuxLoaders 0 | ForEach-Object { $_.Number }) | Should -Be @(0, 3)
    }
    It 'still counts a fallback loader elsewhere' {
        Mock Get-HopInstallerGuids { }
        @(Get-LinuxLoaders 0 | ForEach-Object { $_.Number }) | Should -Be @(0, 2, 3)
    }
}

Describe 'Test-LinuxStays' {
    BeforeEach {
        Mock Get-Disk { [pscustomobject]@{ Number = 0 }; [pscustomobject]@{ Number = 1 } }
        Mock Get-Partition { }
    }
    It 'is false when the only Linux partitions are the ones going' {
        Mock Get-LinuxPartitions { [pscustomobject]@{ DiskNumber = 0; Offset = [int64]100GB } }
        Test-LinuxStays @([pscustomobject]@{ DiskNumber = 0; Offset = [int64]100GB }) | Should -BeFalse
    }
    It 'is true with Linux on another disk' {
        Mock Get-LinuxPartitions { [pscustomobject]@{ DiskNumber = 1; Offset = [int64]1GB } } -ParameterFilter { $true }
        Test-LinuxStays @([pscustomobject]@{ DiskNumber = 0; Offset = [int64]100GB }) | Should -BeTrue
    }
}

Describe 'What says Linux is installed' {
    BeforeEach {
        $state = [pscustomobject]@{ Copied = $true; BootNumber = 7; LoadersBefore = @('\EFI\old\shimx64.efi'); LinuxBefore = @(); DiskNumber = 0 }
        Mock Read-State { $state }
        Mock Get-HopPartitions { [pscustomobject]@{ Label = $InstallerLabels[0]; Letter = 'H'; Partition = [pscustomobject]@{} } }
        Mock Get-FirmwareEntries { @() }
        Mock Test-Path { $true } -ParameterFilter { $LiteralPath -like 'H:*' }
        Mock Get-StateDisk { 0 }
    }
    It 'is a new boot loader with a new Linux partition' {
        Mock Get-LinuxLoaders { [pscustomobject]@{ Path = '\EFI\ubuntu\shimx64.efi' } }
        Mock Test-NewLinuxPartition { $true }
        Get-InstallStatus | Should -Be 'installed'
    }
    It 'is not a boot loader alone, which firmware can add by itself (issue #21)' {
        Mock Get-LinuxLoaders { [pscustomobject]@{ Path = '\EFI\Boot\grubx64.efi' } }
        Mock Test-NewLinuxPartition { $false }
        Get-InstallStatus | Should -Be 'unsure'
    }
    It 'still takes a boot loader alone from a setup that didn''t record partitions' {
        $state.PSObject.Properties.Remove('LinuxBefore')
        Mock Get-LinuxLoaders { [pscustomobject]@{ Path = '\EFI\ubuntu\shimx64.efi' } }
        Get-InstallStatus | Should -Be 'installed'
    }
    It 'is not just a new partition, which a failed install has too' {
        Mock Get-LinuxLoaders { @() }
        Mock Test-LinuxInstalled { $true }
        Get-InstallStatus | Should -Be 'unsure'
    }
    It 'is not an old boot loader' {
        Mock Get-LinuxLoaders { [pscustomobject]@{ Path = '\EFI\old\shimx64.efi' } }
        Mock Test-LinuxInstalled { $false }
        Get-InstallStatus | Should -Be 'ready'
    }
}

Describe 'Clean up saying what it could not do' {
    It 'starts with nothing to report, and says so at the end' {
        $Sync.CleanupProblems = $null
        Mock Read-State { $null }
        Mock Unregister-RunAfterRestart { }
        Mock Get-HopPartitions { }
        Mock Get-BcdEntries { }
        Mock Get-FirmwareEntries { @() }
        Mock Use-Esp { throw 'blocked' }
        Mock Get-SpaceOwner { $null }
        Mock Get-RecordedPartitions { }
        Mock Test-Path { $false }
        Invoke-Cleanup
        @($Sync.CleanupProblems).Count | Should -Be 1
        @($Sync.CleanupProblems)[0] | Should -BeLike '*EFI system partition*'
    }
}

Describe 'A partition that starts offline' {
    It 'is brought online before anything uses it' {
        Mock Set-Partition { }
        Mock Write-Log { }
        Mock Get-Partition { [pscustomobject]@{ PartitionNumber = 5; DiskNumber = 0; IsOffline = $false } }
        (Set-PartitionOnline ([pscustomobject]@{ PartitionNumber = 5; DiskNumber = 0; IsOffline = $true })).IsOffline | Should -BeFalse
        Should -Invoke Set-Partition -ParameterFilter { $IsOffline -eq $false -and $PartitionNumber -eq 5 } -Times 1
    }
    It 'leaves one that is already online alone' {
        Mock Set-Partition { }
        Set-PartitionOnline ([pscustomobject]@{ PartitionNumber = 5; IsOffline = $false }) | Out-Null
        Should -Invoke Set-Partition -Times 0
    }
}

Describe 'Rolling back a partition over old data' {
    BeforeEach {
        $made = [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 5; Offset = [int64]100GB; Size = [int64]4GB; IsSystem = $false; IsBoot = $false; GptType = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}' }
        Mock Get-Partition { $made }
        Mock Get-VolumeOf { $null }
        Mock Get-StateDisk { 0 }
        Mock Read-PartitionHead { [byte[]](1, 2, 3) }
        $records = @([pscustomobject]@{ Role = 'installer'; Offset = [int64]100GB; Size = [int64]4GB })
    }
    It 'removes it when no installer can have been there' {
        @(Get-RecordedPartitions ([pscustomobject]@{ Partitions = $records; Copied = $false; RestartedAt = $null; BootNumber = $null }) @('installer')).Count | Should -Be 1
    }
    It 'keeps it once an installer could have used it' {
        @(Get-RecordedPartitions ([pscustomobject]@{ Partitions = $records; Copied = $true; RestartedAt = '2026-11-01T10:00:00'; BootNumber = 7 }) @('installer')).Count | Should -Be 0
    }
}

Describe 'Your own copy of a system hop knows' {
    It 'starts <file> as <id>' -ForEach @(
        @{ file = 'omarchy-4.0.6.iso'; id = 'omarchy' }, @{ file = 'archlinux-2026.10.01-x86_64.iso'; id = 'arch' }, @{ file = 'cachyos-desktop-linux-260809.iso'; id = 'cachyos' },
        @{ file = 'Fedora-Workstation-Live-44.iso'; id = 'fedora' }, @{ file = 'Fedora-KDE-Desktop-Live-45-1.4.x86_64.iso'; id = 'fedora-kde' }, @{ file = 'nixos-graphical-26.11.3468.a70507a5bf7d-x86_64-linux.iso'; id = 'nixos' }, @{ file = 'debian-live-13.7.0-amd64-gnome.iso'; id = 'debian' }, @{ file = 'kali-linux-2026.4-installer-amd64.iso'; id = 'kali' }
    ) { (Get-Distro 'custom' "D:\isos\$file").Id | Should -Be $id }
    It 'gives someone''s own <file> the route its installer needs' -ForEach @(
        @{ file = 'linuxmint-22.3-cinnamon-64bit.iso'; id = 'mint-cinnamon-22' }, @{ file = 'linuxmint-22.3-xfce-64bit.iso'; id = 'mint-xfce-22' },
        @{ file = 'linuxmint-27-cinnamon-64bit.iso'; id = 'mint-cinnamon' }, @{ file = 'linuxmint-27-mate-64bit.iso'; id = 'mint-mate' },
        @{ file = 'Zorin-OS-18.1-Core-64-bit.iso'; id = 'zorin' }, @{ file = 'elementaryos-8.1-stable.20251201.iso'; id = 'elementary' },
        @{ file = 'pop-os_24.04_amd64_generic_12.iso'; id = 'pop' }, @{ file = 'lubuntu-26.04.1-desktop-amd64.iso'; id = 'lubuntu' },
        @{ file = 'ubuntu-unity-26.04-desktop-amd64.iso'; id = 'ubuntu-unity' }
    ) { (Get-Distro 'custom' "D:\isos\$file").Id | Should -Be $id }
    It 'treats anything else as Ubuntu-style' {
        (Get-Distro 'custom' 'D:\isos\kubuntu-remix.iso').Id | Should -Be 'custom'
    }
}

Describe 'Naming the EFI partition the way installers show it' {
    It 'gives its size and FAT32, and warns off the installer partition' {
        Mock Get-WindowsEsp { [pscustomobject]@{ Size = [int64]200MB } }
        $words = Get-EspWords ([pscustomobject]@{ Partitions = @([pscustomobject]@{ Role = 'installer'; Size = [int64]4GB }) })
        $words | Should -BeLike '*200 MiB FAT32*Windows Boot Manager*Not the 4 GB*HOPINSTALL*'
    }
    It 'still says something useful when the size is unknown' {
        Mock Get-WindowsEsp { throw 'no' }
        Get-EspWords $null | Should -BeLike '*FAT32*EFI*'
    }
    It 'reads as sentences in every system''s steps, with no doubled full stops' {
        Mock Get-WindowsEsp { [pscustomobject]@{ Size = [int64]200MB } }
        $place = [pscustomobject]@{ OnWindowsDisk = $true; Partitions = @([pscustomobject]@{ Role = 'installer'; Size = [int64]4GB }) }
        foreach ($distro in Get-Catalog) {
            $text = ((Get-Steps $distro 60 $place).Steps -join ' ')
            # Exactly two: a button can be called Change..., with three.
            $text | Should -Not -Match '(?<!\.)\.\.(?!\.)' -Because $distro.Id
            $text | Should -Not -BeLike '*{ESP}*' -Because $distro.Id
        }
    }
    It 'leaves no placeholder in CachyOS''s steps' {
        Mock Get-WindowsEsp { [pscustomobject]@{ Size = [int64]200MB } }
        $text = (Get-Steps (Get-Catalog | Where-Object Id -eq 'cachyos') 350 ([pscustomobject]@{ OnWindowsDisk = $true })).Steps -join ' '
        $text | Should -BeLike '*200 MiB FAT32*Keep*/boot/efi*'
        $text | Should -Not -BeLike '*{ESP}*'
    }
}

Describe 'Removing the installer with Linux after it' {
    BeforeEach {
        $installer = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]100GB; Size = [int64]4GB }
        $linux = [pscustomobject]@{ DiskNumber = 0; Offset = [int64]104GB; Size = [int64]350GB }
        Mock Get-Partition { $installer, $linux }
        Mock Write-Log { }
    }
    It 'would renumber Linux, whose boot loader names it by number, so it says so' {
        Mock Get-GptNumbers { @{ [int64]100GB = 4; [int64]104GB = 6 } }
        Mock Get-LinuxPartitions { $linux }
        Mock Get-LinuxBootNumbers { [pscustomobject]@{ Numbers = @(6) } }
        Test-RemovalRenumbersLinux @($installer) 0 | Should -BeTrue
    }
    It 'is fine when Linux''s boot files find it by ID, as Debian''s and Ubuntu''s do' {
        Mock Get-GptNumbers { @{ [int64]100GB = 4; [int64]104GB = 6 } }
        Mock Get-LinuxPartitions { $linux }
        Mock Get-LinuxBootNumbers { [pscustomobject]@{ Numbers = @() } }
        Test-RemovalRenumbersLinux @($installer) 0 | Should -BeFalse
    }
    It 'is not fooled by a number that stays the same' {
        Mock Get-GptNumbers { @{ [int64]100GB = 4; [int64]104GB = 6 } }
        Mock Get-LinuxPartitions { $linux }
        Mock Get-LinuxBootNumbers { [pscustomobject]@{ Numbers = @(2) } }
        Test-RemovalRenumbersLinux @($installer) 0 | Should -BeFalse
    }
    It 'plays safe when it can''t see Linux''s boot files' {
        Mock Get-GptNumbers { @{ [int64]100GB = 4; [int64]104GB = 6 } }
        Mock Get-LinuxPartitions { $linux }
        Mock Get-LinuxBootNumbers { $null }
        Test-RemovalRenumbersLinux @($installer) 0 | Should -BeTrue
    }
    It 'is fine when Linux comes before it, as Mint''s and Zorin''s partitions do' {
        Mock Get-GptNumbers { @{ [int64]100GB = 7; [int64]104GB = 6 } }
        Mock Get-LinuxPartitions { $linux }
        Test-RemovalRenumbersLinux @($installer) 0 | Should -BeFalse
    }
    It 'is fine with no Linux left' {
        Mock Get-GptNumbers { @{ [int64]100GB = 4 } }
        Mock Get-LinuxPartitions { @() }
        Test-RemovalRenumbersLinux @($installer) 0 | Should -BeFalse
    }
    It 'plays safe when the GPT can''t be read' {
        Mock Get-GptNumbers { throw 'no' }
        Mock Get-LinuxPartitions { $linux }
        Test-RemovalRenumbersLinux @($installer) 0 | Should -BeTrue
    }
    It 'doesn''t need the GPT when no Linux stays, as on Undo before Linux is installed' {
        Mock Get-GptNumbers { throw 'no' }
        Mock Get-LinuxPartitions { @() }
        Test-RemovalRenumbersLinux @($installer) 0 | Should -BeFalse
    }
}

Describe 'Get-LinuxBootNumbers' {
    BeforeEach {
        $esp = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path (Join-Path $esp 'EFI\Microsoft\Boot'), (Join-Path $esp 'EFI\Boot'), (Join-Path $esp 'EFI\hop') | Out-Null
        Set-Content -LiteralPath (Join-Path $esp 'EFI\Microsoft\Boot\bootmgfw.efi') -Value 'MZ (hd0,gpt3)'
        Set-Content -LiteralPath (Join-Path $esp 'EFI\hop\grub.cfg') -Value 'set root=(,gpt9)'
        Mock Use-Esp { & $Action "$esp\" }
        Mock Write-Log { }
        function Add-EspFile([string]$Path, [string]$Text) {
            $file = Join-Path $esp $Path
            New-Item -ItemType Directory -Path (Split-Path $file) -Force | Out-Null
            [IO.File]::WriteAllBytes($file, [Text.Encoding]::GetEncoding(28591).GetBytes($Text))
        }
    }
    It 'finds the number CachyOS''s GRUB has built in' {
        Add-EspFile 'EFI\cachyos\grubx64.efi' "MZ`0`0prefix`0(,gpt6)/boot/grub`0`0"
        (Get-LinuxBootNumbers).Numbers | Should -Be @(6)
    }
    It 'finds none in Debian''s, which searches for an ID' {
        Add-EspFile 'EFI\debian\grubx64.efi' "MZ`0prefix`0grub_net_search_config_file`0"
        Add-EspFile 'EFI\debian\grub.cfg' "search.fs_uuid 7300343e-8b03 root `nset prefix=(`$root)'/boot/grub'`nconfigfile `$prefix/grub.cfg`n"
        $found = Get-LinuxBootNumbers
        $found | Should -Not -BeNullOrEmpty
        @($found.Numbers).Count | Should -Be 0
    }
    It 'counts a menu''s fallback number only when it doesn''t search' {
        Add-EspFile 'EFI\one\grub.cfg' "set root='hd0,gpt5'`nsearch --no-floppy --fs-uuid --set=root abc`n"
        @((Get-LinuxBootNumbers).Numbers).Count | Should -Be 0
        Add-EspFile 'EFI\one\grub.cfg' "set root='hd0,gpt5'`nconfigfile /boot/grub/grub.cfg`n"
        (Get-LinuxBootNumbers).Numbers | Should -Be @(5)
    }
    It 'finds a kernel line that names its root by device, even in a menu that searches' {
        Add-EspFile 'limine.conf' "/Arch`n    cmdline: root=/dev/nvme0n1p7 rw`n"
        Add-EspFile 'EFI\limine\limine_x64.efi' 'MZ'
        (Get-LinuxBootNumbers).Numbers | Should -Be @(7)
        Add-EspFile 'EFI\one\grub.cfg' "search --fs-uuid --set=root abc`nlinux /vmlinuz root=/dev/sda3`n"
        (Get-LinuxBootNumbers).Numbers | Should -Be @(3, 7)
    }
    It 'reads the fallback loader too, once Linux is there' {
        Add-EspFile 'EFI\cachyos\grubx64.efi' 'MZ'
        Add-EspFile 'EFI\Boot\bootx64.efi' "MZ`0(hd0,gpt4)/boot/grub`0"
        (Get-LinuxBootNumbers).Numbers | Should -Be @(4)
    }
    It 'can''t tell with only Windows'' and hop''s files there' {
        Add-EspFile 'EFI\Boot\bootx64.efi' "MZ`0(,gpt4)`0"
        Get-LinuxBootNumbers | Should -BeNullOrEmpty
    }
    It 'can''t tell when the EFI partition won''t open' {
        Mock Use-Esp { throw 'Could not open the EFI system partition.' }
        Get-LinuxBootNumbers | Should -BeNullOrEmpty
    }
}

Describe 'Steps with no install behind them' {
    It 'refuses rather than make them up' {
        Mock Read-State { $null }
        { Get-StateSteps } | Should -Throw '*no record of an installer*'
    }
}

Describe 'Putting the startup order back' {
    BeforeEach { Mock Move-InstallerInOrder { $true } }
    It 'does nothing unless hop moved it' {
        Restore-InstallerOrder ([pscustomobject]@{ BootNumber = 7 })
        Should -Invoke Move-InstallerInOrder -Times 0
    }
    It 'does nothing with no state' {
        { Restore-InstallerOrder $null } | Should -Not -Throw
        Should -Invoke Move-InstallerInOrder -Times 0
    }
}

Describe 'Checking a copy' {
    It 'passes when the files match' {
        Set-Content "$TestDrive\a" 'same'; Set-Content "$TestDrive\b" 'same'
        { Assert-SameFile "$TestDrive\a" "$TestDrive\b" } | Should -Not -Throw
    }
    It 'catches damage that keeps the size' {
        Set-Content "$TestDrive\a" 'same'; Set-Content "$TestDrive\b" 'sane'
        { Assert-SameFile "$TestDrive\a" "$TestDrive\b" } | Should -Throw '*damage*'
    }
}

Describe 'Remove-PartitionByGuid' {
    It 'removes it from the disk it was found on, not a clone with the same GUID' {
        Mock Get-Partition {
            if ($DiskNumber -contains 1) { [pscustomobject]@{ Guid = '{same}'; DiskNumber = 1; PartitionNumber = 5 } }
            else { [pscustomobject]@{ Guid = '{same}'; DiskNumber = 0; PartitionNumber = 2 } }
        }
        Mock Remove-Partition { }
        Remove-PartitionByGuid '{same}' 1
        Should -Invoke Remove-Partition -ParameterFilter { $DiskNumber -contains 1 -and $PartitionNumber -contains 5 } -Times 1
        Should -Invoke Remove-Partition -Times 1
    }
}

Describe 'Remove-PartitionAt' {
    BeforeEach {
        # Plain stubs for a disk whose numbers close up after a removal.
        $layout = New-Object Collections.ArrayList
        foreach ($item in @(
                @('windows', [int64]1GB, $true), @('boot', [int64]100GB, $false), @('root', [int64]101GB, $false),
                @('installer', [int64]160GB, $false), @('recovery', [int64]168GB, $false))) {
            [void]$layout.Add([pscustomobject]@{ Name = $item[0]; Offset = $item[1]; IsSystem = $false; IsBoot = $item[2] })
        }
        function Get-Partition {
            param($DiskNumber)
            $number = 0
            foreach ($item in @($layout)) {
                $number++
                $item | Add-Member -NotePropertyName PartitionNumber -NotePropertyValue $number -Force
                $item
            }
        }
        function Remove-Partition {
            param($DiskNumber, $PartitionNumber, $Confirm)
            $layout.RemoveAt([int]$PartitionNumber - 1)
        }
    }
    It 'keeps the recovery partition when numbers shift during a clean-up' {
        foreach ($offset in [int64]100GB, [int64]101GB, [int64]160GB) { Remove-PartitionAt 0 $offset }
        (@($layout | ForEach-Object { $_.Name }) -join ',') | Should -Be 'windows,recovery'
    }
    It 'takes the mark off one it keeps before formatting it, and leaves the others'' type alone' {
        $script:order = @()
        Mock Get-VolumeOf { [pscustomobject]@{ FileSystemType = 'FAT32' } }
        Mock Set-Partition { $script:order += "type $GptType" }
        Mock Format-NewPartition { $script:order += "format $Label" }
        Mock Get-DriveLetter { 'E' }
        Clear-KeptPartition ([pscustomobject]@{ DiskNumber = 0; PartitionNumber = 5; GptType = $EspType }) | Should -Be 'E'
        $script:order -join ',' | Should -Be "type $BasicDataType,format $SharedLabel"
        [void](Clear-KeptPartition ([pscustomobject]@{ DiskNumber = 0; PartitionNumber = 5; GptType = $BasicDataType }))
        Should -Invoke Set-Partition -Times 1 -Exactly
    }
    It 'removes one marked as an EFI partition by its ID, because Windows protects those' {
        ($layout | Where-Object Name -eq 'boot') | Add-Member -NotePropertyMembers @{ GptType = $EspType; Guid = '{linuxboot}' }
        Mock Remove-PartitionByGuid { }
        Remove-PartitionAt 0 ([int64]100GB)
        Should -Invoke Remove-PartitionByGuid -Times 1 -Exactly -ParameterFilter { $Guid -eq '{linuxboot}' -and $DiskNumber -eq 0 }
        $layout.Count | Should -Be 5
    }
    It 'still refuses one Windows starts from, whatever it''s marked as' {
        ($layout | Where-Object Name -eq 'boot') | Add-Member -NotePropertyMembers @{ GptType = $EspType; Guid = '{esp}' }
        ($layout | Where-Object Name -eq 'boot').IsSystem = $true
        Mock Remove-PartitionByGuid { }
        { Remove-PartitionAt 0 ([int64]100GB) } | Should -Throw '*Refusing to remove*'
        Should -Invoke Remove-PartitionByGuid -Times 0
    }
    It 'does nothing when the partition has already gone' {
        Remove-PartitionAt 0 ([int64]500GB)
        $layout.Count | Should -Be 5
    }
    It 'refuses a partition Windows needs' {
        { Remove-PartitionAt 0 ([int64]1GB) } | Should -Throw '*Refusing*'
    }
}

Describe 'Secure Boot' {
    BeforeAll {
        # A minimal 64-bit EFI program, with a signature table holding the given text.
        function New-Efi([string]$Path, [string]$Signature) {
            $text = [Text.Encoding]::ASCII.GetBytes($Signature)
            $bytes = New-Object byte[] (1024 + $text.Length)
            $bytes[0] = 0x4D; $bytes[1] = 0x5A
            [BitConverter]::GetBytes([int]0x80).CopyTo($bytes, 0x3C)
            $header = 0x80 + 24
            [BitConverter]::GetBytes([uint16]0x20B).CopyTo($bytes, $header)
            if ($text.Length) {
                [BitConverter]::GetBytes([uint32]1024).CopyTo($bytes, $header + 112 + 32)
                [BitConverter]::GetBytes([uint32]$text.Length).CopyTo($bytes, $header + 112 + 36)
                $text.CopyTo($bytes, 1024)
            }
            [IO.File]::WriteAllBytes($Path, $bytes)
        }
        function New-Iso([string]$Loader, [string]$Kernel) {
            New-Item -ItemType Directory -Path 'TestDrive:\iso\EFI\BOOT', 'TestDrive:\iso\boot\grub', 'TestDrive:\iso\casper' -Force | Out-Null
            $root = (Resolve-Path 'TestDrive:\iso').ProviderPath
            New-Efi (Join-Path $root 'EFI\BOOT\BOOTX64.EFI') $Loader
            New-Efi (Join-Path $root 'casper\vmlinuz') $Kernel
            Set-Content -LiteralPath (Join-Path $root 'boot\grub\grub.cfg') -Value @('menuentry "Try" {', '    linux  /casper/vmlinuz  --- quiet', '}')
            $root
        }
        $ca2011 = 'Microsoft Corporation UEFI CA 2011'
    }
    BeforeEach {
        Mock Test-SecureBoot { $true }
        Mock Test-BitLockerOn { $false }
        Mock Get-SecureBootDb { "xx$ca2011 yy" }
    }
    It 'reads certificate names from a signed program, and nothing from an unsigned one' {
        $root = New-Iso $ca2011 ''
        Get-EfiSignature (Join-Path $root 'EFI\BOOT\BOOTX64.EFI') | Should -BeLike "*$ca2011*"
        Get-EfiSignature (Join-Path $root 'casper\vmlinuz') | Should -BeNullOrEmpty
    }
    It 'copes with a truncated 64-bit EFI header without throwing' {
        $tiny = Join-Path $TestDrive 'tiny.efi'
        $bytes = New-Object byte[] (0x80 + 24 + 148)
        $bytes[0] = 0x4D; $bytes[1] = 0x5A
        [BitConverter]::GetBytes([int]0x80).CopyTo($bytes, 0x3C)
        [BitConverter]::GetBytes([uint16]0x20B).CopyTo($bytes, 0x80 + 24)
        [IO.File]::WriteAllBytes($tiny, $bytes)
        Get-EfiSignature $tiny | Should -Be ''
    }
    It 'knows both third-party certificates, and not the Windows or option ROM ones' {
        Get-UefiAuthorities "$ca2011 Microsoft UEFI CA 2023 Microsoft Option ROM UEFI CA 2023 Windows UEFI CA 2023" |
            Should -Be @($ca2011, 'Microsoft UEFI CA 2023')
    }
    It 'has nothing to say about an ISO this PC will start' {
        Get-SecureBootProblem (New-Iso $ca2011 'Canonical') | Should -BeNullOrEmpty
    }
    It 'does not look when Secure Boot is off' {
        Mock Test-SecureBoot { $false }
        Get-SecureBootProblem (New-Iso '' '') | Should -BeNullOrEmpty
    }
    It 'does not stop an install on a list it could not make sense of' {
        Mock Get-SecureBootDb { 'unreadable bytes' }
        Get-SecureBootProblem (New-Iso $ca2011 'Canonical') | Should -BeNullOrEmpty
    }
    It 'spots a boot loader this PC does not trust, such as a PC with only the 2023 certificate' {
        Mock Get-SecureBootDb { 'Microsoft UEFI CA 2023' }
        Get-SecureBootProblem (New-Iso $ca2011 'Canonical') | Should -BeLike "*doesn't trust*"
    }
    It 'says to update, not to change a BIOS option, when only the 2023 certificate is missing' {
        $reason = Get-SecureBootProblem (New-Iso 'Microsoft UEFI CA 2023' 'Canonical')
        $reason | Should -BeLike '*newer 2023 certificate*Windows updates*BIOS*'
        $reason | Should -Not -BeLike '*third-party certificate*'
    }
    It 'accepts a boot loader signed by two authorities when one is trusted' {
        Mock Get-SecureBootDb { 'Microsoft UEFI CA 2023' }
        Get-SecureBootProblem (New-Iso "$ca2011 Microsoft UEFI CA 2023" 'Canonical') | Should -BeNullOrEmpty
    }
    It 'does not guess when the firmware will not share its list' {
        Mock Get-SecureBootDb { $null }
        Get-SecureBootProblem (New-Iso $ca2011 'Canonical') | Should -BeNullOrEmpty
    }
    It 'spots an unsigned boot loader' {
        Get-SecureBootProblem (New-Iso '' 'Canonical') | Should -BeLike "*boot loader isn't signed*"
    }
    It 'spots an unsigned kernel, as on Pop!_OS' {
        Get-SecureBootProblem (New-Iso $ca2011 '') | Should -BeLike "*kernel isn't signed*"
    }
    It 'mentions the recovery key when BitLocker is on' {
        Mock Test-BitLockerOn { $true }
        Get-SecureBootProblem (New-Iso '' '') | Should -BeLike '*recovery key*'
    }
    It 'stops Pop!_OS before the download' {
        { Assert-SecureBootAllows (Get-Catalog | Where-Object Id -eq 'pop') } | Should -Throw '*Secure Boot*'
    }
    It 'lets other systems through to the ISO check' {
        { Assert-SecureBootAllows (Get-Catalog | Where-Object Id -eq 'ubuntu') } | Should -Not -Throw
    }
    It 'stops CachyOS and Arch before the download, whose loaders have no signature' {
        { Assert-SecureBootAllows (Get-Catalog | Where-Object Id -eq 'cachyos') } | Should -Throw '*Secure Boot*'
        { Assert-SecureBootAllows (Get-Catalog | Where-Object Id -eq 'arch') } | Should -Throw '*Secure Boot*'
    }
    It 'lets the signed systems through to the ISO check' {
        foreach ($id in 'zorin', 'debian', 'fedora', 'ultramarine') {
            { Assert-SecureBootAllows (Get-Catalog | Where-Object Id -eq $id) } | Should -Not -Throw
        }
    }
    It 'spots an unsigned kernel in a Fedora-style menu' {
        $root = (New-Iso $ca2011 'Canonical')
        Remove-Item (Join-Path $root 'boot\grub\grub.cfg')
        New-Item -ItemType Directory -Path (Join-Path $root 'boot\grub2'), (Join-Path $root 'boot\x86_64\loader') -Force | Out-Null
        Set-Content (Join-Path $root 'boot\grub2\grub.cfg') "menuentry 'a' {`n`tlinux (`$root)/boot/x86_64/loader/linux quiet`n}"
        New-Efi (Join-Path $root 'boot\x86_64\loader\linux') ''
        Get-SecureBootProblem $root | Should -BeLike "*kernel isn't signed*"
    }
}

Describe 'Get-Blockers' {
    BeforeEach {
        Mock Test-Uefi { $true }
        Mock Test-Arm { $false }
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Get-Disk { [pscustomobject]@{ PartitionStyle = 'GPT'; BusType = 'NVMe' } }
        Mock Get-Volume { [pscustomobject]@{ FileSystemType = 'NTFS'; HealthStatus = 'Healthy' } }
    }
    It 'has nothing to say on a normal PC' {
        @(Get-Blockers).Count | Should -Be 0
    }
    It 'stops on Legacy BIOS' {
        Mock Test-Uefi { $false }
        Get-Blockers | Should -BeLike '*Legacy BIOS*'
    }
    It 'stops on ARM' {
        Mock Test-Arm { $true }
        Get-Blockers | Should -BeLike '*ARM*'
    }
    It 'stops on an MBR disk' {
        Mock Get-Disk { [pscustomobject]@{ PartitionStyle = 'MBR'; BusType = 'SATA' } }
        Get-Blockers | Should -BeLike '*MBR*'
    }
    It 'stops on a damaged volume' {
        Mock Get-Volume { [pscustomobject]@{ FileSystemType = 'NTFS'; HealthStatus = 'Unhealthy' } }
        Get-Blockers | Should -BeLike '*chkdsk*'
    }
}

Describe 'Assert-EspRoom' {
    BeforeEach {
        $source = Join-Path $TestDrive 'source'
        New-Item -ItemType Directory -Path $source -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $source 'BOOTX64.EFI') -Value 'hop'
        $root = [IO.Path]::GetPathRoot("$TestDrive")
    }
    It 'is happy when the boot loader fits, whatever the system' {
        { Assert-EspRoom $root $source } | Should -Not -Throw
    }
    It 'counts what the Linux installer will add, and says how much is free' {
        { Assert-EspRoom $root $source 2000000000 } | Should -Throw '*too full*MB is free*'
    }
    It 'names the biggest folders that aren''t Windows'' or hop''s, and logs them all' {
        $esp = Join-Path $TestDrive 'esp'
        foreach ($f in @{ n = 'Microsoft'; b = 30MB }, @{ n = 'ubuntu'; b = 12MB }, @{ n = 'Dell'; b = 3MB }, @{ n = 'hop'; b = 20MB }) {
            New-Item -ItemType Directory -Path "$esp\EFI\$($f.n)" -Force | Out-Null
            $file = [IO.File]::Create("$esp\EFI\$($f.n)\x.bin"); $file.SetLength($f.b); $file.Dispose()
        }
        Mock Write-Log {}
        Mock Get-OwnLoaderBytes { [int64]0 }
        $err = try { Assert-EspRoom $esp $source 2000000000; $null } catch { $_.Exception.Message }
        $err | Should -BeLike '*too full*The biggest other things there: EFI\ubuntu (12 MB), EFI\Dell (3 MB).*no longer installed*'
        $err | Should -Not -BeLike '*Microsoft*'
        $err | Should -Not -BeLike '*EFI\hop*'
        Should -Invoke Write-Log -ParameterFilter { $Message -like 'EFI partition: EFI\Microsoft 30.0 MB, EFI\hop 20.0 MB, EFI\ubuntu 12.0 MB, EFI\Dell 3.0 MB' }
    }
    It 'doesn''t ask to remove other systems'' files when there are none' {
        $esp = Join-Path $TestDrive 'esp-windows'
        New-Item -ItemType Directory -Path "$esp\EFI\Microsoft" -Force | Out-Null
        Set-Content -LiteralPath "$esp\EFI\Microsoft\bootmgfw.efi" -Value 'w'
        Mock Write-Log {}
        $err = try { Assert-EspRoom $esp $source 2000000000; $null } catch { $_.Exception.Message }
        $err | Should -BeLike '*too full*Windows'' own startup files*'
        $err | Should -Not -BeLike '*no longer installed*'
    }
    It 'keeps room for the files Anaconda doesn''t notice failing to copy' {
        foreach ($id in 'fedora', 'ultramarine') { (Get-Catalog | Where-Object Id -eq $id).EspLinuxMB | Should -BeGreaterOrEqual 21 }
        (Get-Catalog | Where-Object Id -eq 'ubuntu').EspLinuxMB | Should -Be 0
    }
}

Describe 'Assert-EspWritable' {
    BeforeEach {
        $root = Join-Path $TestDrive 'esp'
        New-Item -ItemType Directory -Path "$root\EFI" -Force | Out-Null
    }
    It 'leaves nothing behind' {
        Assert-EspWritable $root
        @(Get-ChildItem "$root\EFI").Count | Should -Be 0
    }
    It 'names security software when a write is refused' {
        Mock Set-Content { throw 'Access denied' }
        { Assert-EspWritable $root } | Should -Throw '*Security software*'
    }
}

Describe 'Get-OtherInstallers' {
    BeforeEach {
        $usbStick = Join-Path $TestDrive 'usb\'
        $plain = Join-Path $TestDrive 'plain\'
        New-Item -ItemType Directory -Path "$usbStick.disk", $plain -Force | Out-Null
        Set-Content "$usbStick.disk\info" 'Ubuntu'
    }
    It 'finds an installer on a USB stick, and not on other drives' {
        Mock Get-Volume {
            [pscustomobject]@{ DriveType = 'Removable'; FileSystemLabel = 'Ubuntu'; Path = $usbStick; DriveLetter = 'E' }
            [pscustomobject]@{ DriveType = 'Fixed'; FileSystemLabel = 'Data'; Path = $plain; DriveLetter = 'D' }
        }
        $found = @(Get-OtherInstallers)
        $found.Count | Should -Be 1
        $found[0].Usb | Should -BeTrue
        $found[0].Name | Should -Be 'drive E:'
    }
    It 'ignores hop''s own installer and mounted ISOs' {
        Mock Get-Volume {
            [pscustomobject]@{ DriveType = 'Fixed'; FileSystemLabel = 'HOPINSTALL'; Path = $usbStick; DriveLetter = 'H' }
            [pscustomobject]@{ DriveType = 'CD-ROM'; FileSystemLabel = 'Ubuntu'; Path = $usbStick; DriveLetter = 'F' }
        }
        @(Get-OtherInstallers).Count | Should -Be 0
    }
}

Describe 'Get-Warnings' {
    BeforeEach {
        Mock Get-OtherInstallers { }
        Mock Get-CimInstance { $null } -ParameterFilter { $ClassName -eq 'Win32_Battery' }
        Mock Get-CimInstance { [pscustomobject]@{ TotalPhysicalMemory = [int64]16GB } } -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' }
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Get-Disk { [pscustomobject]@{ BusType = 'NVMe' } }
        Mock Test-RestartPending { $false }
        Mock Test-BitLockerOn { $false }
    }
    It 'has nothing to say on a normal PC' {
        @(Get-Warnings).Count | Should -Be 0
    }
    It 'asks for the charger on battery' {
        Mock Get-CimInstance { [pscustomobject]@{ BatteryStatus = 1; EstimatedChargeRemaining = 40 } } -ParameterFilter { $ClassName -eq 'Win32_Battery' }
        Get-Warnings | Should -BeLike '*charger*40%*'
    }
    It 'does not mind a battery on AC power' {
        Mock Get-CimInstance { [pscustomobject]@{ BatteryStatus = 2; EstimatedChargeRemaining = 0 } } -ParameterFilter { $ClassName -eq 'Win32_Battery' }
        @(Get-Warnings).Count | Should -Be 0
    }
    It 'asks to unplug a USB installer' {
        Mock Get-OtherInstallers { [pscustomobject]@{ Name = 'drive E:'; Usb = $true } }
        Get-Warnings | Should -BeLike '*Unplug drive E:*'
    }
    It 'warns about RAID mode' {
        Mock Get-Disk { [pscustomobject]@{ BusType = 'RAID' } }
        Get-Warnings | Should -BeLike '*RAID*'
    }
    It 'warns about a pending update and BitLocker' {
        Mock Test-RestartPending { $true }
        Mock Test-BitLockerOn { $true }
        @(Get-Warnings).Count | Should -Be 2
    }
    It 'recommends offered lightweight systems on low-memory PCs, not Lubuntu' {
        Mock Get-CimInstance { [pscustomobject]@{ TotalPhysicalMemory = [int64]2GB } } -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' }
        $warning = (Get-Warnings) -join ' '
        $warning | Should -BeLike '*Xubuntu*'
        $warning | Should -Not -BeLike '*Lubuntu*'
    }
}

Describe 'Suspend-BitLockerForRestart' {
    BeforeEach {
        Mock Suspend-BitLockerForSetup { $true }
        Mock Test-BitLockerOn { $false }
    }
    It 'pauses BitLocker that has come back on, and remembers' {
        Mock Test-BitLockerOn { $true }
        $state = [pscustomobject]@{ BitLockerPaused = $false }
        Suspend-BitLockerForRestart $state
        Should -Invoke Suspend-BitLockerForSetup -Times 1
        $state.BitLockerPaused | Should -BeTrue
    }
    It 'leaves a PC without BitLocker alone' {
        Suspend-BitLockerForRestart ([pscustomobject]@{ BitLockerPaused = $false })
        Should -Invoke Suspend-BitLockerForSetup -Times 0
    }
}

Describe 'Get-BootMenuKey' {
    It 'knows MSI, the laptop this was built on' {
        Mock Get-CimInstance { [pscustomobject]@{ Manufacturer = 'Micro-Star International Co., Ltd.' } }
        Get-BootMenuKey | Should -Be 'F11'
    }
    It 'lists the usual keys for an unknown maker' {
        Mock Get-CimInstance { [pscustomobject]@{ Manufacturer = 'Someone Else' } }
        Get-BootMenuKey | Should -BeLike '*F12*'
    }
}

Describe 'Get-ReturnedHelp' {
    BeforeEach {
        Mock Read-State { [pscustomobject]@{ Distro = 'Ubuntu'; BootNumber = 7 } }
        Mock Get-BootMenuKey { 'F11' }
        Mock Test-SecureBoot { $true }
        Mock Test-BootNextIgnored { $false }
        Mock Test-EntryDropped { $false }
    }
    It 'points at the boot menu when the firmware ignored the one-time start' {
        Mock Test-BootNextIgnored { $true }
        (Get-ReturnedHelp).Steps -join ' ' | Should -BeLike '*ignored*F11*'
    }
    It 'says when the firmware removed the entry, not to change Secure Boot' {
        Mock Test-EntryDropped { $true }
        $steps = (Get-ReturnedHelp).Steps -join ' '
        $steps | Should -BeLike '*Boot Order Lock*'
        $steps | Should -Not -BeLike '*Secure Boot*'
    }
    It 'points at Secure Boot when the firmware tried and it is on' {
        (Get-ReturnedHelp).Steps -join ' ' | Should -BeLike '*Secure Boot may have*'
    }
    It 'points at the boot menu when Secure Boot is off' {
        Mock Test-SecureBoot { $false }
        (Get-ReturnedHelp).Steps -join ' ' | Should -BeLike '*F11*'
    }
    It 'copes with a setup that has no startup entry yet' {
        Test-BootNextIgnored ([pscustomobject]@{ BootNumber = $null }) | Should -BeFalse
    }
}

Describe 'Get-Steps' {
    It 'names the partitions hop made for a prepared system' {
        $steps = (Get-Steps (Get-Catalog | Where-Object Id -eq 'elementary') 60).Steps -join ' '
        $steps | Should -BeLike "*$RootLabel*"
        $steps | Should -BeLike "*$BootLabel*"
        $steps | Should -BeLike '*59 GB*'
    }
    It 'warns against Erase disk for a free space system' {
        ((Get-Steps (Get-Catalog | Where-Object Id -eq 'ubuntu') 60).Steps -join ' ') | Should -BeLike '*Erase disk*'
    }
    It 'warns against wiping the drive, and gives the size, on every system with its own steps' {
        foreach ($distro in Get-Catalog | Where-Object Steps) {
            $steps = (Get-Steps $distro 60).Steps -join ' '
            # NixOS's shows the one Linux goes in, which is what's left after 1 GB for starting up.
            $steps | Should -BeLike $(if ($distro.OwnEsp) { '*59 GB*' } else { '*60 GB*' })
            $steps | Should -Not -Match '\{[A-Z]+\}'
            $steps | Should -Match "Don't (choose|change)"
        }
    }
    It 'uses the words on Fedora''s and Ultramarine''s installer screens' {
        foreach ($id in 'fedora', 'ultramarine') {
            ((Get-Steps (Get-Catalog | Where-Object Id -eq $id) 60).Steps -join ' ') | Should -BeLike '*Share disk with other operating systems*Use entire disk*'
        }
    }
    It 'opens Fedora KDE''s installer from its own welcome window, and goes on as Fedora' {
        $kde = (Get-Steps (Get-Catalog | Where-Object Id -eq 'fedora-kde') 60).Steps
        $kde[0] | Should -BeLike '*Welcome Center*Install to Hard Drive*language*'
        ($kde | Select-Object -Skip 1) | Should -Be ((Get-Steps (Get-Catalog | Where-Object Id -eq 'fedora') 60).Steps | Select-Object -Skip 2)
    }
    It 'needs no Terminal for Fedora and Ultramarine, and explains the warning about the EFI partition' {
        foreach ($id in 'fedora', 'ultramarine') {
            $steps = (Get-Steps (Get-Catalog | Where-Object Id -eq $id) 60).Steps -join ' '
            $steps | Should -Not -BeLike '*Terminal*'
            $steps | Should -Not -BeLike '*umount*'
            $steps | Should -BeLike '*/boot/efi*carry on*'
        }
    }
    It 'points Arch at Windows'' EFI partition by its size, here and on a second disk, not just any fat32 one' -ForEach @(@{ windowsDisk = $true }, @{ windowsDisk = $false }) {
        Mock Get-WindowsEsp { [pscustomobject]@{ Size = [int64]260MB } }
        $place = [pscustomobject]@{ OnWindowsDisk = $windowsDisk; DiskName = 'Disk'; DiskGB = 500; Partitions = @([pscustomobject]@{ Role = 'installer'; Size = [int64]4GB }) }
        $steps = (Get-Steps (Get-Catalog | Where-Object Id -eq 'arch') 60 $place).Steps -join ' '
        $steps | Should -BeLike '*select the **260 MiB FAT32** partition*Not the 4 GB **HOPINSTALL** one*Assign mountpoint*/boot/efi*'
        $steps | Should -Not -BeLike '*{ESP}*'
        $steps | Should -Not -BeLike '*existing **fat32***'
    }
    It 'says plainly that Arch installs in a terminal' {
        $steps = (Get-Steps (Get-Catalog | Where-Object Id -eq 'arch') 60).Steps -join ' '
        $steps | Should -BeLike '*no graphical installer*archinstall*Manual Partitioning*'
    }
    It 'tells people to press Enter at Debian''s menu, which has no timeout' {
        ((Get-Steps (Get-Catalog | Where-Object Id -eq 'debian') 60).Steps -join ' ') | Should -BeLike '*press Enter on **Live system***'
    }
    It 'tells CachyOS to use GRUB, whose files fit on the EFI partition' {
        ((Get-Steps (Get-Catalog | Where-Object Id -eq 'cachyos') 60).Steps -join ' ') | Should -BeLike '*Bootloader*GRUB*'
    }
    It 'gives <id> the words its Calamares shows, in order, with the warning it gives Windows'' EFI partition' -ForEach @(@{ id = 'debian' }, @{ id = 'cachyos' }) {
        Mock Get-WindowsEsp { [pscustomobject]@{ Size = [int64]100MB } }
        $result = Get-Steps (Get-Catalog | Where-Object Id -eq $id) 60 ([pscustomobject]@{ OnWindowsDisk = $true })
        ($result.Steps -join ' ') | Should -BeLike '*Manual partitioning*60 GB of **Free Space***Create*File System***ext4***Mount Point***/***100 MiB FAT32*Windows Boot Manager*Keep*/boot/efi*configured incorrectly*OK*Summary*Install*Erase disk*'
        ($result.Notes -join ' ') | Should -BeLike '*GRUB first*Windows Boot Manager*bootx64.efi*'
    }
    It 'has CachyOS pick a desktop, which its installer leaves at none' {
        $steps = (Get-Steps (Get-Catalog | Where-Object Id -eq 'cachyos') 60).Steps -join ' '
        $steps | Should -BeLike '*Partitions*Desktop*Plasma Desktop*No Desktop*Install Now*'
    }
    It 'warns against removing hop''s partition by hand under CachyOS, whose GRUB finds itself by number' {
        ((Get-Steps (Get-Catalog | Where-Object Id -eq 'cachyos') 60).Notes -join ' ') | Should -BeLike '*installer partition*partition number*'
    }
}

Describe 'Assert-NoBitLocker' {
    BeforeAll {
        $omarchy = Get-Catalog | Where-Object Id -eq 'omarchy'
        function New-Head([string]$Id) { [byte[]](@(0xEB, 0x58, 0x90) + [Text.Encoding]::ASCII.GetBytes($Id) + (New-Object byte[] 501)) }
    }
    BeforeEach {
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Get-Partition { @([pscustomobject]@{ DiskNumber = 0; Offset = [int64]1MB }, [pscustomobject]@{ DiskNumber = 0; Offset = [int64]2GB }) }
        Mock Get-LetterOf { 'C' }
    }
    It 'knows BitLocker by its mark, and nothing else by it' {
        Test-BitLockerHead (New-Head '-FVE-FS-') | Should -BeTrue
        Test-BitLockerHead (New-Head 'NTFS    ') | Should -BeFalse
        Test-BitLockerHead (New-Object byte[] 4) | Should -BeFalse
    }
    It 'lets a disk through with BitLocker fully off' {
        Mock Read-PartitionHead { New-Head 'NTFS    ' }
        { Assert-NoBitLocker $omarchy '' } | Should -Not -Throw
    }
    It 'refuses BitLocker that is on or only paused, naming the drive, and says it won''t turn it off' {
        Mock Read-PartitionHead { New-Head '-FVE-FS-' } -ParameterFilter { [int64]$Partition.Offset -eq [int64]2GB }
        Mock Read-PartitionHead { New-Head 'NTFS    ' }
        { Assert-NoBitLocker $omarchy '' } | Should -Throw "Drive C:*Pausing it isn't enough*finished decrypting*won't do this for you*"
    }
    It 'refuses when it can''t look' {
        Mock Read-PartitionHead { throw 'no' }
        { Assert-NoBitLocker $omarchy '' } | Should -Throw "*couldn't check*"
    }
    It 'doesn''t look for other systems, for which hop pauses it' {
        Mock Read-PartitionHead { New-Head '-FVE-FS-' }
        { Assert-NoBitLocker (Get-Catalog | Where-Object Id -eq 'arch') '' } | Should -Not -Throw
        Should -Invoke Read-PartitionHead -Times 0
    }
}

Describe 'Assert-SystemFitsSpace' {
    It 'asks for what Omarchy''s installer needs, with room for its rounding' {
        $omarchy = Get-Catalog | Where-Object Id -eq 'omarchy'
        { Assert-SystemFitsSpace $omarchy 32 } | Should -Throw '*at least 33 GB*'
        { Assert-SystemFitsSpace $omarchy 33 } | Should -Not -Throw
    }
    It 'leaves the others to the usual limit' {
        { Assert-SystemFitsSpace (Get-Catalog | Where-Object Id -eq 'arch') 25 } | Should -Not -Throw
    }
}

Describe 'Systems whose installer can''t use free space on its own disk' {
    BeforeAll { $ubiquity = @('zorin', 'mint-cinnamon-22', 'mint-xfce-22', 'mint-mate-22') }
    It 'refuses every one not seen to the end, next to Windows and on a second disk, with the reason' {
        foreach ($id in $ubiquity | Where-Object { $_ -notin $UbiquityProven }) {
            $distro = Get-Distro $id ''
            { Assert-SystemFitsDrive $distro '' } | Should -Throw "*$($distro.Name)*won't make a partition on the disk it starts from*"
            { Assert-SystemFitsDrive $distro 'gap:{disk-1}:1048576' } | Should -Throw '*next to Windows or on a second disk*'
        }
    }
    It 'offers one seen to the end on the disk Windows is on, through hop''s own partition' {
        foreach ($id in $UbiquityProven) {
            $distro = Get-Distro $id ''
            $distro.Refused | Should -BeNullOrEmpty
            $distro.Strategy | Should -Be 'prepared'
            Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
            Mock Resolve-Target { [pscustomobject]@{ Partition = [pscustomobject]@{ DiskNumber = 0 } } }
            { Assert-SystemFitsDrive $distro '' } | Should -Not -Throw
        }
    }
    It 'still refuses one seen to the end on a second disk, which hasn''t been' {
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Resolve-Target { [pscustomobject]@{ Partition = [pscustomobject]@{ DiskNumber = 1 } } }
        foreach ($id in $UbiquityProven) {
            { Assert-SystemFitsDrive (Get-Distro $id '') 'gap:{disk-1}:1048576' } | Should -Throw "hop hasn't got * to finish on a second disk yet*"
        }
    }
    It 'gives the steps in the installer''s words, with the size it shows, and says what starts next' {
        foreach ($id in $UbiquityProven) {
            $result = Get-Steps (Get-Distro $id '') 60 ([pscustomobject]@{ OnWindowsDisk = $true })
            ($result.Steps -join ' ') | Should -BeLike '*Installation type*63350 MB*Change...*Ext4 journaling file system*Format the partition*Mount point***/***Device for boot loader installation*Install Now*Continue*'
            ($result.Steps -join ' ') | Should -Not -Match '\{(GB|ROOTMB|DISK)\}'
            ($result.Notes -join ' ') | Should -BeLike '*starts*first*Windows Boot Manager*bootx64.efi*'
        }
    }
    It 'gives Mint 27 its own installer''s steps, and an older one the ones it had' {
        $result = Get-Steps (Get-Distro 'mint-cinnamon' '') 60 ([pscustomobject]@{ OnWindowsDisk = $true })
        ($result.Steps -join ' ') | Should -BeLike '*Install Linux Mint*Manual Partitioning*63.4 GB*Assign to /***ext4***/boot/efi*Summary*'
        ($result.Steps -join ' ') | Should -Not -Match '\{(GB|ROOTGB10|DISK)\}'
    }
    It 'keeps the older steps for an installer an older hop put there' {
        Get-StateDistro ([pscustomobject]@{ DistroId = 'mint-cinnamon'; Distro = 'Linux Mint'; IsoPath = 'C:/Users/a/Downloads/linuxmint-22.3-cinnamon-64bit.iso' }) | ForEach-Object Id | Should -Be 'mint-cinnamon-22'
        Get-StateDistro ([pscustomobject]@{ DistroId = 'mint-cinnamon'; Distro = 'Linux Mint'; IsoPath = 'C:/Users/a/Downloads/linuxmint-27-cinnamon-64bit.iso' }) | ForEach-Object Id | Should -Be 'mint-cinnamon'
        Get-StateDistro ([pscustomobject]@{ DistroId = 'mint-xfce'; Distro = 'Linux Mint Xfce'; IsoPath = 'C:\mint.iso' }) | ForEach-Object Id | Should -Be 'mint-xfce'
    }
    It 'moves the mount Mint 27''s installer hides the disk for, once, and before what the installed system copies' {
        $boot = Get-MintBoot
        $line = "`tlinux`t/casper/vmlinuz  boot=casper uuid=6e72f523 username=mint quiet splash --"
        $edited = Get-EditedBootConfig ([pscustomobject]$boot) $line
        $edited | Should -Match 'nopersistent "systemd\.run=/bin/sh /cdrom/boot/grub/hop-cdrom\.sh" .*systemd\.unit=graphical\.target.* boot=casper .* --$'
        Get-EditedBootConfig ([pscustomobject]$boot) $edited | Should -Be $edited
        $boot.BootFiles['boot/grub/hop-cdrom.sh'] | Should -Not -Match "`r"
    }
    It 'stops anything marked refused, wherever it was going, with its reason' {
        { Assert-SystemFitsDrive ([pscustomobject]@{ Name = 'Test'; Refused = 'Not this one.' }) '' } | Should -Throw 'Not this one.'
    }
    It 'still offers replacing Windows with Zorin OS, where that erase was seen' {
        (Get-Catalog | Where-Object Id -eq 'zorin').FullDisk | Should -Not -BeNullOrEmpty
    }
    It 'tells the window, and refuses nothing else' {
        $engine = New-Object Hop.Engine
        try {
            (@($engine.GetCatalog() | Where-Object Refused | ForEach-Object { $_.Id } | Sort-Object) -join ',') | Should -Be (@(@($ubiquity | Where-Object { $_ -notin $UbiquityProven }) + @('cachyos', 'debian', 'lubuntu', 'ubuntu-unity' | Where-Object { $_ -notin $CalamaresProven }) | Sort-Object) -join ',')
            @($engine.GetCatalog() | Where-Object WindowsDiskOnly | ForEach-Object { $_.Id } | Sort-Object) | Should -Be @('cachyos', 'debian', 'fedora-kde', 'kali', 'mint-cinnamon', 'mint-mate', 'mint-xfce', 'nixos', 'zorin')
        } finally { $engine.Dispose() }
    }
}

Describe 'Get-EspLinuxMB' {
    It 'keeps room on Windows'' EFI partition for <id>, wherever Linux goes' -ForEach @(@{ id = 'arch'; mb = 20 }) {
        Get-EspLinuxMB (Get-Catalog | Where-Object Id -eq $id) $true | Should -Be $mb
        Get-EspLinuxMB (Get-Catalog | Where-Object Id -eq $id) $false | Should -Be $mb
    }
    It 'asks for 25 MB for <id> on the disk Windows is on, and none on a second disk, where it makes its own' -ForEach @(@{ id = 'fedora' }, @{ id = 'ultramarine' }) {
        Get-EspLinuxMB (Get-Catalog | Where-Object Id -eq $id) $true | Should -Be 25
        Get-EspLinuxMB (Get-Catalog | Where-Object Id -eq $id) $false | Should -Be 0
    }
    It 'asks <id> for what its installer was seen adding, and a little more' -ForEach @(@{ id = 'cachyos'; mb = 4 }, @{ id = 'debian'; mb = 8 }) {
        Get-EspLinuxMB (Get-Catalog | Where-Object Id -eq $id) $true | Should -Be $mb
    }
    It 'asks for nothing for a system that says nothing' {
        Get-EspLinuxMB (Get-Catalog | Where-Object Id -eq 'ubuntu') $false | Should -Be 0
    }
}

Describe 'Arch on a second disk' {
    It 'chooses both disks, puts Linux on the second and the mountpoint on Windows'' EFI partition' {
        $steps = Get-Steps (Get-Catalog | Where-Object Id -eq 'arch') 60 ([pscustomobject]@{ OnWindowsDisk = $false; DiskName = 'WD Blue'; DiskGB = 1000 })
        ($steps.Steps -join ' ') | Should -BeLike '*Manual Partitioning*Select disks for the installation*WD Blue (1000 GB)*disk Windows is on*WD Blue (1000 GB)*60 GB*ext4*disk Windows is on*fat32*/boot/efi*unformatted*Grub*'
        ($steps.Notes -join ' ') | Should -BeLike '*WD Blue (1000 GB)*'
        ($steps.Notes -join ' ') | Should -Not -BeLike '*{DISK}*'
    }
}

Describe 'Anaconda on a second disk' {
    It '<id> names the disk, and leaves out the warning about Windows'' small EFI partition' -ForEach @(@{ id = 'fedora' }, @{ id = 'ultramarine' }) {
        $steps = Get-Steps (Get-Catalog | Where-Object Id -eq $id) 60 ([pscustomobject]@{ OnWindowsDisk = $false; DiskName = 'WD Blue'; DiskGB = 1000 })
        ($steps.Steps -join ' ') | Should -BeLike '*Select only **WD Blue (1000 GB)***Share disk with other operating systems*can be more than the 60 GB*Use entire disk*'
        ($steps.Steps -join ' ') | Should -Not -BeLike '*smaller than recommended*'
        ($steps.Notes -join ' ') | Should -BeLike '*from that disk*'
        ($steps.Notes -join ' ') | Should -BeLike '*Fast Boot*'
    }
    It '<id> keeps its usual steps on the disk Windows is on' -ForEach @(@{ id = 'fedora' }, @{ id = 'ultramarine' }) {
        $steps = Get-Steps (Get-Catalog | Where-Object Id -eq $id) 60 ([pscustomobject]@{ OnWindowsDisk = $true })
        ($steps.Steps -join ' ') | Should -BeLike '*smaller than recommended*'
        ($steps.Notes -join ' ') | Should -Not -BeLike '*from that disk*'
    }
}

Describe 'Omarchy''s steps' {
    It 'warns off the option that erases Windows, and says how to get back to it' {
        $steps = Get-Steps (Get-Catalog | Where-Object Id -eq 'omarchy') 60 ([pscustomobject]@{ OnWindowsDisk = $true })
        ($steps.Steps -join ' ') | Should -BeLike '*Free space install*Full disk install*erases Windows*60 GB*Reboot Now*'
        # 4.5 asks for a language before the keyboard, and a timezone with the account.
        ($steps.Steps -join ' ') | Should -BeLike '*language if it asks*keyboard*timezone*Yes*Select install disk*'
        ($steps.Notes -join ' ') | Should -BeLike '*limine-scan*'
    }
    It 'on a second disk, names it, warns off the Windows disk and says the space may be more than hop''s' {
        $steps = Get-Steps (Get-Catalog | Where-Object Id -eq 'omarchy') 60 ([pscustomobject]@{ OnWindowsDisk = $false; DiskName = 'WD Blue'; DiskGB = 1000 })
        ($steps.Steps -join ' ') | Should -BeLike '*Select install disk*WD Blue (1000 GB)*disk Windows is on*Free space install*at least 60 GB*largest free space*Reboot Now*'
        ($steps.Steps -join ' ') | Should -Not -BeLike '*{DISK}*'
        ($steps.Notes -join ' ') | Should -BeLike '*boot menu*'
        ($steps.Notes -join ' ') | Should -BeLike '*Fast Boot*'
        ($steps.Notes -join ' ') | Should -Not -BeLike '*limine-scan*'
    }
    It 'counts its boot loader as a Linux one, so removing it takes the entry and its EFI partition too' {
        '\EFI\limine\limine_x64.efi' | Should -Match $LinuxLoaderPattern
    }
}

Describe 'Assert-SystemFitsDrive' {
    BeforeEach {
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0 } }
        Mock Resolve-Target { [pscustomobject]@{ Partition = [pscustomobject]@{ DiskNumber = 1 } } }
    }
    It 'refuses <id> on a second disk, with the reason, and claims nothing it has not seen' -ForEach @(
        @{ id = 'debian' }, @{ id = 'cachyos' }
    ) {
        { Assert-SystemFitsDrive (Get-Catalog | Where-Object Id -eq $id) 'gap:{disk-1}:1048576' } | Should -Throw "*finish on a second disk yet*"
    }
    It 'offers <id> next to Windows, having seen it start afterwards' -ForEach @(
        @{ id = 'debian' }, @{ id = 'cachyos' }
    ) {
        $distro = Get-Catalog | Where-Object Id -eq $id
        $distro.Refused | Should -BeNullOrEmpty
        { Assert-SystemFitsDrive $distro '' } | Should -Not -Throw
    }
    It 'still offers Debian for replacing Windows, where it was seen working' {
        (Get-Catalog | Where-Object Id -eq 'debian').FullDisk | Should -Not -BeNullOrEmpty
    }
    It 'leaves systems with steps for a second disk alone' {
        { Assert-SystemFitsDrive (Get-Catalog | Where-Object Id -eq 'ubuntu') 'gap:{disk-1}:1048576' } | Should -Not -Throw
    }
    It 'lets <id> onto a second disk, having seen it install there' -ForEach @(@{ id = 'fedora' }, @{ id = 'ultramarine' }, @{ id = 'arch' }) {
        { Assert-SystemFitsDrive (Get-Catalog | Where-Object Id -eq $id) 'gap:{disk-1}:1048576' } | Should -Not -Throw
    }
    It 'lets Omarchy onto a second disk only from someone''s own ISO, and says so before its own download' {
        $omarchy = Get-Catalog | Where-Object Id -eq 'omarchy'
        { Assert-SystemFitsDrive $omarchy 'gap:{disk-1}:1048576' 'D:\isos\omarchy-4.0.6.iso' } | Should -Not -Throw
        { Assert-SystemFitsDrive $omarchy 'gap:{disk-1}:1048576' '' } | Should -Throw '*second disk*'
        { Assert-SystemFitsDrive $omarchy '' '' } | Should -Not -Throw
    }
}

Describe 'Remove-PersonalNames' {
    It 'takes out the user and computer names' {
        $text = "C:\Users\$env:USERNAME\Downloads on $env:COMPUTERNAME"
        (Remove-PersonalNames $text) | Should -Not -BeLike "*$env:USERNAME*"
        (Remove-PersonalNames $text) | Should -Not -BeLike "*$env:COMPUTERNAME*"
    }
}

Describe 'DiskProbe' {
    BeforeAll {
        function New-Head([int]$Offset, [byte[]]$Bytes) {
            $head = New-Object byte[] (128KB)
            [Array]::Copy($Bytes, 0, $head, $Offset, $Bytes.Length)
            , $head
        }
        function Get-Ascii([string]$Text) { , [Text.Encoding]::ASCII.GetBytes($Text) }
    }
    It 'recognises <name>' -ForEach @(
        @{ name = 'btrfs'; offset = 65600; text = '_BHRfS_M' }
        @{ name = 'xfs'; offset = 0; text = 'XFSB' }
        @{ name = 'lvm'; offset = 512; text = 'LABELONE' }
        @{ name = 'swap'; offset = 4086; text = 'SWAPSPACE2' }
        @{ name = 'bitlocker'; offset = 3; text = '-FVE-FS-' }
    ) {
        [Hop.DiskProbe]::Identify((New-Head $offset (Get-Ascii $text))) | Should -Be $name
    }
    It 'recognises LUKS' {
        [Hop.DiskProbe]::Identify((New-Head 0 ([byte[]](0x4C, 0x55, 0x4B, 0x53, 0xBA, 0xBE)))) | Should -Be 'luks'
    }
    It 'recognises ext by its magic number and a sensible superblock' {
        $head = New-Head 1080 ([byte[]](0x53, 0xEF))
        [BitConverter]::GetBytes([uint32]1000).CopyTo($head, 1024)
        [Hop.DiskProbe]::Identify($head) | Should -Be 'ext'
    }
    It 'is not fooled by the ext magic number alone' {
        [Hop.DiskProbe]::Identify((New-Head 1080 ([byte[]](0x53, 0xEF)))) | Should -BeNullOrEmpty
    }
    It 'reads the ID of the file system GRUB would look for' {
        $head = New-Head 1080 ([byte[]](0x53, 0xEF))
        [BitConverter]::GetBytes([uint32]1000).CopyTo($head, 1024)
        ([byte[]](0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF0)).CopyTo($head, 1128)
        [Hop.DiskProbe]::IdentifyUuid($head) | Should -Be '12345678-9abc-def0-1234-56789abcdef0'
    }
    It 'has no ID to give for a partition it does not recognise' {
        [Hop.DiskProbe]::IdentifyUuid((New-Object byte[] (128KB))) | Should -BeNullOrEmpty
    }
    It 'says nothing about an empty partition' {
        [Hop.DiskProbe]::Identify((New-Object byte[] (128KB))) | Should -BeNullOrEmpty
    }
    It 'does not count BitLocker as Linux' {
        $LinuxSignatures | Should -Not -Contain 'bitlocker'
    }
}

Describe 'CancelGate' {
    It 'lets Cancel win before the disk stage, and stops the disk stage' {
        $gate = New-Object Hop.CancelGate
        $gate.TryCancel() | Should -BeTrue
        $gate.EnterDiskStage() | Should -BeFalse
    }
    It 'refuses Cancel once the disk is changing' {
        $gate = New-Object Hop.CancelGate
        $gate.EnterDiskStage() | Should -BeTrue
        $gate.TryCancel() | Should -BeFalse
    }
}

Describe 'Firmware after the Secure Boot check' {
    # Read only. Confirm-SecureBootUEFI turns the firmware privilege off when it finishes,
    # so hop has to ask for it again. This found a bug that stopped installs on every PC.
    It 'can still read the startup menu' {
        try { [void][Hop.Firmware]::BootOrderNumbers() } catch { Set-ItResult -Skipped -Because 'this PC has no readable firmware' }
        [void](Test-SecureBoot)
        { [void][Hop.Firmware]::BootOrderNumbers() } | Should -Not -Throw
    }
}

Describe 'Assert-FirmwareAccess' {
    It 'passes when the startup menu can be changed' {
        Mock Test-FirmwareAccess { }
        { Assert-FirmwareAccess } | Should -Not -Throw
    }
    It 'explains itself and keeps the Windows error' {
        Mock Test-FirmwareAccess { throw 'Windows error 1314: A required privilege is not held by the client' }
        { Assert-FirmwareAccess } | Should -Throw "*startup menu*Nothing has been changed*1314*"
    }
    It 'stops an install before the download' {
        Mock Test-System { }
        Mock Get-InstallStatus { 'none' }
        Mock Assert-SecureBootAllows { }
        Mock Test-FirmwareAccess { throw 'refused' }
        Mock Resolve-Download { }
        { Invoke-Install 'ubuntu' '' 40 } | Should -Throw '*startup menu*'
        Should -Invoke Resolve-Download -Times 0
    }
}

Describe 'Engine' {
    It 'writes the reason a command stopped to the log' {
        $engine = New-Object Hop.Engine
        try {
            $invoke = [Hop.Engine].GetMethod('Invoke', [Reflection.BindingFlags]'NonPublic,Instance')
            { $invoke.Invoke($engine, @('Get-NoSuchHopCommand', $null)) } | Should -Throw
            ($engine.Log -join "`n") | Should -BeLike '*Stopped:*Get-NoSuchHopCommand*'
        } finally { $engine.Dispose() }
    }
    It 'tells the window when a restart is hop''s own' {
        $engine = New-Object Hop.Engine
        try {
            $engine.RoomRestarting | Should -BeFalse
            $engine.Sync['RoomRestarting'] = $true
            $engine.RoomRestarting | Should -BeTrue
        } finally { $engine.Dispose() }
    }
    It 'keeps a missing value missing, so a sentence can leave it out' {
        $engine = New-Object Hop.Engine
        try {
            $catalog = $engine.GetCatalog()
            $null -eq ($catalog | Where-Object Id -eq 'mint-cinnamon').Version | Should -BeTrue
            ($catalog | Where-Object Id -eq 'ubuntu').Version | Should -Be '26.04 LTS'
        } finally { $engine.Dispose() }
    }
}

Describe 'Firmware load option' {
    It 'lays the entry out the way UEFI expects' {
        $guid = [guid]'11111111-2222-3333-4444-555555555555'
        $option = [Hop.Firmware]::LoadOption('A', 1, 2048, 4096, $guid, '\EFI\hop\BOOTX64.EFI')

        [BitConverter]::ToUInt32($option, 0) | Should -Be 1                # LOAD_OPTION_ACTIVE
        [Text.Encoding]::Unicode.GetString($option, 6, 2) | Should -Be 'A' # description
        $path = 10                                                         # after attributes, length, "A\0"
        $option[$path] | Should -Be 4                                      # media device path
        $option[$path + 1] | Should -Be 1                                  # hard drive
        [BitConverter]::ToUInt16($option, $path + 2) | Should -Be 42
        [BitConverter]::ToUInt32($option, $path + 4) | Should -Be 1        # partition number
        [BitConverter]::ToUInt64($option, $path + 8) | Should -Be 2048     # start
        [BitConverter]::ToUInt64($option, $path + 16) | Should -Be 4096    # size
        $option[$path + 40] | Should -Be 2                                 # GPT
        $option[$path + 41] | Should -Be 2                                 # GUID signature

        $file = $path + 42
        $option[$file + 1] | Should -Be 4                                  # file path node
        $option[($option.Length - 4)..($option.Length - 1)] -join ',' | Should -Be '127,255,4,0'   # end node
        [BitConverter]::ToUInt16($option, 4) | Should -Be ($option.Length - $path)                 # path length
    }
}

Describe 'Moving files' {
    BeforeEach {
        Mock Start-Sleep { }
        Mock Get-Partition { [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 3 } }
        Mock Get-SupportedSize { }
    }
    It 'tries again when Windows gives up straight away' {
        $script:codes = [Collections.Queue]::new(@(1223, 1223, 0))
        Mock Start-DefragRun { $script:codes.Dequeue() }
        Invoke-Defrag 'C:'
        Should -Invoke Start-DefragRun -Times 3
    }
    It 'gives up trying in the end, and carries on' {
        Mock Start-DefragRun { 1223 }
        Invoke-Defrag 'C:'
        Should -Invoke Start-DefragRun -Times $DefragTries
    }
    It 'runs once when it worked' {
        Mock Start-DefragRun { 0 }
        Invoke-Defrag 'C:'
        Should -Invoke Start-DefragRun -Times 1
    }
    It 'does not run again after its time ran out, with no code' {
        Mock Start-DefragRun { }
        Invoke-Defrag 'C:'
        Should -Invoke Start-DefragRun -Times 1
    }
}

Describe 'Whether hibernation is on' {
    It 'is on when a new Windows only has the default' {
        Mock Get-ItemProperty { [pscustomobject]@{ HibernateEnabledDefault = 1 } } -ParameterFilter { $Path -like '*Control\Power' }
        Test-HibernationOn | Should -BeTrue
    }
    It 'goes by what was set, over the default' {
        Mock Get-ItemProperty { [pscustomobject]@{ HibernateEnabled = 0; HibernateEnabledDefault = 1 } } -ParameterFilter { $Path -like '*Control\Power' }
        Test-HibernationOn | Should -BeFalse
    }
    It 'is off when nothing says so' {
        Mock Get-ItemProperty { [pscustomobject]@{ Other = 1 } } -ParameterFilter { $Path -like '*Control\Power' }
        Test-HibernationOn | Should -BeFalse
    }
}

Describe 'Make room''s tasks and copy' {
    BeforeEach { Mock Get-SignedInUser { 'PC\\someone' } }
    BeforeAll { $RoomPath = Join-Path $TestDrive 'make-room.json' }
    BeforeEach {
        Remove-Item $RoomPath -ErrorAction SilentlyContinue
        Mock Test-HibernationOn { $true }
        Mock Test-EnoughMemoryWithoutPaging { $true }
        Mock Get-PagingSettings { @('?:\pagefile.sys') }
        Mock Set-Hibernation { }
        Mock Clear-ChangeJournal { }
        Mock New-ChangeJournal { }
        Mock Set-PagingOff { }
        Mock Restore-Paging { }
        Mock Invoke-Shutdown { }
        Mock Invoke-Defrag { }
        Mock Get-RestartCopy { "$env:ProgramData\hop-restart-test\hop.exe" }
        Mock Remove-RestartCopy { }
        Mock Remove-RoomTask { }
        Mock Get-ScheduledTask { [pscustomobject]@{ TaskName = $TaskName } }
        Mock Set-RoomTasks { }
    }
    It 'makes the tasks before restarting, and records the copy so it can go' {
        Mock Invoke-Shutdown { Should -Invoke Set-RoomTasks -Times 1 -Scope It }
        Start-MakeRoom
        Should -Invoke Invoke-Shutdown -Times 1
        (Read-RoomState).CopyFolder | Should -Be "$env:ProgramData\hop-restart-test"
    }
    It 'puts everything back and does not restart if a task cannot be made' {
        Mock Set-RoomTasks { throw 'no tasks here' }
        { Start-MakeRoom } | Should -Throw '*no tasks here*'
        Should -Invoke Invoke-Shutdown -Times 0
        Should -Invoke Set-Hibernation -ParameterFilter { $On } -Times 1
        Should -Invoke Restore-Paging -Times 1
        Test-Path $RoomPath | Should -BeFalse
    }
    It 'puts everything back and does not restart if Windows did not keep a task' {
        Mock Get-ScheduledTask { }
        { Start-MakeRoom } | Should -Throw
        Should -Invoke Invoke-Shutdown -Times 0
        Should -Invoke Restore-Paging -Times 1
    }
    It 'does not restart if the protected copy cannot be made' {
        Mock Get-RestartCopy { throw 'no copy' }
        { Start-MakeRoom } | Should -Throw '*no copy*'
        Should -Invoke Invoke-Shutdown -Times 0
        Should -Invoke Restore-Paging -Times 1
    }
    It 'puts the settings back from the task when nobody came back to hop' {
        Start-MakeRoom
        Restore-RoomFromTask
        Should -Invoke Set-Hibernation -ParameterFilter { $On } -Times 1
        Should -Invoke Restore-Paging -Times 1
        Should -Invoke New-ChangeJournal -Times 1
        Test-Path $RoomPath | Should -BeFalse
        Should -Invoke Remove-RestartCopy -ParameterFilter { $Folder -eq "$env:ProgramData\hop-restart-test" }
        Should -Invoke Remove-RoomTask -ParameterFilter { $Name -eq $ResumeTaskName }
        Should -Invoke Remove-RoomTask -ParameterFilter { $Name -eq $RestoreTaskName }
    }
    It 'removes the tasks and the copy when the settings go back' {
        Start-MakeRoom
        Restore-RoomSettings
        Should -Invoke Remove-RoomTask -ParameterFilter { $Name -eq $RestoreTaskName } -Times 1
        Should -Invoke Remove-RestartCopy -ParameterFilter { $Folder -eq "$env:ProgramData\hop-restart-test" } -Times 1
    }
}

Describe 'The copy the tasks run' {
    It 'is in a new folder that only administrators and SYSTEM can write to' {
        $parent = Join-Path $TestDrive 'data'
        New-Item -ItemType Directory -Path $parent | Out-Null
        $copy = [Hop.RestartCopy]::Create($parent)
        try {
            Test-Path -LiteralPath $copy | Should -BeTrue
            $folder = Split-Path $copy -Parent
            Split-Path $folder -Leaf | Should -BeLike 'hop-restart-*'
            $rights = Get-Acl -LiteralPath $folder
            $rights.AreAccessRulesProtected | Should -BeTrue
            $writing = [Security.AccessControl.FileSystemRights]'WriteData,AppendData,WriteAttributes,WriteExtendedAttributes,Delete,DeleteSubdirectoriesAndFiles,ChangePermissions,TakeOwnership'
            $writers = @($rights.Access | Where-Object { ($_.FileSystemRights -band $writing) -ne 0 } |
                    ForEach-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value })
            ($writers | Sort-Object) -join ',' | Should -Be 'S-1-5-18,S-1-5-32-544'
            (Get-Item -LiteralPath $copy).Length | Should -Be (Get-Item -LiteralPath ([Hop.RestartCopy]::RunningImage())).Length
        } finally {
            [IO.Directory]::Delete((Split-Path $copy -Parent), $true)
        }
    }
    It 'names a different folder each time, so nothing can be waiting in it' {
        $parent = Join-Path $TestDrive 'data2'
        New-Item -ItemType Directory -Path $parent | Out-Null
        $one = [Hop.RestartCopy]::Create($parent)
        $two = [Hop.RestartCopy]::Create($parent)
        $one | Should -Not -Be $two
        [IO.Directory]::Delete((Split-Path $one -Parent), $true)
        [IO.Directory]::Delete((Split-Path $two -Parent), $true)
    }
    It 'refuses to delete anything but one of its copies' {
        $keep = Join-Path $TestDrive 'keep'
        New-Item -ItemType Directory -Path $keep | Out-Null
        Remove-RestartCopy $keep
        Test-Path -LiteralPath $keep | Should -BeTrue
    }
    It 'makes the tasks with fixed arguments, the logon one elevated and for this user only' {
        $script:tasks = @{}
        Mock Register-ScheduledTask { $script:tasks[$TaskName] = @{ Action = $Action; Principal = $Principal; Trigger = $Trigger } }
        Set-RoomTasks "$env:ProgramData\hop-restart-x\hop.exe"
        $resume = $script:tasks[$ResumeTaskName]
        $resume.Action.Execute | Should -Be "$env:ProgramData\hop-restart-x\hop.exe"
        $resume.Action.Arguments | Should -BeNullOrEmpty
        $resume.Principal.RunLevel | Should -Be 'Highest'
        # By SID, which a work account's name isn't always looked up from. Windows may answer with the name.
        $me = [Security.Principal.WindowsIdentity]::GetCurrent()
        $resume.Trigger.UserId | Should -BeIn @($me.User.Value, $me.Name)
        $resume.Principal.UserId | Should -BeIn @($me.User.Value, $me.Name, ($me.Name -split '\\')[-1])
        $restore = $script:tasks[$RestoreTaskName]
        $restore.Action.Arguments | Should -Be '--restore-room'
        # Asked for by its SID, which reads the same in every language Windows comes in. Windows may answer with the name.
        $restore.Principal.UserId | Should -BeIn @('S-1-5-18', 'SYSTEM', 'NT AUTHORITY\SYSTEM')
        (New-Object Security.Principal.SecurityIdentifier 'S-1-5-18').Translate([Security.Principal.NTAccount]).Value | Should -Not -BeNullOrEmpty
    }
}

Describe 'Registering the task that opens hop after a restart' {
    BeforeAll {
        # Pester needs commands to mock even on systems without the ScheduledTasks module.
        if ([Environment]::OSVersion.Platform -ne 'Win32NT') {
            function New-ScheduledTaskSettingsSet {
                param([switch]$AllowStartIfOnBatteries, [switch]$DontStopIfGoingOnBatteries, $ExecutionTimeLimit, $MultipleInstances)
                throw 'Expected a mock'
            }
            function New-ScheduledTaskAction { param($Execute, $Argument) throw 'Expected a mock' }
            function New-ScheduledTaskTrigger {
                param([switch]$AtLogOn, $User, [switch]$AtStartup, [switch]$Once, $At, $RepetitionInterval)
                throw 'Expected a mock'
            }
            function New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel) throw 'Expected a mock' }
            function Register-ScheduledTask {
                [CmdletBinding()]
                param($TaskName, [switch]$Force, $Settings, $Action, $Trigger, $Principal)
                throw 'Expected a mock'
            }
        }
        $roomUserSid = 'S-1-5-21-1-2-3-1001'
        $roomUserName = 'PC\user'
        $exe = 'C:\ProgramData\hop-restart-x\hop.exe'
    }
    BeforeEach {
        Mock Get-RoomTaskIdentity { [pscustomobject]@{ User = @{ Value = $roomUserSid }; Name = $roomUserName } }
        # On Windows the real New-ScheduledTask* cmdlets only build objects, and Register-ScheduledTask takes nothing else.
        if ([Environment]::OSVersion.Platform -ne 'Win32NT') {
            Mock New-ScheduledTaskSettingsSet { [pscustomobject]@{} }
            Mock New-ScheduledTaskAction { [pscustomobject]@{ Execute = $Execute; Arguments = $Argument } }
            Mock New-ScheduledTaskTrigger { [pscustomobject]@{ UserId = $User; Delay = ''; Repetition = $null } }
            Mock New-ScheduledTaskPrincipal { [pscustomobject]@{ UserId = $UserId; LogonType = $LogonType; RunLevel = $RunLevel } }
        }
        Mock Register-ScheduledTask { }
    }
    It 'registers the logon task once with the account SID when Windows accepts it' {
        Set-RoomTasks $exe
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter { $TaskName -eq $ResumeTaskName }
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter {
            $TaskName -eq $ResumeTaskName -and $Trigger.UserId -eq $roomUserSid -and $Principal.UserId -eq $roomUserSid
        }
    }
    It 'retries the logon task with the account name and registers the restore task' {
        Mock Register-ScheduledTask { throw 'The parameter is incorrect.' } -ParameterFilter {
            $TaskName -eq $ResumeTaskName -and $Principal.UserId -eq $roomUserSid
        }
        Set-RoomTasks $exe
        Should -Invoke Register-ScheduledTask -Times 2 -Exactly -ParameterFilter { $TaskName -eq $ResumeTaskName }
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter {
            $TaskName -eq $ResumeTaskName -and $Trigger.UserId -eq $roomUserName -and $Principal.UserId -eq $roomUserName
        }
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter {
            $TaskName -eq $RestoreTaskName -and $Principal.UserId -in @('S-1-5-18', 'SYSTEM', 'NT AUTHORITY\SYSTEM') -and $Action.Arguments -eq $RestoreArgument
        }
    }
    It 'reports both errors when Windows refuses both forms of the account' {
        Mock Register-ScheduledTask { throw 'The parameter is incorrect.' } -ParameterFilter {
            $TaskName -eq $ResumeTaskName -and $Principal.UserId -eq $roomUserSid
        }
        Mock Register-ScheduledTask { throw 'Access is denied.' } -ParameterFilter {
            $TaskName -eq $ResumeTaskName -and $Principal.UserId -eq $roomUserName
        }
        { Set-RoomTasks $exe } | Should -Throw '*The parameter is incorrect.*Access is denied.*'
        Should -Invoke Register-ScheduledTask -Times 2 -Exactly -ParameterFilter { $TaskName -eq $ResumeTaskName }
        Should -Invoke Register-ScheduledTask -Times 0 -Exactly -ParameterFilter { $TaskName -eq $RestoreTaskName }
    }
}

Describe 'Holding the ISO from its check to its copy' {
    BeforeAll { $path = Join-Path $TestDrive 'held.iso' }
    # Only Windows enforces what a handle shares.
    It 'lets others read it, and nothing change it, until it''s let go' -Skip:([Environment]::OSVersion.Platform -ne 'Win32NT') {
        [IO.File]::WriteAllBytes($path, [byte[]](1..64))
        $hold = Open-IsoHold $path
        try {
            [IO.File]::ReadAllBytes($path).Length | Should -Be 64
            { [IO.File]::WriteAllBytes($path, [byte[]](1..8)) } | Should -Throw
        } finally { Close-IsoHold $hold }
        { [IO.File]::WriteAllBytes($path, [byte[]](1..8)) } | Should -Not -Throw
    }
    It 'checks the checksum through the handle that holds it' {
        [IO.File]::WriteAllBytes($path, [Text.Encoding]::ASCII.GetBytes('abc'))
        $hold = Open-IsoHold $path
        try { Test-Sha256 $path 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' $hold.Stream | Should -BeTrue }
        finally { Close-IsoHold $hold }
    }
}

Describe 'Coming back to Windows after the restart' {
    BeforeAll {
        # Windows started at 08:00 UTC, before hop restarted the PC.
        $before = [datetime]::new(2026, 11, 20, 8, 0, 0, [DateTimeKind]::Utc)
        $state = [pscustomobject]@{ RestartedAt = '2026-11-20T14:00:00'; BootedBefore = $before.ToString('o', [Globalization.CultureInfo]::InvariantCulture) }
    }
    It 'is coming back once Windows has started again' {
        Mock Get-LastBoot { $before.AddHours(7).ToLocalTime() }
        Test-CameBack $state | Should -BeTrue
    }
    It 'isn''t fooled when a live Linux set the PC''s clock back by hours, as it does keeping it in UTC east of UTC' {
        # The new start looks earlier than the restart itself, by 5.5 hours.
        Mock Get-LastBoot { $before.AddHours(6).AddHours(-5.5).ToLocalTime() }
        Test-CameBack $state | Should -BeTrue
    }
    It 'isn''t coming back while Windows hasn''t started again, even if the clock moved a little' {
        Mock Get-LastBoot { $before.AddSeconds(30).ToLocalTime() }
        Test-CameBack $state | Should -BeFalse
    }
    It 'still reads a setup restarted by an older build' {
        Mock Get-LastBoot { [datetime]'2026-11-20T14:05:00' }
        Test-CameBack ([pscustomobject]@{ RestartedAt = '2026-11-20T14:00:00' }) | Should -BeTrue
    }
}

Describe 'Remove-PersonalNames, for someone who typed an administrator''s password' {
    It 'takes out the signed-in person, their domain and a work OneDrive' {
        Mock Get-CimInstance { [pscustomobject]@{ UserName = 'CONTOSO\priya.k' } } -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' }
        $text = Remove-PersonalNames 'D:\Users\priya.k\OneDrive - Contoso Ltd\Downloads\ubuntu.iso, from CONTOSO'
        $text | Should -Not -BeLike '*priya*'
        $text | Should -Not -BeLike '*Contoso*'
        $text | Should -BeLike '*OneDrive - <hidden>*'
    }
    It 'takes out a shortened profile folder, download tokens and proxy credentials' {
        Mock Get-CimInstance { [pscustomobject]@{ UserName = 'MicrosoftAccount\alice.smith@example.com' } } -ParameterFilter { $ClassName -eq 'Win32_ComputerSystem' }
        $text = Remove-PersonalNames 'C:\Users\alice\Downloads\os.iso https://dl.elementaryos.org/a.iso?token=secret https://bob:pw@proxy.local:8080 C:\Users\Public\a.iso'
        $text | Should -Not -BeLike '*alice*'
        $text | Should -Not -BeLike '*secret*'
        $text | Should -Not -BeLike '*bob:pw*'
        $text | Should -BeLike '*C:\Users\Public\a.iso*'
    }
}

Describe 'Get-EspFolderName' {
    It 'reads the folder under EFI with or without a leading backslash' {
        Get-EspFolderName '\EFI\ubuntu\shimx64.efi' | Should -Be 'ubuntu'
        Get-EspFolderName 'EFI\fedora\shimx64.efi' | Should -Be 'fedora'
    }
    It 'rejects paths outside EFI or with traversal segments' -ForEach @(
        @{ path = '\EFI\..\Microsoft\Boot\bootmgfw.efi' }, @{ path = '\EFI\.\grubx64.efi' }, @{ path = '\other\ubuntu\grubx64.efi' }, @{ path = '\grubx64.efi' }
    ) {
        Get-EspFolderName $path | Should -BeNullOrEmpty
    }
}

Describe 'Steps that outlast the restart' {
    It 'are plain numbered text' {
        $text = Format-StepsText 'Installing Ubuntu with hop' ([pscustomobject]@{ Steps = @('Choose **Install**.', 'Pick the disk.'); Notes = @('Keep it in **English**.') })
        $text | Should -BeLike "Installing Ubuntu with hop*1. Choose Install.*2. Pick the disk.*Keep it in English.*"
        $text | Should -Not -BeLike '*`*`**'
    }
    It 'say what to do about a black screen once the PC is back' {
        Mock Read-State { [pscustomobject]@{ Distro = 'Ubuntu'; BootNumber = 7 } }
        Mock Get-BootMenuKey { 'F11' }
        Mock Test-SecureBoot { $false }
        Mock Test-BootNextIgnored { $false }
        Mock Test-EntryDropped { $false }
        (Get-ReturnedHelp).Notes -join ' ' | Should -BeLike '*black*safe graphics*'
    }
}

Describe 'Someone''s own ISO, known by what''s on it' {
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        function Add-IsoFile([string]$Relative, [string]$Text = 'x') {
            $path = Join-Path $root $Relative
            New-Item -ItemType Directory -Path (Split-Path $path -Parent) -Force | Out-Null
            [IO.File]::WriteAllText($path, $Text)
        }
    }
    It 'knows <id> from <what>' -ForEach @(
        @{ id = 'mint-cinnamon-22'; what = 'an older Mint''s words and its desktop'; info = 'Linux Mint 22.2 "Zara" - Release amd64 20250901'; manifest = "cinnamon`t6.4`nnemo`t6.4" }
        @{ id = 'mint-xfce-22'; what = 'an older Mint Xfce''s desktop'; info = 'Linux Mint 22.2 "Zara" - Release amd64'; manifest = "xfce4-session`t4.18" }
        @{ id = 'mint-mate'; what = 'Mint 27''s words and its desktop'; info = 'Linux Mint 27 "Adrien" - Release amd64 20261214'; manifest = "mate-session-manager`t1.28" }
        @{ id = 'zorin'; what = 'Zorin OS''s words'; info = 'Zorin OS 18 Core 64-bit'; manifest = '' }
        @{ id = 'elementary'; what = 'elementary''s words'; info = 'elementary OS 8.1 "Circe" - Stable amd64'; manifest = '' }
        @{ id = 'pop'; what = 'Pop''s words'; info = 'Pop_OS 24.04 LTS amd64'; manifest = '' }
        @{ id = 'ubuntu'; what = 'Ubuntu''s words'; info = 'Ubuntu 26.04 LTS "Resolute Raccoon" - Release amd64 (20260423)'; manifest = '' }
        @{ id = 'lubuntu'; what = 'Lubuntu''s words, which stay refused'; info = 'Lubuntu 26.04 LTS - Release amd64'; manifest = '' }
    ) {
        Add-IsoFile '.disk\info' $info
        if ($manifest) { Add-IsoFile 'casper\filesystem.manifest' $manifest }
        Find-IsoDistroId $root | Should -Be $id
    }
    It 'knows Fedora and Ultramarine by the live image their menus name' {
        Add-IsoFile 'LiveOS\squashfs.img'
        Add-IsoFile 'EFI\BOOT\grub.cfg' 'linux /images/pxeboot/vmlinuz root=live:LABEL=Fedora-WS-Live-44-1-1 rd.live.image quiet'
        Find-IsoDistroId $root | Should -Be 'fedora'
    }
    It 'knows Kali''s installer, and not its network or live one' {
        Add-IsoFile 'install.amd/gtk/initrd.gz'
        Add-IsoFile '.disk/info' 'Kali GNU/Linux 2026.4rc1 "Kali-last-snapshot" - Official amd64 BD Binary-1 with firmware 20261209-16:25'
        Find-IsoDistroId $root | Should -Be 'kali'
        Add-IsoFile '.disk/info' 'Kali GNU/Linux 2026.4rc1 "Kali-last-snapshot" - Official amd64 NETINST with firmware 20261209-16:25'
        Find-IsoDistroId $root | Should -BeNullOrEmpty
    }
    It 'knows Fedora KDE from Fedora Workstation' {
        Add-IsoFile 'LiveOS\squashfs.img'
        Add-IsoFile 'EFI\BOOT\grub.cfg' 'linux /images/pxeboot/vmlinuz root=live:CDLABEL=Fedora-KDE-Live-45 rd.live.image quiet'
        Find-IsoDistroId $root | Should -Be 'fedora-kde'
    }
    It 'knows Ultramarine from its grub menu and short CDLABEL' {
        Add-IsoFile 'LiveOS\squashfs.img'
        Add-IsoFile 'boot\grub\grub.cfg' 'linux /boot/vmlinuz root=live:CDLABEL=UM-Gn-Live-Anaconda rd.live.image'
        Find-IsoDistroId $root | Should -Be 'ultramarine'
    }
    It 'knows Omarchy 4.5 by its root image, and CachyOS and Arch by their names' {
        Add-IsoFile 'arch\x86_64\airootfs.sfs'
        Find-IsoDistroId $root 'CACHYOS_202611' | Should -Be 'cachyos'
        Find-IsoDistroId $root 'ARCH_202611' | Should -Be 'arch'
        Add-IsoFile $OmarchyRootImage
        Find-IsoDistroId $root 'ARCH_202611' | Should -Be 'omarchy'
    }
    It 'doesn''t guess at <what>' -ForEach @(
        @{ what = 'a flavour it doesn''t know'; info = 'Kubuntu 26.04 LTS - Release amd64'; manifest = '' }
        @{ what = 'a Mint whose desktop it can''t tell'; info = 'Linux Mint 22.2 - Release amd64'; manifest = '' }
        @{ what = 'a Debian that isn''t a live system'; info = 'Debian GNU/Linux 13 netinst'; manifest = '' }
    ) {
        Add-IsoFile '.disk\info' $info
        if ($manifest) { Add-IsoFile 'casper\filesystem.manifest' $manifest }
        Find-IsoDistroId $root | Should -BeNullOrEmpty
    }
}

Describe 'Space Linux can have once the download is in' {
    BeforeEach {
        Mock Get-WindowsPartition { [pscustomobject]@{ DiskNumber = 0; PartitionNumber = 3; Offset = [int64]1GB; Size = [int64]200GB } }
        Mock Resolve-Target { [pscustomobject]@{ Kind = 'volume'; IsWindows = $true; Partition = (Get-WindowsPartition) } }
        Mock Get-SupportedSize { [pscustomobject]@{ SizeMin = [int64]199GB; SizeMax = [int64]200GB } }
        Mock Get-VolumeOf { [pscustomobject]@{ Size = [int64]200GB; SizeRemaining = [int64]9GB } }
        Mock Get-LetterOf { 'C' }
    }
    It 'counts all the free space after the drive, which the download inside it doesn''t touch' {
        # 70 GB free after C:, and C: can give up nothing: Linux gets the 70 GB less the installer, as MaxLinuxGBOn says.
        Mock Get-TailFree { [int64]70GB }
        $plan = Get-Plan 62 8 ''
        $plan.Shrink | Should -BeFalse
        { Get-Plan 63 8 '' } | Should -Throw '*62 GB or less*'
    }
}

Describe 'NixOS' {
    BeforeAll {
        $nixos = Get-Catalog | Where-Object Id -eq 'nixos'
        $sha = '9eda39050cafe22f9dbed1d3a71da730abff5d95469a5459d33071b5b29f6fa4'
        $file = 'nixos-graphical-26.11.3221.1fbe61b5b277-x86_64-linux.iso'
        $url = "https://releases.nixos.org/nixos/26.11/nixos-26.11.3221.1fbe61b5b277/$file"
        # The download page lists the old stable too. The newest one is what hop takes.
        $page = '<a href="https://channels.nixos.org/nixos-26.05/latest-nixos-graphical-x86_64-linux.iso.sha256">26.05</a>' +
            '<a href="https://channels.nixos.org/nixos-26.11/latest-nixos-graphical-x86_64-linux.iso.sha256">26.11</a>'
    }
    It 'gets its own startup partition, and only next to Windows on its disk' {
        $nixos.SecureBootOff | Should -BeTrue
        $nixos.Strategy | Should -Be 'prepared'
        $nixos.OwnEsp | Should -BeTrue
        $nixos.EspLinuxMB | Should -Be 0
        $nixos.SecondDisk | Should -BeNullOrEmpty
        $nixos.FullDisk | Should -BeNullOrEmpty
        @(Get-Catalog | Where-Object OwnEsp).Id | Should -Be @('nixos')
    }
    It 'names the partitions hop makes, with their sizes, and never Windows'' EFI partition' {
        $steps = (Get-Steps $nixos 60).Steps -join ' '
        $steps | Should -BeLike '*LINUXROOT*59 GB*Format*ext4*/***LINUXBOOT*1 GB*Keep*/boot**'
        $steps | Should -Not -BeLike '*/boot/efi*'
        $steps | Should -Not -Match '\{[A-Z]+\}'
    }
    It 'downloads the newest stable release its download page names, from its release folder' {
        Mock Get-WebText { $page } -ParameterFilter { $Url -eq 'https://nixos.org/download/' }
        Mock Get-WebText { "$sha  $file" } -ParameterFilter { $Url -eq 'https://channels.nixos.org/nixos-26.11/latest-nixos-graphical-x86_64-linux.iso.sha256' }
        Mock Get-WebText { "$sha  $file" } -ParameterFilter { $Url -like 'https://releases.nixos.org/*' }
        $download = Resolve-Download $nixos
        $download.Url | Should -Be $url
        $download.FileName | Should -Be $file
        $download.Sha256 | Should -Be $sha
    }
    It 'stops when the download page has no graphical ISO' {
        Mock Get-WebText { '<html>Nothing here</html>' } -ParameterFilter { $Url -eq 'https://nixos.org/download/' }
        { Resolve-Download $nixos } | Should -Throw '*Could not find the NixOS graphical ISO*'
    }
    It 'stops when the release''s checksum disagrees with the channel''s' {
        Mock Get-WebText { $page } -ParameterFilter { $Url -eq 'https://nixos.org/download/' }
        Mock Get-WebText { "$sha  $file" } -ParameterFilter { $Url -like 'https://channels.nixos.org/*' }
        Mock Get-WebText { "$('b' * 64)  $file" } -ParameterFilter { $Url -like 'https://releases.nixos.org/*' }
        { Resolve-Download $nixos } | Should -Throw "*doesn't match the channel's checksum*"
    }
    It 'stops when the channel''s checksum file is not a checksum line' {
        Mock Get-WebText { $page } -ParameterFilter { $Url -eq 'https://nixos.org/download/' }
        Mock Get-WebText { '<html>Not found</html>' } -ParameterFilter { $Url -like 'https://channels.nixos.org/*' }
        { Resolve-Download $nixos } | Should -Throw '*Could not parse NixOS*'
    }
    It 'knows its own ISO by the files only it has' {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($relative in 'EFI\nixos-installer-image', 'nix-store.squashfs', 'version.txt') {
            New-Item -ItemType Directory -Path (Split-Path (Join-Path $root $relative) -Parent) -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $root $relative) 'x'
        }
        Find-IsoDistroId $root | Should -Be 'nixos'
    }
    It 'doesn''t take the minimal ISO for it, and says which one it needs' {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        foreach ($relative in 'EFI/nixos-installer-image', 'nix-store.squashfs', 'version.txt') {
            New-Item -ItemType Directory -Path (Split-Path (Join-Path $root $relative) -Parent) -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $root $relative) 'x'
        }
        Find-IsoDistroId $root 'nixos-minimal-26.11-x86_64' | Should -BeNullOrEmpty
        # What Windows reads can be cut short.
        Find-IsoDistroId $root 'nixos-graphical-' | Should -Be 'nixos'
        Get-UnknownIsoReason $root | Should -BeLike '*minimal ISO*graphical one*'
    }
    It 'knows its own ISO by its volume label, with version.txt' {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
        Set-Content -LiteralPath (Join-Path $root 'version.txt') '26.11'
        Find-IsoDistroId $root 'nixos-graphical-26.11-x86_64' | Should -Be 'nixos'
    }
    It 'doesn''t guess from a label alone' {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root | Out-Null
        Find-IsoDistroId $root 'nixos-graphical-26.11-x86_64' | Should -BeNullOrEmpty
    }
}

Describe 'NixOS''s live system' {
    BeforeAll {
        $nixos = Get-Catalog | Where-Object Id -eq 'nixos'
        # As in the 26.11 ISO.
        $menu = "search --set=root --file /EFI/nixos-installer-image`nset theme=(`$root)/EFI/BOOT/grub-theme/theme.txt`nmenuentry 'NixOS' {`n  linux /boot//nix/store/aaa-linux/bzImage `${isoboot} init=/nix/store/bbb/init root=fstab splash`n  initrd /boot//nix/store/ccc-initrd-linux/initrd`n}`n"
        $drop = 'newc:etc/systemd/system.control/sysroot-iso.mount.d/hop.conf:/EFI/BOOT/hop-iso.conf'
        function New-Loader([string]$Text) { [Text.Encoding]::ASCII.GetBytes("MZ code`0" + $Text + "`0`0`0`0`0`0`0more") }
    }
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path "$root/EFI/BOOT" -Force | Out-Null
        [IO.File]::WriteAllText("$root/EFI/BOOT/grub.cfg", $menu)
        [IO.File]::WriteAllBytes("$root/EFI/BOOT/BOOTX64.EFI", (New-Loader '(,gpt2)/EFI/BOOT'))
    }
    It 'hands the initrd a file that says where the ISO''s files are, however often it runs' {
        Update-BootConfig $nixos $root
        $once = [IO.File]::ReadAllText("$root/EFI/BOOT/grub.cfg")
        Update-BootConfig $nixos $root
        $text = [IO.File]::ReadAllText("$root/EFI/BOOT/grub.cfg")
        $text | Should -BeExactly $once
        $text | Should -BeLike "*  initrd /boot//nix/store/ccc-initrd-linux/initrd $drop`n}*"
        $text | Should -BeLike "search --no-floppy --label --set=root $InstallerLabel`n*"
        $text | Should -Not -BeLike '*nixos-installer-image*'
        [IO.File]::ReadAllText("$root/EFI/BOOT/hop-iso.conf") | Should -BeExactly "[Mount]`nWhat=/dev/disk/by-label/$InstallerLabel`nType=vfat`n"
    }
    It 'knows this menu and this GRUB, and not ones without what it changes' {
        Test-BootConfigKnown $nixos $root | Should -BeTrue
        [IO.File]::WriteAllBytes("$root/EFI/BOOT/BOOTX64.EFI", (New-Loader '/boot/grub'))
        Test-BootConfigKnown $nixos $root | Should -BeFalse
        [IO.File]::WriteAllBytes("$root/EFI/BOOT/BOOTX64.EFI", (New-Loader '/EFI/BOOT'))
        [IO.File]::WriteAllText("$root/EFI/BOOT/grub.cfg", "linux /x`nconfigfile /other.cfg`n")
        Test-BootConfigKnown $nixos $root | Should -BeFalse
    }
    It 'finds the folder in a GRUB only when it''s there once, with its end' {
        Find-GrubPrefix (New-Loader 'x/EFI/BOOT') '/EFI/BOOT' | Should -Be 9
        Find-GrubPrefix (New-Loader "/EFI/BOOT`0/EFI/BOOT") '/EFI/BOOT' | Should -BeNullOrEmpty
        Find-GrubPrefix (New-Loader '/EFI/BOOT/grub.cfg') '/EFI/BOOT' | Should -BeNullOrEmpty
        Find-GrubPrefix (New-Loader 'nothing') '/EFI/BOOT' | Should -BeNullOrEmpty
    }
    It 'makes its own copy of that GRUB read \EFI\hop, and leaves the rest of it and the ISO''s as they were' {
        $folder = "$root/esp/EFI/hop"
        $before = [IO.File]::ReadAllBytes("$root/EFI/BOOT/BOOTX64.EFI")
        Copy-EspLoader $nixos "$root/EFI/BOOT" $folder
        $after = [IO.File]::ReadAllBytes("$folder/BOOTX64.EFI")
        [Text.Encoding]::ASCII.GetString($after) | Should -BeExactly ([Text.Encoding]::ASCII.GetString($before).Replace('/EFI/BOOT', "/EFI/hop`0"))
        [IO.File]::ReadAllBytes("$root/EFI/BOOT/BOOTX64.EFI") | Should -Be $before
        [IO.File]::ReadAllText("$folder/grub.cfg") | Should -BeLike "search --no-floppy --label --set=root $InstallerLabel*prefix=(`$root)/EFI/BOOT*"
        @(Get-ChildItem $folder | ForEach-Object { $_.Name } | Sort-Object) | Should -Be @('BOOTX64.EFI', 'grub.cfg')
    }
    It 'stops at a GRUB it doesn''t know rather than leave one that can''t start' {
        [IO.File]::WriteAllBytes("$root/EFI/BOOT/BOOTX64.EFI", (New-Loader '/boot/grub'))
        { Copy-EspLoader $nixos "$root/EFI/BOOT" "$root/esp/EFI/hop" } | Should -Throw '*boot loader isn''t one hop knows*'
    }
}

Describe 'Kali''s installer' {
    BeforeAll {
        $kali = Get-Catalog | Where-Object Id -eq 'kali'
        $menu = "menuentry --hotkey=g 'Graphical install' {`n    linux    /install.amd/vmlinuz net.ifnames=0 --- quiet `n    initrd   /install.amd/gtk/initrd.gz`n}`nmenuentry 'Install' {`n    initrd   /install.amd/initrd.gz`n}`n"
    }
    BeforeEach {
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path "$root/EFI/BOOT", "$root/boot/grub" -Force | Out-Null
        [IO.File]::WriteAllText("$root/boot/grub/grub.cfg", $menu)
        [IO.File]::WriteAllText("$root/EFI/BOOT/BOOTX64.EFI", 'shim')
        [IO.File]::WriteAllText("$root/EFI/BOOT/grubx64.efi", "MZ`0/EFI/kali`0`0`0")
    }
    It 'hands every initrd a rule that names hop''s partition, however often it runs' {
        Update-BootConfig $kali $root
        Update-BootConfig $kali $root
        $text = [IO.File]::ReadAllText("$root/boot/grub/grub.cfg")
        [regex]::Matches($text, 'newc:usr/lib/udev/rules\.d/61-hop\.rules:/boot/grub/hop\.rules').Count | Should -Be 2
        $text | Should -BeLike '*/install.amd/gtk/initrd.gz newc:*'
        [IO.File]::ReadAllText("$root/boot/grub/hop.rules") | Should -BeExactly "ENV{ID_FS_LABEL}==`"$InstallerLabel`", ENV{ID_BUS}=`"usb`", ENV{ID_TYPE}=`"disk`"`n"
    }
    It 'points the GRUB its shim starts at \EFI\hop, and leaves shim alone' {
        Test-BootConfigKnown $kali $root | Should -BeTrue
        Copy-EspLoader $kali "$root/EFI/BOOT" "$root/esp"
        [IO.File]::ReadAllText("$root/esp/BOOTX64.EFI") | Should -BeExactly 'shim'
        [IO.File]::ReadAllText("$root/esp/grubx64.efi") | Should -BeExactly "MZ`0/EFI/hop`0`0`0`0"
        [IO.File]::ReadAllText("$root/esp/grub.cfg") | Should -BeLike '*prefix=($root)/boot/grub*'
    }
}

# Issue #41: firmware that starts a disk by the first fallback loader it finds opened the installer again after every restart.
Describe 'The installer''s own loader' {
    BeforeEach {
        $source = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $source -Force | Out-Null
        [IO.File]::WriteAllText("$source/BOOTX64.EFI", 'shim')
        [IO.File]::WriteAllText("$source/grubx64.efi", 'grub')
        $ubuntu = Get-Catalog | Where-Object Id -eq 'ubuntu'
    }
    It 'is out of the firmware''s sight, still found by hop, and comes back when it''s wanted' {
        Hide-IsoLoader $source
        "$source/BOOTX64.EFI" | Should -Not -Exist
        Split-Path (Get-IsoLoader $source) -Leaf | Should -Be $HiddenLoader
        Hide-IsoLoader $source
        [IO.File]::ReadAllText((Get-IsoLoader $source)) | Should -BeExactly 'shim'
        Show-IsoLoader $source
        Show-IsoLoader $source
        Split-Path (Get-IsoLoader $source) -Leaf | Should -Be 'BOOTX64.EFI'
        @(Get-ChildItem $source).Count | Should -Be 2
    }
    It 'gives the EFI partition the same files either way, so trying again works' {
        Copy-EspLoader $ubuntu $source "$source/a"
        Hide-IsoLoader $source
        Copy-EspLoader $ubuntu $source "$source/b"
        @(Get-ChildItem "$source/b").Name | Sort-Object | Should -Be (@(Get-ChildItem "$source/a").Name | Sort-Object)
        [IO.File]::ReadAllText("$source/b/BOOTX64.EFI") | Should -BeExactly 'shim'
        "$source/b/$HiddenLoader" | Should -Not -Exist
    }
    It 'says when neither is there' { Get-IsoLoader (Join-Path $source 'nothing') | Should -BeNullOrEmpty }
}
