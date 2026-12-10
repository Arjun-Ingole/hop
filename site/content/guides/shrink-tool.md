---
title: hop's shrink tool
summary: When Windows won't shrink a drive, hop does it from outside Windows.
group: During the install
order: 4
---
Some of Windows' own files can't move while Windows is running. hop's shrink tool restarts the PC, shrinks the drive while Windows is switched off, and comes back to Windows with the space set aside for Linux.

## When hop offers it

After [Make room](guides/make-room/) has run on a drive and Windows still can't free enough. The note then says Windows can only release so much "because of files it can't move while it runs", and the button reads **Make room**. Click it, and hop shows its plan with a **Shrink and restart** button.

## What it is

A tiny Linux that does one job. It uses **ntfsresize**, the same tool GParted uses to shrink Windows drives, and nothing else.

It starts with Fedora's signed startup files, so it works with Secure Boot on. hop downloads it once, about 27 MB, and checks every file.

## What happens

1. Save your work and plug in the charger.
2. Click **Shrink and restart**.
3. The PC restarts into the shrink tool. It can take from a few minutes to half an hour. **Don't turn off the PC.**
4. The PC restarts into Windows. Windows checks the drive, and hop opens with the space set aside. (If it doesn't open by itself, open it after signing in.)
5. Click **Install** as usual.

If you'd rather not, the waiting screen has **Don't shrink**, which calls it off and changes nothing.

## Why it's safe

- It checks everything again before it writes anything. If anything looks wrong, it changes nothing and goes back to Windows.
- It moves your files, never deletes them.
- Afterwards, hop has Windows' own disk check look over the drive.
- **Undo changes** gives the space back to the drive, as with Make room.

It was tested on Windows 11 in a virtual PC, with Secure Boot on: every file was the same afterwards, and Windows' disk check found no errors.

> Back up anything important first, and keep the charger in. Losing power while a drive shrinks can damage it.

## What stops it

hop says why, and what to do. The usual reasons:

- **BitLocker or Device encryption is on.** The tool can't shrink an encrypted drive. Turn encryption off in Settings, wait until it says the drive is decrypted (it can take an hour or more), then try again. You can turn it back on afterwards.
- **Windows was hibernating.** The tool won't touch a drive Windows left hibernated. Start Windows, then try again.
- **The drive is marked for checking.** Run `chkdsk C: /f` in an administrator terminal (use your drive's letter), agree to check at the next start, restart, then try again.
- **A Windows update is waiting to restart.** Restart and let it finish first.
- **On battery.** Plug in the charger.
- **Secure Boot doesn't trust it.** Some PCs turn off Microsoft's third-party certificate, which the tool is signed with. Allow it in the BIOS, or turn off Secure Boot.

## If it didn't work

hop opens with "**couldn't shrink the drive**" and says what the tool reported. Usually the drive was left as it was.

If Windows' disk check wants another look, hop tells you the `chkdsk` command to run.

If hop isn't sure what happened, click **Report this on GitHub**. See [Asking for help](guides/get-help/).
