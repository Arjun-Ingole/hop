#!/usr/bin/env python3
"""Installs Kali next to a stand-in Windows with Debian's own installer, clicked through its screens, on a disk laid out as
hop leaves one. Then replays issue #41: a firmware that puts its own entry for HOPINSTALL first.

Uses the disk, the screen reading and the checks of tools/vm/calamares/calamaresvm.py.

    debianvm.py prepare --iso kali.iso      lay out and fill the disk, write the startup entries
    debianvm.py install                     start it, install, restart and wait
    debianvm.py check --stage installed     what changed on the disk, what the installed system logged
    debianvm.py loop                        start with a firmware-made entry for HOPINSTALL first, with and without its loader
"""
import argparse
import json
import os
import re
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, '..', 'calamares'))
import calamaresvm as cvm  # noqa: E402
from calamaresvm import OUT, STATE, VARS, WORK, attach, mount, note, print_vars, run  # noqa: E402

BUTTONS = (0.4, 0.7, 1.0, 1.0)


def words(screen, limit=1500):
    return ' | '.join(line for line in screen.text().splitlines() if len(line) > 2)[:limit]


def install(args):
    vm = cvm.Vm(args.memory)
    try:
        found = vm.wait_serial(r'BdsDxe: (loading|starting) Boot\w+ "[^"]*"', 120)
        note('Firmware: ' + (found.group(0) if found else 'no BdsDxe line on the serial port'))
        time.sleep(12)
        note('Menu: ' + words(vm.look('menu')))
        vm.key('ret')
        note('Pressed Enter on Graphical install')
        drive(vm)
        cvm.settle(vm, args.settle, 'installed')
    finally:
        cvm.stop(vm)
        print_vars('after-install')


def pick(vm, screen, phrase, **kw):
    choice = screen.find(phrase, **kw)
    if not choice:
        raise RuntimeError(f'No "{phrase}":\n{screen.text()}')
    vm.click_on(choice, phrase)
    note(f'Chose "{choice.line_text}"')


def drive(vm):
    done = set()
    deadline = time.time() + 5400
    last, changed, pressed = None, time.time(), 0

    def once(name):
        if name in done:
            return False
        done.add(name)
        return True

    while time.time() < deadline and vm.alive():
        screen = vm.look('installer', quiet=True)
        text = screen.text()
        key = re.sub(r'[^a-z]', '', text.lower())[:700]
        if key != last:
            note(f'Screen {os.path.basename(screen.path)}: ' + words(screen))
            changed, pressed = time.time(), 0
        elif time.time() - changed > 1200:
            raise RuntimeError('Nothing has changed for twenty minutes:\n' + text)
        last = key
        # Word for word: these are close to what it says when all is well.
        flat = ' '.join(text.lower().split())
        if any(p in flat for p in ('step failed', 'failed to', 'no installation media', 'cannot be mounted', 'unable to install', 'bad archive mirror',
                                   'no kernel modules', 'not detected', 'was not found', 'an error', 'drivers from removable media')):
            raise RuntimeError('The installer stopped:\n' + text)
        if ('installation complete' in flat or 'installation is complete' in flat) and once('finish'):
            mark = len(vm.text)
            go_on(vm, screen)
            found = vm.wait_serial(r'BdsDxe: (loading|starting) Boot\w+ "[^"]*"', 300, mark)
            note('Firmware after the install: ' + (found.group(0) if found else 'no BdsDxe line on the serial port'))
            return
        # Every question has this, bottom left. A page that's working has at most Cancel.
        if not screen.find('Screenshot', region=(0.0, 0.9, 0.2, 1.0)):
            time.sleep(12)
            continue
        if screen.has('Full name for the new user') and once('name'):
            vm.type(cvm.FULL_NAME)
        elif screen.has('Choose a password for the new user') and once('password'):
            vm.type(cvm.PASSWORD)
            second = screen.find('Re-enter password to verify')
            vm.click(second.left + 100, second.bottom + 24, 'the second password box')
            vm.type(cvm.PASSWORD)
        elif screen.has('Partitioning method') and once('method'):
            note('Partitioning method: ' + words(screen))
            if screen.has('use the largest continuous free space'):
                pick(vm, screen, 'use the largest continuous free space')
            else:
                # The chosen row is white on blue, which isn't always read. It's the one above "use entire disk".
                below = screen.find('Guided - use entire disk')
                vm.click(below.left + 40, below.y - 23, 'the row above "Guided - use entire disk"')
            vm.move(640, 790)
            screen = vm.look('method-chosen')
            note('Method chosen: ' + words(screen))
        elif 'method' in done and 'scheme' not in done and screen.has('Select disk to partition', 'all data on'):
            raise RuntimeError('It is about to use the whole disk:\n' + text)
        elif screen.has('All files in one partition') and once('scheme'):
            pick(vm, screen, 'All files in one partition')
        elif screen.has('Write the changes to disks') and once('write'):
            note('Asks before writing: ' + words(screen))
            pick(vm, screen, 'Yes', exact=True)
        elif screen.has('Finish partitioning and write changes to disk') and once('overview'):
            note('The plan: ' + words(screen))
            pick(vm, screen, 'Finish partitioning and write changes to disk')
        pressed += 1
        if pressed > 8:
            raise RuntimeError('The same screen after Continue:\n' + text)
        go_on(vm, vm.look('filled', quiet=True))
        time.sleep(6)
    raise RuntimeError('The installer did not finish in time.')


