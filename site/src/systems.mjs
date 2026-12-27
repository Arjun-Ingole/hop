// What the site says about each system. build.mjs fails if these ids or flags stop matching engine/Catalog.ps1.
// second: it can go on a second disk, from hop's own download. replace: it can replace Windows. sb: it starts with Secure Boot on.
// refused: hop doesn't offer it next to Windows or on a second disk yet.
const entry = (id, name, note, color, logo, source, flags = {}) => ({ id, name, note, color, logo, source, second: true, replace: false, sb: true, refused: false, ...flags });
const ubuntu = (id, name, note, color, flags = {}) => entry(id, name, note, color, id, id === 'ubuntu' ? 'releases.ubuntu.com' : 'cdimage.ubuntu.com', flags);

export const systems = [
  entry('elementary', 'elementary OS', 'Mac-like', '#3689E6', 'elementary', 'elementary.io', { replace: true }),
  ubuntu('ubuntu', 'Ubuntu', 'Most popular', '#E95420', { replace: true }),
  entry('mint-cinnamon', 'Linux Mint', 'Windows-like', '#69B53F', 'mint', 'kernel.org mirror', { second: false }),
  entry('pop', 'Pop!_OS', 'Gaming', '#48B9C7', 'pop', 'pop-os.org', { sb: false }),
  entry('zorin', 'Zorin OS', 'Windows-like', '#15A6F0', 'zorin', 'kernel.org mirror', { second: false, replace: true }),
  entry('fedora', 'Fedora Workstation', 'Up to date', '#51A2DA', 'fedora', 'fedoraproject.org', { replace: true }),
  entry('fedora-kde', 'Fedora KDE', 'Windows-like, up to date', '#1D99F3', 'fedora', 'fedoraproject.org', { second: false }),
  entry('debian', 'Debian', 'Rock solid', '#A80030', 'debian', 'cdimage.debian.org', { second: false, replace: true }),
  entry('cachyos', 'CachyOS', 'Fast, for gaming', '#008066', 'cachyos', 'cachyos.org', { second: false, sb: false }),
  entry('arch', 'Arch Linux', 'Do it yourself', '#1793D1', 'arch', 'geo.mirror.pkgbuild.com', { replace: true, sb: false }),
  entry('omarchy', 'Omarchy', 'Hyprland, ready to go', '#9ECE6A', 'omarchy', 'omarchy.org', { second: false, replace: true, sb: false }),
  entry('ultramarine', 'Ultramarine', 'Fedora made easy', '#00078F', 'ultramarine', 'images.fyralabs.com', { replace: true }),
  ubuntu('ubuntu-budgie', 'Ubuntu Budgie', 'Dock at the bottom', '#404552', { replace: true }),
  ubuntu('xubuntu', 'Xubuntu', 'Lightweight', '#0044AA', { replace: true }),
  ubuntu('lubuntu', 'Lubuntu', 'Lightest', '#0068C8', { refused: true, second: false }),
  ubuntu('ubuntucinnamon', 'Ubuntu Cinnamon', 'Windows-like layout', '#DD682A', { replace: true }),
  ubuntu('ubuntu-unity', 'Ubuntu Unity', 'Classic Ubuntu', '#5A06C3', { refused: true, second: false }),
  entry('mint-xfce', 'Linux Mint Xfce', 'Lighter Mint', '#69B53F', 'mint', 'kernel.org mirror', { second: false }),
  entry('mint-mate', 'Linux Mint MATE', 'Traditional', '#69B53F', 'mint', 'kernel.org mirror', { second: false }),
  ubuntu('edubuntu', 'Edubuntu', 'For students', '#A30B00', { replace: true }),
  ubuntu('ubuntustudio', 'Ubuntu Studio', 'For creators', '#009BF9', { replace: true }),
  entry('kali', 'Kali Linux', 'Security testing', '#367BF0', 'kali', 'cdimage.kali.org', { second: false, sb: false }),
  entry('nixos', 'NixOS', 'Set up from one file', '#5277C3', 'nixos', 'nixos.org', { second: false, sb: false }),
];

export const faqs = [
  ['Do I need a USB stick?', `No. hop puts the installer on a small partition of your own disk and starts it once. <a href="{{root}}guides/first-install/">Your first install</a>`],
  ['Will it delete Windows or my files?', `Not when you install next to Windows, which is the default. hop only uses free space, and nothing changes until you click Start. Changing partitions always carries some risk, so back up anything you can't lose.`],
  ['Does it work with Secure Boot on?', `For most systems, yes. Arch, CachyOS, Kali, NixOS, Omarchy and Pop!_OS need it off, and hop helps you turn it off. <a href="{{root}}guides/secure-boot/">Secure Boot</a>`],
  ['It restarted back into Windows. Now what?', `Nothing is broken. Open hop again: it says what happened and what to try. <a href="{{root}}guides/back-to-windows/">Full steps</a>`],
  ['It says there\'s free space, but it can\'t use it.', `Windows can only shrink a drive as far as the last file it can't move. Drag into the striped part of the bar and click Make room. If that's not enough, hop's shrink tool can do it from outside Windows. <a href="{{root}}guides/make-room/">Make room</a>`],
  ['Can I undo it?', `Yes. Undo changes gives the space back. Once Linux is installed, Remove the installer takes away only the installer, and hop can remove Linux separately. <a href="{{root}}guides/undo/">Undo and remove</a>`],
  ['Can it go on D:?', `Yes, or on free space or a second disk inside the PC. <a href="{{root}}guides/which-drive/">Which drive to pick</a>`],
  ['How do I keep the install steps once the PC restarts?', `Click Copy steps on the Ready screen and paste them on your phone. They're also saved as HOP-STEPS.txt on hop's installer partition. <a href="{{root}}guides/what-to-click/">What to click</a>`],
  ['I have BitLocker. Is that a problem?', `Usually not. hop pauses it for three restarts. Get your recovery key first anyway. Omarchy and hop's shrink tool need it fully off. <a href="{{root}}guides/bitlocker/">BitLocker</a>`],
  ['Can I use an ISO I already have?', `Yes. Click Use an ISO file at the bottom of the systems list. hop looks inside to see which system it is. Kubuntu doesn't work, because its ISO has a file too big for the installer partition. <a href="{{root}}guides/own-iso/">Using your own ISO</a>`],
  ['Why are Lubuntu and Ubuntu Unity greyed out?', `hop hasn't seen them start after installing next to Windows, so it doesn't offer them yet. Pick another system for now. <a href="{{root}}guides/choose-a-system/">Which system to pick</a>`],
  ['Is Linux running from a file on Windows\' drive?', `No. Linux goes on its own partition, made by its own installer, so it runs at full speed.`],
  ['Will it break the Windows boot loader?', `hop leaves Windows Boot Manager alone. It adds its own startup entry and asks for it on the next restart only. Afterwards the Linux installer usually makes Linux start first, and Windows stays in your PC's boot menu.`],
  ['Does it work on ARM, old BIOS PCs or Macs?', `No. hop needs Windows 10 (1803 or newer) or 11, on a UEFI PC with an Intel or AMD processor and a GPT disk.`],
  ['Why does Windows warn me about it?', `hop isn't code-signed yet, so SmartScreen may warn you. Click More info, then Run anyway. Each release has a SHA-256 checksum you can compare.`],
  ['What does it cost?', `Nothing. hop is free and open source under the MIT license.`],
];
