#!/usr/bin/env python3
"""Installs Linux Mint 27 next to a stand-in Windows with its own live-installer, clicked through its screens, on a disk laid
out as hop leaves one.

Uses the disk, the screen reading and the checks of tools/vm/calamares/calamaresvm.py.

    mintvm.py prepare --distro mint-cinnamon --iso mint.iso   lay out and fill the disk, write the startup entries
    mintvm.py install                                         start it, install, restart and wait
    mintvm.py check --stage installed                         what changed on the disk, what the installed system logged
    mintvm.py renumber                                        remove HOPINSTALL and close up the GPT, as Windows does
    mintvm.py boot --stage renumbered                         start from the disk again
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
from calamaresvm import OUT, STATE, WORK, attach, log, mount, note, print_vars, run  # noqa: E402

LOG = '/var/log/live-installer.log'


def words(screen, limit=1500):
    return ' | '.join(line for line in screen.text().splitlines() if len(line) > 2)[:limit]


def button(vm, x, y, what, name='left', times=1):
    vm.move(x, y)
    for _ in range(times):
        for down in (True, False):
            vm.qmp('input-send-event', events=[{'type': 'btn', 'data': {'down': down, 'button': name}}])
            time.sleep(0.06)
    log(f'{name} x{times} ({x:.0f}, {y:.0f}) {what}')
    time.sleep(1.5)


def install(args):
    with open(STATE) as f:
        state = json.load(f)
    vm = cvm.Vm(args.memory)
    try:
        found = vm.wait_serial(r'BdsDxe: (loading|starting) Boot\w+ "[^"]*"', 120)
        note('Firmware: ' + (found.group(0) if found else 'no BdsDxe line on the serial port'))
        time.sleep(5)
        note('Menu: ' + words(vm.look('live-menu')))
        cvm.shell(vm)
        live = ('cat /proc/cmdline', 'systemctl status kernel-command-line.service --no-pager -l', 'findmnt -n -o TARGET,SOURCE,FSTYPE /cdrom; echo "asked: $(findmnt -n -o SOURCE /cdrom)"',
                'grep cdrom /proc/self/mountinfo', 'ls -la /cdrom /cdrom/casper', 'systemctl --failed --no-legend',
                'lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS')
        cvm.record(vm, 'live system', live, report=live)
        open_installer(vm)
        try:
            drive(vm, state)
        finally:
            cvm.record(vm, 'installer', (f'cat {LOG}',))
            cvm.record(vm, 'installer', (f'grep -n -i -E "live device|excluding|error|fail|grub-install|efibootmgr|EXECUTING" {LOG} | tail -n 60',),
                       report=(f'grep -n -i -E "live device|excluding|error|fail|grub-install|efibootmgr|EXECUTING" {LOG} | tail -n 60',))
        cvm.after_install(vm, state['distro'])
        restart(vm)
        cvm.settle(vm, args.settle, 'installed')
    finally:
        cvm.stop(vm)
        print_vars('after-install')


def open_installer(vm):
    """Step 1: "On the desktop, open Install Linux Mint"."""
    screen = cvm.wait_for(vm, ['Install Linux Mint', 'Install Linux'], 420, 'desktop')
    time.sleep(20)
    for _ in range(4):
        screen = vm.look('desktop')
        icon = screen.find('Install Linux Mint') or screen.find('Install Linux') or screen.find('Install')
        if icon:
            # On the picture, above its name.
            button(vm, icon.x, icon.y - 40, 'Install Linux Mint', times=2)
        for _ in range(10):
            time.sleep(4)
            screen = vm.look('opening', quiet=True)
            if screen.has('Welcome to Linux Mint', 'This program will ask you', 'What language'):
                note('The installer is open: ' + words(screen))
                return
    raise RuntimeError('The installer did not open.')


def go_on(vm, screen, label='Next'):
    """Next, Back and Quit are in the bottom right corner, in that order. White on green isn't always read, so Next can be the
    one before Back, or before Quit on the first page, which has no Back."""
    corner = dict(exact=True, region=(0.3, 0.8, 0.85, 0.95))
    button_ = screen.find(label, pick='right', **corner)
    back, quit_ = screen.find('Back', pick='right', **corner), screen.find('Quit', pick='right', **corner)
    if button_:
        vm.click_on(button_, label)
    elif back and quit_:
        vm.click(back.x - (quit_.x - back.x), back.y, f'before Back, for {label}')
    elif quit_ or back:
        vm.click((quit_ or back).x - 90, (quit_ or back).y, f'before {(quit_ or back).line_text}, for {label}')
    else:
        raise RuntimeError(f'No {label}, Back or Quit:\n{screen.text()}')
    # So the pointer doesn't cover what's read next.
    vm.move(640, 795)
    time.sleep(3)


PAGES = (
    ('welcome', ('this program will ask you',)),
    ('language', ('what language', 'formats united', 'francais', 'filipino')),
    ('timezone', ('where are you', 'timezone', 'region')),
    ('keyboard', ('keyboard layout', 'keyboard model', 'type here to test')),
    ('user', ('who are you', 'pick a username', 'choose a password')),
    ('type', ('manual partitioning',)),
    ('partitions', ('gparted', 'select partitions and click')),
    ('advanced', ('advanced options', 'grub boot menu', 'anything else to set up', 'suit most computers')),
    ('summary', ('check that everything', 'filesystem operations', 'user settings', 'system settings')),
)


def drive(vm, state):
    done = set()
    deadline = time.time() + 3600
    last, changed = None, time.time()

    def once(name, screen):
        if name in done:
            return False
        done.add(name)
        note(f'Screen "{name}" ({os.path.basename(screen.path)}): ' + words(screen))
        return True

    while time.time() < deadline and vm.alive():
        screen = vm.look('installer', quiet=True)
        text = screen.text()
        flat = ' '.join(text.lower().split())
        key = re.sub(r'[^a-z]', '', flat)[:900]
        if key != last:
            with open(os.path.join(OUT, 'screens.txt'), 'a') as f:
                f.write(f'===== {time.strftime("%H:%M:%S")} {os.path.basename(screen.path)}\n{text}\n')
            changed = time.time()
        elif time.time() - changed > (900 if 'summary' in done else 120):
            raise RuntimeError('Nothing has changed for a while:\n' + text)
        last = key
        if any(p in flat for p in ('installation error', 'must be formatted', 'needs to have', 'is too small', 'select an efi partition', 'is not an efi', 'failed to unmount', 'must be unmounted')):
            raise RuntimeError('The installer objects:\n' + text)
        if 'installation is now complete' in flat or 'installation finished' in flat:
            once('finished', screen)
            return
        if 'summary' in done:
            time.sleep(12)
            continue
        # The pages come in this order, and one misread sentence mustn't stop it, so each has several phrases.
        page = next((name for name, _ in PAGES if name not in done), None)
        if not any(phrase in flat for phrase in dict(PAGES)[page]):
            time.sleep(3)
            continue
        once(page, screen)
        if page == 'welcome':
            # White on green isn't read. It's right below the sentence.
            line = screen.find('This program will ask you')
            vm.click((min(w.left for w in line.line) + max(w.right for w in line.line)) / 2, line.y + 66, "Let's go!, below the sentence")
            vm.move(640, 795)
            time.sleep(3)
        elif page == 'user':
            user(vm, screen)
        elif page == 'type':
            vm.click_on(screen.find('Manual Partitioning'), 'Manual Partitioning')
            go_on(vm, vm.look('type-chosen'))
        elif page == 'partitions':
            partitions(vm, screen, state)
        elif page == 'summary':
            # Its last lines can be below the window.
            button(vm, 640, 400, 'the summary', times=1)
            for _ in range(15):
                vm.qmp('input-send-event', events=[{'type': 'btn', 'data': {'down': d, 'button': 'wheel-down'}} for d in (True, False)])
                time.sleep(0.05)
            time.sleep(1)
            end = vm.look('summary-end')
            note('Its end: ' + words(end))
            go_on(vm, end, 'Install')
        else:
            go_on(vm, screen)
    raise RuntimeError('The installer did not finish in time.')


def user(vm, screen):
    labels = {name: screen.find(phrase) for name, phrase in (
        ('name', 'Your name'), ('computer', "Your computer's name"), ('username', 'Pick a username'), ('password', 'Choose a password'), ('confirm', 'Confirm your password'))}
    note('Boxes: ' + ', '.join(f'{k} {"seen" if v else "NOT READ"}' for k, v in labels.items()))
    right = max(m.right for m in labels.values() if m)
    for name, text in (('name', cvm.FULL_NAME), ('computer', 'hop-mint'), ('username', None), ('password', cvm.PASSWORD), ('confirm', cvm.PASSWORD)):
        if text is None or not labels[name]:
            continue
        vm.click(right + 60, labels[name].y, f'the box for {name}')
        if name == 'computer':
            vm.key('ctrl', 'a')
        vm.type(text)
    screen = vm.look('user-filled')
    note('Filled in: ' + words(screen))
    go_on(vm, screen)


def partitions(vm, screen, state):
    """Step 3: right-click the partition of the size the steps name, then "Assign to /"."""
    time.sleep(4)
    screen = vm.look('partitions')
    note('Partitions: ' + words(screen, 2500))
    step = next(s for s in state['steps']['Steps'] if 'Assign to' in s)
    size = re.search(r'\*\*([\d.]+) GB\*\*', step).group(1)
    rows = [m for m in screen.find_all(size) if 'GB' in m.line_text]
    note(f'Rows with {size} GB: ' + '; '.join(m.line_text for m in rows))
    if len(rows) < 1:
        raise RuntimeError(f'No row with {size} GB:\n{screen.text()}')
    button(vm, rows[0].x, rows[0].y, f'the row with {size} GB', name='right')
    menu = vm.look('partition-menu')
    note('Its menu: ' + words(menu, 2500))
    items = [m for m in menu.find_all('Assign to') if not re.search(r'home|boot|efi|swap', m.line_text)]
    home = menu.find('Assign to /home')
    if items:
        vm.click_on(items[0], 'Assign to /')
    elif home:
        vm.click(home.left + 40, home.y - 28, 'above "Assign to /home"')
    else:
        raise RuntimeError('No "Assign to /" in the menu:\n' + menu.text())
    vm.move(640, 795)
    screen = vm.look('partitions-assigned')
    note('Assigned: ' + words(screen, 2500))
    go_on(vm, screen)


def restart(vm):
    mark = len(vm.text)
    screen = vm.look('finished')
    yes = screen.find('Yes', exact=True)
    if yes:
        vm.click_on(yes, 'Yes, restart')
    else:
        vm.key('ret')
        note('Yes was not read, so the test pressed Return')
    pattern = r'BdsDxe: (loading|starting) Boot\w+ "[^"]*"'
    found = vm.wait_serial(pattern, 60, mark)
    if not found:
        note('Before restarting it shows: ' + words(vm.look('restarting'), 400))
        # Live systems ask for the disc to be taken out.
        vm.key('ret')
        found = vm.wait_serial(pattern, 60, mark)
        note('It needed Enter to restart' if found else 'Enter did not restart it either')
    if not found:
        vm.serial.sendall(b'systemctl reboot\n')
        found = vm.wait_serial(pattern, 180, mark)
    note('Firmware after the install: ' + (found.group(0) if found else 'no BdsDxe line on the serial port'))


def check(args):
    with open(STATE) as f:
        state = json.load(f)
    cvm.is_prepared(state['distro'])
    failures = []
    note(f'--- the disk, {args.stage}\n' + run('sgdisk', '-p', cvm.DISK, capture=True))
    loop = attach(read_only=True)
    try:
        names = [n for n in cvm.NUMBERS if not (args.stage == 'renumbered' and n == 'HOPINSTALL')]
        for name, digest in cvm.partition_hashes(loop, names).items():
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
        run('df', '-h', folder)
        run('umount', folder)
        lines = [line for line in run('blkid', check=False, capture=True).splitlines() if loop in line]
        note('blkid:\n' + '\n'.join(lines))
        root = next((line.split(':')[0] for line in lines if 'TYPE="ext4"' in line), None)
        if root:
            system = mount(root, os.path.join(WORK, 'chk-root'), '-o', 'ro,noload')
            try:
                cvm.inspect_root(system, failures, args.stage)
                note('Used: ' + run('df', '-h', '--output=used', system, capture=True).split()[-1])
            finally:
                run('umount', system, check=False)
        else:
            failures.append('no root')
    finally:
        run('losetup', '-d', loop, check=False)
    print_vars(f'check-{args.stage}')
    note(f'RESULT {args.stage}: ' + ('pass' if not failures else 'FAIL ' + '; '.join(failures)))
    sys.exit(1 if failures else 0)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('prepare')
    p.add_argument('--distro', required=True)
    p.add_argument('--iso', required=True)
    p.add_argument('--esp-mb', type=int, default=100)
    p.set_defaults(shrink=False)
    p = sub.add_parser('install')
    p.add_argument('--memory', type=int, default=6)
    p.add_argument('--settle', type=int, default=240)
    p = sub.add_parser('boot')
    p.add_argument('--stage', required=True)
    p.add_argument('--memory', type=int, default=6)
    p.add_argument('--settle', type=int, default=240)
    p = sub.add_parser('check')
    p.add_argument('--stage', required=True)
    sub.add_parser('renumber')
    args = parser.parse_args()
    os.makedirs(OUT, exist_ok=True)
    {'prepare': cvm.prepare, 'install': install, 'check': check, 'boot': cvm.boot, 'renumber': cvm.renumber}[args.command](args)


if __name__ == '__main__':
    main()
