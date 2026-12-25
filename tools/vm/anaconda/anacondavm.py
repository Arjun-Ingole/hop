#!/usr/bin/env python3
"""Installs Fedora KDE next to a stand-in Windows with its real installer screens, on a disk laid out as hop leaves one.

Uses the disk, the screen reading and the checks of tools/vm/calamares/calamaresvm.py. What's here is Anaconda's own
screens, and what Fedora puts where.

    anacondavm.py prepare --distro fedora-kde --iso fedora.iso   lay out and fill the disk, write the startup entries
    anacondavm.py install                                        start it, install, restart and wait
    anacondavm.py check                                          what changed on the disk, what the installed system logged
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
from calamaresvm import OUT, STATE, WORK, attach, mount, note, print_vars, run  # noqa: E402


def words(screen, limit=1500):
    return ' | '.join(line for line in screen.text().splitlines() if len(line) > 2)[:limit]


def install(args):
    vm = cvm.Vm(args.memory)
    started = time.time()
    try:
        found = vm.wait_serial(r'BdsDxe: (loading|starting) Boot\w+ "[^"]*"', 120)
        note('Firmware: ' + (found.group(0) if found else 'no BdsDxe line on the serial port'))
        time.sleep(5)
        note('Live menu: ' + words(vm.look('live-menu')))
        cvm.shell(vm)
        note(f'Root shell up {time.time() - started:.0f} s after starting')
        live = 'findmnt -R /run/initramfs; findmnt -no SOURCE,FSTYPE /; systemctl --failed --no-legend'
        cvm.record(vm, 'live system', ('cat /proc/cmdline', live, 'lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS', 'free -m',
                                       'rpm -qa | grep -i -E "anaconda|plasma-setup|plasma-welcome|liveinst" | sort',
                                       'grep -l -i -E "liveinst|anaconda" /usr/share/applications/*.desktop /etc/xdg/autostart/*.desktop /home/*/Desktop/* 2>/dev/null'),
                   report=('cat /proc/cmdline', live))
        cvm.wait_desktop(vm, 'cachyos')
        time.sleep(30)
        note('Desktop: ' + words(vm.look('desktop')))
        open_installer(vm)
        drive(vm)
        after_install(vm)
        restart(vm)
        cvm.settle(vm, args.settle, 'installed')
    finally:
        cvm.stop(vm)
        print_vars('after-install')


def open_installer(vm):
    """Step 1: "In the Welcome Center window, click Install to Hard Drive"."""
    screen = cvm.wait_for(vm, ['Install to Hard Drive'], 180, 'welcome', pick='bottom', region=(0.25, 0.5, 0.75, 1.0))
    vm.click_on(screen.find('Install to Hard Drive', pick='bottom', region=(0.25, 0.5, 0.75, 1.0)), 'Install to Hard Drive', dy=-60)
    screen = cvm.wait_for(vm, ['Suggested languages', 'install Fedora Linux now'], 180, 'opening')
    note('The installer opened: ' + words(screen))


BUTTONS = (0.0, 0.5, 1.0, 1.0)


def press_main(vm, screen):
    """The blue button between Back and Quit, which is always in the same place. Tesseract doesn't read its white words."""
    beside = screen.find('Quit', exact=True, pick='bottom', region=BUTTONS) or screen.find('Back', exact=True, pick='bottom', region=BUTTONS)
    if beside:
        vm.click(400, beside.y, 'the blue button')
    return bool(beside)


def drive(vm):
    """The installer's real screens, as hop's steps say."""
    done = set()
    deadline = time.time() + 2400
    last, same = None, 0
    changed = time.time()
    installing = False
    while time.time() < deadline and vm.alive():
        screen = vm.look('anaconda', quiet=True)
        text = screen.text()
        key = re.sub(r'[^a-z]', '', text.lower())[:600]
        installing = installing or screen.has('Software installation', 'Finalization')
        if key != last:
            note(f'Screen {os.path.basename(screen.path)}: ' + words(screen))
            same = 0
            changed = time.time()
        elif time.time() - changed > 600:
            raise RuntimeError('Nothing has changed for ten minutes:\n' + text)
        last = key
        if screen.has('critical error', 'An unknown error', 'Installation failed', 'unexpected error'):
            raise RuntimeError('The installer failed:\n' + text)
        if screen.has('In progress', 'Pending', 'Installing software'):
            # Its stages each say "complete" as they end, which isn't the end.
            time.sleep(15)
            continue
        if screen.has('Successfully installed', 'Exit to live desktop', 'Reboot') or (installing and time.time() - changed > 120):
            note('Finished: ' + words(screen))
            return
        if screen.has('Share disk with other operating systems') and 'share' not in done:
            done.add('share')
            vm.click_on(screen.find('Share disk with other operating systems'), 'Share disk')
            time.sleep(4)
            screen = vm.look('share-chosen')
            note('After choosing Share disk: ' + words(screen))
        if screen.has('Full name') and 'account' not in done:
            done.add('account')
            account(vm, screen)
            screen = vm.look('account-done')
        if press_main(vm, screen):
            same += 1
            if same > 6:
                raise RuntimeError('The same screen after pressing its button:\n' + text)
            time.sleep(8)
            continue
        # No Back: it's installing, or getting there.
        time.sleep(15)
    raise RuntimeError('The installer did not finish in time.')


