---
title: hop, screen by screen
summary: What each screen means, plus keyboard shortcuts.
group: During the install
order: 1
---
hop is one window that reads like a sentence: "Install **this system** on **this drive** with **this much**". Click any underlined word to change it. Everything else follows from there.

## Checking this PC

The first thing you see. hop looks at your drives and your PC's startup menu.

On a big drive, Windows can take a few minutes to work out how much room it can give up. After 20 seconds hop shows its window anyway, with an estimate. You can pick a system meanwhile. The **Install** button says **Checking C:…** until Windows answers.

## Choosing

The main screen. Pick a system and a drive, then drag the handle on the bar to set Linux's size.

- The note under the sentence says what will happen, or what's in the way.
- A **striped** part of the bar is space Windows can't free yet. Drag into it and the button becomes **Make room**. See [Make room](guides/make-room/).
- The link at the bottom left changes to fit: **Choose another drive**, **Delete restore points**, or **Give the free … GB back to Windows**, for example.

Nothing changes on your disk here.

## Before you start

If something's worth knowing, such as being on battery or BitLocker being on, hop lists it. Click **Continue** or **Back**.

Then hop says exactly what it will do, such as "shrink C: by about 68 GB". Click **Start** to go ahead.

## Preparing

hop works through six steps: checking this PC, downloading, checking the download, making room, copying the installer, and adding it to the startup menu. The note shows the step, the download speed and the time left. The taskbar icon shows progress too.

- **Cancel** is there during the first three steps, before the disk changes.
- **Show details** shows hop's log.
- You can keep using your PC. hop won't let it sleep.

> Once hop is making room on the disk, it won't close until it's done. Leave it to finish.

## Ready

"**(system) is ready.**" hop lists what to click in the Linux installer.

- **Copy steps** copies them, so you can paste them on your phone. They're also saved as `HOP-STEPS.txt` on the installer partition.
- **Restart now** starts the Linux installer.
- **Later** closes hop. Restarting yourself goes to Windows as usual. Open hop again when you're ready, and it comes back to this screen.
- **Undo changes** removes what hop made.

## Coming back

**Linux installed:** hop says "**is installed**" and offers **Remove the installer**. Linux stays.

**Back in Windows without installing:** hop says "**isn't installed yet**" and shows what to try for your PC, with **Try again**, **Try another way** or **Open BIOS**. See [It went back to Windows](guides/back-to-windows/).

**Not sure:** "**may not be finished**" means hop found a Linux partition but no startup entry for it. If the installer finished, click **Remove the installer**. If not, click **Try again**.

## Clean up

"**An earlier attempt left something behind**" lists what hop found. **Clean up** deletes it to start fresh. Windows and your files stay.

You'll see the same button after an install that failed part way.

## Clear old startup files

This link shows on the first screen when a Linux that's gone left startup files or boot menu entries. hop lists them, and **Clear** removes them. See [Distro hopping](guides/distro-hopping/).

## Delete old downloads

This link shows when ISOs hop downloaded are still there. **Delete** removes the ones listed.

## Windows' startup partition needs a repair

It's marked as the wrong kind of partition, so Windows can't open it. **Repair** corrects the mark and changes nothing on it. If hop then asks for a restart, restart once and open hop again.

## Undo

**Undo changes** asks what's true for this PC: **Linux isn't installed yet** or **Linux is installed**. Pick one and click **Remove**. See [Undo and remove](guides/undo/).

## Keyboard shortcuts

- **Tab** moves between parts of the window.
- **Enter** opens the underlined choice. **Left** and **Right** move between the two choices.
- In a list, **Up** and **Down** move, **Enter** picks, and **typing a letter** jumps to the system that starts with it.
- On the size bar, **Left** and **Right** change it by 1 GB, **Page Up** and **Page Down** by 10 GB, **Home** for the most and **End** for the least.
- The **mouse wheel** over the bar changes the size by 1 GB a notch, or 5 GB with **Shift**.
- **Escape** goes back, on any screen with a **Back** button.

## Screen readers

Every control has a name a screen reader can read out, such as "Linux size" for the bar, and the lists announce each choice as you move.
