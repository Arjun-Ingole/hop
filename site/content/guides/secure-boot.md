---
title: Secure Boot
summary: Which systems need it off, and how to turn it off.
group: During the install
order: 5
---
Most systems work with Secure Boot on. Only **Arch, CachyOS, Kali, NixOS, Omarchy and Pop!_OS** need it off, and hop walks you through it.

Secure Boot is a PC setting that only starts software signed by someone the PC trusts. It's on by default on most PCs.

## Do I need to turn it off?

**No,** for Ubuntu and its flavours, elementary OS, Linux Mint, Zorin OS, Debian, Fedora and Ultramarine. They're signed.

**Yes,** for Arch, CachyOS, Kali, NixOS, Omarchy and Pop!_OS. In hop's list they say **Needs Secure Boot off** while it's on.

## How to turn it off

1. Pick the system in hop. The button becomes **Turn off Secure Boot**. Click it.
2. hop shows where to find it on your make of PC. Click **Restart to BIOS**.
3. In the BIOS (your PC's settings screen), find **Secure Boot**. It's usually under Security or Boot.
4. Set it to **Disabled**, then save and exit.
5. Back in Windows, open hop again and carry on.

If hop can't restart into the BIOS, restart yourself and tap **Delete**, **F2** or **F10** as the PC starts. Some PCs ask you to set a supervisor password before they let you change it.

> Changing Secure Boot can make Windows ask for your BitLocker recovery key. hop pauses BitLocker for that restart, but [get the key first](guides/bitlocker/) anyway.

## "Secure Boot doesn't trust this ISO's boot loader"

Your PC doesn't trust whoever signed this system. Some PCs, including Secured-core ones, come with Microsoft's third-party certificate turned off. Look in the BIOS under Secure Boot for something like **Allow Microsoft 3rd Party UEFI CA**, and turn it on. Or turn off Secure Boot.

## "Signed with Microsoft's newer 2023 certificate"

The system is signed with a newer certificate than your PC knows. Install the latest Windows updates and restart, or update your PC's BIOS. Then open hop again. Turning off Secure Boot also works.

## "Verifying shim SBAT data failed"

The PC has blocked this boot loader as out of date. Use a newer ISO, or turn off Secure Boot.

## Will turning it off harm Windows?

No. Windows works as before. Some games with anti-cheat, and some work PCs, require Secure Boot, so you can turn it back on later. A system that needs it off won't start while it's on.