def account(vm, screen):
    box = screen.find('Full name')
    vm.click(box.left + 60, box.bottom + 22, 'below "Full name"')
    vm.type(cvm.FULL_NAME)
    vm.key('tab')
    screen = vm.look('name-typed')
    for label in ('Passphrase', 'Confirm passphrase'):
        box = screen.find(label, exact=True) or screen.find(label)
        if box:
            vm.click(box.left + 60, box.bottom + 22, f'below "{label}"')
            vm.type(cvm.PASSWORD)
    screen = vm.look('account-filled')
    note('Account: ' + words(screen))


def after_install(vm):
    note('--- live system, after the install')
    cvm.record(vm, 'after', ('parted -s /dev/nvme0n1 unit MiB print', 'lsblk -o NAME,SIZE,FSTYPE,LABEL,PARTLABEL,MOUNTPOINTS', 'efibootmgr -v',
                             'tail -n 60 /tmp/anaconda.log', 'tail -n 80 /tmp/storage.log'),
               report=('parted -s /dev/nvme0n1 unit MiB print', 'efibootmgr -v'))


def restart(vm):
    mark = len(vm.text)
    screen = vm.look('finished')
    button = screen.find('Reboot', pick='bottom') or screen.find('Restart', pick='bottom')
    if button:
        vm.click_on(button, 'restart')
    found = vm.wait_serial(r'BdsDxe: (loading|starting) Boot\w+ "[^"]*"', 45, mark) if button else None
    if not found:
        note(f'Pressed {button.line_text}, and it did not restart' if button else 'Nothing on the last screen restarts it')
        vm.serial.sendall(b'systemctl reboot\n')
        found = vm.wait_serial(r'BdsDxe: (loading|starting) Boot\w+ "[^"]*"', 180, mark)
    note('Firmware after the install: ' + (found.group(0) if found else 'no BdsDxe line on the serial port'))


def check(args):
    with open(STATE) as f:
        state = json.load(f)
    failures = []
    note('--- the disk afterwards\n' + run('sgdisk', '-p', cvm.DISK, capture=True))
    loop = attach(read_only=True)
    try:
        after = cvm.partition_hashes(loop, cvm.NUMBERS)
        for name, digest in after.items():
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
        for path in sorted(set(esp) - set(state['esp'])):
            note(f'EFI partition {path}: new')
        blkid = [line for line in run('blkid', check=False, capture=True).splitlines() if loop in line]
        note('blkid:\n' + '\n'.join(blkid))
        root = next((line.split(':')[0] for line in blkid if 'TYPE="btrfs"' in line), None)
        if root:
            system = mount(root, os.path.join(WORK, 'chk-root'), '-o', 'ro,subvol=root')
            try:
                cvm.inspect_root(system, failures, 'installed', marker=False)
            finally:
                run('umount', system, check=False)
        else:
            failures.append('no btrfs root')
    finally:
        run('losetup', '-d', loop, check=False)
    note('RESULT: ' + ('pass' if not failures else 'FAIL ' + '; '.join(failures)))
    sys.exit(1 if failures else 0)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('prepare')
    p.add_argument('--distro', default='fedora-kde', choices=['fedora-kde'])
    p.add_argument('--iso', required=True)
    p.add_argument('--esp-mb', type=int, default=100)
    p.set_defaults(shrink=False)
    p = sub.add_parser('install')
    p.add_argument('--memory', type=int, default=8)
    p.add_argument('--settle', type=int, default=300, help='seconds to leave the installed system running')
    sub.add_parser('check')
    args = parser.parse_args()
    os.makedirs(OUT, exist_ok=True)
    {'prepare': cvm.prepare, 'install': install, 'check': check}[args.command](args)


if __name__ == '__main__':
    main()