def go_on(vm, screen):
    # Always in the same place. The pointer goes elsewhere afterwards, so it doesn't cover what's read next.
    vm.click(1216, 771, 'Continue')
    vm.move(640, 790)


def check(args):
    with open(STATE) as f:
        state = json.load(f)
    failures = []
    note(f'--- the disk, {args.stage}\n' + run('sgdisk', '-p', cvm.DISK, capture=True))
    loop = attach(read_only=True)
    try:
        for name, digest in cvm.partition_hashes(loop, cvm.NUMBERS).items():
            same = digest == state['partitions'][name]
            note(f'{name}: {"byte for byte the same" if same else "CHANGED"}')
            if not same:
                failures.append(name)
        esp = cvm.esp_hashes(loop)
        for path, digest in sorted(state['esp'].items()):
            same = esp.get(path) == digest
            note(f'EFI partition {path}: {"unchanged" if same else "CHANGED or gone"}')
            if not same and not path.lower().startswith('efi/boot/'):
                failures.append(path)
        folder = mount(f'{loop}p1', os.path.join(WORK, 'chk-esp'), '-o', 'ro')
        for path in sorted(set(esp) - set(state['esp'])):
            note(f'EFI partition {path}: new, {os.path.getsize(os.path.join(folder, path))} bytes')
        run('umount', folder)
        lines = [line for line in run('blkid', check=False, capture=True).splitlines() if loop in line]
        note('blkid:\n' + '\n'.join(lines))
        # /boot is ext4 as well, so the root is the one with an /etc.
        for line in lines:
            if 'TYPE="ext4"' not in line:
                continue
            system = mount(line.split(':')[0], os.path.join(WORK, 'chk-root'), '-o', 'ro,noload')
            try:
                if os.path.isdir(os.path.join(system, 'etc')):
                    cvm.inspect_root(system, failures, args.stage, marker=False)
                    run('df', '-h', system)
                    note('Used by Kali: ' + run('df', '-h', '--output=used', system, capture=True).split()[-1])
                    os.system(f'cp {system}/var/log/installer/syslog {OUT}/installer-syslog.txt; chmod 644 {OUT}/installer-syslog.txt')
                    break
            finally:
                run('umount', system, check=False)
        else:
            failures.append('no root')
    finally:
        run('losetup', '-d', loop, check=False)
    note(f'RESULT {args.stage}: ' + ('pass' if not failures else 'FAIL ' + '; '.join(failures)))
    sys.exit(1 if failures else 0)


def firmware_entry():
    """What an Acer made by itself: the disk, by HOPINSTALL, with no file named, ahead of everything."""
    from virt.firmware.varstore import autodetect
    from virt.firmware.efi import devpath
    first, size, guid = cvm.gpt_entry(cvm.NUMBERS['HOPINSTALL'])
    path = cvm.load_option_path(cvm.NUMBERS['HOPINSTALL'], first, size, guid, 'x')[:42] + bytes([0x7F, 0xFF, 0x04, 0x00])
    store = autodetect.open_varstore(VARS)
    variables = store.get_varlist()
    order = variables['BootOrder'].data if 'BootOrder' in variables else b''
    variables.set_boot_entry(0x0050, 'HDD0: made by the firmware', devpath.DevicePath(path))
    variables['BootOrder'].data = b'\x50\x00' + order.replace(b'\x50\x00', b'')
    store.write_varstore(VARS, variables)


def loop(args):
    failures = []
    for hidden in (True, False):
        if not hidden:
            device = attach()
            folder = mount(f'{device}p{cvm.NUMBERS["HOPINSTALL"]}', os.path.join(WORK, 'inst'))
            boot = os.path.join(folder, 'EFI/BOOT')
            note('HOPINSTALL \\EFI\\BOOT: ' + ', '.join(sorted(os.listdir(boot))))
            os.rename(os.path.join(boot, 'HOPX64.EFI'), os.path.join(boot, 'BOOTX64.EFI'))
            run('umount', folder)
            run('losetup', '-d', device)
        firmware_entry()
        vm = cvm.Vm(args.memory)
        vm.shots = 700 if hidden else 800
        what = 'loader hidden, as hop leaves it' if hidden else 'loader as in 0.3.8'
        try:
            time.sleep(100)
            lines = re.findall(r'BdsDxe: [^\r\n]*', vm.text)
            note(f'{what}: ' + ' | '.join(lines[:6]))
            screen = vm.look('loop')
            note(f'{what}: ' + words(screen, 500))
            # The firmware's own word: its menu is too small to read well.
            installer = 'starting Boot0050' in vm.text
            note(f'{what}: started {"THE INSTALLER AGAIN" if installer else "something else"}')
            if installer == hidden:
                failures.append(what)
        finally:
            cvm.stop(vm)
    note('RESULT loop: ' + ('pass' if not failures else 'FAIL ' + '; '.join(failures)))
    sys.exit(1 if failures else 0)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('prepare')
    p.add_argument('--iso', required=True)
    p.add_argument('--esp-mb', type=int, default=100)
    p.set_defaults(shrink=False, distro='kali')
    p = sub.add_parser('install')
    p.add_argument('--memory', type=int, default=6)
    p.add_argument('--settle', type=int, default=240)
    p = sub.add_parser('loop')
    p.add_argument('--memory', type=int, default=6)
    p = sub.add_parser('check')
    p.add_argument('--stage', required=True)
    args = parser.parse_args()
    os.makedirs(OUT, exist_ok=True)
    {'prepare': cvm.prepare, 'install': install, 'check': check, 'loop': loop}[args.command](args)


if __name__ == '__main__':
    main()
