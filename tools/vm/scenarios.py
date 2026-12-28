"""What gets run on the VM, by name: hopvm.py run screens stuck ...

Each scenario saves a screen at every step. What it prints goes to the job's log. Neither the job nor
a scenario finishing says hop worked: look at the screens and read the log."""
import json
import os
import re
import time

import hopvm
from hopvm import log

HOP = r'C:\Users\hop\Downloads\hop.exe'

# Where hop's window puts things, at 96 DPI, from src/MainForm.cs and src/Sentence.cs.
LINE_ONE_Y, LINE_TWO_Y = 96 + 23, 96 + 46 + 23
# Rows in the drive picker, which opens 8 under the sentence's second line, with 6 of padding.
DRIVE_ROW_Y, DRIVE_ROW_H = 96 + 46 + 49 + 8 + 6 + 21, 42
# The same for the system picker, under the first line.
SYSTEM_ROW_Y = 96 + 49 + 8 + 6 + 21

UI_SCRIPT = r'''
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class W { [StructLayout(LayoutKind.Sequential)] public struct R { public int L,T,Rr,B; }
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r); }
"@
$process = Get-Process hop -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if (-not $process) { '{"found":false}'; return }
$root = [Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
$r = New-Object W+R
[void][W]::GetWindowRect($process.MainWindowHandle, [ref]$r)
$controls = foreach ($e in $root.FindAll([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.Condition]::TrueCondition)) {
    $c = $e.Current
    if ($c.IsOffscreen -or $c.BoundingRectangle.IsEmpty) { continue }
    @{ name = $c.Name; type = $c.ControlType.ProgrammaticName; enabled = $c.IsEnabled; x = [int]$c.BoundingRectangle.X; y = [int]$c.BoundingRectangle.Y; w = [int]$c.BoundingRectangle.Width; h = [int]$c.BoundingRectangle.Height }
}
@{ found = $true; left = $r.L; top = $r.T; right = $r.Rr; bottom = $r.B; title = $process.MainWindowTitle; controls = @($controls) } | ConvertTo-Json -Depth 4 -Compress
'''

# What Make room is meant to change and put back.
FACTS_SCRIPT = r'''
"--- $(Get-Date -Format s), started $((Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('s'))"
$c = Get-Partition -DriveLetter C
$v = Get-Volume -DriveLetter C
"C: size {0:N1} GB, free {1:N1} GB" -f ($c.Size/1GB), ($v.SizeRemaining/1GB)
$s = Get-PartitionSupportedSize -DriveLetter C
"can shrink to {0:N1} GB, so {1:N1} GB can be released" -f ($s.SizeMin/1GB), (($c.Size-$s.SizeMin)/1GB)
"hibernation: HibernateEnabled=" + (Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\Power).HibernateEnabled
"HibernateEnabledDefault=" + (Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\Power).HibernateEnabledDefault
"tasks: " + ((Get-ScheduledTask 'hop *' -ErrorAction SilentlyContinue | Where-Object TaskName -notlike 'hop probe*' | ForEach-Object { "$($_.TaskName) -> $($_.Actions.Execute) $($_.Actions.Arguments)" }) -join ' ; ')
"copies: " + ((Get-ChildItem C:\ProgramData -Directory -Filter 'hop-restart-*' -Force -ErrorAction SilentlyContinue).FullName -join ' ; ')
cmd /c dir /a C:\*.sys | Select-String '\.sys'
"PagingFiles: " + ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management').PagingFiles -join ' | ')
"journal: " + ((fsutil usn queryjournal C: 2>&1 | Select-String 'Usn Journal ID|Maximum Size|Allocation Delta|Error') -join ' ; ')
"RunOnce: " + ((Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce -ErrorAction SilentlyContinue).hop)
"make-room.json: " + $(if (Test-Path C:\ProgramData\hop\make-room.json) { Get-Content C:\ProgramData\hop\make-room.json -Raw } else { 'none' })
"state.json: " + $(if (Test-Path C:\ProgramData\hop\state.json) { 'there' } else { 'none' })
"room-aside.json: " + $(if (Test-Path C:\ProgramData\hop\room-aside.json) { Get-Content C:\ProgramData\hop\room-aside.json -Raw } else { 'none' })
Get-Partition -DiskNumber $c.DiskNumber | Sort-Object Offset | ForEach-Object { "  part {0} {1,-12} offset {2:N2} GB size {3:N2} GB letter [{4}]" -f $_.PartitionNumber, $_.Type, ($_.Offset/1GB), ($_.Size/1GB), $_.DriveLetter }
"hop running: " + ((Get-Process hop -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Id) '$($_.MainWindowTitle)'" }) -join ', ')
Get-WinEvent -FilterHashtable @{ LogName='Application'; ProviderName='Microsoft-Windows-Defrag'; Id=259 } -MaxEvents 1 -ErrorAction SilentlyContinue | ForEach-Object { "last shrink blocker event, $($_.TimeCreated.ToString('s')): " + ($_.Message -replace '\s+',' ') }
'''

# Where hop is running from, and who could change that file.
FROM_WHERE = r'''
$p = Get-Process hop | Select-Object -First 1
"hop running from: " + $p.Path
icacls (Split-Path $p.Path -Parent)
icacls $p.Path
Get-ScheduledTask 'hop *' | Where-Object TaskName -notlike 'hop probe*' | ForEach-Object { "$($_.TaskName) [$($_.State)] -> $($_.Actions.Execute) $($_.Actions.Arguments) as $($_.Principal.UserId) $($_.Principal.RunLevel)" }
'''

LOGS_SCRIPT = r'''
Get-ChildItem C:\ProgramData\hop -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }
Get-ChildItem C:\ProgramData\hop\logs -File -ErrorAction SilentlyContinue | ForEach-Object { "=== $($_.Name)"; Get-Content $_.FullName -Tail 150 }
'''


class Session:
    """A running VM, and the things a person at it would do."""

    def __init__(self, vm):
        self.vm = vm

    def facts(self, why=''):
        print(f'===== {why}\n' + self.vm.ps(FACTS_SCRIPT, timeout=400), flush=True)

    def hop_log(self):
        print(self.vm.ps(LOGS_SCRIPT, timeout=60), flush=True)

    def ui(self):
        try:
            return json.loads(self.vm.ps(UI_SCRIPT, timeout=60).strip() or '{"found":false}')
        except ValueError as ex:
            log(f'ui: {ex}')
            return {'found': False}

    def controls(self):
        ui = self.ui()
        return [c for c in ui.get('controls', []) if c.get('name')] if ui.get('found') else []

    def names(self):
        return [c['name'] for c in self.controls()]

    def wait_button(self, name, limit=300):
        end = time.time() + limit
        while time.time() < end:
            for c in self.controls():
                if c['name'] == name:
                    return c
            time.sleep(3)
        self.vm.shot(f'no-{name.replace(" ", "-")}')
        raise TimeoutError(f'no {name} button after {limit} seconds. There are: {self.names()}')

    def press(self, name, limit=300):
        c = self.wait_button(name, limit)
        self.vm.click(c['x'] + c['w'] // 2, c['y'] + c['h'] // 2)

    def click_hop(self, x, y):
        """A place in hop's window, in the numbers src/MainForm.cs uses."""
        ui = self.ui()
        self.vm.click(ui['left'] + x, ui['top'] + y)

    def get_hop(self):
        print(self.vm.ps(f'New-Item -ItemType Directory -Force C:\\Users\\hop\\Downloads | Out-Null; (New-Object Net.WebClient).DownloadFile("http://10.0.2.2:{hopvm.PORT}/file/hop.exe", "{HOP}"); Get-Item {HOP} | Select-Object Length, LastWriteTime | Format-List'), flush=True)

    def open_as_a_person(self, name='elevation-prompt'):
        """Through the shell, not elevated, so Windows asks, and the answer goes in on the keyboard."""
        self.vm.key('esc')    # Windows opens the Start menu on the first sign-in
        time.sleep(1)
        self.vm.ps(f'Start-Process explorer.exe "{HOP}"', timeout=30)
        time.sleep(8)
        self.vm.shot(name)
        self.vm.key('alt', 'y')
        self.wait_window()

    def wait_window(self, limit=180):
        end = time.time() + limit
        while time.time() < end:
            if self.ui().get('found'):
                return True
            time.sleep(3)
        self.vm.shot('no-hop-window')
        raise TimeoutError('no hop window')

    def settle(self, limit=300):
        """Until hop has stopped saying Checking, and shows a button."""
        end = time.time() + limit
        while time.time() < end:
            if any(n in ('Install', 'Make room', 'Close', 'Clean up', 'Restart now', 'Try again', 'Remove the installer') or n.startswith('Use ') for n in self.names()):
                return
            time.sleep(3)
        raise TimeoutError('hop is still working out what to show')

    def desktop(self):
        self.vm.wait_agent('user', limit=900)
        self.vm.shot('desktop')


class Bench:
    """Starts VMs from the image, one at a time."""

    def __init__(self, secure_boot=True):
        self.secure_boot = secure_boot
        self.vm = None

    def fresh(self, second_disk=False, memory_gb=12):
        """Back to Windows as it was installed, with a new VM."""
        if self.vm:
            self.vm.stop()
            self.vm.server.shutdown()
            self.vm.server.server_close()
        vm = hopvm.Vm(secure_boot=self.secure_boot, memory_gb=memory_gb)
        if second_disk:
            path = os.path.join(hopvm.RUN, 'second.qcow2')
            os.makedirs(hopvm.RUN, exist_ok=True)
            hopvm.run('qemu-img', 'create', '-f', 'qcow2', path, '80G')
            vm.extra_disks.append(path)
        disk, vars_fd, tpm = hopvm.new_run_disks()
        vm.start(disk, vars_fd, tpm)
        self.vm = vm
        return vm, Session(vm)


def main(args):
    bench = Bench(secure_boot=not args.no_secure_boot)
    failed = False
    try:
        for name in args.scenarios:
            log(f'===== scenario {name}')
            try:
                globals()[f'scenario_{name}'](bench)
            except Exception as ex:
                failed = True
                log(f'scenario {name} stopped: {ex!r}')
                try:
                    bench.vm.shot(f'{name}-stopped')
                except Exception:
                    pass
    finally:
        if bench.vm:
            bench.vm.stop()
    raise SystemExit(1 if failed else 0)


# --- Getting Windows into a state ---------------------------------------------------------------


def restart_and_wait(vm, limit=600):
    before = vm.agent_boot.get('user')
    vm.ps('shutdown.exe /r /t 3', timeout=30)
    vm.wait_agent('user', limit=limit, not_boot=before)


def make_second_disk(vm):
    """A GPT disk with an NTFS D: and free space after it, as Disk Management would leave it."""
    print(vm.ps(r"""
$disk = Get-Disk | Where-Object { $_.PartitionStyle -eq 'RAW' } | Select-Object -First 1
Initialize-Disk -Number $disk.Number -PartitionStyle GPT
$p = New-Partition -DiskNumber $disk.Number -Size 40GB -AssignDriveLetter
Format-Volume -Partition $p -FileSystem NTFS -NewFileSystemLabel Data -Confirm:$false | Out-Null
Get-Disk | Format-Table Number, FriendlyName, BusType, PartitionStyle, @{n='GB';e={[int]($_.Size/1GB)}} -Auto
foreach ($d in Get-CimInstance Win32_DiskDrive) { "$($d.Index) $($d.PNPDeviceID) removal policy " + (Get-PnpDeviceProperty -InstanceId $d.PNPDeviceID -KeyName DEVPKEY_Device_RemovalPolicy).Data }
"""), flush=True)


def make_space_stuck(vm):
    """Puts the paging file near the end of C:, with plenty free, as on the PCs in issues #4 and #6. It takes
    it away, fills the disk so it can only come back at the end, then frees it all again. What it fills it
    with isn't written, so the VM's disk doesn't grow. Hibernation stays exactly as Windows set it."""
    print(vm.ps(r"""
$key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
(Get-ItemProperty $key).PagingFiles | Set-Content C:\probe\paging-before.txt
New-ItemProperty -Path $key -Name PagingFiles -PropertyType MultiString -Value ([string[]]@()) -Force | Out-Null
"paging off"
"""), flush=True)
    restart_and_wait(vm)
    print(vm.ps(r"""
$key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
$free = (Get-Volume -DriveLetter C).SizeRemaining
# Windows puts each file in the smallest gap it fits, so the big file takes the start of the big gap.
$size = [int64]($free - 16GB)
fsutil file createnew C:\probe\filler.bin $size
fsutil file setvaliddata C:\probe\filler.bin $size
# Then little ones, which go in the small gaps first, so what's left free is the big gap's end.
$n = 0
while ((Get-Volume -DriveLetter C).SizeRemaining -gt 5GB) {
    $n++
    fsutil file createnew C:\probe\filler$n.bin 536870912 | Out-Null
    fsutil file setvaliddata C:\probe\filler$n.bin 536870912 | Out-Null
}
New-ItemProperty -Path $key -Name PagingFiles -PropertyType MultiString -Value ([string[]]@(Get-Content C:\probe\paging-before.txt)) -Force | Out-Null
"filler {0:N1} GB, then {1:N1} GB free" -f ($size/1GB), ((Get-Volume -DriveLetter C).SizeRemaining/1GB)
""", timeout=600), flush=True)
    restart_and_wait(vm)
    print(vm.ps(r"""
Remove-Item C:\probe\filler*.bin -Force
Optimize-Volume -DriveLetter C -ReTrim | Out-Null
"filler gone"
""", timeout=600), flush=True)


# --- Scenarios ----------------------------------------------------------------------------------


def scenario_screens(bench):
    """Every screen that doesn't need the disk to change."""
    vm, s = bench.fresh(second_disk=True)
    s.desktop()
    make_second_disk(vm)
    s.get_hop()
    s.open_as_a_person()
    vm.shot('checking')
    s.settle()
    print(s.controls(), flush=True)
    vm.shot('choose')

    # The system picker, at the sentence's first line.
    s.click_hop(236, LINE_ONE_Y)
    time.sleep(1.5)
    vm.shot('system-picker')
    for _ in range(12):
        vm.key('down', hold=40)
        time.sleep(0.1)
    time.sleep(0.5)
    vm.shot('system-picker-scrolled')
    vm.key('esc')
    time.sleep(1)

    # The drive picker, with the second disk.
    s.click_hop(150, LINE_TWO_Y)
    time.sleep(1.5)
    vm.shot('drive-picker')
    s.click_hop(250, DRIVE_ROW_Y + DRIVE_ROW_H)
    time.sleep(8)
    vm.shot('choose-second-drive')
    s.click_hop(150, LINE_TWO_Y)
    time.sleep(1.5)
    vm.shot('drive-picker-on-second')
    s.click_hop(250, DRIVE_ROW_Y)
    time.sleep(8)
    vm.shot('back-on-c')

    # Install asks once more.
    s.press('Install', limit=30)
    time.sleep(3)
    vm.shot('install-pressed')
    if 'Continue' in s.names():
        s.press('Continue')
        time.sleep(2)
        vm.shot('confirm')
    s.press('Back')
    time.sleep(2)

    # Replacing Windows is the row after the drives, for a system that offers it. Nothing starts until the word's typed.
    s.click_hop(236, LINE_ONE_Y)
    time.sleep(1.5)
    s.click_hop(236, SYSTEM_ROW_Y + DRIVE_ROW_H)
    time.sleep(3)
    vm.shot('choose-ubuntu')
    s.click_hop(150, LINE_TWO_Y)
    time.sleep(1.5)
    vm.shot('drive-picker-replace-row')
    drives = vm.ps(r'(Get-Partition | Where-Object DriveLetter).Count').strip()
    s.click_hop(250, DRIVE_ROW_Y + DRIVE_ROW_H * int(drives))
    time.sleep(15)
    vm.shot('replace-warning-1')
    for screen in range(2, 4):
        if 'Continue' not in s.names():
            break
        s.press('Continue')
        time.sleep(2)
        vm.shot(f'replace-warning-{screen}')
    vm.shot('erase-empty')
    vm.type('ERAS')
    time.sleep(1)
    vm.shot('erase-wrong')
    print(s.controls(), flush=True)
    vm.type('E')
    time.sleep(1)
    vm.shot('erase-typed')
    print(s.controls(), flush=True)
    s.press('Cancel')
    time.sleep(2)
    vm.shot('after-cancel')
    s.hop_log()


MOVE_BITMAP_TO_END = r'''
[void][Reflection.Assembly]::LoadFrom('C:\Users\hop\Downloads\hop.exe')
$before = (Get-PartitionSupportedSize -DriveLetter C).SizeMin
$moved = [Hop.NtfsMove]::MoveToEnd('C', '$Mft::$BITMAP', 0.96)
$after = (Get-PartitionSupportedSize -DriveLetter C).SizeMin
"moved $moved clusters; can shrink to {0:N1} GB, then {1:N1} GB" -f ($before/1GB), ($after/1GB)
'''

CHECK_DISK = r'''
"disk check: " + (Repair-Volume -DriveLetter C -Scan)
"can shrink to {0:N1} GB of {1:N1} GB" -f ((Get-PartitionSupportedSize -DriveLetter C).SizeMin/1GB), ((Get-Partition -DriveLetter C).Size/1GB)
'''


def make_room(vm, s):
    """From a stuck C:, through the restart, until hop has moved the files and shows what's next."""
    s.open_as_a_person('stuck-elevation-prompt')
    s.settle()
    vm.shot('stuck-choose')
    print(s.names(), flush=True)
    s.press('Make room', limit=60)
    time.sleep(4)
    vm.shot('stuck-make-room')
    before = vm.agent_boot.get('user')
    s.press('Make room and restart', limit=30)
    for second in range(0, 24, 2):
        vm.shot(f'stuck-restarting-{second:02}s')
        time.sleep(2)
    vm.wait_agent('user', limit=600, not_boot=before)
    vm.shot('stuck-signed-in-again')
    s.facts('just after signing in')
    # Hop should come back by itself, with nothing asked. Nothing here answers a prompt, so one would show.
    for second in range(0, 180, 10):
        vm.shot(f'stuck-after-restart-{second:03}s')
        ui = s.ui()
        print(f'{second}s: hop window: {ui.get("found")}', flush=True)
        if ui.get('found'):
            print(vm.ps(FROM_WHERE, timeout=60), flush=True)
            break
        time.sleep(10)
    else:
        raise TimeoutError('hop did not come back by itself')
    vm.shot('stuck-hop-back')
    for minute in range(40):
        names = s.names()
        print(f'{minute}: {names}', flush=True)
        vm.shot(f'stuck-moving-{minute:02}')
        if minute == 0:
            print(vm.ps('powercfg /requests', timeout=60), flush=True)
        if any(n in ('Install', 'Close', 'Make room') or n.startswith('Use ') for n in names):
            break
        time.sleep(30)
    time.sleep(2)
    vm.shot('stuck-space-made')
    s.facts('after moving files')
    s.hop_log()


def scenario_scales(bench):
    """The screens that hold most text, at 100% and 125%, with the setting a person would use."""
    vm, s = bench.fresh()
    s.desktop()
    s.get_hop()
    for percent, dpi in ((100, 96), (125, 120)):
        vm.ps(f"""
Set-ItemProperty 'HKCU:\\Control Panel\\Desktop' -Name LogPixels -Value {dpi} -Type DWord
Set-ItemProperty 'HKCU:\\Control Panel\\Desktop' -Name Win8DpiScaling -Value 1 -Type DWord
""", timeout=30)
        restart_and_wait(vm)
        time.sleep(15)
        s.open_as_a_person(f'scale{percent}-elevation')
        s.settle()
        vm.shot(f'scale{percent}-choose')
        ui = s.ui()
        print(f'{percent}%: window {ui.get("left")},{ui.get("top")} to {ui.get("right")},{ui.get("bottom")}', flush=True)
        s.press('Install', limit=30)
        time.sleep(3)
        vm.shot(f'scale{percent}-install-pressed')
        if 'Continue' in s.names():
            s.press('Continue')
            time.sleep(3)
            vm.shot(f'scale{percent}-confirm')
        s.press('Back', limit=30)
        time.sleep(2)
        ui = s.ui()
        vm.click(ui['right'] - int(24 * dpi / 96), ui['top'] + int(22 * dpi / 96))
        time.sleep(5)


def scenario_stuck(bench):
    """Make room, for real, then closing hop. The one that had only ever been mocked."""
    vm, s = bench.fresh()
    s.desktop()
    s.facts('as installed')
    make_space_stuck(vm)
    s.facts('after moving the paging file to the end')
    s.get_hop()
    make_room(vm, s)
    # Closing hop is what puts everything back, when no install has.
    ui = s.ui()
    vm.click(ui['right'] - 24, ui['top'] + 22)
    time.sleep(15)
    vm.shot('stuck-closed')
    s.facts('after closing hop')
    restart_and_wait(vm)
    vm.shot('stuck-restarted-again')
    s.facts('after one more restart: are hibernation, the paging file and the journal back?')
    s.hop_log()


def scenario_roomkept(bench):
    """Make room, then closing hop and restarting before installing, as people do. Until 0.3.3 that put the
    paging file back, which could take the space again. Now the space is set aside first, so it has to still be
    after C:, with the paging file, hibernation and the journal back on, and hop has to say so."""
    vm, s = bench.fresh()
    s.desktop()
    s.facts('as installed')
    make_space_stuck(vm)
    s.facts('after moving the paging file to the end')
    s.get_hop()
    make_room(vm, s)
    s.facts('Make room done: is the space set aside after C:, and the settings back?')
    ui = s.ui()
    vm.click(ui['right'] - 24, ui['top'] + 22)
    time.sleep(15)
    vm.shot('kept-closed')
    restart_and_wait(vm)
    s.facts('closed hop and restarted: is the space still there, with the paging file back?')
    s.open_as_a_person('kept-elevation-prompt')
    s.settle()
    vm.shot('kept-choose')
    print(s.names(), flush=True)
    s.hop_log()


def scenario_stuckmft(bench):
    """$Mft::$BITMAP near the end of a real C:, with plenty free. defrag doesn't move it, so hop has to."""
    vm, s = bench.fresh()
    s.desktop()
    s.get_hop()
    print(vm.ps(MOVE_BITMAP_TO_END, timeout=300), flush=True)
    s.facts('after moving the bitmap to the end')
    make_room(vm, s)
    print(vm.ps(CHECK_DISK, timeout=600), flush=True)
    s.hop_log()


def scenario_protect(bench):
    """hop's folder as an earlier build left it, with files an ordinary user planted, then hop opened. The agent
    is elevated, so what it makes is the administrators', which hop rightly trusts. The planted files go to the
    Users group, which is the owner an ordinary user's files can't be told apart from here."""
    vm, s = bench.fresh()
    s.desktop()
    vm.wait_agent('system', limit=300)
    print(vm.ps(r"""
New-Item -ItemType Directory -Force C:\ProgramData\hop\logs | Out-Null
Set-Content C:\ProgramData\hop\logs\earlier.log 'from an earlier build'
Set-Content C:\ProgramData\hop\linux-disks.json '["{earlier}"]'
""", who='system'), flush=True)
    print(vm.ps(r"""
$key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
"PagingFiles before: " + ((Get-ItemProperty $key).PagingFiles -join ' | ')
Set-Content C:\ProgramData\hop\make-room.json '{"Phase":"ready","Saved":"2030-01-01T00:00:00","Hibernation":false,"PagingOff":true,"Paging":["C:\\planted.sys 1 1"],"Drive":"C:"}'
Set-Content C:\ProgramData\hop\state.json.tmp 'planted'
New-Item -ItemType Directory C:\ProgramData\LinuxHop | Out-Null
Set-Content C:\ProgramData\LinuxHop\state.json '{"Distro":"planted","Partitions":[]}'
foreach ($planted in 'C:\ProgramData\hop\make-room.json', 'C:\ProgramData\hop\state.json.tmp', 'C:\ProgramData\LinuxHop') { icacls $planted /setowner '*S-1-5-32-545' /T | Out-Null }
Get-ChildItem C:\ProgramData\hop -Force | ForEach-Object { "$($_.Name) owner $((Get-Acl $_.FullName).Owner)" }
"LinuxHop owner " + (Get-Acl C:\ProgramData\LinuxHop).Owner
"""), flush=True)
    s.get_hop()
    s.open_as_a_person('protect-elevation-prompt')
    s.settle()
    vm.shot('protect-opened')
    print(s.names(), flush=True)
    print(vm.ps(r"""
$key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
"PagingFiles after: " + ((Get-ItemProperty $key).PagingFiles -join ' | ')
icacls C:\ProgramData\hop
"owner " + (Get-Acl C:\ProgramData\hop).Owner
Get-ChildItem C:\ProgramData -Force -Filter 'hop*' | ForEach-Object { $_.FullName }
Get-ChildItem C:\ProgramData -Force -Filter 'LinuxHop*' | ForEach-Object { $_.FullName }
Get-ChildItem C:\ProgramData\hop -Recurse -Force | ForEach-Object { "$($_.FullName) owner $((Get-Acl $_.FullName).Owner)" }
"""), flush=True)
    s.hop_log()


def scenario_abandon(bench):
    """Make room, hop killed once it's back, and nobody opens it again. The settings still have to come back."""
    vm, s = bench.fresh()
    s.desktop()
    make_space_stuck(vm)
    s.facts('stuck')
    s.get_hop()
    make_room(vm, s)
    print(vm.ps('Stop-Process -Name hop -Force; Start-Sleep 2; Get-Process hop -ErrorAction SilentlyContinue | Measure-Object | Select-Object Count', timeout=30), flush=True)
    s.facts('hop killed, with the settings still off')
    restart_and_wait(vm)
    vm.shot('abandon-restarted')
    s.facts('restarted: hop opens again from the task if the first task is still there')
    time.sleep(20)
    vm.ps('Stop-Process -Name hop -Force -ErrorAction SilentlyContinue', timeout=30)
    # The task starts 20 minutes after Windows does.
    for minute in range(0, 26, 3):
        time.sleep(180)
        vm.shot(f'abandon-{minute:02}m')
        s.facts(f'{minute + 3} minutes on')
    restart_and_wait(vm)
    s.facts('one more restart: all back, and nothing left of hop?')
    s.hop_log()


def scenario_abandonfast(bench):
    """The same, with the safety-net task started by hand instead of waiting for its 20 minutes."""
    vm, s = bench.fresh()
    s.desktop()
    make_space_stuck(vm)
    s.get_hop()
    make_room(vm, s)
    vm.ps('Stop-Process -Name hop -Force', timeout=30)
    restart_and_wait(vm)
    s.facts('restarted, hop killed, settings still off')
    print(vm.ps(r"""
Get-ScheduledTask 'hop restore settings' | Format-List TaskName, State
$t = Get-ScheduledTask 'hop restore settings'
"delay $($t.Triggers[0].Delay), every $($t.Triggers[0].Repetition.Interval)"
Start-ScheduledTask 'hop restore settings'
Start-Sleep 45
Get-ScheduledTaskInfo -TaskName 'hop restore settings' -ErrorAction SilentlyContinue | Format-List LastRunTime, LastTaskResult
""", timeout=120), flush=True)
    vm.shot('abandonfast-after-task')
    s.facts('after the task ran')
    time.sleep(15)
    restart_and_wait(vm)
    s.facts('one more restart: all back, and nothing left of hop?')
    s.hop_log()


def install(vm, s, tag='install', row=1):
    """Install, from hop's first screen until it says it's ready."""
    s.click_hop(236, LINE_ONE_Y)
    time.sleep(1.5)
    vm.shot(f'{tag}-system-picker')
    if row < 8:
        s.click_hop(236, SYSTEM_ROW_Y + row * DRIVE_ROW_H)
    else:
        # The list scrolls after the eighth, so this one's reached the way a keyboard would.
        for _ in range(row):
            vm.key('down')
            time.sleep(0.4)
        vm.shot(f'{tag}-system-picked')
        vm.key('ret')
    time.sleep(3)
    vm.shot(f'{tag}-choose')
    s.press('Install', limit=30)
    time.sleep(4)
    vm.shot(f'{tag}-asked')
    if 'Continue' in s.names():
        s.press('Continue')
        time.sleep(3)
        vm.shot(f'{tag}-confirm')
    s.press('Start', limit=30)
    for minute in range(60):
        time.sleep(30)
        vm.shot(f'{tag}-progress-{minute:02}')
        names = s.names()
        print(f'{minute}: {names}', flush=True)
        if 'Restart now' in names or 'Try again' in names or 'Clean up' in names:
            break
    time.sleep(2)
    vm.shot(f'{tag}-ended')
    s.facts(f'{tag} ended')
    print(vm.ps('bcdedit /enum firmware; mountvol S: /s; Get-ChildItem S:\\EFI -Recurse -Depth 1 | Select-Object FullName; mountvol S: /d', timeout=60), flush=True)
    s.hop_log()


LIVE_REPORT = 'wget -qO- 10.0.2.2:8765/file/live-report.sh | sudo sh\n'


def restart_into_linux(vm, s):
    """Restart now, and what the firmware does next. The screen is how to tell."""
    before = vm.agent_boot.get('user')
    # Its sign-in window comes up over everything when it likes, and takes the click.
    vm.ps('Stop-Process -Name OneDrive* -Force -ErrorAction SilentlyContinue; Start-Sleep 2', timeout=30)
    s.press('Restart now', limit=30)
    for second in range(0, 420, 15):
        time.sleep(15)
        vm.shot(f'linux-{second:03}s')
    return before


def scenario_install(bench):
    """A real Ubuntu, downloaded, shrunk, copied and started, with Windows' recovery partition ending the disk."""
    vm, s = bench.fresh()
    s.desktop()
    s.facts('as installed')
    s.get_hop()
    s.open_as_a_person('install-elevation-prompt')
    s.settle()
    install(vm, s)
    before = restart_into_linux(vm, s)
    vm.key('ctrl', 'alt', 't')
    time.sleep(10)
    vm.shot('linux-terminal')
    vm.type(LIVE_REPORT)
    time.sleep(10)
    vm.shot('linux-report')
    time.sleep(5)
    vm.type('sudo systemctl reboot -i\n')
    undo_after_linux(vm, s, before)


HOP_FIRMWARE = rf"[void][Reflection.Assembly]::LoadFrom('{HOP}')" + "\n"

STARTUP_ORDER = HOP_FIRMWARE + r'''
$state = Get-Content C:\ProgramData\hop\state.json -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
"BootCurrent {0:X4}, BootNext {1}, hop's entry {2:X4}, InstallerFirst {3}" -f [Hop.Firmware]::BootCurrent(), [Hop.Firmware]::BootNext(), [int]$state.BootNumber, $state.InstallerFirst
"BootOrder: " + (([Hop.Firmware]::BootOrderNumbers() | ForEach-Object { '{0:X4}' -f $_ }) -join ' ')
"BootNext sticks: " + [Hop.Firmware]::BootNextSticks() + ", and BootNext afterwards: " + [Hop.Firmware]::BootNext()
'''


def scenario_omarchy(bench):
    """Omarchy on a real Windows, from its real download, with Secure Boot off as it needs."""
    bench.secure_boot = False
    vm, s = bench.fresh()
    s.desktop()
    s.get_hop()
    s.open_as_a_person('omarchy-elevation-prompt')
    s.settle()
    install(vm, s, 'omarchy', row=9)
    print(vm.ps(r'''
"state.json there: " + (Test-Path C:\ProgramData\hop\state.json)
Get-Content (Get-ChildItem C:\ProgramData\hop\logs\*.log | Sort-Object LastWriteTime | Select-Object -Last 1).FullName -Tail 40
''', timeout=60), flush=True)


def scenario_cancel(bench):
    """What put "ready" on a real PC with nothing installed: Cancel during Step 1, and a stray second click on Start."""
    vm, s = bench.fresh()
    s.desktop()
    s.get_hop()
    s.open_as_a_person()
    s.settle()
    s.press('Install', limit=30)
    time.sleep(4)
    if 'Continue' in s.names():
        s.press('Continue')
        time.sleep(3)
    ui = s.ui()
    start = next(c for c in s.controls() if c['name'] == 'Start')
    x, y = start['x'] + start['w'] // 2, start['y'] + start['h'] // 2
    # A double click on Start. The second has to do nothing.
    vm.click(x, y)
    time.sleep(0.3)
    vm.click(x, y)
    time.sleep(1)
    vm.shot('cancel-after-double-click')
    print('after a double click:', s.names(), flush=True)
    time.sleep(3)
    print('a few seconds on:', s.names(), flush=True)
    vm.shot('cancel-button-there')
    # A real Cancel, during the first steps.
    s.press('Cancel', limit=20)
    for second in range(0, 120, 5):
        time.sleep(5)
        names = s.names()
        print(f'{second}s: {names}', flush=True)
        if 'Install' in names or 'Restart now' in names:
            break
    vm.shot('cancel-ended')
    assert 'Restart now' not in s.names(), 'hop said ready after a Cancel'
    s.facts('after Cancel: no state.json, and nothing on the disk changed')
    s.hop_log()


def scenario_biosbutton(bench):
    """A system that needs Secure Boot off, with it on: the button, its steps, and the restart into the firmware."""
    vm, s = bench.fresh()
    s.desktop()
    s.get_hop()
    s.open_as_a_person()
    s.settle()
    s.click_hop(236, LINE_ONE_Y)
    time.sleep(1.5)
    # The fourth row: Pop!_OS.
    s.click_hop(236, SYSTEM_ROW_Y + 3 * DRIVE_ROW_H)
    time.sleep(3)
    vm.shot('bios-choose')
    print(s.names(), flush=True)
    s.press('Turn off Secure Boot', limit=30)
    time.sleep(3)
    vm.shot('bios-steps')
    print(s.names(), flush=True)
    s.press('Restart to BIOS', limit=30)
    for second in range(0, 90, 15):
        time.sleep(15)
        vm.shot(f'bios-after-{second:02}s')


def scenario_firstorder(bench):
    """A firmware that won't follow the one-time start: Try another way, the installer, and the order put back.
    Real firmware can't be made to ignore it, so the screen is reached by leaving BootNext set in Windows."""
    vm, s = bench.fresh()
    s.desktop()
    s.get_hop()
    s.open_as_a_person()
    s.settle()
    install(vm, s)
    s.press('Later', limit=30)
    time.sleep(10)
    print(vm.ps(r'''
$path = 'C:\ProgramData\hop\state.json'
$state = Get-Content $path -Raw | ConvertFrom-Json
$state | Add-Member -NotePropertyName RestartedAt -NotePropertyValue (Get-Date).ToString('s') -Force
$state | ConvertTo-Json -Depth 8 | Set-Content $path
"restarted at " + $state.RestartedAt
''', timeout=60), flush=True)
    restart_and_wait(vm)
    print(vm.ps(HOP_FIRMWARE + r'''
$state = Get-Content C:\ProgramData\hop\state.json -Raw | ConvertFrom-Json
[Hop.Firmware]::SetBootNext([int]$state.BootNumber)
''', timeout=60), flush=True)
    print(vm.ps(STARTUP_ORDER, timeout=60), flush=True)
    windows = vm.ps(HOP_FIRMWARE + "'{0:X4}' -f [Hop.Firmware]::BootCurrent()", timeout=60).strip()
    s.open_as_a_person('first-elevation-prompt')
    s.settle()
    vm.shot('first-came-back')
    print(s.controls(), flush=True)
    before = vm.agent_boot.get('user')
    s.press('Try another way', limit=30)
    for second in range(0, 300, 15):
        time.sleep(15)
        vm.shot(f'first-linux-{second:03}s')
    vm.key('ctrl', 'alt', 't')
    time.sleep(5)
    vm.type(LIVE_REPORT)
    time.sleep(25)
    vm.shot('first-linux-report')
    # The order is what's being tested, so the way back is the one a person would take from the boot menu.
    vm.type(f'sudo efibootmgr -n {windows} && sudo systemctl reboot -i\n')
    undo_after_linux(vm, s, before)


def pick_systems(bench, release=None):
    """Whether a click in the open list always counts, from the moment hop says Install. A new Windows each time, because
    the first seconds after opening are when hop still has things coming back from Windows."""
    for run in range(4):
        vm, s = bench.fresh()
        s.desktop()
        s.get_hop()
        if release:
            print(vm.ps(f'[Net.ServicePointManager]::SecurityProtocol = "Tls12"; (New-Object Net.WebClient).DownloadFile("{release}", "{HOP}"); (Get-Item {HOP}).VersionInfo.FileVersion', timeout=120), flush=True)
        s.open_as_a_person(f'picks-{run}-elevation')
        # Every other time the list is open while Windows is still measuring C:, and stays open until it has answered.
        if run % 2 == 0:
            s.click_hop(236, LINE_ONE_Y)
            time.sleep(1)
            vm.shot(f'picks-{run}-early-open')
            print(f'run {run}, with the list open: {s.names()}', flush=True)
            time.sleep(45)
            vm.shot(f'picks-{run}-early-measured')
            s.click_hop(236, SYSTEM_ROW_Y + 2 * DRIVE_ROW_H)
            time.sleep(3)
            vm.shot(f'picks-{run}-early-LinuxMint')
            print(f'run {run}, then Linux Mint, see the screen: {s.names()}', flush=True)
        s.settle()
        for turn, (row, name) in enumerate(((1, 'Ubuntu'), (2, 'Linux Mint'), (4, 'Zorin OS'), (1, 'Ubuntu'))):
            s.click_hop(236, LINE_ONE_Y)
            time.sleep(1.5)
            vm.shot(f'picks-{run}-{turn}-open')
            s.click_hop(236, SYSTEM_ROW_Y + row * DRIVE_ROW_H)
            time.sleep(2)
            vm.shot(f'picks-{run}-{turn}-{name.replace(" ", "")}')
            print(f'run {run}, pick {turn}: {name}, see the screen', flush=True)
        s.hop_log()


def scenario_picks(bench):
    pick_systems(bench)


def scenario_picksold(bench):
    """The same with 0.3.8, to tell something new from something old."""
    pick_systems(bench, 'https://github.com/Arjun-Ingole/hop/releases/download/v0.3.8/hop.exe')


PLANT_LEFTOVERS = r"""
[void][Reflection.Assembly]::LoadFrom('C:\Users\hop\Downloads\hop.exe')
mountvol S: /s
foreach ($d in 'ubuntu', 'Dell') { New-Item -ItemType Directory -Force "S:\EFI\$d" | Out-Null }
fsutil file createnew S:\EFI\ubuntu\shimx64.efi 1000000 | Out-Null
fsutil file createnew S:\EFI\ubuntu\grubx64.efi 2500000 | Out-Null
Set-Content S:\EFI\ubuntu\grub.cfg 'search.fs_uuid 7300343e-8b03-4bfa-9c44-2f995f339bf6 root'
fsutil file createnew S:\EFI\Dell\diags.efi 20000 | Out-Null
fsutil file createnew S:\vmlinuz-linux 15000000 | Out-Null
# All but 1 MB of what's left, as a fallback initramfs does.
$free = ([IO.DriveInfo]'S:\').AvailableFreeSpace
fsutil file createnew S:\initramfs-linux-fallback.img ([int64]$free - 1MB) | Out-Null
"free on the EFI partition: {0:N1} MB" -f (([IO.DriveInfo]'S:\').AvailableFreeSpace / 1MB)
mountvol S: /d
$esp = Get-Partition | Where-Object IsSystem | Select-Object -First 1
$a = [Hop.Firmware]::CreateBootEntry('ubuntu', $esp.PartitionNumber, [int64]($esp.Offset / 512), [int64]($esp.Size / 512), $esp.Guid, '\EFI\ubuntu\shimx64.efi')
$b = [Hop.Firmware]::CreateBootEntry('Limine', 7, 1000000, 1000000, '{99999999-9999-4999-8999-999999999999}', '\EFI\limine\limine_x64.efi')
"planted Boot{0:X4} and Boot{1:X4}" -f $a, $b
"""

ESP_FACTS = r"""
$esp = Get-Partition | Where-Object { $_.PartitionNumber -eq 1 -and $_.DiskNumber -eq (Get-Partition -DriveLetter C).DiskNumber }
"partition 1: type $($esp.GptType), $([int]($esp.Size/1MB)) MB, guid $($esp.Guid), offset $($esp.Offset), IsSystem $($esp.IsSystem), letter [$($esp.DriveLetter)]"
mountvol S: /s
if (Test-Path S:\EFI) {
    Get-ChildItem S:\ -Force | ForEach-Object { "  \$($_.Name)  $($_.Length)" }
    Get-ChildItem S:\EFI -Force | ForEach-Object { "  \EFI\$($_.Name)" }
    "  Windows' loader is there: $(Test-Path S:\EFI\Microsoft\Boot\bootmgfw.efi)"
    "  free: {0:N1} MB" -f (([IO.DriveInfo]'S:\').AvailableFreeSpace / 1MB)
} else { "  can't be opened" }
mountvol S: /d
"entries: " + ((bcdedit /enum firmware | Select-String 'description') -join ' ; ')
"""


def press_starting(s, text, limit=300):
    """A button or link by how it begins, for those with a size in them."""
    end = time.time() + limit
    while time.time() < end:
        name = next((n for n in s.names() if n.startswith(text)), None)
        if name:
            print(f'pressing: {name}', flush=True)
            s.press(name)
            return
        time.sleep(3)
    s.vm.shot('no-' + text.replace(' ', '-'))
    raise TimeoutError(f'nothing begins with {text}. There are: {s.names()}')


def scenario_leftovers(bench):
    """An EFI partition other systems filled (issue #41), then one marked as the wrong kind (issue #36)."""
    vm, s = bench.fresh()
    s.desktop()
    s.get_hop()
    print(vm.ps(PLANT_LEFTOVERS, timeout=120), flush=True)
    print('===== planted\n' + vm.ps(ESP_FACTS, timeout=60), flush=True)
    s.open_as_a_person('leftovers-elevation-prompt')
    s.settle()
    vm.shot('leftovers-choose')
    print(s.names(), flush=True)

    # An install has to stop here, before its download, and offer the way out.
    s.press('Install', limit=60)
    time.sleep(4)
    if 'Continue' in s.names():
        s.press('Continue')
        time.sleep(3)
    began = time.time()
    s.press('Start', limit=30)
    s.wait_button('Try again', limit=180)
    print(f'stopped after {time.time() - began:.0f} s', flush=True)
    vm.shot('leftovers-too-full')
    print(s.names(), flush=True)
    s.press('Clear old startup files', limit=10)
    time.sleep(2)
    vm.shot('leftovers-list')
    print(s.names(), flush=True)
    s.press('Clear')
    s.wait_button('Install', limit=300)
    time.sleep(3)
    vm.shot('leftovers-cleared')
    names = s.names()
    print(names, flush=True)
    facts = vm.ps(ESP_FACTS, timeout=60)
    print('===== after Clear\n' + facts, flush=True)
    assert 'vmlinuz' not in facts and 'initramfs' not in facts and r'\EFI\ubuntu' not in facts, 'old startup files are still there'
    assert r'\EFI\Dell' in facts and "loader is there: True" in facts, "something that isn't Linux's went too"
    assert 'Limine' not in facts and 'ubuntu' not in facts, 'an old entry is still in the startup menu'
    assert not any(n.startswith('Clear old') for n in names), 'hop still offers to clear them'

    # What a partition tool's bios-grub flag does. Windows has to start with it, and then hop has to put it right.
    print(vm.ps(r"""
Stop-Process -Name hop -Force -ErrorAction SilentlyContinue
$esp = Get-Partition | Where-Object IsSystem | Select-Object -First 1
Set-Partition -DiskNumber $esp.DiskNumber -PartitionNumber $esp.PartitionNumber -GptType '{21686148-6449-6e6f-744e-656564454649}'
"marked as BIOS boot"
"""), flush=True)
    restart_and_wait(vm)
    print('===== marked wrong, and restarted\n' + vm.ps(ESP_FACTS, timeout=60), flush=True)
    s.open_as_a_person('mistyped-elevation-prompt')
    s.wait_button('Repair', limit=300)
    vm.shot('mistyped-screen')
    print(s.names(), flush=True)
    s.press('Repair')
    for _ in range(40):
        time.sleep(3)
        names = s.names()
        if 'Install' in names or 'Back' in names:
            break
    vm.shot('mistyped-repaired')
    print(names, flush=True)
    facts = vm.ps(ESP_FACTS, timeout=60)
    print('===== after Repair\n' + facts, flush=True)
    assert 'c12a7328' in facts.lower(), 'the partition is still marked wrong'
    s.hop_log()
    vm.ps('Stop-Process -Name hop -Force -ErrorAction SilentlyContinue')
    restart_and_wait(vm)
    facts = vm.ps(ESP_FACTS, timeout=60)
    print('===== after Repair and a restart\n' + facts, flush=True)
    assert 'loader is there: True' in facts, 'Windows still can\'t open it'
    s.open_as_a_person('repaired-elevation-prompt')
    s.settle()
    vm.shot('repaired-choose')
    print(s.names(), flush=True)
    s.hop_log()


STAYS, GONE = 'aaaaaaaa-1111-4222-8333-444444444444', 'bbbbbbbb-1111-4222-8333-444444444444'

RAW_WRITE = r"""
Add-Type @'
using System; using System.IO; using System.Runtime.InteropServices; using Microsoft.Win32.SafeHandles;
public static class Raw {
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern SafeFileHandle CreateFile(string n, uint a, uint s, IntPtr p, uint d, uint f, IntPtr t);
  public static void Write(int disk, long offset, byte[] data) {
    using (var h = CreateFile(@"\\.\PhysicalDrive" + disk, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
      if (h.IsInvalid) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
      using (var f = new FileStream(h, FileAccess.ReadWrite, 4096, false)) { f.Position = offset; f.Write(data, 0, data.Length); f.Flush(); }
    }
  }
}
'@
function Set-Head($partition, [string]$name) {
    $head = (New-Object Net.WebClient).DownloadData("http://10.0.2.2:@PORT@/file/$name")
    [Raw]::Write($partition.DiskNumber, [int64]$partition.Offset, $head)
    "wrote $name to disk $($partition.DiskNumber) partition $($partition.PartitionNumber)"
}
$linux = '{0fc63daf-8483-4772-8e79-3d69d8477de4}'
"""

KEPT_FACTS = r"""
mountvol S: /s
foreach ($f in 'EFI\ubuntu\shimx64.efi', 'EFI\ubuntu\grub.cfg', 'EFI\fedora\shimx64.efi', 'EFI\fedora\grub.cfg', 'EFI\arch\grubx64.efi', 'vmlinuz-linux', 'EFI\Microsoft\Boot\bootmgfw.efi') {
    "file $f = " + $(if (Test-Path "S:\$f") { (Get-FileHash "S:\$f").Hash.Substring(0, 16) } else { 'GONE' })
}
mountvol S: /d
[void][Reflection.Assembly]::LoadFrom('C:\Users\hop\Downloads\hop.exe')
foreach ($e in [Hop.Firmware]::ListEntries()) { "entry $($e.Description) | $($e.Path)" }
Get-Partition | Where-Object DiskNumber -ne (Get-Partition -DriveLetter C).DiskNumber | ForEach-Object { "other disk: partition $($_.PartitionNumber) $($_.GptType) $([int]($_.Size/1MB)) MB" }
"""


def linux_heads():
    """The first 128 KB of real file systems, made by the tools a Linux installer uses."""
    folder = os.path.join(hopvm.WORK, 'files')
    image = os.path.join(hopvm.RUN, 'linux.img')
    os.makedirs(hopvm.RUN, exist_ok=True)
    for name, command in (('stays', ['mkfs.ext4', '-q', '-F', '-U', STAYS, image]), ('gone', ['mkfs.ext4', '-q', '-F', '-U', GONE, image]),
                          ('luks', ['cryptsetup', 'luksFormat', '-q', '--pbkdf', 'pbkdf2', '--key-file', '/etc/hostname', image])):
        with open(image, 'wb') as f:
            f.truncate(256 * 1024 * 1024)
        hopvm.run(*command)
        with open(image, 'rb') as f, open(os.path.join(folder, name + '.bin'), 'wb') as out:
            out.write(f.read(128 * 1024))


def scenario_leftoverskept(bench):
    """Leftovers next to a Linux that's still there: only what's gone is cleared, and it comes back when its Linux does."""
    linux_heads()
    vm, s = bench.fresh(second_disk=True)
    s.desktop()
    s.get_hop()
    raw = RAW_WRITE.replace('@PORT@', str(hopvm.PORT))

    def reopen(name):
        vm.ps('Stop-Process -Name hop -Force -ErrorAction SilentlyContinue')
        time.sleep(3)
        s.open_as_a_person(name + '-elevation-prompt')
        s.settle()
        vm.shot(name)
        names = s.names()
        print(f'{name}: {names}', flush=True)
        return names

    def facts(why):
        text = vm.ps(KEPT_FACTS, timeout=90)
        print(f'===== {why}\n{text}', flush=True)
        return {l.strip() for l in text.splitlines() if l.startswith(('file ', 'entry '))}

    print(vm.ps(raw + r"""
$disk = Get-Disk | Where-Object PartitionStyle -eq 'RAW' | Select-Object -First 1
Initialize-Disk -Number $disk.Number -PartitionStyle GPT
Set-Head (New-Partition -DiskNumber $disk.Number -Size 10GB -GptType $linux) 'stays.bin'
mountvol S: /s
$n = 0
foreach ($f in 'EFI\ubuntu\shimx64.efi', 'EFI\fedora\shimx64.efi', 'EFI\arch\grubx64.efi', 'vmlinuz-linux') {
    New-Item -ItemType Directory -Force (Split-Path "S:\$f") | Out-Null
    $n++; $b = New-Object byte[] 1500000; (New-Object Random $n).NextBytes($b); [IO.File]::WriteAllBytes("S:\$f", $b)
}
Set-Content S:\EFI\ubuntu\grub.cfg 'search.fs_uuid @GONE@ root'
Set-Content S:\EFI\fedora\grub.cfg 'search --no-floppy --root-dev-only --fs-uuid --set=dev @STAYS@'
mountvol S: /d
[void][Reflection.Assembly]::LoadFrom('C:\Users\hop\Downloads\hop.exe')
$esp = Get-Partition | Where-Object IsSystem | Select-Object -First 1
foreach ($e in @('ubuntu', '\EFI\ubuntu\shimx64.efi'), @('Fedora', '\EFI\fedora\shimx64.efi'), @('arch', '\EFI\arch\grubx64.efi')) {
    [void][Hop.Firmware]::CreateBootEntry($e[0], $esp.PartitionNumber, [int64]($esp.Offset / 512), [int64]($esp.Size / 512), $esp.Guid, $e[1])
}
"planted"
""".replace('@GONE@', GONE).replace('@STAYS@', STAYS), timeout=180), flush=True)
    before = facts('planted')
    ubuntu = {f for f in before if 'ubuntu' in f}
    assert len(ubuntu) == 3 and len(before - ubuntu) >= 8, 'not everything was planted'

    # One Linux is here, and its ID can be read. Ubuntu's isn't.
    assert any(n.startswith('Clear old startup files') for n in reopen('kept-choose')), 'hop offered nothing to clear'
    press_starting(s, 'Clear old startup files')
    time.sleep(2)
    vm.shot('kept-list')
    s.press('Clear')
    s.wait_button('Install', limit=300)
    time.sleep(2)
    vm.shot('kept-cleared')
    after = facts('after Clear')
    assert (before - ubuntu) <= after, f'something else changed: {before - ubuntu - after}'
    assert not any('ubuntu' in f and 'GONE' not in f for f in after), "Ubuntu's leftovers are still there"
    assert not any(n.startswith(('Clear old', 'Put startup')) for n in s.names()), 'hop still offers something'

    # Its drive is plugged in after all.
    print(vm.ps(raw + r"""
$disk = (Get-Partition | Where-Object GptType -eq $linux | Select-Object -First 1).DiskNumber
Set-Head (New-Partition -DiskNumber $disk -Size 10GB -GptType $linux) 'gone.bin'
""", timeout=90), flush=True)
    assert 'Put startup files back' in reopen('kept-returned'), 'hop did not offer to put them back'
    s.press('Put startup files back')
    time.sleep(2)
    vm.shot('kept-put-back')
    s.press('Put them back')
    s.wait_button('Install', limit=300)
    time.sleep(2)
    vm.shot('kept-back')
    restored = facts('after putting them back')
    assert before <= restored, f'not all of it came back the same: {before - restored}'
    assert not any(n.startswith(('Clear old', 'Put startup')) for n in s.names()), 'hop still offers something'

    # Ubuntu goes again, and the Linux that stays is now an encrypted one, which says nothing about whose files these are.
    print(vm.ps(raw + r"""
$parts = @(Get-Partition | Where-Object GptType -eq $linux | Sort-Object Offset)
Remove-Partition -DiskNumber $parts[1].DiskNumber -PartitionNumber $parts[1].PartitionNumber -Confirm:$false
Set-Partition -DiskNumber $parts[0].DiskNumber -PartitionNumber $parts[0].PartitionNumber -GptType '{ca7d7ccb-63ed-4c53-861c-1742536059cc}'
Set-Head (Get-Partition -DiskNumber $parts[0].DiskNumber | Where-Object Offset -eq $parts[0].Offset) 'luks.bin'
""", timeout=90), flush=True)
    assert not any(n.startswith('Clear old') for n in reopen('kept-encrypted')), 'hop offered to clear files with an encrypted Linux about'
    assert before <= facts('with an encrypted Linux'), 'something changed by only opening hop'
    s.hop_log()


def undo_after_linux(vm, s, before):
    """Back in Windows from the live system: hop's Undo, and whether it all went back."""
    for second in range(0, 240, 20):
        time.sleep(20)
        vm.shot(f'back-{second:03}s')
        if vm.agent_boot.get('user') != before:
            break
    vm.wait_agent('user', limit=600, not_boot=before)
    vm.shot('back-in-windows')
    s.facts('back in Windows')
    print(vm.ps('bcdedit /enum firmware', timeout=60), flush=True)
    s.open_as_a_person('undo-elevation-prompt')
    s.settle()
    vm.shot('undo-hop-opens')
    print(s.controls(), flush=True)
    print(vm.ps(STARTUP_ORDER, timeout=60), flush=True)
    s.press('Undo changes', limit=30)
    time.sleep(2)
    vm.shot('undo-options')
    print(s.controls(), flush=True)
    # The first row: "Linux isn't installed yet".
    s.click_hop(300, 240)
    time.sleep(1)
    vm.shot('undo-chosen')
    s.press('Remove', limit=30)
    for minute in range(20):
        time.sleep(30)
        vm.shot(f'undo-progress-{minute:02}')
        if 'Close' in s.names() or 'Try again' in s.names():
            break
    vm.shot('undo-ended')
    s.facts('after Undo')
    print(vm.ps('bcdedit /enum firmware; mountvol S: /s; Get-ChildItem S:\\EFI | Select-Object Name; mountvol S: /d', timeout=60), flush=True)
    s.hop_log()
    ui = s.ui()
    vm.click(ui['right'] - 24, ui['top'] + 22)
    restart_and_wait(vm)
    vm.shot('undo-windows-still-starts')
    s.facts('after Undo and a restart')


SHRINK_FACTS = r'''
"shrink.json: " + $(if (Test-Path C:\ProgramData\hop\shrink.json) { Get-Content C:\ProgramData\hop\shrink.json -Raw } else { 'none' })
"room-tried.json: " + $(if (Test-Path C:\ProgramData\hop\room-tried.json) { Get-Content C:\ProgramData\hop\room-tried.json -Raw } else { 'none' })
"firmware entries: " + ((bcdedit /enum firmware | Select-String 'description') -join ' ; ')
mountvol S: /s; "EFI hop-shrink: " + $(if (Test-Path S:\EFI\hop-shrink) { (Get-ChildItem S:\EFI\hop-shrink).Name -join ', ' } else { 'gone' }); mountvol S: /d
"kept files: " + $(if (Test-Path C:\probe\kept.txt) { $now = Get-ChildItem C:\probe\kept -File | Sort-Object Name | Get-FileHash | ForEach-Object { "$($_.Hash) $(Split-Path $_.Path -Leaf)" }; if ((Compare-Object (Get-Content C:\probe\kept.txt) $now).Count -eq 0) { "all $(@($now).Count) the same" } else { 'CHANGED' } } else { 'none' })
Get-WinEvent -FilterHashtable @{ LogName='Application'; ProviderName='Microsoft-Windows-Wininit' } -MaxEvents 3 -ErrorAction SilentlyContinue | ForEach-Object { "disk check at start, $($_.TimeCreated.ToString('s')): " + (($_.Message -split "`n" | Where-Object { $_ -match 'Windows has|problems|found|clean|correct|KB' }) -join ' | ') }
'''

VOLUME_HEALTH = r'''
"dirty: " + (fsutil dirty query C:)
"Win32_Volume DirtyBitSet: " + (Get-CimInstance Win32_Volume -Filter "DriveLetter='C:'").DirtyBitSet
"Repair-Volume -Scan: " + (Repair-Volume -DriveLetter C -Scan)
"--- chkdsk /scan"
chkdsk C: /scan 2>&1 | Where-Object { $_ -match '\S' } | Select-Object -Last 40
Get-WinEvent -LogName Application -MaxEvents 400 -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'Wininit|Chkdsk|Ntfs' } | Select-Object -First 6 | ForEach-Object { "event $($_.ProviderName) $($_.Id) $($_.TimeCreated.ToString('s')): " + (($_.Message -split "`n" | Where-Object { $_ -match '\S' } | Select-Object -Last 12) -join ' | ') }
Get-WinEvent -LogName System -MaxEvents 400 -ErrorAction SilentlyContinue | Where-Object { $_.ProviderName -match 'Ntfs' } | Select-Object -First 6 | ForEach-Object { "event $($_.ProviderName) $($_.Id) $($_.TimeCreated.ToString('s')): " + ($_.Message -replace '\s+', ' ') }
"can shrink: " + $(try { "{0:N1} GB of {1:N1}" -f ((Get-PartitionSupportedSize -DriveLetter C -ErrorAction Stop).SizeMin/1GB), ((Get-Partition -DriveLetter C).Size/1GB) } catch { $_.Exception.Message })
'''

KEEP_FILES = r'''
New-Item -ItemType Directory -Force C:\probe\kept | Out-Null
$r = New-Object Random 7
foreach ($i in 1..40) { $b = New-Object byte[] (8MB); $r.NextBytes($b); [IO.File]::WriteAllBytes("C:\probe\kept\file$i.bin", $b) }
Get-ChildItem C:\probe\kept -File | Sort-Object Name | Get-FileHash | ForEach-Object { "$($_.Hash) $(Split-Path $_.Path -Leaf)" } | Set-Content C:\probe\kept.txt
"kept {0} files" -f (Get-ChildItem C:\probe\kept -File).Count
'''


def scenario_shrinkoffline(bench):
    """The paging file stuck near the end of C:, on a PC with too little memory for Make room to turn it off, so Windows'
    own way falls short. hop's shrink tool then restarts the PC, shrinks C: from outside Windows with Secure Boot on, and
    restarts into Windows, which checks the drive. hop comes back with the space set aside, and nothing of the tool left."""
    vm, s = bench.fresh(memory_gb=4)
    s.desktop()
    print(vm.ps(KEEP_FILES, timeout=300), flush=True)
    make_space_stuck(vm)
    s.facts('after moving the paging file to the end')
    s.get_hop()
    print(vm.ps(f'(New-Object Net.WebClient).DownloadFile("http://10.0.2.2:{hopvm.PORT}/file/hop-shrink.zip", "C:\\Users\\hop\\Downloads\\hop-shrink.zip"); Get-Item C:\\Users\\hop\\Downloads\\hop-shrink.zip | Select-Object Length', timeout=120), flush=True)
    make_room(vm, s)
    print(vm.ps(SHRINK_FACTS, timeout=120), flush=True)
    vm.shot('offline-choose')
    print(s.names(), flush=True)
    s.press('Make room', limit=60)
    time.sleep(6)
    vm.shot('offline-steps')
    print(s.names(), flush=True)
    before = vm.agent_boot.get('user')
    s.press('Shrink and restart', limit=60)
    for second in range(0, 120, 4):
        vm.shot(f'offline-restarting-{second:03}s')
        time.sleep(4)
    vm.wait_agent('user', limit=1800, not_boot=before)
    vm.shot('offline-signed-in-again')
    for second in range(0, 300, 10):
        ui = s.ui()
        if ui.get('found') and any(n in ('Install', 'Close', 'Continue') for n in s.names()):
            break
        time.sleep(10)
    vm.shot('offline-hop-back')
    print(s.names(), flush=True)
    s.facts('after the shrink tool and the restart')
    print(vm.ps(SHRINK_FACTS, timeout=120), flush=True)
    print(vm.ps(VOLUME_HEALTH, timeout=900), flush=True)
    s.hop_log()
    # hop's way of having Windows fix the drive should its scan find something: what it does to C:, and at the next start.
    print(vm.ps('"OfflineScanAndFix: " + $(try { Repair-Volume -DriveLetter C -OfflineScanAndFix -ErrorAction Stop } catch { $_.Exception.Message })', timeout=300), flush=True)
    restart_and_wait(vm, limit=1800)
    vm.shot('offline-after-next-start')
    print(vm.ps(VOLUME_HEALTH, timeout=900), flush=True)
    s.facts('after the next start')


def scenario_startlinux(bench):
    """Issue #41: a Linux on the disk that the firmware has no entry for. Start Linux adds it back and starts it once.
    The stand-in for its boot loader is Windows' own, so what comes up can say which entry started it."""
    linux_heads()
    vm, s = bench.fresh()
    s.desktop()
    s.get_hop()
    print(vm.ps(RAW_WRITE.replace('@PORT@', str(hopvm.PORT)) + r"""
$c = Get-Partition -DriveLetter C
Resize-Partition -DiskNumber $c.DiskNumber -PartitionNumber $c.PartitionNumber -Size ($c.Size - 12GB)
Set-Head (New-Partition -DiskNumber $c.DiskNumber -Size 10GB -GptType $linux) 'stays.bin'
mountvol S: /s
New-Item -ItemType Directory -Force S:\EFI\cachyos | Out-Null
Copy-Item S:\EFI\Microsoft\Boot\bootmgfw.efi S:\EFI\cachyos\grubx64.efi
mountvol S: /d
"planted"
""", timeout=240), flush=True)
    order = r"""
"BootCurrent: {0:X4}" -f [Hop.Firmware]::BootCurrent()
"BootNext: " + [Hop.Firmware]::BootNext()
"BootOrder: " + (([Hop.Firmware]::BootOrderNumbers() | ForEach-Object { '{0:X4}' -f $_ }) -join ' ')
foreach ($e in [Hop.Firmware]::ListEntries()) { "entry {0:X4} | {1} | {2}" -f $e.Number, $e.Description, $e.Path }
"""

    def facts(why):
        text = vm.ps(HOP_FIRMWARE + order, timeout=90)
        print(f'===== {why}\n{text}', flush=True)
        return text

    def field(text, name):
        return re.search(rf'(?m)^{name}: ?(.*?)\s*$', text).group(1)

    before = facts('before')
    assert 'cachyos' not in before.lower(), 'there is an entry already'
    for turn, listed in (('lost', False), ('listed', True)):
        s.open_as_a_person(f'start-{turn}-elevation-prompt')
        s.settle()
        vm.shot(f'start-{turn}-choose')
        s.press('Start Linux', limit=60)
        s.wait_button('Restart now', limit=120)
        time.sleep(2)
        vm.shot(f'start-{turn}-screen')
        shown = ' '.join(s.names())
        print(shown, flush=True)
        assert 'CachyOS' in shown, 'it is not called CachyOS'
        assert ("doesn't list" in shown) != listed, 'it says the wrong thing about the startup menu'
        boot = vm.agent_boot.get('user')
        s.press('Restart now', limit=30)
        vm.wait_agent('user', limit=600, not_boot=boot)
        after = facts(f'after starting it, {turn}')
        entry = re.search(r'(?m)^entry (\w{4}) \| CachyOS \| (\S+)', after)
        assert entry and entry.group(2) == r'\EFI\cachyos\grubx64.efi', 'its entry is not there'
        assert after.count('| CachyOS |') == 1, 'it made more than one entry'
        assert field(after, 'BootCurrent') == entry.group(1), 'something else started'
        assert field(after, 'BootNext') == '', 'the one-time start is still set'
        assert field(after, 'BootOrder').split()[0] == field(before, 'BootOrder').split()[0], 'what starts first has changed'
    restart_and_wait(vm)
    assert field(facts('after one more restart'), 'BootCurrent') == field(before, 'BootCurrent'), 'Windows does not start by itself any more'
    s.hop_log()


def scenario_stuckinstall(bench):
    """Make room, then the install it was for. Installing is what should put the settings back."""
    vm, s = bench.fresh()
    s.desktop()
    s.facts('as installed')
    make_space_stuck(vm)
    s.facts('after moving the paging file to the end')
    s.get_hop()
    make_room(vm, s)
    install(vm, s, tag='room-install')
    restart_and_wait(vm)
    vm.shot('room-install-restarted')
    s.facts('installed after Make room, restarted: are they all back?')
